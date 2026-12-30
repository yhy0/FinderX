import AppKit
import Foundation
import QuartzCore
import SpaceBridge

/// 全应用浮层窗口层级阶梯，避免同级浮层 Z-Order 互遮。
/// 顺序：DesktopWidget < 普通模式 SpatialDock (.floating) < FileShelf (.floating+1)
/// < ClipboardDrawer / Spotlight (.floating+2) < FileDialogCompanion (.modalPanel+2)
/// < ControlCenter / DynamicIslandHUD (.statusBar)。
enum FinderOverlayLevel {
    static var desktopWidget: NSWindow.Level {
        NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
    }
    static let spatialDock: NSWindow.Level = .floating
    static let fileShelf = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
    static let clipboardDrawer = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2)
    static let spotlight = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2)
    static let fileDialogCompanion = NSWindow.Level(rawValue: NSWindow.Level.modalPanel.rawValue + 2)
    static let controlCenter: NSWindow.Level = .statusBar
    static let dynamicIslandHUD: NSWindow.Level = .statusBar
}

/// Visual hierarchy role for `GlassSurfaceView`, tuning translucency, native material,
/// and subtle optical edge highlights for each surface type.
enum GlassSurfaceRole {
    /// Main workspace / full-bleed window backdrop.
    case workspaceBackdrop
    /// Docked sidebar or inspector utility surface.
    case sidebar
    /// Elevated floating panels (File Shelf, Spotlight Search, Clipboard Drawer).
    case floatingPanel
    /// Compact popover cards and inline floating previews.
    case popoverCard
    /// Floating Liquid Glass capsule pills that hover over scrollable in-window content.
    case floatingPill
}

/// Non-interactive view used for purely visual overlays (tint veil, optical sheen)
/// so mouse clicks and drags pass through unimpeded.
private final class NonInteractiveOverlayView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Lightweight radial rim glint overlay inspired by optical edge highlights.
/// Uses pure Core Animation layers (radial `CAGradientLayer` masked by a stroked `CAShapeLayer`)
/// and automatically pauses when the window resigns key, enters live resize, or when macOS
/// Reduce Motion / Reduce Transparency accessibility options are enabled.
final class GlassRimGlintView: NSView {
    private let glintLayer = CAGradientLayer()
    private let borderMask = CAShapeLayer()
    private var cornerRadius: CGFloat
    private var maskedCorners: CACornerMask
    private var lineWidth: CGFloat
    private var glowRadius: CGFloat
    private let allowsNonKeyTracking: Bool

    private var trackingRef: NSTrackingArea?
    private var isPointerInside = false
    private var isLiveResizing = false
    private var isWindowKey = true
    private var isExternalAccentActive = false
    private var isIdleAsleep = false
    private var isNearRim = false
    private var lastPointerTimestamp: CFTimeInterval = 0
    private static let idleTimeout: CFTimeInterval = 15.0
    private static let attackDuration: CFTimeInterval = 0.055
    private static let releaseDuration: CFTimeInterval = 0.28
    private var idleTimer: Timer?
    private var baseTintColor: NSColor = .controlAccentColor

    var isGlintEnabled: Bool = true {
        didSet {
            if oldValue != isGlintEnabled {
                if !isGlintEnabled {
                    idleTimer?.invalidate()
                    idleTimer = nil
                    isPointerInside = false
                    isNearRim = false
                    isExternalAccentActive = false
                }
                syncVisibility(animated: true)
            }
        }
    }

    init(
        cornerRadius: CGFloat = 10,
        maskedCorners: CACornerMask = [
            .layerMinXMinYCorner, .layerMaxXMinYCorner,
            .layerMinXMaxYCorner, .layerMaxXMaxYCorner
        ],
        lineWidth: CGFloat = 1.5,
        glowRadius: CGFloat = 110,
        tintColor: NSColor = .controlAccentColor,
        allowsNonKeyTracking: Bool = false
    ) {
        self.cornerRadius = max(0, cornerRadius)
        self.maskedCorners = maskedCorners
        self.lineWidth = lineWidth
        self.glowRadius = glowRadius
        self.baseTintColor = tintColor
        self.allowsNonKeyTracking = allowsNonKeyTracking
        super.init(frame: .zero)

        wantsLayer = true
        layer?.masksToBounds = false

        borderMask.fillColor = nil
        borderMask.strokeColor = NSColor.white.cgColor
        borderMask.lineWidth = lineWidth
        // Keep mask detached while idle so Core Animation skips offscreen masking.
        layer?.mask = nil

        glintLayer.type = .radial
        glintLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        glintLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        glintLayer.locations = [0.0, 0.26, 0.54, 0.78, 1.0]
        glintLayer.opacity = 0
        glintLayer.isHidden = true
        glintLayer.bounds = CGRect(x: 0, y: 0, width: glowRadius * 2, height: glowRadius * 2)
        layer?.addSublayer(glintLayer)

        updateGlintColors()

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(environmentDidChange(_:)),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(environmentDidChange(_:)),
            name: .appSettingsDidChange,
            object: nil
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        idleTimer?.invalidate()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func setCornerRadius(_ radius: CGFloat, maskedCorners: CACornerMask? = nil) {
        cornerRadius = max(0, radius)
        if let maskedCorners {
            self.maskedCorners = maskedCorners
        }
        updateMaskPath()
    }

    func setTintColor(_ color: NSColor) {
        baseTintColor = color
        updateGlintColors()
    }

    /// Updates the glint position programmatically (for example during drag-hover over a floating panel).
    func updateExternalPoint(_ pointInSelf: NSPoint, accent: Bool = true) {
        guard canRenderGlint else {
            clearExternalPoint()
            return
        }
        isExternalAccentActive = accent
        isPointerInside = true
        isNearRim = true
        isIdleAsleep = false
        scheduleIdleSleep()
        updateGlintColors()
        moveGlint(to: pointInSelf)
        syncVisibility(animated: true)
    }

    func clearExternalPoint() {
        idleTimer?.invalidate()
        idleTimer = nil
        isExternalAccentActive = false
        isPointerInside = false
        isNearRim = false
        isIdleAsleep = false
        updateGlintColors()
        syncVisibility(animated: true)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let oldWindow = window {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: oldWindow)
            NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: oldWindow)
            NotificationCenter.default.removeObserver(self, name: NSWindow.willStartLiveResizeNotification, object: oldWindow)
            NotificationCenter.default.removeObserver(self, name: NSWindow.didEndLiveResizeNotification, object: oldWindow)
        }
        super.viewWillMove(toWindow: newWindow)
        if let newWindow {
            isWindowKey = newWindow.isKeyWindow
            isLiveResizing = newWindow.inLiveResize
            NotificationCenter.default.addObserver(self, selector: #selector(windowDidBecomeKey), name: NSWindow.didBecomeKeyNotification, object: newWindow)
            NotificationCenter.default.addObserver(self, selector: #selector(windowDidResignKey), name: NSWindow.didResignKeyNotification, object: newWindow)
            NotificationCenter.default.addObserver(self, selector: #selector(windowWillStartLiveResize), name: NSWindow.willStartLiveResizeNotification, object: newWindow)
            NotificationCenter.default.addObserver(self, selector: #selector(windowDidEndLiveResize), name: NSWindow.didEndLiveResizeNotification, object: newWindow)
        }
        syncVisibility(animated: false)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingRef { removeTrackingArea(existing) }
        let activeOption: NSTrackingArea.Options = allowsNonKeyTracking ? .activeAlways : .activeInKeyWindow
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .inVisibleRect, activeOption],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard canRenderGlint else { return }
        let pt = convert(event.locationInWindow, from: nil)
        isPointerInside = true
        isIdleAsleep = false
        isNearRim = isPointNearRim(pt)
        if isNearRim {
            scheduleIdleSleep()
            moveGlint(to: pt)
        }
        syncVisibility(animated: true)
    }

    override func mouseMoved(with event: NSEvent) {
        guard canRenderGlint else {
            if glintLayer.opacity > 0 { syncVisibility(animated: false) }
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        let near = isPointNearRim(pt)
        let wasVisible = isPointerInside && isNearRim && !isIdleAsleep
        isPointerInside = true
        isNearRim = near
        if near {
            isIdleAsleep = false
            scheduleIdleSleep()
            moveGlint(to: pt)
            if !wasVisible {
                syncVisibility(animated: true)
            }
        } else if wasVisible {
            idleTimer?.invalidate()
            idleTimer = nil
            syncVisibility(animated: true)
        }
    }

    override func mouseExited(with event: NSEvent) {
        idleTimer?.invalidate()
        idleTimer = nil
        isPointerInside = false
        isNearRim = false
        isIdleAsleep = false
        syncVisibility(animated: true)
    }

    override func layout() {
        super.layout()
        updateMaskPath()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateGlintColors()
    }

    @objc private func windowDidBecomeKey() {
        isWindowKey = true
        syncVisibility(animated: true)
    }

    @objc private func windowDidResignKey() {
        isWindowKey = false
        idleTimer?.invalidate()
        idleTimer = nil
        if !allowsNonKeyTracking {
            isPointerInside = false
            isNearRim = false
        }
        syncVisibility(animated: true)
    }

    private func scheduleIdleSleep() {
        lastPointerTimestamp = CACurrentMediaTime()
        guard idleTimer == nil else { return }
        let timer = Timer(timeInterval: 2.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            if CACurrentMediaTime() - self.lastPointerTimestamp >= Self.idleTimeout {
                self.idleTimer?.invalidate()
                self.idleTimer = nil
                self.isIdleAsleep = true
                self.syncVisibility(animated: true)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        idleTimer = timer
    }

    @objc private func windowWillStartLiveResize() {
        isLiveResizing = true
        idleTimer?.invalidate()
        idleTimer = nil
        syncVisibility(animated: false)
    }

    @objc private func windowDidEndLiveResize() {
        isLiveResizing = false
        updateMaskPath()
        syncVisibility(animated: true)
    }

    @objc private func environmentDidChange(_ note: Notification) {
        guard note.affectsSettingsDomain(.appearance) else { return }
        if !canRenderGlint {
            isPointerInside = false
            isNearRim = false
        }
        updateGlintColors()
        syncVisibility(animated: false)
    }

    private func isPointNearRim(_ point: NSPoint) -> Bool {
        let minEdgeDist = min(
            min(point.x, bounds.width - point.x),
            min(point.y, bounds.height - point.y)
        )
        return minEdgeDist <= glowRadius + 8.0
    }

    private var canRenderGlint: Bool {
        guard isGlintEnabled, !isHidden, !isLiveResizing else { return false }
        guard allowsNonKeyTracking || isWindowKey else { return false }
        guard AppSettings.shared.backgroundMaterial != .solid else { return false }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return false }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency else { return false }
        return true
    }

    private func moveGlint(to point: NSPoint) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glintLayer.position = point
        CATransaction.commit()
    }

    private func syncVisibility(animated: Bool) {
        let shouldShow = canRenderGlint && isPointerInside && isNearRim && !isIdleAsleep
        let targetOpacity: Float = shouldShow ? 1.0 : 0.0
        if shouldShow {
            if layer?.mask == nil {
                updateMaskPath()
                layer?.mask = borderMask
            }
            glintLayer.isHidden = false
        }
        guard glintLayer.opacity != targetOpacity else {
            if !shouldShow {
                glintLayer.isHidden = true
                layer?.mask = nil
            }
            return
        }
        CATransaction.begin()
        let duration: CFTimeInterval = animated ? (shouldShow ? Self.attackDuration : Self.releaseDuration) : 0.0
        CATransaction.setAnimationDuration(duration)
        CATransaction.setAnimationTimingFunction(
            shouldShow ? FinderMotion.Timing.easeOut : FinderMotion.Timing.easeOutExpo
        )
        if !shouldShow {
            CATransaction.setCompletionBlock { [weak self] in
                guard let self, self.glintLayer.opacity == 0 else { return }
                self.glintLayer.isHidden = true
                self.layer?.mask = nil
            }
        }
        glintLayer.opacity = targetOpacity
        CATransaction.commit()
    }

    private func updateMaskPath() {
        let inset = lineWidth * 0.5
        let rect = bounds.insetBy(dx: inset, dy: inset)
        guard rect.width > 0, rect.height > 0 else {
            borderMask.path = nil
            return
        }
        let r = min(cornerRadius, min(rect.width, rect.height) * 0.5)
        let path = CGMutablePath()
        let tl = maskedCorners.contains(.layerMinXMaxYCorner) ? r : 0
        let tr = maskedCorners.contains(.layerMaxXMaxYCorner) ? r : 0
        let br = maskedCorners.contains(.layerMaxXMinYCorner) ? r : 0
        let bl = maskedCorners.contains(.layerMinXMinYCorner) ? r : 0

        path.move(to: CGPoint(x: rect.minX + bl, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - br, y: rect.minY))
        if br > 0 { path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY + br), radius: br) }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - tr))
        if tr > 0 { path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX - tr, y: rect.maxY), radius: tr) }
        path.addLine(to: CGPoint(x: rect.minX + tl, y: rect.maxY))
        if tl > 0 { path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY - tl), radius: tl) }
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + bl))
        if bl > 0 { path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.minX + bl, y: rect.minY), radius: bl) }
        path.closeSubpath()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        borderMask.frame = bounds
        borderMask.path = path
        CATransaction.commit()
    }

    private func updateGlintColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance
            let tint = isExternalAccentActive ? NSColor.controlAccentColor : baseTintColor
            let stop0: NSColor
            let stop1: NSColor
            let stop2: NSColor
            let stop3: NSColor
            if isExternalAccentActive {
                stop0 = tint.blended(withFraction: 0.32, of: .white)?.withAlphaComponent(isDark ? 0.90 : 0.84) ?? tint
                stop1 = tint.withAlphaComponent(isDark ? 0.52 : 0.46)
                stop2 = tint.withAlphaComponent(isDark ? 0.24 : 0.20)
                stop3 = tint.withAlphaComponent(isDark ? 0.09 : 0.08)
            } else if isDark {
                stop0 = NSColor.white.withAlphaComponent(0.56)
                stop1 = tint.blended(withFraction: 0.55, of: .white)?.withAlphaComponent(0.28) ?? NSColor.white.withAlphaComponent(0.28)
                stop2 = NSColor.white.withAlphaComponent(0.14)
                stop3 = NSColor.white.withAlphaComponent(0.05)
            } else {
                stop0 = tint.blended(withFraction: 0.22, of: .white)?.withAlphaComponent(0.50) ?? tint.withAlphaComponent(0.48)
                stop1 = tint.withAlphaComponent(0.24)
                stop2 = NSColor.white.withAlphaComponent(0.18)
                stop3 = tint.withAlphaComponent(0.06)
            }
            let clear = stop3.withAlphaComponent(0).cgColor
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            glintLayer.colors = [stop0.cgColor, stop1.cgColor, stop2.cgColor, stop3.cgColor, clear]
            CATransaction.commit()
        }
    }
}

/// Hairline separator that fades softly into transparent edges instead of cutting hard across glass.
final class SoftSeparatorView: NSView {
    enum Axis {
        case horizontal
        case vertical
    }

    private let axis: Axis
    private let gradientLayer = CAGradientLayer()

    init(axis: Axis = .horizontal) {
        self.axis = axis
        super.init(frame: .zero)
        wantsLayer = true
        if axis == .horizontal {
            gradientLayer.startPoint = CGPoint(x: 0, y: 0.5)
            gradientLayer.endPoint = CGPoint(x: 1, y: 0.5)
        } else {
            gradientLayer.startPoint = CGPoint(x: 0.5, y: 0)
            gradientLayer.endPoint = CGPoint(x: 0.5, y: 1)
        }
        gradientLayer.locations = [0.0, 0.14, 0.86, 1.0]
        layer?.addSublayer(gradientLayer)
        updateAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        switch axis {
        case .horizontal:
            return NSSize(width: NSView.noIntrinsicMetric, height: 1)
        case .vertical:
            return NSSize(width: 1, height: NSView.noIntrinsicMetric)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.frame = bounds
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    private func updateAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance
            let centerColor = isDark
                ? NSColor.white.withAlphaComponent(0.15)
                : NSColor.black.withAlphaComponent(0.10)
            let clear = centerColor.withAlphaComponent(0).cgColor
            let mid = centerColor.cgColor
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            gradientLayer.colors = [clear, mid, mid, clear]
            CATransaction.commit()
        }
    }
}

/// Continuous backdrop behind the workspace, floating panels, and window toolbar.
/// Uses runtime lookup for macOS 26+ NSGlassEffectView so it compiles cleanly on macOS 15 SDKs (GitHub Actions)
/// while still rendering native Liquid Glass on macOS 26+ and falling back to NSVisualEffectView on macOS 13-15.
final class GlassSurfaceView: NSView {
    /// Content container hosted inside `NSGlassEffectView.contentView` on macOS 26+ (for floating panels
    /// and popovers) and directly inside `GlassSurfaceView` on macOS 13-15 or `.solid` mode.
    let contentContainer = NSView()

    private let role: GlassSurfaceRole
    private let systemDockMaterial: Bool
    private let materialOverride: AppBackgroundMaterial?
    private var surfaceCornerRadius: CGFloat
    private var surfaceMaskedCorners: CACornerMask

    private var effectView: NSView?
    private let hostedRoot = NSView()
    private let tintOverlay = NonInteractiveOverlayView()
    private let softAccentOverlay = NonInteractiveOverlayView()
    private let opticalOverlay = NonInteractiveOverlayView()
    private let sheenLayer = CAGradientLayer()
    private let innerDefinitionLayer = CAShapeLayer()
    private let topSpecularLayer = CAGradientLayer()
    private let bottomCausticLayer = CAGradientLayer()
    private var rimGlintView: GlassRimGlintView?

    /// A narrow optical outline that remains a true device-pixel hairline on
    /// externally floating rails. It is opt-in; existing glass surfaces keep
    /// their original tokens, accent highlights and rim glint.
    var usesPhysicalPixelOutline = false {
        didSet { if oldValue != usesPhysicalPixelOutline { updateBorderAppearance() } }
    }

    /// Dense native controls use the same glass surface, in regular rather
    /// than clear optical style. Clear is intended for sparse Dock/HUD glyphs;
    /// regular keeps text legible over both light and dark content.
    var prefersReadableRegularStyle = false {
        didSet { if oldValue != prefersReadableRegularStyle { updateBackdrop() } }
    }

    private var fullScreen = false
    private var appliedMaterial: AppBackgroundMaterial?
    private var appliedClarity: CGFloat?
    private var isAccentHighlighted = false
    private var accentHighlightColor: NSColor = .controlAccentColor
    private var isSoftAccentTinted = false
    private var softAccentTintColor: NSColor = .controlAccentColor

    convenience init() {
        self.init(role: .workspaceBackdrop, cornerRadius: 0)
    }

    init(
        role: GlassSurfaceRole,
        cornerRadius: CGFloat = 0,
        maskedCorners: CACornerMask = [
            .layerMinXMinYCorner, .layerMaxXMinYCorner,
            .layerMinXMaxYCorner, .layerMaxXMaxYCorner
        ],
        enablesRimGlint: Bool = false,
        allowsNonKeyGlint: Bool = false,
        systemDockMaterial: Bool = false,
        materialOverride: AppBackgroundMaterial? = nil
    ) {
        self.role = role
        self.systemDockMaterial = systemDockMaterial
        self.materialOverride = materialOverride
        self.surfaceCornerRadius = max(0, cornerRadius)
        self.surfaceMaskedCorners = maskedCorners
        super.init(frame: .zero)

        wantsLayer = true
        hostedRoot.wantsLayer = true
        hostedRoot.autoresizingMask = [.width, .height]
        hostedRoot.translatesAutoresizingMaskIntoConstraints = true

        tintOverlay.wantsLayer = true
        tintOverlay.translatesAutoresizingMaskIntoConstraints = false
        hostedRoot.addSubview(tintOverlay)

        softAccentOverlay.wantsLayer = true
        softAccentOverlay.translatesAutoresizingMaskIntoConstraints = false
        hostedRoot.addSubview(softAccentOverlay)

        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        hostedRoot.addSubview(contentContainer)

        opticalOverlay.wantsLayer = true
        opticalOverlay.translatesAutoresizingMaskIntoConstraints = false
        sheenLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
        sheenLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        sheenLayer.locations = [0.0, 0.32, 1.0]
        innerDefinitionLayer.fillColor = nil
        innerDefinitionLayer.lineWidth = 0.75
        topSpecularLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
        topSpecularLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
        topSpecularLayer.locations = [0.0, 0.16, 0.84, 1.0]
        bottomCausticLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
        bottomCausticLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
        bottomCausticLayer.locations = [0.0, 0.22, 0.5, 0.78, 1.0]
        opticalOverlay.layer?.addSublayer(sheenLayer)
        opticalOverlay.layer?.addSublayer(innerDefinitionLayer)
        opticalOverlay.layer?.addSublayer(topSpecularLayer)
        opticalOverlay.layer?.addSublayer(bottomCausticLayer)
        hostedRoot.addSubview(opticalOverlay)

        NSLayoutConstraint.activate([
            tintOverlay.topAnchor.constraint(equalTo: hostedRoot.topAnchor),
            tintOverlay.bottomAnchor.constraint(equalTo: hostedRoot.bottomAnchor),
            tintOverlay.leadingAnchor.constraint(equalTo: hostedRoot.leadingAnchor),
            tintOverlay.trailingAnchor.constraint(equalTo: hostedRoot.trailingAnchor),

            softAccentOverlay.topAnchor.constraint(equalTo: hostedRoot.topAnchor),
            softAccentOverlay.bottomAnchor.constraint(equalTo: hostedRoot.bottomAnchor),
            softAccentOverlay.leadingAnchor.constraint(equalTo: hostedRoot.leadingAnchor),
            softAccentOverlay.trailingAnchor.constraint(equalTo: hostedRoot.trailingAnchor),

            contentContainer.topAnchor.constraint(equalTo: hostedRoot.topAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: hostedRoot.bottomAnchor),
            contentContainer.leadingAnchor.constraint(equalTo: hostedRoot.leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: hostedRoot.trailingAnchor),

            opticalOverlay.topAnchor.constraint(equalTo: hostedRoot.topAnchor),
            opticalOverlay.bottomAnchor.constraint(equalTo: hostedRoot.bottomAnchor),
            opticalOverlay.leadingAnchor.constraint(equalTo: hostedRoot.leadingAnchor),
            opticalOverlay.trailingAnchor.constraint(equalTo: hostedRoot.trailingAnchor)
        ])

        if enablesRimGlint {
            let glint = GlassRimGlintView(
                cornerRadius: surfaceCornerRadius,
                maskedCorners: surfaceMaskedCorners,
                lineWidth: 1.6,
                glowRadius: 150,
                allowsNonKeyTracking: allowsNonKeyGlint
            )
            glint.translatesAutoresizingMaskIntoConstraints = false
            hostedRoot.addSubview(glint)
            NSLayoutConstraint.activate([
                glint.topAnchor.constraint(equalTo: hostedRoot.topAnchor),
                glint.bottomAnchor.constraint(equalTo: hostedRoot.bottomAnchor),
                glint.leadingAnchor.constraint(equalTo: hostedRoot.leadingAnchor),
                glint.trailingAnchor.constraint(equalTo: hostedRoot.trailingAnchor)
            ])
            rimGlintView = glint
        }

        applyCornerMask()
        applyCurrentSettings()

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(accessibilityOptionsDidChange),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(settingsDidChange(_:)),
            name: .appSettingsDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(effectiveAppearanceDidChange),
            name: .appEffectiveAppearanceDidChange,
            object: nil
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func settingsDidChange(_ note: Notification) {
        guard note.affectsSettingsDomain(.appearance) else { return }
        applyCurrentSettings()
    }

    private var pendingAppearanceRefresh = false

    @objc private func effectiveAppearanceDidChange() {
        // 合并同一事件循环内的重复外观通知，避免每次主题切换同步+异步重绘两遍背景。
        guard !pendingAppearanceRefresh else { return }
        pendingAppearanceRefresh = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pendingAppearanceRefresh = false
            self.updateBackdrop()
        }
    }

    var resolvedMaterial:AppBackgroundMaterial? {appliedMaterial}
    var resolvedClarity:CGFloat? {appliedClarity}
    #if DEBUG
    var nativeGlassStyleForTesting: Int? {
        guard let glass = effectView, !(glass is NSVisualEffectView),
              glass.responds(to: NSSelectorFromString("style")) else { return nil }
        return (glass.value(forKey: "style") as? NSNumber)?.intValue
    }
    var usesSystemDockMaterialForTesting: Bool { systemDockMaterial }
    #endif


    func applyCurrentSettings() {
        let material:AppBackgroundMaterial = materialOverride ?? (systemDockMaterial ? .liquidGlass : AppSettings.shared.backgroundMaterial)
        let clarity:CGFloat = systemDockMaterial ? 1 : AppSettings.shared.glassTranslucency
        guard material != appliedMaterial || clarity != appliedClarity else { return }
        if material != appliedMaterial {
            installEffect(for: material)
        }
        appliedMaterial = material
        appliedClarity = clarity
        updateBackdrop()
    }

    func setFullScreen(_ fullScreen: Bool) {
        guard self.fullScreen != fullScreen else { return }
        self.fullScreen = fullScreen
        updateBackdrop()
    }

    func setEffectHidden(_ hidden: Bool) {
        effectView?.isHidden = hidden
        tintOverlay.isHidden = hidden
        opticalOverlay.isHidden = hidden || !showsOpticalHighlight
    }

    func setCornerRadius(_ radius: CGFloat, maskedCorners: CACornerMask? = nil) {
        surfaceCornerRadius = max(0, radius)
        if let maskedCorners {
            surfaceMaskedCorners = maskedCorners
        }
        applyCornerMask()
        rimGlintView?.setCornerRadius(surfaceCornerRadius, maskedCorners: surfaceMaskedCorners)
        if let glass = effectView, !(glass is NSVisualEffectView),
           glass.responds(to: NSSelectorFromString("setCornerRadius:")) {
            glass.setValue(NSNumber(value: Double(surfaceCornerRadius)), forKey: "cornerRadius")
        }
        layoutOpticalLayers()
    }

    func setAccentHighlight(_ highlighted: Bool, color: NSColor = .controlAccentColor) {
        isAccentHighlighted = highlighted
        accentHighlightColor = color
        if !highlighted {
            rimGlintView?.clearExternalPoint()
        }
        updateBorderAppearance()
    }

    /// Injects a gentle, luminous accent tint and soft accent hairline rim (used for active floating pills).
    func setSoftAccentTint(_ active: Bool, color: NSColor = .controlAccentColor, animated: Bool = true) {
        let changed = (isSoftAccentTinted != active) || (softAccentTintColor != color)
        isSoftAccentTinted = active
        softAccentTintColor = color
        guard changed || softAccentOverlay.layer?.backgroundColor == nil else { return }
        updateSoftAccentOverlay(animated: animated)
        updateBorderAppearance()
    }

    private func updateSoftAccentOverlay(animated: Bool) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance
            let targetColor: CGColor
            if isSoftAccentTinted {
                let alpha: CGFloat = isDark ? 0.14 : 0.095
                targetColor = softAccentTintColor.withAlphaComponent(alpha).cgColor
            } else {
                targetColor = NSColor.clear.cgColor
            }
            CATransaction.begin()
            if animated && !FinderMotion.shouldReduceMotion {
                CATransaction.setAnimationDuration(FinderMotion.Duration.standard)
                CATransaction.setAnimationTimingFunction(FinderMotion.Timing.easeOut)
            } else {
                CATransaction.setDisableActions(true)
            }
            softAccentOverlay.layer?.backgroundColor = targetColor
            CATransaction.commit()
        }
    }

    func updateRimGlint(at pointInSelf: NSPoint, accent: Bool = true) {
        guard let rimGlintView else { return }
        let local = rimGlintView.convert(pointInSelf, from: self)
        rimGlintView.updateExternalPoint(local, accent: accent)
    }

    func clearRimGlint() {
        rimGlintView?.clearExternalPoint()
    }

    override func layout() {
        super.layout()
        if hostedRoot.superview === self {
            hostedRoot.frame = bounds
        }
        layoutOpticalLayers()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBackdrop()
    }

    @objc private func accessibilityOptionsDidChange() {
        updateBackdrop()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.keepActiveGlassAppearance()
        if usesPhysicalPixelOutline { updateBorderAppearance() }
        if let glass = effectView, !(glass is NSVisualEffectView),
           glass.responds(to: NSSelectorFromString("set_subduedState:")) {
            _ = FinderXSafeSetKVCInt(Unmanaged.passUnretained(glass).toOpaque(), "_subduedState", 0)
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if usesPhysicalPixelOutline { updateBorderAppearance() }
    }

    static func makeNativeEffect(
        cornerRadius: CGFloat, content: NSView? = nil, usesClearStyle: Bool = false
    ) -> NSView? {
        guard #available(macOS 26, *),
              let glassClass = NSClassFromString("NSGlassEffectView") as? NSView.Type else { return nil }
        let glass = glassClass.init(frame: .zero)
        if glass.responds(to: NSSelectorFromString("setCornerRadius:")) {
            glass.setValue(NSNumber(value: Double(cornerRadius)), forKey: "cornerRadius")
        }
        if usesClearStyle, glass.responds(to: NSSelectorFromString("setStyle:")) {
            glass.setValue(NSNumber(value: 1), forKey: "style")
        }
        if glass.responds(to: NSSelectorFromString("set_subduedState:")) {
            _ = FinderXSafeSetKVCInt(Unmanaged.passUnretained(glass).toOpaque(), "_subduedState", 0)
        }
        if let content {
            guard glass.responds(to: NSSelectorFromString("setContentView:")) else { return nil }
            glass.setValue(content, forKey: "contentView")
        }
        return glass
    }

    /// Builds a consistent `NSVisualEffectView` fallback for surfaces that use `makeNativeEffect`
    /// directly (e.g. Desktop Widgets, Dynamic Island HUD, Archive Operation Sheet).
    static func makeFallbackVisualEffect(
        material: NSVisualEffectView.Material = .hudWindow,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow,
        cornerRadius: CGFloat,
        continuousCurve: Bool = true
    ) -> NSVisualEffectView {
        let visual = NSVisualEffectView()
        visual.material = material
        visual.blendingMode = blendingMode
        visual.state = .active
        visual.wantsLayer = true
        visual.layer?.cornerRadius = cornerRadius
        if continuousCurve {
            visual.layer?.cornerCurve = .continuous
        }
        visual.layer?.masksToBounds = true
        return visual
    }

    private var prefersNativeContentHosting: Bool {
        role == .floatingPanel || role == .popoverCard || role == .floatingPill
    }

    private var isNativeLiquidGlassAvailable: Bool {
        if #available(macOS 26, *) {
            return NSClassFromString("NSGlassEffectView") != nil
        }
        return false
    }

    private var showsOpticalHighlight: Bool {
        guard role == .floatingPanel || role == .popoverCard || role == .floatingPill else { return false }
        guard appliedMaterial != .solid else { return false }
        guard !isUsingNativeLiquidGlass else { return false }
        return !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }

    private var isUsingNativeLiquidGlass: Bool {
        appliedMaterial == .liquidGlass && effectView != nil && !(effectView is NSVisualEffectView)
    }

    private func applyCornerMask() {
        let shouldMask = surfaceCornerRadius > 0
        layer?.cornerRadius = surfaceCornerRadius
        layer?.cornerCurve = .continuous
        layer?.maskedCorners = surfaceMaskedCorners
        layer?.masksToBounds = shouldMask

        if let visual = effectView as? NSVisualEffectView {
            visual.wantsLayer = true
            visual.layer?.cornerRadius = surfaceCornerRadius
            visual.layer?.cornerCurve = .continuous
            visual.layer?.maskedCorners = surfaceMaskedCorners
            visual.layer?.masksToBounds = shouldMask
        }
    }

    private func layoutOpticalLayers() {
        // 原生液态玻璃模式下光学高光叠加层隐藏，直接早退避免每次 layout 重建无用 CGPath。
        guard !opticalOverlay.isHidden else { return }
        let hostBounds = opticalOverlay.bounds.isEmpty ? bounds : opticalOverlay.bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sheenLayer.frame = hostBounds
        let innerRect = hostBounds.insetBy(dx: 1.0, dy: 1.0)
        if surfaceCornerRadius > 0, innerRect.width > 2, innerRect.height > 2 {
            let r = max(0, min(surfaceCornerRadius - 1.0, min(innerRect.width, innerRect.height) * 0.5))
            innerDefinitionLayer.frame = hostBounds
            innerDefinitionLayer.path = CGPath(roundedRect: innerRect, cornerWidth: r, cornerHeight: r, transform: nil)
        } else {
            innerDefinitionLayer.path = nil
        }
        let horizontalInset = min(max(8, surfaceCornerRadius * 0.65), hostBounds.width * 0.25)
        let lineWidth = max(0, hostBounds.width - horizontalInset * 2)
        topSpecularLayer.frame = CGRect(
            x: horizontalInset,
            y: max(0, hostBounds.height - 1),
            width: lineWidth,
            height: 1
        )
        bottomCausticLayer.frame = CGRect(
            x: horizontalInset,
            y: 0,
            width: lineWidth,
            height: 2.5
        )
        CATransaction.commit()
    }

    private func installEffect(for material: AppBackgroundMaterial) {
        let willHostInsideNativeGlass = (material == .liquidGlass) && prefersNativeContentHosting && isNativeLiquidGlassAvailable

        if let oldGlass = effectView, !(oldGlass is NSVisualEffectView),
           oldGlass.responds(to: NSSelectorFromString("setContentView:")) {
            oldGlass.setValue(nil, forKey: "contentView")
        }
        // Only detach `hostedRoot` when moving it into/out of `NSGlassEffectView.contentView`.
        // Keeping `hostedRoot` mounted in `self` preserves Auto Layout constraints bridging
        // `contentContainer` descendants to `self.safeAreaLayoutGuide` (e.g. Settings tabs).
        if willHostInsideNativeGlass || hostedRoot.superview !== self {
            hostedRoot.removeFromSuperview()
        }
        effectView?.removeFromSuperview()
        effectView = nil

        var hostedInsideNativeGlass = false
        switch material {
        case .liquidGlass:
            if prefersNativeContentHosting,
               let nativeGlass = Self.makeNativeEffect(cornerRadius: surfaceCornerRadius, content: hostedRoot) {
                effectView = nativeGlass
                hostedInsideNativeGlass = true
            } else {
                effectView = Self.makeNativeEffect(cornerRadius: surfaceCornerRadius) ?? NSVisualEffectView()
            }
        case .frostedGlass:
            effectView = NSVisualEffectView()
        case .solid:
            break
        }

        if let ev = effectView {
            ev.translatesAutoresizingMaskIntoConstraints = false
            if !hostedInsideNativeGlass, hostedRoot.superview === self {
                addSubview(ev, positioned: .below, relativeTo: hostedRoot)
            } else {
                addSubview(ev, positioned: .below, relativeTo: subviews.first)
            }
            NSLayoutConstraint.activate([
                ev.topAnchor.constraint(equalTo: topAnchor),
                ev.bottomAnchor.constraint(equalTo: bottomAnchor),
                ev.leadingAnchor.constraint(equalTo: leadingAnchor),
                ev.trailingAnchor.constraint(equalTo: trailingAnchor)
            ])
            applyCornerMask()
        }

        if !hostedInsideNativeGlass && hostedRoot.superview !== self {
            hostedRoot.frame = bounds
            if let ev = effectView {
                addSubview(hostedRoot, positioned: .above, relativeTo: ev)
            } else {
                addSubview(hostedRoot, positioned: .below, relativeTo: subviews.first)
            }
        }
    }

    private func updateBackdrop() {
        guard let material = appliedMaterial, let clarity = appliedClarity else { return }
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency

        let isDark = isDarkAppearance
        if let frosted = effectView as? NSVisualEffectView {
            switch role {
            case .workspaceBackdrop:
                frosted.material = fullScreen ? .windowBackground : (isDark ? .hudWindow : .underWindowBackground)
                frosted.blendingMode = fullScreen ? .withinWindow : .behindWindow
                frosted.state = .active
            case .sidebar:
                frosted.material = .sidebar
                frosted.blendingMode = fullScreen ? .withinWindow : .behindWindow
                frosted.state = .active
            case .floatingPanel:
                frosted.material = .hudWindow
                frosted.blendingMode = .behindWindow
                frosted.state = .active
            case .popoverCard:
                frosted.material = .popover
                frosted.blendingMode = .behindWindow
                frosted.state = .active
            case .floatingPill:
                frosted.material = isDark ? .hudWindow : .popover
                frosted.blendingMode = systemDockMaterial ? .behindWindow : .withinWindow
                frosted.state = .active
            }
        } else if let glass = effectView {
            // Depth layering:
            // - Dark mode: allow `.clear` (style = 1) at high clarity so dark glass stays luminous and crisp.
            // - Light mode: keep workspace & sidebar on `.regular` (style = 0) with a pure white tint
            //   so macOS's native Light Mode brightening prevents dark wallpapers from reading as a muddy gray veil.
            if glass.responds(to: NSSelectorFromString("setStyle:")) {
                let useClearStyle: Bool
                if systemDockMaterial {
                    useClearStyle = !reduceTransparency && !prefersReadableRegularStyle
                } else if isDark {
                    let clearThreshold: CGFloat
                    switch role {
                    case .workspaceBackdrop: clearThreshold = 0.65
                    case .sidebar: clearThreshold = 0.70
                    case .floatingPanel, .popoverCard: clearThreshold = 0.45
                    case .floatingPill: clearThreshold = 0.50
                    }
                    useClearStyle = clarity > clearThreshold
                } else {
                    switch role {
                    case .workspaceBackdrop, .sidebar:
                        useClearStyle = false
                    case .floatingPanel, .popoverCard, .floatingPill:
                        useClearStyle = clarity > 0.75
                    }
                }
                glass.setValue(NSNumber(value: useClearStyle ? 1 : 0), forKey: "style")
            }
            if glass.responds(to: NSSelectorFromString("setTintColor:")) {
                effectiveAppearance.performAsCurrentDrawingAppearance {
                    let resolvedDarkTint = NSColor.windowBackgroundColor.usingColorSpace(.sRGB)
                        ?? NSColor(srgbRed: 0.14, green: 0.14, blue: 0.15, alpha: 1.0)
                    if reduceTransparency || fullScreen {
                        let baseColor: NSColor = isDark ? resolvedDarkTint : .white
                        glass.setValue(baseColor.withAlphaComponent(fullScreen ? 0.88 : 0.94), forKey: "tintColor")
                    } else if systemDockMaterial && prefersReadableRegularStyle {
                        // 极轻通透光学着色：保留 macOS 原生 Liquid Glass 折射透色与环境光感，绝不覆盖成惨白不透明底板；
                        // 内部高对比可读性由各独立 Bento 玻璃卡片分层承载。
                        let inkBase = isDark ? NSColor(white: 0.06, alpha: 0.12) : NSColor.white.withAlphaComponent(0.04)
                        glass.setValue(inkBase, forKey: "tintColor")
                    } else if systemDockMaterial {
                        // The OS Dock is independent from app-wide appearance: no extra veil or white tint.
                        glass.setValue(nil, forKey: "tintColor")
                    } else if isDark {
                        if clarity < 0.92 {
                            let scale: CGFloat
                            switch role {
                            case .workspaceBackdrop: scale = 0.56
                            case .sidebar: scale = 0.40
                            case .floatingPanel, .popoverCard: scale = 0.32
                            case .floatingPill: scale = 0.26
                            }
                            let tintAlpha = (1 - clarity) * scale
                            glass.setValue(resolvedDarkTint.withAlphaComponent(tintAlpha), forKey: "tintColor")
                        } else {
                            glass.setValue(nil, forKey: "tintColor")
                        }
                    } else {
                        let baseWhite: CGFloat
                        let scale: CGFloat
                        switch role {
                        case .workspaceBackdrop:
                            baseWhite = 0.22
                            scale = 0.48
                        case .sidebar:
                            baseWhite = 0.14
                            scale = 0.36
                        case .floatingPanel, .popoverCard:
                            baseWhite = 0.10
                            scale = 0.30
                        case .floatingPill:
                            baseWhite = 0.12
                            scale = 0.24
                        }
                        let tintAlpha = baseWhite + (1 - clarity) * scale
                        glass.setValue(NSColor.white.withAlphaComponent(tintAlpha), forKey: "tintColor")
                    }
                }
            }
        }

        let opacity: CGFloat
        if isUsingNativeLiquidGlass {
            // Native NSGlassEffectView handles tinting via its own `tintColor` property;
            // never stack an extra gray veil layer on top of native Liquid Glass.
            opacity = 0.0
        } else if material == .solid || reduceTransparency {
            opacity = 1.0
        } else {
            let veilCurve = pow(max(0, min(1, 1 - clarity)), 1.25)
            switch role {
            case .workspaceBackdrop:
                if fullScreen {
                    opacity = isDark ? 0.86 : 0.92
                } else {
                    opacity = isDark ? (veilCurve * 0.72) : (veilCurve * 0.56)
                }
            case .sidebar:
                if fullScreen {
                    opacity = 0.78 + (1 - clarity) * 0.14
                } else {
                    opacity = isDark ? (veilCurve * 0.55) : (veilCurve * 0.50)
                }
            case .floatingPanel, .popoverCard:
                opacity = isDark ? (veilCurve * 0.65) : (veilCurve * 0.60)
            case .floatingPill:
                opacity = isDark ? (veilCurve * 0.52) : (veilCurve * 0.48)
            }
        }

        let showOptical = showsOpticalHighlight && !tintOverlay.isHidden
        opticalOverlay.isHidden = !showOptical

        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance
            tintOverlay.layer?.backgroundColor = NSColor.textBackgroundColor.withAlphaComponent(opacity).cgColor

            if showOptical {
                let topSheen = NSColor.white.withAlphaComponent(isDark ? 0.065 : 0.16).cgColor
                let midSheen = NSColor.white.withAlphaComponent(isDark ? 0.015 : 0.03).cgColor
                let clearWhite = NSColor.white.withAlphaComponent(0).cgColor

                let specMid = NSColor.white.withAlphaComponent(
                    isDark ? (isUsingNativeLiquidGlass ? 0.22 : 0.32) : (isUsingNativeLiquidGlass ? 0.42 : 0.58)
                ).cgColor
                let specClear = NSColor.white.withAlphaComponent(0).cgColor

                let causticCenter = NSColor.white.withAlphaComponent(
                    isDark ? (isUsingNativeLiquidGlass ? 0.10 : 0.15) : (isUsingNativeLiquidGlass ? 0.34 : 0.46)
                ).cgColor
                let causticEdge = NSColor.white.withAlphaComponent(
                    isDark ? 0.04 : 0.14
                ).cgColor

                CATransaction.begin()
                CATransaction.setDisableActions(true)
                sheenLayer.colors = [topSheen, midSheen, clearWhite]
                innerDefinitionLayer.strokeColor = (isDark
                    ? NSColor.white.withAlphaComponent(isUsingNativeLiquidGlass ? 0.05 : 0.08)
                    : NSColor.white.withAlphaComponent(isUsingNativeLiquidGlass ? 0.52 : 0.66)).cgColor
                topSpecularLayer.colors = [specClear, specMid, specMid, specClear]
                bottomCausticLayer.colors = [specClear, causticEdge, causticCenter, causticEdge, specClear]
                CATransaction.commit()
            }
        }

        updateSoftAccentOverlay(animated: false)
        updateBorderAppearance()
        layoutOpticalLayers()
        effectView?.needsDisplay = true
    }

    private func updateBorderAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance
            if isAccentHighlighted {
                layer?.borderWidth = 2.0
                layer?.borderColor = accentHighlightColor.cgColor
            } else if isSoftAccentTinted && surfaceCornerRadius > 0 {
                layer?.borderWidth = 1.0
                let alpha: CGFloat = isDark ? 0.46 : 0.36
                layer?.borderColor = softAccentTintColor.withAlphaComponent(alpha).cgColor
            } else if (role == .floatingPanel || role == .popoverCard || role == .floatingPill) && surfaceCornerRadius > 0 {
                let pixelScale = max(1, window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2)
                let fine = usesPhysicalPixelOutline && !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
                layer?.borderWidth = fine ? 1.0 / pixelScale : 1.0
                if isDark {
                    let alpha: CGFloat = isUsingNativeLiquidGlass ? 0.14 : 0.20
                    layer?.borderColor = NSColor.white.withAlphaComponent(alpha).cgColor
                } else {
                    let alpha: CGFloat = isUsingNativeLiquidGlass ? 0.11 : 0.15
                    layer?.borderColor = NSColor.black.withAlphaComponent(alpha).cgColor
                }
            } else {
                layer?.borderWidth = 0
                layer?.borderColor = nil
            }
        }
    }
}

/// Elevated Liquid Glass capsule pill with an unclipped soft ambient shadow,
/// designed to float cleanly over scrollable in-window content (e.g. pane breadcrumbs & status bars).
final class FloatingGlassPillView: NSView {
    let glassView: GlassSurfaceView
    var contentContainer: NSView { glassView.contentContainer }
    private var cornerRadius: CGFloat

    init(cornerRadius: CGFloat, enablesRimGlint: Bool = false, systemDockMaterial:Bool = false) {
        self.cornerRadius = cornerRadius
        self.glassView = GlassSurfaceView(
            role: .floatingPill,
            cornerRadius: cornerRadius,
            enablesRimGlint: enablesRimGlint,
            systemDockMaterial:systemDockMaterial
        )
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false

        glassView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glassView)
        NSLayoutConstraint.activate([
            glassView.topAnchor.constraint(equalTo: topAnchor),
            glassView.bottomAnchor.constraint(equalTo: bottomAnchor),
            glassView.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassView.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
        updateShadow()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setCornerRadius(_ radius: CGFloat) {
        let clamped = max(0, radius)
        guard abs(cornerRadius - clamped) > 0.25 else { return }
        cornerRadius = clamped
        glassView.setCornerRadius(clamped)
        updateShadowPath()
    }

    func setSoftAccentTint(_ active: Bool, color: NSColor = .controlAccentColor, animated: Bool = true) {
        glassView.setSoftAccentTint(active, color: color, animated: animated)
    }

    override func layout() {
        super.layout()
        updateShadowPath()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateShadow()
    }

    private func updateShadow() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance
            LiquidGlassTokens.Elevation.floatingPill(isDark: isDark).apply(to: layer)
        }
        updateShadowPath()
    }

    private func updateShadowPath() {
        guard bounds.width > 0, bounds.height > 0 else {
            layer?.shadowPath = nil
            return
        }
        let r = min(cornerRadius, min(bounds.width, bounds.height) * 0.5)
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: r, cornerHeight: r, transform: nil)
    }
}

/// Reusable macOS 26+ `NSGlassEffectContainerView` wrapper for merging adjacent floating Liquid Glass
/// pills into a unified composited glass surface, falling back transparently to a plain `NSView` on macOS 13–15.
@MainActor
final class GlassEffectContainerView: NSView {
    let contentContainer = NSView()
    private let nativeContainer: NSView?

    init(spacing: CGFloat = 8) {
        if #available(macOS 26, *),
           let cls = NSClassFromString("NSGlassEffectContainerView") as? NSView.Type {
            let host = cls.init(frame: .zero)
            if host.responds(to: NSSelectorFromString("setSpacing:")) {
                host.setValue(NSNumber(value: Double(spacing)), forKey: "spacing")
            }
            self.nativeContainer = host
        } else {
            self.nativeContainer = nil
        }
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        contentContainer.translatesAutoresizingMaskIntoConstraints = false

        if let host = nativeContainer, host.responds(to: NSSelectorFromString("setContentView:")) {
            host.translatesAutoresizingMaskIntoConstraints = false
            host.setValue(contentContainer, forKey: "contentView")
            addSubview(host)
            NSLayoutConstraint.activate([
                host.topAnchor.constraint(equalTo: topAnchor),
                host.bottomAnchor.constraint(equalTo: bottomAnchor),
                host.leadingAnchor.constraint(equalTo: leadingAnchor),
                host.trailingAnchor.constraint(equalTo: trailingAnchor)
            ])
        } else {
            addSubview(contentContainer)
            NSLayoutConstraint.activate([
                contentContainer.topAnchor.constraint(equalTo: topAnchor),
                contentContainer.bottomAnchor.constraint(equalTo: bottomAnchor),
                contentContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
                contentContainer.trailingAnchor.constraint(equalTo: trailingAnchor)
            ])
        }
    }

    required init?(coder: NSCoder) { nil }
}

extension NSWindow {
    /// 维持 macOS 26+ 原生液态玻璃与磨砂浮层在非激活状态下的通透活跃观感；
    /// 底层通过 SpaceBridge 做方法签名核对与 Objective-C @try/@catch 隔离，避免裸函数指针强转风险。
    func keepActiveGlassAppearance() {
        FinderXKeepActiveGlassAppearance(Unmanaged.passUnretained(self).toOpaque())
    }
}

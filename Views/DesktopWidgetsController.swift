import AppKit
import Foundation

// MARK: - Desktop Widgets Manager

@MainActor
final class DesktopWidgetsController {
    static let shared = DesktopWidgetsController()

    var onOpenSpaceCleanup: ((URL) -> Void)?
    var onOpenDirectory: ((URL, [URL]) -> Void)?

    private var monitorPanel: SystemMonitorWidgetPanel?
    private var boxPanel: DesktopBoxWidgetPanel?
    private var productivityPanel: ProductivityWidgetPanel?
    private var pixelPetPanel: PixelPetPanel?
    private var screenReconcileWorkItem: DispatchWorkItem?

    private init() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsDidChange), name: .appSettingsDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersDidChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func refresh() {
        let s = AppSettings.shared

        // Pixel Pet floats independently of the desktop cards master switch
        if s.showPixelPet {
            if pixelPetPanel == nil {
                pixelPetPanel = PixelPetPanel()
            }
            pixelPetPanel?.applySettings()
            pixelPetPanel?.orderFront(nil)
        } else {
            pixelPetPanel?.stopAndClose()
            pixelPetPanel = nil
        }

        // Sync full-screen Pixel Pet World idle screensaver watcher
        PixelPetWorldController.shared.syncIdleWatcher()

        guard s.desktopWidgetsEnabled else {
            hideDesktopCards()
            return
        }

        let shouldHideNativeIcons = s.showDesktopBoxWidget && s.hideNativeDesktopIcons
        NativeDesktopIconsController.sync(shouldHide: shouldHideNativeIcons)

        if s.showSystemMonitorWidget {
            if monitorPanel == nil {
                let panel = SystemMonitorWidgetPanel()
                panel.onOpenSpaceCleanup = { [weak self] in
                    self?.onOpenSpaceCleanup?(URL(fileURLWithPath: "/"))
                }
                panel.onOpenDirectory = { [weak self] dir, sel in
                    self?.onOpenDirectory?(dir, sel)
                }
                monitorPanel = panel
            }
            monitorPanel?.applySettings()
            monitorPanel?.orderFront(nil)
        } else {
            monitorPanel?.stopAndClose()
            monitorPanel = nil
        }

        if s.showDesktopBoxWidget {
            if boxPanel == nil {
                let panel = DesktopBoxWidgetPanel()
                panel.onOpenInFinderX = { [weak self] dir, sel in
                    self?.onOpenDirectory?(dir, sel)
                }
                boxPanel = panel
            }
            boxPanel?.applySettings()
            boxPanel?.orderFront(nil)
        } else {
            boxPanel?.stopAndClose()
            boxPanel = nil
        }

        if s.showProductivityWidget {
            if productivityPanel == nil {
                productivityPanel = ProductivityWidgetPanel()
            }
            productivityPanel?.applySettings()
            productivityPanel?.orderFront(nil)
        } else {
            productivityPanel?.stopAndClose()
            productivityPanel = nil
        }

        resolveOverlappingCardWidgets()
    }

    private func hideDesktopCards(restoreDesktopIconsSync: Bool = false) {
        monitorPanel?.stopAndClose()
        monitorPanel = nil
        boxPanel?.stopAndClose()
        boxPanel = nil
        productivityPanel?.stopAndClose()
        productivityPanel = nil
        if restoreDesktopIconsSync {
            NativeDesktopIconsController.restoreIfHiddenSync()
        } else {
            NativeDesktopIconsController.sync(shouldHide: false)
        }
    }

    func hideAll(restoreDesktopIconsSync: Bool = false) {
        hideDesktopCards(restoreDesktopIconsSync: restoreDesktopIconsSync)
        pixelPetPanel?.stopAndClose()
        pixelPetPanel = nil
        PixelPetWorldController.shared.dismiss()
    }

    func resetPositions() {
        AppSettings.shared.resetDesktopWidgetPositions()
        monitorPanel?.resetToDefaultPosition()
        boxPanel?.resetToDefaultPosition()
        productivityPanel?.resetToDefaultPosition()
        resolveOverlappingCardWidgets()
        pixelPetPanel?.resetToDefaultPosition()
    }

    @objc private func settingsDidChange() {
        refresh()
    }

    @objc private func screenParametersDidChange() {
        reconcileWidgetsForCurrentScreens()
        // Re-check shortly after display reconfiguration settles (macOS may finish updating visibleFrame asynchronously).
        screenReconcileWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.reconcileWidgetsForCurrentScreens()
            }
        }
        screenReconcileWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func reconcileWidgetsForCurrentScreens() {
        monitorPanel?.ensureVisibleOnCurrentScreens()
        boxPanel?.ensureVisibleOnCurrentScreens()
        productivityPanel?.ensureVisibleOnCurrentScreens()
        resolveOverlappingCardWidgets()
        pixelPetPanel?.ensureVisibleOnCurrentScreens()
    }

    /// Detects overlapping desktop card widgets (e.g., when an external display is unplugged and its widgets
    /// fall back onto the main screen) and nudges the colliding widgets into nearby non-overlapping positions
    /// without overwriting their saved external-display coordinates.
    func resolveOverlappingCardWidgets() {
        let panels: [DesktopWidgetBasePanel] = [monitorPanel, boxPanel, productivityPanel]
            .compactMap { $0 }
            .filter { $0.isVisible }
        guard panels.count >= 2 else { return }

        // Keep widgets that are still on their original saved screen anchored first;
        // widgets that fell back from a disconnected display yield first.
        let ordered = panels.enumerated().sorted { lhs, rhs in
            if lhs.element.isUsingFallbackPosition != rhs.element.isUsingFallbackPosition {
                return !lhs.element.isUsingFallbackPosition
            }
            return lhs.offset < rhs.offset
        }.map(\.element)

        var placedFrames: [NSRect] = []
        for panel in ordered {
            let current = panel.frame
            let collides = placedFrames.contains { $0.intersects(current) }
            if !collides {
                placedFrames.append(current)
                continue
            }
            let targetVisible = (DesktopWidgetBasePanel.bestScreen(containing: current) ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
                ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let newOrigin = Self.findNonOverlappingOrigin(for: current, within: targetVisible, avoiding: placedFrames)
            panel.setFrameOrigin(newOrigin)
            placedFrames.append(NSRect(origin: newOrigin, size: current.size))
        }
    }

    private static func findNonOverlappingOrigin(for rect: NSRect, within visible: NSRect, avoiding obstacles: [NSRect]) -> NSPoint {
        let size = rect.size
        let gap: CGFloat = 14
        let margin: CGFloat = 12
        let expandedObstacles = obstacles.map { $0.insetBy(dx: -gap * 0.5, dy: -gap * 0.5) }

        func clamp(_ pt: NSPoint) -> NSPoint {
            DesktopWidgetBasePanel.clampedOrigin(for: pt, size: size, within: visible)
        }

        func overlapArea(at origin: NSPoint, padded: Bool) -> CGFloat {
            let candidate = NSRect(origin: origin, size: size)
            let rects = padded ? expandedObstacles : obstacles
            return rects.reduce(CGFloat(0)) { acc, obs in
                let inter = candidate.intersection(obs)
                return inter.isNull ? acc : acc + inter.width * inter.height
            }
        }

        func distanceSq(_ a: NSPoint, _ b: NSPoint) -> CGFloat {
            let dx = a.x - b.x
            let dy = a.y - b.y
            return dx * dx + dy * dy
        }

        // 1. Clean edge-aligned candidates around every obstacle (left, below, above, right)
        var candidates: [NSPoint] = []
        for obs in obstacles {
            candidates.append(clamp(NSPoint(x: obs.minX - size.width - gap, y: obs.maxY - size.height)))
            candidates.append(clamp(NSPoint(x: obs.minX - size.width - gap, y: obs.minY)))
            candidates.append(clamp(NSPoint(x: obs.minX, y: obs.minY - size.height - gap)))
            candidates.append(clamp(NSPoint(x: obs.maxX - size.width, y: obs.minY - size.height - gap)))
            candidates.append(clamp(NSPoint(x: obs.minX, y: obs.maxY + gap)))
            candidates.append(clamp(NSPoint(x: obs.maxX - size.width, y: obs.maxY + gap)))
            candidates.append(clamp(NSPoint(x: obs.maxX + gap, y: obs.maxY - size.height)))
            candidates.append(clamp(NSPoint(x: obs.maxX + gap, y: obs.minY)))
        }

        // 2. Neat screen-edge anchors (top-right, bottom-right, top-left, bottom-left)
        candidates.append(clamp(NSPoint(x: visible.maxX - size.width - margin, y: visible.maxY - size.height - margin)))
        candidates.append(clamp(NSPoint(x: visible.maxX - size.width - margin, y: visible.minY + margin)))
        candidates.append(clamp(NSPoint(x: visible.minX + margin, y: visible.maxY - size.height - margin)))
        candidates.append(clamp(NSPoint(x: visible.minX + margin, y: visible.minY + margin)))

        // Prefer zero-overlap candidates with comfortable spacing, closest to desired origin
        let cleanSpaced = candidates.filter { overlapArea(at: $0, padded: true) == 0 }
        if let best = cleanSpaced.min(by: { distanceSq($0, rect.origin) < distanceSq($1, rect.origin) }) {
            return best
        }

        // 3. Coarse grid search across the visible frame (right-to-left, top-to-bottom)
        let minX = visible.minX + margin
        let maxX = max(minX, visible.maxX - size.width - margin)
        let minY = visible.minY + margin
        let maxY = max(minY, visible.maxY - size.height - margin)
        let stepX: CGFloat = 32
        let stepY: CGFloat = 32

        var bestSpaced: (origin: NSPoint, dist: CGFloat)?
        var bestExact: (origin: NSPoint, dist: CGFloat)?
        var bestMinimalOverlap: (origin: NSPoint, area: CGFloat, dist: CGFloat)?

        var x = maxX
        while x >= minX - 0.5 {
            let cx = max(minX, x)
            var y = maxY
            while y >= minY - 0.5 {
                let cy = max(minY, y)
                let pt = NSPoint(x: cx, y: cy)
                let d = distanceSq(pt, rect.origin)
                let paddedOverlap = overlapArea(at: pt, padded: true)
                if paddedOverlap == 0 {
                    if bestSpaced == nil || d < bestSpaced!.dist {
                        bestSpaced = (pt, d)
                    }
                } else {
                    let exactOverlap = overlapArea(at: pt, padded: false)
                    if exactOverlap == 0 {
                        if bestExact == nil || d < bestExact!.dist {
                            bestExact = (pt, d)
                        }
                    } else if bestMinimalOverlap == nil
                        || exactOverlap < bestMinimalOverlap!.area - 1
                        || (abs(exactOverlap - bestMinimalOverlap!.area) <= 1 && d < bestMinimalOverlap!.dist) {
                        bestMinimalOverlap = (pt, exactOverlap, d)
                    }
                }
                if y <= minY { break }
                y = max(minY, y - stepY)
            }
            if x <= minX { break }
            x = max(minX, x - stepX)
        }

        if let bestSpaced { return bestSpaced.origin }
        if let bestExact { return bestExact.origin }
        if let bestMinimalOverlap { return bestMinimalOverlap.origin }
        return clamp(rect.origin)
    }
}

// MARK: - Pure Native Liquid Glass Desktop Widget Base Panel

/// Non-interactive scrim with a subtle top specular rim, inner definition line, and bottom inner caustic
/// so desktop widgets keep crisp edge definition over bright wallpapers (inspired by Lucent-Obsidian glass.wgsl).
private final class DesktopWidgetScrimView: NSView {
    private let topSpecularLayer = CAGradientLayer()
    private let bottomCausticLayer = CAGradientLayer()
    private let innerDefinitionLayer = CAShapeLayer()
    private let cornerRadiusValue: CGFloat

    init(cornerRadius: CGFloat) {
        self.cornerRadiusValue = cornerRadius
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 0.75

        innerDefinitionLayer.fillColor = nil
        innerDefinitionLayer.lineWidth = 0.75
        layer?.addSublayer(innerDefinitionLayer)

        topSpecularLayer.startPoint = CGPoint(x: 0, y: 0.5)
        topSpecularLayer.endPoint = CGPoint(x: 1, y: 0.5)
        topSpecularLayer.locations = [0.0, 0.16, 0.84, 1.0]
        layer?.addSublayer(topSpecularLayer)

        bottomCausticLayer.startPoint = CGPoint(x: 0, y: 0.5)
        bottomCausticLayer.endPoint = CGPoint(x: 1, y: 0.5)
        bottomCausticLayer.locations = [0.0, 0.22, 0.5, 0.78, 1.0]
        layer?.addSublayer(bottomCausticLayer)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let innerRect = bounds.insetBy(dx: 1.0, dy: 1.0)
        if innerRect.width > 2, innerRect.height > 2 {
            let r = max(0, min(cornerRadiusValue - 1.0, min(innerRect.width, innerRect.height) * 0.5))
            innerDefinitionLayer.frame = bounds
            innerDefinitionLayer.path = CGPath(roundedRect: innerRect, cornerWidth: r, cornerHeight: r, transform: nil)
        } else {
            innerDefinitionLayer.path = nil
        }
        let inset = min(max(12, cornerRadiusValue * 0.7), bounds.width * 0.25)
        topSpecularLayer.frame = CGRect(
            x: inset,
            y: max(0, bounds.height - 1),
            width: max(0, bounds.width - inset * 2),
            height: 1
        )
        bottomCausticLayer.frame = CGRect(
            x: inset,
            y: 0.5,
            width: max(0, bounds.width - inset * 2),
            height: 2.5
        )
        CATransaction.commit()
    }

    func updateStyle(isDark: Bool, usesNativeGlass: Bool) {
        layer?.backgroundColor = (isDark
            ? NSColor.black.withAlphaComponent(0.36)
            : NSColor.white.withAlphaComponent(0.14)).cgColor
        layer?.borderColor = (isDark
            ? NSColor.white.withAlphaComponent(usesNativeGlass ? 0.14 : 0.20)
            : NSColor.black.withAlphaComponent(usesNativeGlass ? 0.11 : 0.15)).cgColor

        let specClear = NSColor.white.withAlphaComponent(0).cgColor
        let specMid = NSColor.white.withAlphaComponent(isDark ? 0.28 : 0.58).cgColor
        let causticTint = isDark
            ? NSColor(calibratedRed: 0.76, green: 0.88, blue: 1.0, alpha: usesNativeGlass ? 0.12 : 0.16)
            : NSColor.white.withAlphaComponent(usesNativeGlass ? 0.28 : 0.38)
        let causticMid = causticTint.withAlphaComponent(causticTint.alphaComponent * 0.55).cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        innerDefinitionLayer.strokeColor = (isDark
            ? NSColor.white.withAlphaComponent(usesNativeGlass ? 0.05 : 0.08)
            : NSColor.white.withAlphaComponent(usesNativeGlass ? 0.52 : 0.64)).cgColor
        topSpecularLayer.colors = [specClear, specMid, specMid, specClear]
        bottomCausticLayer.colors = [specClear, causticMid, causticTint.cgColor, causticMid, specClear]
        CATransaction.commit()
    }
}

@MainActor
class DesktopWidgetBasePanel: NSPanel {
    /// Subclasses add all UI views into `widgetContentView`.
    let widgetContentView = AppearanceAwareView()
    private let scrimView = DesktopWidgetScrimView(cornerRadius: DesktopWidgetBasePanel.widgetCornerRadius)
    private var glassHostView: NSView?
    private var fallbackVisualEffect: NSVisualEffectView?
    private var dragStartMouseLocation: NSPoint?
    private var dragStartWindowOrigin: NSPoint?
    private(set) var isUsingFallbackPosition = false
    private static let widgetCornerRadius: CGFloat = 22

    init(size: NSSize) {
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        let desktopLevel = Int(CGWindowLevelForKey(.desktopIconWindow)) + 1
        level = NSWindow.Level(rawValue: desktopLevel)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovable = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false

        let root = NSView(frame: NSRect(origin: .zero, size: size))
        root.wantsLayer = true
        contentView = root

        widgetContentView.translatesAutoresizingMaskIntoConstraints = false
        widgetContentView.wantsLayer = true
        widgetContentView.onAppearanceChanged = { [weak self] in
            self?.updateGlassAppearance()
        }

        scrimView.translatesAutoresizingMaskIntoConstraints = false
        widgetContentView.addSubview(scrimView)
        NSLayoutConstraint.activate([
            scrimView.topAnchor.constraint(equalTo: widgetContentView.topAnchor),
            scrimView.bottomAnchor.constraint(equalTo: widgetContentView.bottomAnchor),
            scrimView.leadingAnchor.constraint(equalTo: widgetContentView.leadingAnchor),
            scrimView.trailingAnchor.constraint(equalTo: widgetContentView.trailingAnchor)
        ])

        // Use native macOS 26 NSGlassEffectView (.regular adaptive style so dark mode text never washes out
        // on bright wallpapers, nor flashes bright white when clicked); fall back to .hudWindow on macOS 13–15.
        if let nativeGlass = GlassSurfaceView.makeNativeEffect(
            cornerRadius: Self.widgetCornerRadius,
            content: widgetContentView,
            usesClearStyle: false
        ) {
            nativeGlass.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(nativeGlass)
            NSLayoutConstraint.activate([
                nativeGlass.topAnchor.constraint(equalTo: root.topAnchor),
                nativeGlass.bottomAnchor.constraint(equalTo: root.bottomAnchor),
                nativeGlass.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                nativeGlass.trailingAnchor.constraint(equalTo: root.trailingAnchor)
            ])
            glassHostView = nativeGlass
        } else {
            let visual = NSVisualEffectView()
            visual.material = .hudWindow
            visual.blendingMode = .behindWindow
            visual.state = .active
            visual.wantsLayer = true
            visual.layer?.cornerRadius = Self.widgetCornerRadius
            visual.layer?.cornerCurve = .continuous
            visual.layer?.masksToBounds = true
            visual.translatesAutoresizingMaskIntoConstraints = false
            visual.addSubview(widgetContentView)
            root.addSubview(visual)
            NSLayoutConstraint.activate([
                visual.topAnchor.constraint(equalTo: root.topAnchor),
                visual.bottomAnchor.constraint(equalTo: root.bottomAnchor),
                visual.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                visual.trailingAnchor.constraint(equalTo: root.trailingAnchor),

                widgetContentView.topAnchor.constraint(equalTo: visual.topAnchor),
                widgetContentView.bottomAnchor.constraint(equalTo: visual.bottomAnchor),
                widgetContentView.leadingAnchor.constraint(equalTo: visual.leadingAnchor),
                widgetContentView.trailingAnchor.constraint(equalTo: visual.trailingAnchor)
            ])
            fallbackVisualEffect = visual
        }
        updateGlassAppearance()
    }

    // Keep non-activating so clicking the widget never illuminates the glass or washes out dark mode text.
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func updateGlassAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            scrimView.updateStyle(isDark: isDark, usesNativeGlass: glassHostView != nil)
        }
    }

    /// Checks whether a candidate origin keeps enough of the widget visible on any connected display.
    /// If the external display was disconnected, falls back to `fallbackOrigin` on the main display
    /// without erasing the user's saved external-display coordinate.
    func applyPositionEnsuringVisible(savedOrigin: NSPoint?, fallbackOrigin: () -> NSPoint) {
        let size = frame.size
        if let saved = savedOrigin {
            let candidate = NSRect(origin: saved, size: size)
            if let screen = Self.bestScreen(containing: candidate) {
                let clamped = Self.clampedOrigin(for: saved, size: size, within: screen.visibleFrame)
                isUsingFallbackPosition = false
                setFrameOrigin(clamped)
                return
            }
        }
        isUsingFallbackPosition = (savedOrigin != nil)
        let fallback = fallbackOrigin()
        if let primary = NSScreen.main ?? NSScreen.screens.first {
            setFrameOrigin(Self.clampedOrigin(for: fallback, size: size, within: primary.visibleFrame))
        } else {
            setFrameOrigin(fallback)
        }
    }

    static func bestScreen(containing rect: NSRect) -> NSScreen? {
        let minVisibleWidth = min(64, rect.width * 0.4)
        let minVisibleHeight = min(44, rect.height * 0.4)
        var best: (screen: NSScreen, area: CGFloat)?
        for screen in NSScreen.screens {
            let inter = screen.visibleFrame.intersection(rect)
            guard !inter.isNull, inter.width >= minVisibleWidth, inter.height >= minVisibleHeight else { continue }
            let area = inter.width * inter.height
            if best == nil || area > best!.area {
                best = (screen, area)
            }
        }
        return best?.screen
    }

    static func clampedOrigin(for origin: NSPoint, size: NSSize, within visible: NSRect) -> NSPoint {
        let margin: CGFloat = 12
        let minX = visible.minX + margin
        let maxX = max(minX, visible.maxX - size.width - margin)
        let minY = visible.minY + margin
        let maxY = max(minY, visible.maxY - size.height - margin)
        return NSPoint(
            x: min(max(origin.x, minX), maxX),
            y: min(max(origin.y, minY), maxY)
        )
    }

    func configureMiniButton(_ btn: NSButton, symbol: String, tooltip: String, action: Selector) {
        btn.isBordered = false
        btn.bezelStyle = .inline
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        btn.imagePosition = .imageOnly
        btn.contentTintColor = .secondaryLabelColor
        btn.toolTip = tooltip
        btn.target = self
        btn.action = action
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.widthAnchor.constraint(equalToConstant: 18).isActive = true
        btn.heightAnchor.constraint(equalToConstant: 18).isActive = true
    }

    func saveOrigin(_ origin: NSPoint) {}

    override func mouseDown(with event: NSEvent) {
        guard !AppSettings.shared.desktopWidgetsLocked else {
            super.mouseDown(with: event)
            return
        }
        let local = contentView?.convert(event.locationInWindow, from: nil) ?? .zero
        let headerHeight: CGFloat = 44
        if let h = contentView?.bounds.height, local.y >= h - headerHeight {
            dragStartMouseLocation = NSEvent.mouseLocation
            dragStartWindowOrigin = frame.origin
            return
        }
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let startMouse = dragStartMouseLocation,
              let startOrigin = dragStartWindowOrigin,
              !AppSettings.shared.desktopWidgetsLocked else {
            super.mouseDragged(with: event)
            return
        }
        let now = NSEvent.mouseLocation
        let nextOrigin = NSPoint(
            x: startOrigin.x + (now.x - startMouse.x),
            y: startOrigin.y + (now.y - startMouse.y)
        )
        setFrameOrigin(nextOrigin)
    }

    override func mouseUp(with event: NSEvent) {
        if dragStartMouseLocation != nil {
            dragStartMouseLocation = nil
            dragStartWindowOrigin = nil
            isUsingFallbackPosition = false
            saveOrigin(frame.origin)
            return
        }
        super.mouseUp(with: event)
    }
}

// MARK: - Mini Progress Bar (Optical Specular + Wake Sweep)

final class WidgetMeterBar: NSView {
    var fraction: Double = 0 {
        didSet {
            let delta = abs(fraction - oldValue)
            needsDisplay = true
            if delta >= 0.12 {
                wake()
            }
        }
    }
    var tintColor: NSColor = .controlAccentColor {
        didSet { needsDisplay = true }
    }

    private let sweepLayer = CAGradientLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupSweepLayer()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupSweepLayer()
    }

    private func setupSweepLayer() {
        wantsLayer = true
        layer?.masksToBounds = true
        sweepLayer.startPoint = CGPoint(x: 0, y: 0.5)
        sweepLayer.endPoint = CGPoint(x: 1, y: 0.5)
        sweepLayer.locations = [0.0, 0.35, 0.5, 0.65, 1.0]
        sweepLayer.colors = [
            NSColor.white.withAlphaComponent(0).cgColor,
            NSColor.white.withAlphaComponent(0.26).cgColor,
            NSColor.white.withAlphaComponent(0.68).cgColor,
            NSColor.white.withAlphaComponent(0.26).cgColor,
            NSColor.white.withAlphaComponent(0).cgColor
        ]
        sweepLayer.opacity = 0
        layer?.addSublayer(sweepLayer)
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height * 0.5
    }

    func wake() {
        guard !FinderMotion.shouldReduceMotion, bounds.width > 12 else { return }
        let clamped = CGFloat(min(1, max(0, fraction)))
        let fillWidth = max(12, bounds.width * clamped)
        let sweepW = max(20, fillWidth * 0.42)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sweepLayer.frame = CGRect(x: -sweepW, y: 0, width: sweepW, height: bounds.height)
        sweepLayer.opacity = 1.0
        CATransaction.commit()

        let move = CABasicAnimation(keyPath: "position.x")
        move.fromValue = -sweepW * 0.5
        move.toValue = fillWidth + sweepW * 0.5
        move.duration = 0.56
        move.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)

        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0.0, 0.85, 0.65, 0.0]
        fade.keyTimes = [0.0, 0.22, 0.72, 1.0]
        fade.duration = 0.56

        let group = CAAnimationGroup()
        group.animations = [move, fade]
        group.duration = 0.56
        group.isRemovedOnCompletion = true
        sweepLayer.removeAnimation(forKey: "finderMotion.meterWake")
        sweepLayer.add(group, forKey: "finderMotion.meterWake")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sweepLayer.opacity = 0
        CATransaction.commit()
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = bounds.height / 2
        let bg = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        NSColor.labelColor.withAlphaComponent(0.14).setFill()
        bg.fill()

        let clamped = CGFloat(min(1, max(0, fraction)))
        let fillWidth = max(bounds.height, bounds.width * clamped)
        if clamped > 0.005 {
            let fillRect = NSRect(x: 0, y: 0, width: min(bounds.width, fillWidth), height: bounds.height)
            let fill = NSBezierPath(roundedRect: fillRect, xRadius: radius, yRadius: radius)
            tintColor.setFill()
            fill.fill()

            let highlightRect = NSRect(x: 0, y: bounds.height * 0.5, width: fillRect.width, height: bounds.height * 0.5)
            if let grad = NSGradient(starting: NSColor.white.withAlphaComponent(0.36), ending: NSColor.white.withAlphaComponent(0.0)) {
                NSGraphicsContext.saveGraphicsState()
                fill.addClip()
                grad.draw(in: highlightRect, angle: -90)
                NSGraphicsContext.restoreGraphicsState()
            }
        }
    }
}

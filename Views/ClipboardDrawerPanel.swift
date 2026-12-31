import AppKit

private enum ClipboardDrawerGeometry {
    static let drawer = LiquidGlassTokens.ContainerGeometry(
        outerRadius: LiquidGlassTokens.Radius.largePanel,
        inset: LiquidGlassTokens.Spacing.related
    )
    static let selection = drawer.nested(inset: 2)

    static var outerRadius: CGFloat { drawer.outerRadius }        // 26
    static var outerInset: CGFloat { drawer.inset }               // 12
    static var selectionRadius: CGFloat { drawer.innerRadius }    // 14
    static var cardRadius: CGFloat { selection.innerRadius }      // 12
    static var cardContentInset: CGFloat { LiquidGlassTokens.Spacing.related } // 12

    // ClipboardCardItem insets selectionFrameView by 4pt horizontally and 6pt at the bottom.
    // Keep visual left/right/bottom clearance at 12pt while leaving room for the overlay horizontal scroller.
    static let selectionHorizontalPadding: CGFloat = 4
    static let selectionBottomPadding: CGFloat = 6
    static var collectionHorizontalInset: CGFloat { outerInset - selectionHorizontalPadding } // 8 (+ 4 = 12)
    static let scrollViewBottomInset: CGFloat = 2
    static var collectionBottomInset: CGFloat { outerInset - selectionBottomPadding - scrollViewBottomInset } // 4 (+ 6 + 2 = 12)
}
import ApplicationServices
import Foundation
import QuartzCore
import QuickLookUI

// MARK: - App Icon Dominant Color Cache (for Refined Colored Card Headers)

@MainActor
private final class ClipboardHeaderColorCache {
    static let shared = ClipboardHeaderColorCache()
    private var cache: [String: NSColor] = [:]
    private var appPathExistsCache: [String: Bool] = [:]

    func clear() {
        cache.removeAll(keepingCapacity: false)
        appPathExistsCache.removeAll(keepingCapacity: false)
    }

    func appPathExists(_ path: String) -> Bool {
        guard !path.isEmpty else { return false }
        if let cached = appPathExistsCache[path] {
            return cached
        }
        let exists = FileManager.default.fileExists(atPath: path)
        appPathExistsCache[path] = exists
        return exists
    }

    func headerColor(for item: ClipboardItem) -> NSColor {
        if item.kind == .color, let parsed = item.parsedColor() {
            return parsed
        }
        let key = !item.sourceAppPath.isEmpty ? item.sourceAppPath : "kind:\(item.kind.rawValue)"
        if let cached = cache[key] {
            return cached
        }
        if appPathExists(item.sourceAppPath),
           let extracted = extractDominantColor(from: FileIconCache.shared.icon(forPath: item.sourceAppPath, pointSize: 16)) {
            cache[key] = extracted
            return extracted
        }
        let fallback = fallbackColor(for: item.kind)
        cache[key] = fallback
        return fallback
    }

    private func fallbackColor(for kind: ClipboardContentKind) -> NSColor {
        switch kind {
        case .text: return NSColor(srgbRed: 0.20, green: 0.48, blue: 0.86, alpha: 1)
        case .richText: return NSColor(srgbRed: 0.36, green: 0.38, blue: 0.84, alpha: 1)
        case .image: return NSColor(srgbRed: 0.82, green: 0.28, blue: 0.48, alpha: 1)
        case .file: return NSColor(srgbRed: 0.86, green: 0.46, blue: 0.16, alpha: 1)
        case .link: return NSColor(srgbRed: 0.12, green: 0.58, blue: 0.62, alpha: 1)
        case .color: return NSColor(srgbRed: 0.56, green: 0.30, blue: 0.78, alpha: 1)
        }
    }

    private func extractDominantColor(from image: NSImage) -> NSColor? {
        let size = 16
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: size,
            pixelsHigh: size,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
        NSGraphicsContext.restoreGraphicsState()

        var rSum: CGFloat = 0
        var gSum: CGFloat = 0
        var bSum: CGFloat = 0
        var weightSum: CGFloat = 0

        for y in 2..<(size - 2) {
            for x in 2..<(size - 2) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let a = c.alphaComponent
                guard a > 0.4 else { continue }
                let sat = c.saturationComponent
                let bri = c.brightnessComponent
                // Prefer colorful, non-white, non-black pixels
                guard sat > 0.22, bri > 0.18, bri < 0.96 else { continue }
                let w = sat * a
                rSum += c.redComponent * w
                gSum += c.greenComponent * w
                bSum += c.blueComponent * w
                weightSum += w
            }
        }
        guard weightSum > 0.5 else { return nil }
        let raw = NSColor(srgbRed: rSum / weightSum, green: gSum / weightSum, blue: bSum / weightSum, alpha: 1)
        // Normalize brightness & saturation so white header text always has crisp contrast
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        raw.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        let tunedS = max(0.38, min(0.76, s))
        let tunedB = max(0.42, min(0.72, b))
        return NSColor(hue: h, saturation: tunedS, brightness: tunedB, alpha: 1)
    }
}

// MARK: - Horizontal Wheel ScrollView (converts vertical trackpad/mouse wheel to horizontal scroll)

/// 弱引用转发代理，避免 CADisplayLink 强持有滚动视图导致潜在引用环。
@MainActor
private final class ClipboardWheelDisplayLinkProxy: NSObject {
    weak var owner: ClipboardHorizontalScrollView?
    init(owner: ClipboardHorizontalScrollView) { self.owner = owner }
    @available(macOS 14.0, *)
    @objc func step(_ link: CADisplayLink) {
        if let owner { owner.stepSmoothScroll() } else { link.invalidate() }
    }
}

private final class ClipboardHorizontalScrollView: GlassScrollView {
    var onWheelScrollActivity: (() -> Void)?

    private var wheelTargetX: CGFloat = 0
    private var wheelAnimTimer: Timer?
    private var wheelDisplayLink: AnyObject?
    private var wheelDisplayLinkProxy: ClipboardWheelDisplayLinkProxy?
    private var wheelAnimationActive: Bool { wheelAnimTimer != nil || wheelDisplayLink != nil }
    private var lastAnimTimestamp: CFTimeInterval = 0
    private var rubberBandOverscroll: CGFloat = 0
    private let maxRubberBandOffset: CGFloat = 34

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            stopSmoothScroll()
        }
    }

    func stopSmoothScroll() {
        stopWheelClock()
        resetRubberBand(animated: false)
    }

    private func stopWheelClock() {
        wheelAnimTimer?.invalidate()
        wheelAnimTimer = nil
        if #available(macOS 14.0, *), let link = wheelDisplayLink as? CADisplayLink {
            link.invalidate()
        }
        wheelDisplayLink = nil
        wheelDisplayLinkProxy = nil
    }

    /// Unified 120Hz frame-rate-independent horizontal smooth scroll shared by mouse wheel and keyboard navigation.
    func smoothScrollTo(x: CGFloat, animated: Bool) {
        resetRubberBand(animated: false)
        let clip = contentView
        let currentOrigin = clip.bounds.origin
        let maxX = max(0, (documentView?.bounds.width ?? 0) - clip.bounds.width)
        let clamped = max(0, min(maxX, x))
        if !animated || FinderMotion.shouldReduceMotion {
            stopSmoothScroll()
            clip.setBoundsOrigin(NSPoint(x: clamped, y: currentOrigin.y))
            reflectScrolledClipView(clip)
            return
        }
        wheelTargetX = clamped
        startSmoothScrollIfNeeded()
    }

    private func applyRubberBandTransform() {
        guard let docView = documentView else { return }
        docView.wantsLayer = true
        guard let layer = docView.layer else { return }
        let damped: CGFloat
        if rubberBandOverscroll == 0 {
            damped = 0
        } else {
            let sign: CGFloat = rubberBandOverscroll > 0 ? 1 : -1
            damped = sign * maxRubberBandOffset * (1.0 - exp(-abs(rubberBandOverscroll) / (maxRubberBandOffset * 2.2)))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = damped == 0 ? CATransform3DIdentity : CATransform3DMakeTranslation(-damped, 0, 0)
        CATransaction.commit()
    }

    private func resetRubberBand(animated: Bool) {
        guard rubberBandOverscroll != 0 else { return }
        rubberBandOverscroll = 0
        guard let docView = documentView else { return }
        docView.wantsLayer = true
        guard let layer = docView.layer else { return }
        if animated && !FinderMotion.shouldReduceMotion {
            let from = layer.presentation()?.transform ?? layer.transform
            let spring = FinderMotion.makeSpring(keyPath: "transform", preset: .snappy, from: from, to: CATransform3DIdentity)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.transform = CATransform3DIdentity
            CATransaction.commit()
            layer.add(spring, forKey: "fx.scrollRubberBand")
        } else {
            layer.removeAnimation(forKey: "fx.scrollRubberBand")
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.transform = CATransform3DIdentity
            CATransaction.commit()
        }
    }

    override func scrollWheel(with event: NSEvent) {
        if event.hasPreciseScrollingDeltas {
            let gestureEnded = event.phase == .ended || event.phase == .cancelled || event.momentumPhase == .ended || event.momentumPhase == .cancelled
            if gestureEnded && rubberBandOverscroll != 0 {
                resetRubberBand(animated: true)
            }
        }
        if abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) && abs(event.scrollingDeltaY) > 0.1 {
            onWheelScrollActivity?()
            let clip = contentView
            let currentOrigin = clip.bounds.origin
            let maxX = max(0, (documentView?.bounds.width ?? 0) - clip.bounds.width)
            if event.hasPreciseScrollingDeltas {
                stopWheelClock()
                let delta = -event.scrollingDeltaY
                if rubberBandOverscroll != 0 && event.momentumPhase.isEmpty {
                    let nextOverscroll = rubberBandOverscroll + delta
                    if (rubberBandOverscroll < 0 && nextOverscroll >= 0) || (rubberBandOverscroll > 0 && nextOverscroll <= 0) {
                        rubberBandOverscroll = 0
                        applyRubberBandTransform()
                        let nextX = max(0, min(maxX, currentOrigin.x + nextOverscroll))
                        clip.setBoundsOrigin(NSPoint(x: nextX, y: currentOrigin.y))
                        reflectScrolledClipView(clip)
                    } else {
                        rubberBandOverscroll = nextOverscroll
                        applyRubberBandTransform()
                    }
                } else {
                    let rawNextX = currentOrigin.x + delta
                    if rawNextX < 0 {
                        clip.setBoundsOrigin(NSPoint(x: 0, y: currentOrigin.y))
                        reflectScrolledClipView(clip)
                        if event.momentumPhase.isEmpty {
                            rubberBandOverscroll += rawNextX
                            applyRubberBandTransform()
                        }
                    } else if rawNextX > maxX {
                        clip.setBoundsOrigin(NSPoint(x: maxX, y: currentOrigin.y))
                        reflectScrolledClipView(clip)
                        if event.momentumPhase.isEmpty {
                            rubberBandOverscroll += (rawNextX - maxX)
                            applyRubberBandTransform()
                        }
                    } else {
                        if rubberBandOverscroll != 0 { resetRubberBand(animated: false) }
                        clip.setBoundsOrigin(NSPoint(x: rawNextX, y: currentOrigin.y))
                        reflectScrolledClipView(clip)
                    }
                }
            } else {
                resetRubberBand(animated: false)
                let base = wheelAnimationActive ? wheelTargetX : currentOrigin.x
                wheelTargetX = max(0, min(maxX, base - event.scrollingDeltaY * 32))
                startSmoothScrollIfNeeded()
            }
            return
        }
        stopSmoothScroll()
        super.scrollWheel(with: event)
    }

    private func startSmoothScrollIfNeeded() {
        guard !wheelAnimationActive else { return }
        lastAnimTimestamp = CACurrentMediaTime()
        if #available(macOS 14.0, *), let screen = window?.screen {
            let proxy = ClipboardWheelDisplayLinkProxy(owner: self)
            let link = displayLink(target: proxy, selector: #selector(ClipboardWheelDisplayLinkProxy.step(_:)))
            let maximum = Float(max(1, screen.maximumFramesPerSecond))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, maximum), maximum: maximum, preferred: maximum)
            wheelDisplayLinkProxy = proxy
            wheelDisplayLink = link
            link.add(to: .main, forMode: .common)
        } else {
            let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] t in
                Task { @MainActor [weak self] in
                    guard let self else { t.invalidate(); return }
                    self.stepSmoothScroll()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            wheelAnimTimer = timer
        }
    }

    @objc fileprivate func stepSmoothScroll() {
        let clip = contentView
        let currentOrigin = clip.bounds.origin
        let maxX = max(0, (documentView?.bounds.width ?? 0) - clip.bounds.width)
        wheelTargetX = max(0, min(maxX, wheelTargetX))

        let diff = wheelTargetX - currentOrigin.x
        if abs(diff) < 0.5 {
            clip.setBoundsOrigin(NSPoint(x: wheelTargetX, y: currentOrigin.y))
            reflectScrolledClipView(clip)
            stopSmoothScroll()
            return
        }

        let now = CACurrentMediaTime()
        let dt = min(max(now - lastAnimTimestamp, 1.0 / 240.0), 0.05)
        lastAnimTimestamp = now
        // 帧率无关指数插值（120Hz/60Hz 均保持一致阻尼手感）
        let factor = CGFloat(1.0 - pow(0.0004, dt))
        let nextX = currentOrigin.x + diff * factor
        clip.setBoundsOrigin(NSPoint(x: nextX, y: currentOrigin.y))
        reflectScrolledClipView(clip)
        onWheelScrollActivity?()
    }
}

// MARK: - Custom CollectionView that Intercepts Space / Arrows / Enter / Delete

private final class ClipboardCollectionView: NSCollectionView {
    var onKeyEvent: ((NSEvent) -> Bool)?

    override func keyDown(with event: NSEvent) {
        if onKeyEvent?(event) == true { return }
        super.keyDown(with: event)
    }
}

// MARK: - Non-Activating Bottom Drawer Panel

private final class ClipboardDrawerWindow: NSPanel {
    var onKeyEvent: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// 禁止 AppKit 在全屏空间（无可见 Dock 但 visibleFrame.minY 仍保留桌面 Dock 高度）下强行将抽屉向上推移。
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    override func keyDown(with event: NSEvent) {
        if onKeyEvent?(event) == true { return }
        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if onKeyEvent?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
}

// MARK: - Liquid Glass Aurora Header Wash View

private final class CardHeaderBannerView: NSView {
    private let washLayer = CAGradientLayer()
    private let bottomHairline = CALayer()
    private var baseColor: NSColor = .controlAccentColor

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        washLayer.startPoint = CGPoint(x: 0.0, y: 1.0)
        washLayer.endPoint = CGPoint(x: 1.0, y: 0.0)
        washLayer.locations = [0.0, 0.55, 1.0]
        layer?.insertSublayer(washLayer, at: 0)

        layer?.addSublayer(bottomHairline)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        washLayer.frame = bounds
        bottomHairline.frame = CGRect(x: 10, y: 0, width: max(0, bounds.width - 20), height: 0.65)
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyWash()
    }

    func setBaseColor(_ color: NSColor) {
        baseColor = color
        applyWash()
    }

    private func applyWash() {
        let base = baseColor.usingColorSpace(.sRGB) ?? baseColor
        let secondary = base.blended(withFraction: 0.24, of: .white) ?? base
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance
            let topAlpha: CGFloat = isDark ? 0.34 : 0.22
            let midAlpha: CGFloat = isDark ? 0.16 : 0.10
            let botAlpha: CGFloat = isDark ? 0.04 : 0.02
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            washLayer.colors = [
                base.withAlphaComponent(topAlpha).cgColor,
                secondary.withAlphaComponent(midAlpha).cgColor,
                base.withAlphaComponent(botAlpha).cgColor
            ]
            bottomHairline.backgroundColor = (isDark
                ? NSColor.white.withAlphaComponent(0.08)
                : NSColor.black.withAlphaComponent(0.06)).cgColor
            CATransaction.commit()
        }
    }
}

// MARK: - Clipboard Card CollectionView Item (Liquid Glass Aurora Wash + Hover Lift)

@MainActor
private final class ClipboardCardItem: NSCollectionViewItem, NSTextFieldDelegate {
    static let reuseID = NSUserInterfaceItemIdentifier("FinderX.ClipboardCardItem")

    var onDoubleClick: (() -> Void)?
    var onTogglePin: (() -> Void)?
    var onPastePlain: (() -> Void)?
    var onCopyOCR: (() -> Void)?
    var onPreview: (() -> Void)?
    var onContextMenu: ((NSEvent) -> NSMenu?)?
    var onTitleEditingChanged: ((Bool) -> Void)?
    var onCommitCustomTitle: ((String) -> Void)?

    private let selectionFrameView = NSView()
    private let flowBorderView = BorderFlowLightView(cornerRadius: ClipboardDrawerGeometry.selectionRadius, restingLineWidth: 1.5)
    private let cardSurfaceView = NSView()
    private let rimGlintView = GlassRimGlintView(
        cornerRadius: ClipboardDrawerGeometry.cardRadius,
        lineWidth: 1.5,
        glowRadius: 112,
        tintColor: .controlAccentColor,
        allowsNonKeyTracking: true
    )
    private let headerBanner = CardHeaderBannerView()
    private let appIconView = NSImageView()
    private let appNameLabel = NSTextField(labelWithString: "")
    private let titleEditField = NSTextField()
    private let timeLabel = NSTextField(labelWithString: "")
    private let pinButton = NSButton()
    private(set) var isEditingTitle = false
    private var isHovered = false
    private var isQuickBarVisible = false
    private var cardAccentColor: NSColor = .controlAccentColor

    // Body variants
    private let bodyContainer = NSView()
    private var bodyBottomConstraint: NSLayoutConstraint!
    private let textBodyLabel = NSTextField(wrappingLabelWithString: "")
    private let imageBodyView = NSImageView()
    private let colorSwatchView = NSView()
    private let colorCodeLabel = NSTextField(labelWithString: "")
    private let fileIconView = NSImageView()
    private let fileTitleLabel = NSTextField(labelWithString: "")
    private let fileSubLabel = NSTextField(wrappingLabelWithString: "")

    // Footer
    private let footerSep = SoftSeparatorView(axis: .horizontal)
    private let footerRow = NSStackView()
    private let kindPill = NSTextField(labelWithString: "")
    private let footerLabel = NSTextField(labelWithString: "")
    private let shortcutPill = NSTextField(labelWithString: "")

    // Liquefied Hover/Selection Floating Glass Quick-Action Pill
    private let quickActionPill = FloatingGlassPillView(cornerRadius: 12, enablesRimGlint: false)
    private let quickActionStack = NSStackView()
    private let quickPlainBtn = NSButton()
    private let quickOCRBtn = NSButton()
    private let quickPreviewBtn = NSButton()
    private let quickPinBtn = NSButton()

    private var currentItem: ClipboardItem?
    private var thumbnailRequest: ClipboardThumbnailRequest?
    private var isScrollSuppressed = false

    override func loadView() {
        let root = CardRootView()
        root.onDoubleClick = { [weak self] in
            guard let self, !self.isEditingTitle else { return }
            self.onDoubleClick?()
        }
        root.onMenu = { [weak self] event in self?.onContextMenu?(event) }
        root.onAppearanceChanged = { [weak self] in
            self?.updateSelectionVisual()
        }
        root.onHoverChanged = { [weak self] hovering in
            guard let self else { return }
            if hovering && self.isScrollSuppressed { return }
            self.setHovered(hovering, animated: true)
        }
        root.onLayout = { [weak self] in
            self?.updateShadowPath()
        }
        self.view = root
        setupUI()
    }

    private func setupUI() {
        selectionFrameView.wantsLayer = true
        selectionFrameView.layer?.cornerRadius = ClipboardDrawerGeometry.selectionRadius
        selectionFrameView.layer?.cornerCurve = .continuous
        selectionFrameView.layer?.masksToBounds = false
        selectionFrameView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(selectionFrameView)

        cardSurfaceView.wantsLayer = true
        cardSurfaceView.layer?.cornerRadius = ClipboardDrawerGeometry.cardRadius
        cardSurfaceView.layer?.cornerCurve = .continuous
        cardSurfaceView.layer?.masksToBounds = true
        cardSurfaceView.translatesAutoresizingMaskIntoConstraints = false
        selectionFrameView.addSubview(cardSurfaceView)

        flowBorderView.translatesAutoresizingMaskIntoConstraints = false
        flowBorderView.setAccessibilityElement(false)
        selectionFrameView.addSubview(flowBorderView)

        NSLayoutConstraint.activate([
            selectionFrameView.topAnchor.constraint(equalTo: view.topAnchor, constant: 4),
            selectionFrameView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -6),
            selectionFrameView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
            selectionFrameView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),

            cardSurfaceView.topAnchor.constraint(equalTo: selectionFrameView.topAnchor, constant: 2),
            cardSurfaceView.bottomAnchor.constraint(equalTo: selectionFrameView.bottomAnchor, constant: -2),
            cardSurfaceView.leadingAnchor.constraint(equalTo: selectionFrameView.leadingAnchor, constant: 2),
            cardSurfaceView.trailingAnchor.constraint(equalTo: selectionFrameView.trailingAnchor, constant: -2),

            flowBorderView.topAnchor.constraint(equalTo: selectionFrameView.topAnchor),
            flowBorderView.bottomAnchor.constraint(equalTo: selectionFrameView.bottomAnchor),
            flowBorderView.leadingAnchor.constraint(equalTo: selectionFrameView.leadingAnchor),
            flowBorderView.trailingAnchor.constraint(equalTo: selectionFrameView.trailingAnchor)
        ])

        // Header Aurora Wash (fixed 48pt height -> prevents any vertical clipping of app name/time)
        headerBanner.translatesAutoresizingMaskIntoConstraints = false
        cardSurfaceView.addSubview(headerBanner)

        appIconView.imageScaling = .scaleProportionallyUpOrDown
        appIconView.translatesAutoresizingMaskIntoConstraints = false
        appIconView.widthAnchor.constraint(equalToConstant: 24).isActive = true
        appIconView.heightAnchor.constraint(equalToConstant: 24).isActive = true

        appNameLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .semibold)
        appNameLabel.textColor = .labelColor
        appNameLabel.lineBreakMode = .byTruncatingTail
        appNameLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        appNameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        timeLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        timeLabel.textColor = .secondaryLabelColor
        timeLabel.lineBreakMode = .byTruncatingTail
        timeLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        let titleCol = NSStackView(views: [appNameLabel, timeLabel])
        titleCol.orientation = .vertical
        titleCol.alignment = .leading
        titleCol.spacing = 1
        titleCol.setContentHuggingPriority(.required, for: .vertical)
        titleCol.setContentCompressionResistancePriority(.required, for: .vertical)

        pinButton.isBordered = false
        pinButton.bezelStyle = .inline
        pinButton.imagePosition = .imageOnly
        pinButton.target = self
        pinButton.action = #selector(pinClicked)
        pinButton.toolTip = L("收藏 / 取消收藏 (⌘P)", "Favorite / Unfavorite (⌘P)")
        pinButton.translatesAutoresizingMaskIntoConstraints = false
        pinButton.widthAnchor.constraint(equalToConstant: 22).isActive = true
        pinButton.heightAnchor.constraint(equalToConstant: 22).isActive = true

        let headerSpacer = NSView()
        headerSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let headerRow = NSStackView(views: [appIconView, titleCol, headerSpacer, pinButton])
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 8
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        headerBanner.addSubview(headerRow)

        titleEditField.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .semibold)
        titleEditField.textColor = .labelColor
        titleEditField.placeholderString = L("输入标题或备注…", "Add title or note…")
        titleEditField.isBezeled = false
        titleEditField.isBordered = false
        titleEditField.drawsBackground = true
        titleEditField.backgroundColor = .textBackgroundColor
        titleEditField.focusRingType = .exterior
        titleEditField.usesSingleLineMode = true
        titleEditField.lineBreakMode = .byClipping
        titleEditField.cell?.isScrollable = true
        titleEditField.wantsLayer = true
        titleEditField.layer?.cornerRadius = 5
        titleEditField.layer?.cornerCurve = .continuous
        titleEditField.layer?.borderWidth = 1
        titleEditField.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.75).cgColor
        titleEditField.delegate = self
        titleEditField.isHidden = true
        titleEditField.translatesAutoresizingMaskIntoConstraints = false
        headerBanner.addSubview(titleEditField)

        // Body Container
        bodyContainer.translatesAutoresizingMaskIntoConstraints = false
        cardSurfaceView.addSubview(bodyContainer)

        textBodyLabel.font = .systemFont(ofSize: 12, weight: .regular)
        textBodyLabel.textColor = .labelColor
        // Tail-truncating the cell's lineBreakMode disables wrapping even
        // on a wrappingLabel. Keep the native wrapping layout and truncate
        // only the last *visible* line when the bounded preview fills.
        textBodyLabel.maximumNumberOfLines = 0
        textBodyLabel.lineBreakMode = .byWordWrapping
        textBodyLabel.cell?.usesSingleLineMode = false
        textBodyLabel.cell?.isScrollable = false
        textBodyLabel.cell?.wraps = true
        textBodyLabel.cell?.truncatesLastVisibleLine = true
        textBodyLabel.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        textBodyLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textBodyLabel.translatesAutoresizingMaskIntoConstraints = false

        imageBodyView.imageScaling = .scaleProportionallyUpOrDown
        imageBodyView.wantsLayer = true
        imageBodyView.layer?.cornerRadius = 8
        imageBodyView.layer?.cornerCurve = .continuous
        imageBodyView.layer?.masksToBounds = true
        imageBodyView.translatesAutoresizingMaskIntoConstraints = false

        colorSwatchView.wantsLayer = true
        colorSwatchView.layer?.cornerRadius = 10
        colorSwatchView.layer?.cornerCurve = .continuous
        colorSwatchView.layer?.borderWidth = 1
        colorSwatchView.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.45).cgColor
        colorSwatchView.translatesAutoresizingMaskIntoConstraints = false

        colorCodeLabel.font = .monospacedSystemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .semibold)
        colorCodeLabel.textColor = .labelColor
        colorCodeLabel.alignment = .center
        colorCodeLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        colorCodeLabel.translatesAutoresizingMaskIntoConstraints = false

        fileIconView.translatesAutoresizingMaskIntoConstraints = false
        fileTitleLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .semibold)
        fileTitleLabel.textColor = .labelColor
        fileTitleLabel.lineBreakMode = .byTruncatingMiddle
        fileTitleLabel.alignment = .center
        fileTitleLabel.translatesAutoresizingMaskIntoConstraints = false

        fileSubLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        fileSubLabel.textColor = .secondaryLabelColor
        fileSubLabel.maximumNumberOfLines = 2
        fileSubLabel.lineBreakMode = .byTruncatingMiddle
        fileSubLabel.alignment = .center
        fileSubLabel.translatesAutoresizingMaskIntoConstraints = false

        for sub in [textBodyLabel, imageBodyView, colorSwatchView, colorCodeLabel, fileIconView, fileTitleLabel, fileSubLabel] {
            bodyContainer.addSubview(sub)
        }

        let swatchHeight = colorSwatchView.heightAnchor.constraint(equalToConstant: 76)
        // Selected cards can reserve their own controls above the footer;
        // let the swatch adapt rather than covering the color code.
        swatchHeight.priority = .defaultLow
        NSLayoutConstraint.activate([
            textBodyLabel.topAnchor.constraint(equalTo: bodyContainer.topAnchor),
            textBodyLabel.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
            textBodyLabel.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor),
            textBodyLabel.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor),

            imageBodyView.topAnchor.constraint(equalTo: bodyContainer.topAnchor),
            imageBodyView.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor),
            imageBodyView.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
            imageBodyView.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor),

            colorSwatchView.topAnchor.constraint(equalTo: bodyContainer.topAnchor, constant: 2),
            colorSwatchView.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor, constant: 4),
            colorSwatchView.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor, constant: -4),
            swatchHeight,

            colorCodeLabel.topAnchor.constraint(equalTo: colorSwatchView.bottomAnchor, constant: 8),
            colorCodeLabel.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
            colorCodeLabel.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor),
            colorCodeLabel.bottomAnchor.constraint(lessThanOrEqualTo: bodyContainer.bottomAnchor),

            fileIconView.topAnchor.constraint(equalTo: bodyContainer.topAnchor, constant: 4),
            fileIconView.centerXAnchor.constraint(equalTo: bodyContainer.centerXAnchor),
            fileIconView.widthAnchor.constraint(equalToConstant: 46),
            fileIconView.heightAnchor.constraint(equalToConstant: 46),

            fileTitleLabel.topAnchor.constraint(equalTo: fileIconView.bottomAnchor, constant: 6),
            fileTitleLabel.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor, constant: 2),
            fileTitleLabel.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor, constant: -2),

            fileSubLabel.topAnchor.constraint(equalTo: fileTitleLabel.bottomAnchor, constant: 3),
            fileSubLabel.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor, constant: 2),
            fileSubLabel.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor, constant: -2),
            fileSubLabel.bottomAnchor.constraint(lessThanOrEqualTo: bodyContainer.bottomAnchor)
        ])

        // Footer
        footerSep.translatesAutoresizingMaskIntoConstraints = false
        cardSurfaceView.addSubview(footerSep)

        kindPill.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
        kindPill.alignment = .center
        kindPill.wantsLayer = true
        kindPill.layer?.cornerRadius = 5
        kindPill.layer?.cornerCurve = .continuous
        kindPill.setContentHuggingPriority(.required, for: .horizontal)
        kindPill.setContentCompressionResistancePriority(.required, for: .horizontal)

        footerLabel.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        footerLabel.textColor = LiquidGlassTokens.readableSecondaryText
        footerLabel.lineBreakMode = .byTruncatingTail
        footerLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        shortcutPill.font = .monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        shortcutPill.textColor = LiquidGlassTokens.readableSecondaryText
        shortcutPill.alignment = .center
        shortcutPill.wantsLayer = true
        shortcutPill.layer?.cornerRadius = 5
        shortcutPill.layer?.cornerCurve = .continuous
        shortcutPill.setContentHuggingPriority(.required, for: .horizontal)

        footerRow.orientation = .horizontal
        footerRow.alignment = .centerY
        footerRow.spacing = 6
        footerRow.translatesAutoresizingMaskIntoConstraints = false
        for v in [kindPill, footerLabel, NSView(), shortcutPill] {
            footerRow.addArrangedSubview(v)
        }
        cardSurfaceView.addSubview(footerRow)

        // Floating controls use their own row above the footer, never
        // covering or dimming the item's readable metadata.
        quickActionPill.translatesAutoresizingMaskIntoConstraints = false
        quickActionPill.alphaValue = 0
        quickActionPill.isHidden = true
        cardSurfaceView.addSubview(quickActionPill)

        configureQuickActionButton(
            quickPlainBtn,
            symbol: "doc.plaintext",
            tooltip: L("纯文本粘贴 (⇧↩)", "Paste as Plain Text (⇧↩)"),
            action: #selector(quickPlainClicked)
        )
        configureQuickActionButton(
            quickOCRBtn,
            symbol: "text.viewfinder",
            tooltip: L("复制识别文字 (OCR)", "Copy OCR Text"),
            action: #selector(quickOCRClicked)
        )
        configureQuickActionButton(
            quickPreviewBtn,
            symbol: "eye",
            tooltip: L("快速预览 (空格)", "Quick Preview (Space)"),
            action: #selector(quickPreviewClicked)
        )
        configureQuickActionButton(
            quickPinBtn,
            symbol: "star",
            tooltip: L("收藏 / 取消收藏 (⌘P)", "Favorite / Unfavorite (⌘P)"),
            action: #selector(pinClicked)
        )

        quickActionStack.orientation = .horizontal
        quickActionStack.alignment = .centerY
        quickActionStack.spacing = 2
        quickActionStack.detachesHiddenViews = true
        quickActionStack.translatesAutoresizingMaskIntoConstraints = false
        for btn in [quickPlainBtn, quickOCRBtn, quickPreviewBtn, quickPinBtn] {
            quickActionStack.addArrangedSubview(btn)
        }
        quickActionPill.contentContainer.addSubview(quickActionStack)

        // Cursor-reactive Liquid Glass rim glint overlay
        rimGlintView.translatesAutoresizingMaskIntoConstraints = false
        cardSurfaceView.addSubview(rimGlintView)

        bodyBottomConstraint = bodyContainer.bottomAnchor.constraint(equalTo: footerSep.topAnchor, constant: -8)
        NSLayoutConstraint.activate([
            headerBanner.topAnchor.constraint(equalTo: cardSurfaceView.topAnchor),
            headerBanner.leadingAnchor.constraint(equalTo: cardSurfaceView.leadingAnchor),
            headerBanner.trailingAnchor.constraint(equalTo: cardSurfaceView.trailingAnchor),
            headerBanner.heightAnchor.constraint(equalToConstant: 48),

            headerRow.leadingAnchor.constraint(equalTo: headerBanner.leadingAnchor, constant: ClipboardDrawerGeometry.cardContentInset),
            headerRow.trailingAnchor.constraint(equalTo: headerBanner.trailingAnchor, constant: -ClipboardDrawerGeometry.cardContentInset),
            headerRow.centerYAnchor.constraint(equalTo: headerBanner.centerYAnchor),

            titleEditField.leadingAnchor.constraint(equalTo: titleCol.leadingAnchor, constant: -2),
            titleEditField.trailingAnchor.constraint(equalTo: pinButton.leadingAnchor, constant: -6),
            titleEditField.centerYAnchor.constraint(equalTo: appNameLabel.centerYAnchor),
            titleEditField.heightAnchor.constraint(equalToConstant: 20),

            bodyContainer.topAnchor.constraint(equalTo: headerBanner.bottomAnchor, constant: 10),
            bodyContainer.leadingAnchor.constraint(equalTo: cardSurfaceView.leadingAnchor, constant: ClipboardDrawerGeometry.cardContentInset),
            bodyContainer.trailingAnchor.constraint(equalTo: cardSurfaceView.trailingAnchor, constant: -ClipboardDrawerGeometry.cardContentInset),
            bodyBottomConstraint,

            footerSep.leadingAnchor.constraint(equalTo: cardSurfaceView.leadingAnchor, constant: ClipboardDrawerGeometry.cardContentInset),
            footerSep.trailingAnchor.constraint(equalTo: cardSurfaceView.trailingAnchor, constant: -ClipboardDrawerGeometry.cardContentInset),
            footerSep.heightAnchor.constraint(equalToConstant: 1),
            footerSep.bottomAnchor.constraint(equalTo: footerRow.topAnchor, constant: -6),

            footerRow.leadingAnchor.constraint(equalTo: cardSurfaceView.leadingAnchor, constant: ClipboardDrawerGeometry.cardContentInset),
            footerRow.trailingAnchor.constraint(equalTo: cardSurfaceView.trailingAnchor, constant: -ClipboardDrawerGeometry.cardContentInset),
            footerRow.bottomAnchor.constraint(equalTo: cardSurfaceView.bottomAnchor, constant: -8),
            footerRow.heightAnchor.constraint(equalToConstant: 18),

            quickActionPill.centerXAnchor.constraint(equalTo: cardSurfaceView.centerXAnchor),
            quickActionPill.bottomAnchor.constraint(equalTo: footerSep.topAnchor, constant: -4),
            quickActionPill.heightAnchor.constraint(equalToConstant: 24),

            quickActionStack.leadingAnchor.constraint(equalTo: quickActionPill.contentContainer.leadingAnchor, constant: 6),
            quickActionStack.trailingAnchor.constraint(equalTo: quickActionPill.contentContainer.trailingAnchor, constant: -6),
            quickActionStack.centerYAnchor.constraint(equalTo: quickActionPill.contentContainer.centerYAnchor),

            rimGlintView.topAnchor.constraint(equalTo: cardSurfaceView.topAnchor),
            rimGlintView.bottomAnchor.constraint(equalTo: cardSurfaceView.bottomAnchor),
            rimGlintView.leadingAnchor.constraint(equalTo: cardSurfaceView.leadingAnchor),
            rimGlintView.trailingAnchor.constraint(equalTo: cardSurfaceView.trailingAnchor)
        ])

        updateAppearanceColors()
    }

    private func configureQuickActionButton(_ button: NSButton, symbol: String, tooltip: String, action: Selector) {
        let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        button.isBordered = false
        button.bezelStyle = .inline
        button.imagePosition = .imageOnly
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?.withSymbolConfiguration(cfg)
        button.contentTintColor = .labelColor
        button.toolTip = tooltip
        button.target = self
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: 24).isActive = true
        button.heightAnchor.constraint(equalToConstant: 20).isActive = true
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        cancelThumbnailRequest()
        currentItem = nil
        imageBodyView.image = nil
        if isEditingTitle {
            isEditingTitle = false
            titleEditField.isHidden = true
            appNameLabel.isHidden = false
            onTitleEditingChanged?(false)
        }
        setHovered(false, animated: false)
        flowBorderView.setActive(false, animated: false)
        updateQuickActionBarVisibility(animated: false)
    }

    /// 滑动期间暂停边缘高光与悬浮抬升动画，避免每帧重绘与触发隐式合成。
    func setScrollInteractionSuppressed(_ suppressed: Bool) {
        guard isScrollSuppressed != suppressed else { return }
        isScrollSuppressed = suppressed
        rimGlintView.isGlintEnabled = !suppressed
        if suppressed, isHovered {
            setHovered(false, animated: false)
        }
    }

    func beginTitleEditing() {
        guard !isEditingTitle, let item = currentItem else { return }
        isEditingTitle = true
        appNameLabel.isHidden = true
        titleEditField.stringValue = item.customTitle
        titleEditField.isHidden = false
        onTitleEditingChanged?(true)
        if let window = view.window {
            window.makeFirstResponder(titleEditField)
            titleEditField.currentEditor()?.selectAll(nil)
        }
    }

    func finishTitleEditing(commit: Bool) {
        guard isEditingTitle else { return }
        let newTitle = titleEditField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        isEditingTitle = false
        titleEditField.isHidden = true
        appNameLabel.isHidden = false
        if commit {
            onCommitCustomTitle?(newTitle)
        }
        onTitleEditingChanged?(false)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        finishTitleEditing(commit: true)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            finishTitleEditing(commit: true)
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            finishTitleEditing(commit: false)
            return true
        }
        return false
    }

    override var isSelected: Bool {
        didSet {
            updateSelectionVisual()
            flowBorderView.setActive(isSelected, animated: view.window != nil)
            updateQuickActionBarVisibility(animated: true)
        }
    }

    private func setHovered(_ hovering: Bool, animated: Bool) {
        guard isHovered != hovering else { return }
        isHovered = hovering
        updateSelectionVisual()
        updateQuickActionBarVisibility(animated: animated)

        FinderMotion.animateHoverLift(
            selectionFrameView,
            hovering: hovering,
            offsetY: 2.5,
            animated: animated,
            animationKey: "fx.cardHoverLift"
        )
    }

    private func updateQuickActionBarVisibility(animated: Bool) {
        let shouldShow = (isHovered || isSelected) && currentItem != nil
        guard shouldShow != isQuickBarVisible || !animated else { return }
        isQuickBarVisible = shouldShow

        if shouldShow {
            // 24pt controls + 4pt gap to separator + 8pt body clearance.
            // Reflow just the bounded body; cards and their footer never
            // change size or position during selection/scrolling.
            bodyBottomConstraint.constant = -36
            quickActionPill.isHidden = false
            quickActionPill.glassView.applyCurrentSettings()
        }

        let reduceMotion = FinderMotion.shouldReduceMotion || !animated
        if reduceMotion {
            quickActionPill.alphaValue = shouldShow ? 1.0 : 0.0
            quickActionPill.isHidden = !shouldShow
            bodyBottomConstraint.constant = shouldShow ? -36 : -8
            return
        }

        if shouldShow, let layer = quickActionPill.layer {
            let slide = FinderMotion.makeSpring(
                keyPath: "transform.translation.y",
                preset: .snappy,
                from: -8,
                to: 0
            )
            layer.add(slide, forKey: "fx.quickBarRise")
        }

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = shouldShow ? 0.16 : 0.13
            ctx.timingFunction = shouldShow ? FinderMotion.Timing.easeOut : FinderMotion.Timing.easeIn
            quickActionPill.animator().alphaValue = shouldShow ? 1.0 : 0.0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, !self.isQuickBarVisible else { return }
                self.quickActionPill.isHidden = true
                self.bodyBottomConstraint.constant = -8
            }
        })
    }

    func cancelThumbnailRequest() {
        thumbnailRequest?.cancel()
        thumbnailRequest = nil
    }

    func configure(with item: ClipboardItem, index: Int, quickModifier: ClipboardQuickPasteModifier) {
        cancelThumbnailRequest()
        currentItem = item

        let bannerColor = ClipboardHeaderColorCache.shared.headerColor(for: item)
        cardAccentColor = bannerColor
        headerBanner.setBaseColor(bannerColor)
        rimGlintView.setTintColor(bannerColor)

        let hasOCR = (item.kind == .image) && !(item.ocrText ?? "").isEmpty
        quickOCRBtn.isHidden = !hasOCR
        let plainSymbol = (item.kind == .file || item.kind == .image) ? "doc.on.doc" : "doc.plaintext"
        let plainTip = (item.kind == .file || item.kind == .image)
            ? L("仅复制到剪贴板 (⌘C)", "Copy to Clipboard (⌘C)")
            : L("纯文本粘贴 (⇧↩)", "Paste as Plain Text (⇧↩)")
        let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        quickPlainBtn.image = NSImage(systemSymbolName: plainSymbol, accessibilityDescription: plainTip)?.withSymbolConfiguration(cfg)
        quickPlainBtn.toolTip = plainTip
        quickPinBtn.image = NSImage(systemSymbolName: item.isPinned ? "star.fill" : "star", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        quickPinBtn.contentTintColor = item.isPinned ? .systemYellow : .labelColor
        quickActionPill.setSoftAccentTint(true, color: bannerColor, animated: false)

        if ClipboardHeaderColorCache.shared.appPathExists(item.sourceAppPath) {
            appIconView.image = FileIconCache.shared.icon(forPath: item.sourceAppPath, pointSize: 24)
            appIconView.contentTintColor = nil
        } else {
            appIconView.image = NSImage(systemSymbolName: item.kind.symbol, accessibilityDescription: nil)
            appIconView.contentTintColor = bannerColor
        }
        if item.hasCustomTitle {
            appNameLabel.stringValue = item.displayTitle
            appNameLabel.toolTip = item.displayTitle
            timeLabel.stringValue = "\(item.displayAppName) · \(item.relativeTimeString())"
        } else {
            appNameLabel.stringValue = item.displayAppName
            appNameLabel.toolTip = nil
            timeLabel.stringValue = item.relativeTimeString()
        }

        pinButton.image = NSImage(
            systemSymbolName: item.isPinned ? "star.fill" : "star",
            accessibilityDescription: nil
        )
        pinButton.contentTintColor = item.isPinned ? .systemYellow : .secondaryLabelColor

        kindPill.stringValue = " \(item.kind.title) "
        // Resolve semantic ink against the currently active glass appearance
        // in updateAppearanceColors, not a low-contrast raw system accent.

        // Reset body views
        textBodyLabel.isHidden = true
        imageBodyView.isHidden = true
        imageBodyView.image = nil
        colorSwatchView.isHidden = true
        colorCodeLabel.isHidden = true
        fileIconView.isHidden = true
        fileTitleLabel.isHidden = true
        fileSubLabel.isHidden = true

        switch item.kind {
        case .image:
            imageBodyView.isHidden = false
            if let cached = item.cachedThumbnailImage() {
                imageBodyView.image = cached
            } else {
                let expectedEventID = item.eventID
                thumbnailRequest = item.loadThumbnailImageAsync { [weak self] thumb in
                    guard let self, self.currentItem?.eventID == expectedEventID else { return }
                    self.imageBodyView.image = thumb
                }
            }
        case .color:
            colorSwatchView.isHidden = false
            colorCodeLabel.isHidden = false
            colorSwatchView.layer?.backgroundColor = (item.parsedColor() ?? .systemBlue).cgColor
            colorCodeLabel.stringValue = item.previewText.trimmingCharacters(in: .whitespacesAndNewlines)
        case .file:
            if item.mayHaveImageThumbnail, let cached = item.cachedThumbnailImage() {
                imageBodyView.isHidden = false
                imageBodyView.image = cached
            } else {
                fileIconView.isHidden = false
                fileTitleLabel.isHidden = false
                fileSubLabel.isHidden = false
                let urls = item.resolvedFileURLs()
                if let first = urls.first {
                    fileIconView.image = FileIconCache.shared.icon(forPath: first.path, pointSize: 46)
                    fileTitleLabel.stringValue = urls.count > 1
                        ? L("\(first.lastPathComponent) 等 \(urls.count) 项", "\(first.lastPathComponent) +\(urls.count - 1)")
                        : first.lastPathComponent
                    fileSubLabel.stringValue = urls.count > 1
                        ? urls.prefix(2).map(\.lastPathComponent).joined(separator: "\n")
                        : first.deletingLastPathComponent().path
                } else {
                    fileIconView.image = NSImage(systemSymbolName: "doc", accessibilityDescription: nil)
                    fileTitleLabel.stringValue = item.previewText
                    fileSubLabel.stringValue = ""
                }
                if item.mayHaveImageThumbnail {
                    let expectedEventID = item.eventID
                    thumbnailRequest = item.loadThumbnailImageAsync { [weak self] thumb in
                        guard let self, self.currentItem?.eventID == expectedEventID, let thumb else { return }
                        self.fileIconView.isHidden = true
                        self.fileTitleLabel.isHidden = true
                        self.fileSubLabel.isHidden = true
                        self.imageBodyView.isHidden = false
                        self.imageBodyView.image = thumb
                    }
                }
            }
        case .link:
            textBodyLabel.isHidden = false
            textBodyLabel.textColor = .linkColor
            textBodyLabel.font = .systemFont(ofSize: 12, weight: .medium)
            textBodyLabel.stringValue = item.previewText.trimmingCharacters(in: .whitespacesAndNewlines)
        case .text, .richText:
            textBodyLabel.isHidden = false
            textBodyLabel.textColor = .labelColor
            textBodyLabel.font = .systemFont(ofSize: 12, weight: .regular)
            textBodyLabel.stringValue = item.previewText
        }

        footerLabel.stringValue = PasteClipboardImporterDisplay.footer(for: item)
        footerLabel.toolTip = item.categoryTag.isEmpty ? nil : item.categoryTag.replacingOccurrences(of: "\n", with: ", ")
        if index < 9 {
            shortcutPill.stringValue = " \(quickModifier.symbol)\(index + 1) "
            shortcutPill.isHidden = false
        } else {
            shortcutPill.stringValue = ""
            shortcutPill.isHidden = true
        }
        updateSelectionVisual()
        flowBorderView.setActive(isSelected, animated: false)
        updateQuickActionBarVisibility(animated: false)
    }

    private func updateShadowPath() {
        guard let layer = selectionFrameView.layer else { return }
        let rect = selectionFrameView.bounds
        guard rect.width > 0, rect.height > 0 else { return }
        let shadowRadius = ClipboardDrawerGeometry.selectionRadius
        layer.shadowPath = CGPath(roundedRect: rect, cornerWidth: shadowRadius, cornerHeight: shadowRadius, transform: nil)
    }

    private func updateAppearanceColors() {
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = view.isDarkAppearance
            let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            if reduceTransparency {
                cardSurfaceView.layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(isDark ? 0.92 : 0.96).cgColor
                cardSurfaceView.layer?.borderWidth = 0.75
                cardSurfaceView.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.55).cgColor
            } else {
                cardSurfaceView.layer?.backgroundColor = LiquidGlassTokens.cardFillColor(isDark: isDark).cgColor
                cardSurfaceView.layer?.borderWidth = 0.85
                cardSurfaceView.layer?.borderColor = (isHovered
                    ? cardAccentColor.withAlphaComponent(isDark ? 0.42 : 0.34)
                    : LiquidGlassTokens.cardBorderColor(isDark: isDark)
                ).cgColor
            }
            if let kind = currentItem?.kind {
                let surface = LiquidGlassTokens.DockActivitySurface(
                    dark: isDark,
                    solid: reduceTransparency || AppSettings.shared.backgroundMaterial == .solid
                )
                // Light glass over busy or dark backdrops can still resolve
                // to medium gray, especially under the selected blue glow.
                // Keep chromatic ink but leave extra contrast headroom.
                kindPill.textColor = surface.readable(kind.accentColor, minimum: isDark ? 5.8 : 10.0)
                let kindFill = isDark ? kind.accentColor.withAlphaComponent(0.13)
                    : (kind.accentColor.blended(withFraction: 0.58, of: .white) ?? kind.accentColor).withAlphaComponent(0.21)
                kindPill.layer?.backgroundColor = kindFill.cgColor
            }
            // A tiny metadata row needs strong opaque ink on either glass.
            // The light glass can resolve considerably darker than a paper
            // background; ordinary secondary text is too low-contrast there.
            let metadataInk = isDark ? LiquidGlassTokens.readableSecondaryText
                : NSColor(srgbRed: 0.08, green: 0.10, blue: 0.13, alpha: 1)
            footerLabel.textColor = metadataInk
            shortcutPill.textColor = metadataInk
            shortcutPill.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.12 : 0.065).cgColor
            colorSwatchView.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.45).cgColor
        }
    }

    private func updateSelectionVisual() {
        updateAppearanceColors()
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = view.isDarkAppearance
            if isSelected {
                selectionFrameView.layer?.borderWidth = 0
                selectionFrameView.layer?.borderColor = nil
                LiquidGlassTokens.Elevation.cardSelected.apply(to: selectionFrameView.layer, color: NSColor.controlAccentColor.cgColor)
            } else if isHovered {
                selectionFrameView.layer?.borderWidth = 1.0
                selectionFrameView.layer?.borderColor = cardAccentColor.withAlphaComponent(isDark ? 0.32 : 0.26).cgColor
                LiquidGlassTokens.Elevation.cardHover(isDark: isDark).apply(to: selectionFrameView.layer, color: cardAccentColor.cgColor)
            } else {
                selectionFrameView.layer?.borderWidth = 0
                selectionFrameView.layer?.borderColor = nil
                LiquidGlassTokens.Elevation.cardIdle(isDark: isDark).apply(to: selectionFrameView.layer)
            }
            updateShadowPath()
        }
    }

    @objc private func pinClicked() {
        FinderMotion.triggerSymbolFeedback(on: pinButton, kind: .pop)
        FinderMotion.triggerSymbolFeedback(on: quickPinBtn, kind: .pop)
        onTogglePin?()
    }

    @objc private func quickPlainClicked() {
        FinderMotion.triggerSymbolFeedback(on: quickPlainBtn, kind: .pop)
        onPastePlain?()
    }

    @objc private func quickOCRClicked() {
        FinderMotion.triggerSymbolFeedback(on: quickOCRBtn, kind: .pop)
        onCopyOCR?()
    }

    @objc private func quickPreviewClicked() {
        FinderMotion.triggerSymbolFeedback(on: quickPreviewBtn, kind: .pop)
        onPreview?()
    }
}

private final class CardRootView: NSView {
    var onDoubleClick: (() -> Void)?
    var onMenu: ((NSEvent) -> NSMenu?)?
    var onAppearanceChanged: (() -> Void)?
    var onHoverChanged: ((Bool) -> Void)?
    var onLayout: (() -> Void)?
    private var hoverTrackingArea: NSTrackingArea?

    override func layout() {
        super.layout()
        onLayout?()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        refreshTrackingArea(&hoverTrackingArea)
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onHoverChanged?(false)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChanged?()
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        if event.clickCount == 2 {
            onDoubleClick?()
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onMenu?(event)
    }
}

// MARK: - Main Clipboard Drawer Controller (Glass Bottom Slide-Up Panel)

@MainActor
final class ClipboardDrawerController: NSObject, NSWindowDelegate, NSCollectionViewDataSource, NSCollectionViewDelegate, NSSearchFieldDelegate {
    static let shared = ClipboardDrawerController(fixtureDatabase: nil)

    // A disposable database is only constructible by the debug benchmark
    // factory. Production still lazily initializes its shared database off
    // the AppKit callback for the first page.
    private let fixtureDatabase: ClipboardDatabase?
    private var database: ClipboardDatabase { fixtureDatabase ?? .shared }

    var onRevealFileInFinderX: ((URL, [URL]) -> Void)?

    private static let drawerHeight: CGFloat = 330
    private static let cardWidth: CGFloat = 248
    private static let cardHeight: CGFloat = 236
    private static let pageSize: Int = 80
    private static let pageLookaheadCards = 16
    private static let drawerOpenDuration: CFTimeInterval = 0.14

    private var panel: ClipboardDrawerWindow?
    private var glassBackdrop: GlassSurfaceView?
    private var contentContainer: NSView?

    // Header UI
    private let titleLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    private let searchField = FinderSearchField(style: .compact)
    private let headerActionGlassCluster = GlassEffectContainerView(spacing: 6)
    private let appFilterButton = SpacePillButton(title: L("全部来源", "All Apps"), symbol: "app.badge", tone: .subtle)
    private var availableSourceApps: [String] = []
    private let pinDrawerButton = SpacePillButton(title: L("固定", "Pin"), symbol: "pin", tone: .subtle)
    private let settingsButton = SpacePillButton(title: L("设置", "Settings"), symbol: "gearshape", tone: .subtle)
    private let closeButton = NSButton()
    private let filterCategoryBar = SpaceCategoryPillBar(titles: [], controlSize: .small, fontSize: 11.5)
    private let filterTagOrder: [Int] = [0, 1, 2, 3, 4, 5, 6]

    // Collection
    private let scrollView = ClipboardHorizontalScrollView()
    private let scrollEdgeMask = CAGradientLayer()
    private let collectionView = ClipboardCollectionView()
    private let emptyLabel = NSTextField(labelWithString: "")

    // State
    private var items: [ClipboardItem] = []
    private var totalMatchingCount: Int = 0
    private var hasMoreItems: Bool = false
    private var isLoadingPage: Bool = false
    private var isDrawerPinned: Bool
    private var selectedFilterTag: Int = 0 // 0=all, 1=text, 2=image, 3=file, 4=link, 5=color, 6=pinned
    private var selectedSourceApp: String?
    private var searchQuery: String = ""
    private var targetVisible = false
    private var previousApp: NSRunningApplication?
    private weak var previousKeyWindow: NSWindow?
    private var previousExternalWindow: AXUIElement?
    private var originalTargetValid = false
    private var pasteGeneration = 0
    private var pendingPastePID: pid_t?
    private var pendingPasteSawTarget = false
    private var pendingPasteGlobalMonitor: Any?
    private var pendingPasteLocalMonitor: Any?
    private var hasPromptedAccessibilityForPaste = false
    private var suppressNextHistoryReload = false
    private var outsideClickMonitor: Any?
    private var localOutsideClickMonitor: Any?
    private var lastOutsideDismissTime: CFTimeInterval = 0
    private var backingReleaseTask: Task<Void, Never>?
    private var isBuilt = false
    private var editingTitleEventID: String?
    private var pendingReloadAfterTitleEdit = false
    private var isEditingTitle: Bool { editingTitleEventID != nil }
    private var isScrollingCards = false
    private var wheelScrollIdleWork: DispatchWorkItem?
    private var reloadGeneration: Int = 0
    private var reloadTask: Task<Void, Never>?
    private var isReplacingQuery = false
    private var transitionGeneration = 0
    private var transitionShield: MotionTransitionShieldView?
    private var openStartedAt: CFTimeInterval = 0
    private var lastOpenSetupMS: Double = 0
    private var lastOpenBuildMS: Double = 0
    private var lastOpenPresentationMS: Double = 0
    private var lastPageQueryMS: Double = 0
    private var lastPageApplyMS: Double = 0
    private var firstPageReadyMS: Double = 0
    private var transitionReadyMS: Double = 0
    private var lastPagingQueryMS: Double = 0
    private var lastPagingApplyMS: Double = 0
    private var lastEdgeMaskState: (leading: Bool, trailing: Bool, size: CGSize) = (false, false, .zero)

    private init(fixtureDatabase: ClipboardDatabase?) {
        self.fixtureDatabase = fixtureDatabase
        self.isDrawerPinned = fixtureDatabase != nil || AppStorage.clipboardDrawerPinned
        super.init()
        // Fixtures must never observe live clipboard-history changes or
        // global focus events and cannot become an external paste target.
        guard fixtureDatabase == nil else { return }
        NotificationCenter.default.addObserver(
            self, selector: #selector(historyDidChange), name: .clipboardHistoryDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsDidChange(_:)), name: .appSettingsDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(screenParametersDidChange), name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(activeSpaceDidChange), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(pasteTargetAppDidActivate(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil
        )
    }

    deinit {
        wheelScrollIdleWork?.cancel()
        reloadTask?.cancel()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }

    var isVisible: Bool { targetVisible }

    func toggle() {
        if targetVisible {
            dismiss()
        } else if CACurrentMediaTime() - lastOutsideDismissTime > 0.22 {
            show()
        }
    }

    /// 精准判定目标屏幕底部此刻是否真实显示着程序坞（同时覆盖全屏应用空间、自动隐藏、多屏切换与第三方隐藏 Dock 工具，杜绝无 Dock 时悬空留黑边）。
    private func computeDrawerLayout(on screen: NSScreen) -> (frame: NSRect, floatingAboveDock: Bool) {
        let full = screen.frame
        let visible = screen.visibleFrame
        let bottomInset = visible.minY - full.minY
        let dockOnScreen = (bottomInset > 4) && Self.isDockVisibleOnScreen(screen, bottomDockInset: bottomInset)

        let maxAvailHeight = dockOnScreen ? visible.height : full.height
        let height = min(Self.drawerHeight, max(220, maxAvailHeight - 16))

        if dockOnScreen {
            let horizontalInset: CGFloat = 10
            let bottomGap: CGFloat = 6
            let frame = NSRect(
                x: visible.minX + horizontalInset,
                y: visible.minY + bottomGap,
                width: max(360, visible.width - horizontalInset * 2),
                height: height
            )
            return (frame, true)
        } else {
            let frame = NSRect(
                x: full.minX,
                y: full.minY,
                width: max(360, full.width),
                height: height
            )
            return (frame, false)
        }
    }

    /// 核查目标显示器在当前活跃空间下是否真实存在在屏可见的 `com.apple.dock` 程序坞窗口，且未被全屏空间窗口覆盖。
    private static func isDockVisibleOnScreen(_ screen: NSScreen, bottomDockInset: CGFloat) -> Bool {
        if (CFPreferencesCopyAppValue("autohide" as CFString, "com.apple.dock" as CFString) as? Bool) == true {
            return false
        }
        guard let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else {
            return false
        }
        let cgScreen = CGDisplayBounds(displayID)
        guard cgScreen.width > 0, cgScreen.height > 0,
              let windowList = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
        else {
            return false
        }

        let dockPIDs = Set(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").map(\.processIdentifier))
        guard !dockPIDs.isEmpty else { return false }

        let minDockLayer = Int(CGWindowLevelForKey(.dockWindow))
        var foundOnScreenDock = false
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let bottomThreshold = cgScreen.maxY - max(4, min(bottomDockInset * 0.5, 24))

        for win in windowList {
            guard let layer = win[kCGWindowLayer as String] as? Int,
                  let pid = win[kCGWindowOwnerPID as String] as? pid_t,
                  let boundsDict = win[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: boundsDict)
            else {
                continue
            }

            if dockPIDs.contains(pid) {
                let alpha = (win[kCGWindowAlpha as String] as? Double) ?? 1.0
                if layer >= minDockLayer && alpha > 0.05 && rect.intersects(cgScreen) && rect.height >= 20 {
                    foundOnScreenDock = true
                }
                continue
            }

            // 全屏应用空间下，前台应用窗口（layer == 0）会直接铺满延伸至屏幕物理底缘
            if layer == 0 && pid != ownPID {
                let inter = rect.intersection(cgScreen)
                if !inter.isNull
                    && inter.width >= cgScreen.width * 0.45
                    && inter.height >= cgScreen.height - 160
                    && inter.maxY >= bottomThreshold
                {
                    return false
                }
            }
        }

        return foundOnScreenDock
    }

    private func applyContainerCorners(floatingAboveDock: Bool) {
        guard let contentContainer else { return }
        let corners: CACornerMask = floatingAboveDock
            ? [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            : [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        // A reused drawer normally stays on the same side of the native
        // Dock. Avoid triggering liquid-glass mask/optical relayout unless
        // the placement actually changed.
        guard contentContainer.layer?.maskedCorners != corners else { return }
        contentContainer.layer?.maskedCorners = corners
        glassBackdrop?.setCornerRadius(ClipboardDrawerGeometry.outerRadius, maskedCorners: corners)
    }

    @objc private func screenParametersDidChange() {
        relayoutVisibleDrawer()
    }

    @objc private func activeSpaceDidChange() {
        if targetVisible {
            originalTargetValid = false
            updatePasteDestinationLabel()
        }
        if pendingPastePID != nil { invalidatePendingPaste(report: true) }
        // 空间切换动画期间延迟一拍重算，使已固定的剪贴板抽屉在全屏与桌面间自动贴底或避让 Dock
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            self?.relayoutVisibleDrawer()
        }
    }

    private func relayoutVisibleDrawer() {
        guard targetVisible, let panel else { return }
        let screen = preferredScreen()
        let layout = computeDrawerLayout(on: screen)
        applyContainerCorners(floatingAboveDock: layout.floatingAboveDock)
        panel.setFrame(layout.frame, display: true)
    }

    func show() {
        openStartedAt = CACurrentMediaTime()
        firstPageReadyMS = 0
        transitionReadyMS = 0
        invalidatePendingPaste()
        backingReleaseTask?.cancel()
        backingReleaseTask = nil
        let screen = preferredScreen()
        let layout = computeDrawerLayout(on: screen)
        let buildStarted = CACurrentMediaTime()
        ensurePanelBuilt(frame: layout.frame, floatingAboveDock: layout.floatingAboveDock)
        lastOpenBuildMS = (CACurrentMediaTime() - buildStarted) * 1000
        guard let panel, let contentContainer else { return }
        let wasVisible = panel.isVisible
        if !wasVisible, fixtureDatabase == nil {
            previousApp = NSWorkspace.shared.frontmostApplication
            originalTargetValid = previousApp != nil
            previousExternalWindow = nil
            if previousApp?.processIdentifier == NSRunningApplication.current.processIdentifier {
                previousKeyWindow = NSApp.keyWindow === panel ? nil : NSApp.keyWindow
            } else {
                previousKeyWindow = nil
                if let pid = previousApp?.processIdentifier, AppSettings.shared.clipboardDirectPaste,
                   PermissionManager.isGranted(.accessibility) {
                    previousExternalWindow = focusedAXWindow(pid: pid)
                }
            }
        }
        applyContainerCorners(floatingAboveDock: layout.floatingAboveDock)

        let presentationStarted = CACurrentMediaTime()
        glassBackdrop?.applyCurrentSettings()
        panel.sharingType = AppSettings.shared.clipboardShowDuringScreenShare ? .readOnly : .none
        targetVisible = true
        updatePasteDestinationLabel()
        if panel.frame != layout.frame { panel.setFrame(layout.frame, display: false) }
        contentContainer.setFrameOrigin(.zero)
        panel.alphaValue = 1.0
        panel.orderFrontRegardless()
        if fixtureDatabase == nil { panel.makeKey() }
        panel.makeFirstResponder(collectionView)
        lastOpenPresentationMS = (CACurrentMediaTime() - presentationStarted) * 1000
        reloadItems(selectFirst: true)
        transitionDrawer(open: true, fromHidden: !wasVisible)
        if fixtureDatabase == nil { installOutsideClickMonitor() }
        lastOpenSetupMS = (CACurrentMediaTime() - openStartedAt) * 1000
    }

    private func cancelReload() {
        reloadGeneration &+= 1
        reloadTask?.cancel()
        reloadTask = nil
        isReplacingQuery = false
        isLoadingPage = false
    }

    func dismiss(immediate: Bool = false, completion: (@MainActor () -> Void)? = nil) {
        scrollView.stopSmoothScroll()
        stopWheelScrollIdleTimer()
        setCardsScrolling(false)
        commitActiveTitleEditingIfNeeded()
        removeOutsideClickMonitor()
        guard targetVisible, let panel else {
            targetVisible = false
            completion?()
            return
        }
        targetVisible = false
        cancelReload()
        // Cancel offscreen thumbnail subscribers; their in-flight shared decode can finish
        // without updating released/recycled cards.
        for case let card as ClipboardCardItem in collectionView.visibleItems() { card.cancelThumbnailRequest() }
        ClipboardThumbnailLoader.shared.cancelAll()
        transitionDrawer(open: false, immediate: immediate) { [weak self, weak panel] in
            guard let self, let panel, !self.targetVisible else { return }
            panel.orderOut(nil)
            self.scheduleBackingRelease()
            completion?()
        }
    }

    private func transitionDrawer(open: Bool, fromHidden: Bool = false, immediate: Bool = false,
                                  completion: (@MainActor () -> Void)? = nil) {
        transitionGeneration &+= 1
        let generation = transitionGeneration
        transitionShield?.removeFromSuperview()
        transitionShield = nil
        guard let panel, let contentContainer, let layer = contentContainer.layer else {
            completion?()
            return
        }
        let hiddenOffset = -panel.frame.height * 0.42
        // Both directions animate the same model/presentation layer fields; capture before
        // removing a previous animation so rapid reversal starts where it is actually visible.
        let fromY = fromHidden ? hiddenOffset : (layer.presentation()?.transform.m42 ?? layer.transform.m42)
        let fromOpacity: Float = fromHidden ? 0 : (layer.presentation()?.opacity ?? layer.opacity)
        layer.removeAnimation(forKey: "finderMotion.drawerPosition")
        layer.removeAnimation(forKey: "finderMotion.drawerOpacity")
        layer.removeAnimation(forKey: "finderMotion.drawerSlide")
        let toY: CGFloat = open ? 0 : hiddenOffset
        let toOpacity: Float = open ? 1 : 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DMakeTranslation(0, toY, 0)
        layer.opacity = toOpacity
        CATransaction.commit()
        if immediate || FinderMotion.shouldReduceMotion {
            if open { transitionReadyMS = (CACurrentMediaTime() - openStartedAt) * 1000 }
            completion?()
            return
        }
        // 开启动画收紧至 140ms easeOutExpo 且不再挂载吞点击的护盾，确保用户呼出后首击目标卡片一次即生效。
        // 仅在关闭退场阶段保留短时输入护盾，防止退场途中误触将消失的卡片。
        if !open, let host = panel.contentView {
            let shield = MotionTransitionShieldView(frame: host.bounds)
            shield.autoresizingMask = [.width, .height]
            host.addSubview(shield, positioned: .above, relativeTo: contentContainer)
            transitionShield = shield
        }
        let position = CABasicAnimation(keyPath: "transform.translation.y")
        position.fromValue = fromY
        position.toValue = toY
        position.duration = open ? Self.drawerOpenDuration : 0.15
        position.timingFunction = open ? FinderMotion.Timing.easeOutExpo : FinderMotion.Timing.exitAccelerate
        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = fromOpacity
        opacity.toValue = toOpacity
        opacity.duration = position.duration
        opacity.timingFunction = open ? FinderMotion.Timing.easeOutExpo : FinderMotion.Timing.exitAccelerate
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            Task { @MainActor in
                guard let self, self.transitionGeneration == generation else { return }
                self.transitionShield?.removeFromSuperview()
                self.transitionShield = nil
                if open { self.transitionReadyMS = (CACurrentMediaTime() - self.openStartedAt) * 1000 }
                completion?()
            }
        }
        layer.add(position, forKey: "finderMotion.drawerPosition")
        layer.add(opacity, forKey: "finderMotion.drawerOpacity")
        CATransaction.commit()
    }

    private func settleOpeningTransition() {
        guard targetVisible, transitionShield != nil else { return }
        transitionGeneration &+= 1
        transitionShield?.removeFromSuperview()
        transitionShield = nil
        contentContainer?.layer?.removeAnimation(forKey: "finderMotion.drawerPosition")
        contentContainer?.layer?.removeAnimation(forKey: "finderMotion.drawerOpacity")
        transitionReadyMS = (CACurrentMediaTime() - openStartedAt) * 1000
    }

    // MARK: - Build UI

    private func buildDrawerWindow(frame: NSRect) -> ClipboardDrawerWindow {
        // Construct directly at the usable screen geometry; building the
        // glass view at a dummy 1200pt frame then resizing before show
        // forces a redundant AppKit/WindowServer layout of the whole panel.
        let win = ClipboardDrawerWindow(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.level = FinderOverlayLevel.clipboardDrawer
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = true
        win.isMovable = false
        win.hidesOnDeactivate = false
        // Benchmark events are directly dispatched inside this window, never
        // posted to the user's desktop or received from the physical pointer.
        win.ignoresMouseEvents = fixtureDatabase != nil
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        win.delegate = self
        win.onKeyEvent = { [weak self] event in
            self?.handleKeyEvent(event) ?? false
        }
        let host = NSView(frame: NSRect(origin: .zero, size: frame.size))
        host.wantsLayer = true
        win.contentView = host
        return win
    }

    private func ensurePanelBuilt(frame: NSRect, floatingAboveDock: Bool) {
        if isBuilt {
            if panel == nil, let container = contentContainer {
                let win = buildDrawerWindow(frame: frame)
                if let host = win.contentView {
                    container.frame = host.bounds
                    container.autoresizingMask = [.width, .height]
                    host.addSubview(container)
                }
                self.panel = win
            }
            return
        }

        let win = buildDrawerWindow(frame: frame)
        guard let host = win.contentView else { return }

        let corners: CACornerMask = floatingAboveDock
            ? [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            : [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        let container = NSView(frame: host.bounds)
        container.autoresizingMask = [.width, .height]
        container.wantsLayer = true
        container.layer?.cornerRadius = ClipboardDrawerGeometry.outerRadius
        container.layer?.cornerCurve = .continuous
        container.layer?.maskedCorners = corners
        container.layer?.masksToBounds = true
        host.addSubview(container)

        let glass = GlassSurfaceView(
            role: .floatingPanel,
            cornerRadius: ClipboardDrawerGeometry.outerRadius,
            maskedCorners: corners
        )
        glass.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(glass)
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: container.topAnchor),
            glass.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: container.trailingAnchor)
        ])

        let glassContent = glass.contentContainer

        let topBorder = SoftSeparatorView(axis: .horizontal)
        topBorder.translatesAutoresizingMaskIntoConstraints = false
        glassContent.addSubview(topBorder)

        // Header Bar
        let icon = NSImageView(image: NSImage(systemSymbolName: "doc.on.clipboard.fill", accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = .controlAccentColor
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 16).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 16).isActive = true

        titleLabel.stringValue = L("剪贴板历史", "Clipboard History")
        titleLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .semibold)
        titleLabel.textColor = .labelColor

        countLabel.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        countLabel.textColor = .secondaryLabelColor
        countLabel.lineBreakMode = .byTruncatingTail
        countLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        searchField.placeholderString = L("搜索标题 / 内容 / 标签 / OCR… (⌘F)", "Search title / history / tags / OCR… (⌘F)")
        searchField.delegate = self
        searchField.target = self
        searchField.action = #selector(searchChanged)
        searchField.widthAnchor.constraint(equalToConstant: 220).isActive = true

        // Native Liquid Glass Segmented Category Slider (borderShape = 1, role = 1 on macOS 26/27)
        let filterItems: [(title: String, symbol: String?)] = [
            (L("全部", "All"), "tray.full"),
            (L("文本", "Text"), "doc.plaintext"),
            (L("图片", "Image"), "photo"),
            (L("文件", "File"), "folder"),
            (L("链接", "Link"), "link"),
            (L("颜色", "Color"), "paintpalette"),
            (L("收藏", "Favorites"), "star.fill")
        ]
        filterCategoryBar.updateItems(filterItems)
        filterCategoryBar.select(index: selectedFilterTag, animated: false)
        filterCategoryBar.onSelect = { [weak self] idx in
            guard let self, self.filterTagOrder.indices.contains(idx) else { return }
            self.selectFilterTag(self.filterTagOrder[idx])
        }

        appFilterButton.target = self
        appFilterButton.action = #selector(appFilterClicked(_:))
        appFilterButton.toolTip = L("按来源应用筛选", "Filter by Source App")

        pinDrawerButton.target = self
        pinDrawerButton.action = #selector(togglePinDrawerClicked)
        pinDrawerButton.toolTip = L("固定抽屉（点击外部或截屏时不自动隐藏）", "Keep drawer open when clicking outside or taking screenshots")
        syncPinDrawerButton()

        settingsButton.target = self
        settingsButton.action = #selector(settingsClicked)

        let clusterStack = NSStackView(views: [appFilterButton, pinDrawerButton, settingsButton])
        clusterStack.orientation = .horizontal
        clusterStack.alignment = .centerY
        clusterStack.spacing = 6
        clusterStack.translatesAutoresizingMaskIntoConstraints = false
        headerActionGlassCluster.contentContainer.addSubview(clusterStack)
        NSLayoutConstraint.activate([
            clusterStack.topAnchor.constraint(equalTo: headerActionGlassCluster.contentContainer.topAnchor),
            clusterStack.bottomAnchor.constraint(equalTo: headerActionGlassCluster.contentContainer.bottomAnchor),
            clusterStack.leadingAnchor.constraint(equalTo: headerActionGlassCluster.contentContainer.leadingAnchor),
            clusterStack.trailingAnchor.constraint(equalTo: headerActionGlassCluster.contentContainer.trailingAnchor)
        ])

        closeButton.isBordered = false
        closeButton.bezelStyle = .inline
        closeButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: L("关闭", "Close"))
        closeButton.imagePosition = .imageOnly
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.target = self
        closeButton.action = #selector(closeClicked)
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.widthAnchor.constraint(equalToConstant: 20).isActive = true
        closeButton.heightAnchor.constraint(equalToConstant: 20).isActive = true

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let topRow = NSStackView(views: [
            icon, titleLabel, countLabel, searchField, filterCategoryBar, spacer, headerActionGlassCluster, closeButton
        ])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 8
        topRow.translatesAutoresizingMaskIntoConstraints = false
        glassContent.addSubview(topRow)

        // CollectionView
        let layout = NSCollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.itemSize = NSSize(width: Self.cardWidth, height: Self.cardHeight)
        layout.minimumInteritemSpacing = 8
        layout.minimumLineSpacing = 12
        layout.sectionInset = NSEdgeInsets(
            top: 6,
            left: ClipboardDrawerGeometry.collectionHorizontalInset,
            bottom: ClipboardDrawerGeometry.collectionBottomInset,
            right: ClipboardDrawerGeometry.collectionHorizontalInset
        )

        collectionView.collectionViewLayout = layout
        collectionView.backgroundColors = [.clear]
        collectionView.isSelectable = true
        collectionView.allowsMultipleSelection = true
        collectionView.allowsEmptySelection = false
        collectionView.register(ClipboardCardItem.self, forItemWithIdentifier: ClipboardCardItem.reuseID)
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.onKeyEvent = { [weak self] event in
            self?.handleKeyEvent(event) ?? false
        }

        scrollView.documentView = collectionView
        scrollView.drawsBackground = false
        scrollView.hasHorizontalScroller = true
        scrollView.hasVerticalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.wantsLayer = true
        scrollView.contentView.wantsLayer = true
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.onWheelScrollActivity = { [weak self] in
            self?.noteWheelScrollActivity()
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(scrollBoundsDidChange), name: NSView.boundsDidChangeNotification, object: scrollView.contentView
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(scrollViewWillStartLiveScroll), name: NSScrollView.willStartLiveScrollNotification, object: scrollView
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(scrollViewDidEndLiveScroll), name: NSScrollView.didEndLiveScrollNotification, object: scrollView
        )
        glassContent.addSubview(scrollView)

        emptyLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .medium)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.isHidden = true
        glassContent.addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            topBorder.topAnchor.constraint(equalTo: glassContent.topAnchor),
            topBorder.leadingAnchor.constraint(equalTo: glassContent.leadingAnchor),
            topBorder.trailingAnchor.constraint(equalTo: glassContent.trailingAnchor),
            topBorder.heightAnchor.constraint(equalToConstant: 1),

            topRow.topAnchor.constraint(equalTo: glassContent.topAnchor, constant: ClipboardDrawerGeometry.outerInset),
            topRow.leadingAnchor.constraint(equalTo: glassContent.leadingAnchor, constant: ClipboardDrawerGeometry.outerInset),
            topRow.trailingAnchor.constraint(equalTo: glassContent.trailingAnchor, constant: -ClipboardDrawerGeometry.outerInset),

            scrollView.topAnchor.constraint(equalTo: topRow.bottomAnchor, constant: 10),
            scrollView.leadingAnchor.constraint(equalTo: glassContent.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: glassContent.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: glassContent.bottomAnchor, constant: -ClipboardDrawerGeometry.scrollViewBottomInset),

            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor)
        ])

        self.panel = win
        self.glassBackdrop = glass
        self.contentContainer = container
        self.isBuilt = true
    }

    private func scheduleBackingRelease() {
        backingReleaseTask?.cancel()
        backingReleaseTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(12)) } catch { return }
            guard let self else { return }
            self.releaseBackingIfHidden()
        }
    }

    private func releaseBackingIfHidden() {
        guard !targetVisible else { return }
        items.removeAll(keepingCapacity: false)
        collectionView.reloadData()
        ClipboardImageThumbnailCache.clear()
        ClipboardHeaderColorCache.shared.clear()
        database.releaseMemory()

        // 卸载全屏宽 NSPanel 释放 ~15MB WindowServer IOSurface 缓冲，保留轻量 contentContainer 供下次毫秒级重挂
        contentContainer?.removeFromSuperview()
        panel?.delegate = nil
        panel?.contentView = nil
        panel?.close()
        panel = nil
    }

    private func preferredScreen() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) }
            ?? NSScreen.main
            ?? NSScreen.screens.first!
    }

    // MARK: - Data & Pagination

    private func currentFilterParams() -> (kind: ClipboardContentKind?, pinnedOnly: Bool) {
        switch selectedFilterTag {
        case 1: return (.text, false)
        case 2: return (.image, false)
        case 3: return (.file, false)
        case 4: return (.link, false)
        case 5: return (.color, false)
        case 6: return (nil, true)
        default: return (nil, false)
        }
    }

    private func reloadItems(selectFirst: Bool = false, debounce: Bool = false) {
        reloadGeneration &+= 1
        reloadTask?.cancel()
        let generation = reloadGeneration
        let (kind, pinnedOnly) = currentFilterParams()
        let source = selectedSourceApp
        let query = searchQuery
        // Keep the existing page extent for live history updates so a reader far down the
        // drawer does not jump to the first page on every new clipboard item.
        let replace = selectFirst || isReplacingQuery
        let limit = replace ? Self.pageSize : max(Self.pageSize, items.count)
        isReplacingQuery = replace
        isLoadingPage = true
        let fixture = fixtureDatabase
        reloadTask = Task { [weak self] in
            if debounce {
                do { try await Task.sleep(for: .milliseconds(130)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            let queryStarted = CACurrentMediaTime()
            let page: ClipboardDatabase.DrawerPage
            if let fixture {
                page = await fixture.drawerPageAsync(limit: limit, kind: kind,
                    pinnedOnly: pinnedOnly, sourceAppName: source, search: query)
            } else {
                page = await ClipboardDatabase.sharedDrawerPageAsync(limit: limit, kind: kind,
                    pinnedOnly: pinnedOnly, sourceAppName: source, search: query)
            }
            guard let self, !Task.isCancelled, self.reloadGeneration == generation, self.targetVisible else { return }
            if self.isEditingTitle {
                self.pendingReloadAfterTitleEdit = true
                self.isLoadingPage = false
                self.isReplacingQuery = false
                return
            }
            self.lastPageQueryMS = (CACurrentMediaTime() - queryStarted) * 1000
            let applyStarted = CACurrentMediaTime()
            self.applyDrawerPage(page, selectFirst: replace)
            self.lastPageApplyMS = (CACurrentMediaTime() - applyStarted) * 1000
            if self.firstPageReadyMS == 0 {
                self.firstPageReadyMS = (CACurrentMediaTime() - self.openStartedAt) * 1000
            }
            self.isReplacingQuery = false
            self.isLoadingPage = false
            self.reloadTask = nil
        }
    }

    private func applyDrawerPage(_ page: ClipboardDatabase.DrawerPage, selectFirst: Bool) {
        let previous = items
        let previousSelectedIDs = Set(selectedItems().map(\.eventID))
        let oldOrigin = scrollView.contentView.bounds.origin
        let visibleAnchor = collectionView.visibleItems().min(by: { $0.view.frame.minX < $1.view.frame.minX })
        let anchorIndex = visibleAnchor.flatMap { collectionView.indexPath(for: $0)?.item }
        let anchorID = anchorIndex.flatMap { previous.indices.contains($0) ? previous[$0].eventID : nil }
        let anchorOffset = visibleAnchor.map { $0.view.frame.minX - oldOrigin.x } ?? 0
        let oldIDs = previous.map(\.eventID)
        let newIDs = page.items.map(\.eventID)
        totalMatchingCount = page.total
        items = page.items
        hasMoreItems = items.count < totalMatchingCount
        refreshSourceAppPopup(page.sourceApps)
        updatePasteDestinationLabel()
        emptyLabel.isHidden = !items.isEmpty
        if items.isEmpty {
            if !searchQuery.isEmpty {
                emptyLabel.stringValue = L("没有匹配“\(searchQuery)”的记录", "No items matching “\(searchQuery)”")
            } else if selectedFilterTag == 6 {
                emptyLabel.stringValue = L("暂无收藏条目，点击卡片右上角星标即可收藏", "No favorite items yet. Click the star on any card to favorite it.")
            } else {
                emptyLabel.stringValue = L("暂无剪贴板历史，复制任意文本、图片或文件后将自动记录", "No clipboard history yet. Copy text, images, or files to start.")
            }
        }
        // Stable identity: metadata-only changes reload the changed cards, not the whole
        // collection. Structural changes use AppKit's safe reload and reconstruct the
        // reader's anchor/selection by event ID, not by stale index.
        if !selectFirst && oldIDs == newIDs {
            let changed = Set(items.indices.filter { previous[$0] != items[$0] }.map { IndexPath(item: $0, section: 0) })
            if !changed.isEmpty { collectionView.reloadItems(at: changed) }
        } else {
            collectionView.reloadData()
        }
        guard !items.isEmpty else {
            updateHorizontalScrollEdgeFade()
            return
        }
        if selectFirst {
            scrollView.stopSmoothScroll()
            collectionView.selectionIndexPaths = [IndexPath(item: 0, section: 0)]
            scrollView.contentView.setBoundsOrigin(.zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        } else {
            let restored = Set(items.enumerated().compactMap { idx, item in
                previousSelectedIDs.contains(item.eventID) ? IndexPath(item: idx, section: 0) : nil
            })
            let selection: Set<IndexPath> = restored.isEmpty ? [IndexPath(item: 0, section: 0)] : restored
            if selection != collectionView.selectionIndexPaths { collectionView.selectionIndexPaths = selection }
            if oldIDs != newIDs, oldOrigin.x <= 2 {
                // At the leading edge, follow new history instead of hiding the latest
                // item to keep the previous card visually anchored.
                scrollView.smoothScrollTo(x: 0, animated: false)
            } else if oldIDs != newIDs, let anchorID, let index = items.firstIndex(where: { $0.eventID == anchorID }) {
                collectionView.layoutSubtreeIfNeeded()
                if let frame = collectionView.layoutAttributesForItem(at: IndexPath(item: index, section: 0))?.frame {
                    scrollView.smoothScrollTo(x: frame.minX - anchorOffset, animated: false)
                }
            }
        }
        // The drawer itself animates in. Do not animate individual cards
        // again after a delayed query; their final frames must be interactive.
        updateHorizontalScrollEdgeFade()
    }

    @objc private func scrollViewWillStartLiveScroll() {
        stopWheelScrollIdleTimer()
        setCardsScrolling(true)
    }

    @objc private func scrollViewDidEndLiveScroll() {
        stopWheelScrollIdleTimer()
        setCardsScrolling(false)
    }

    private func noteWheelScrollActivity() {
        setCardsScrolling(true)
        // 使用一次性防抖任务代替 20Hz 轮询定时器，在滚轮停止 140ms 后恢复卡片交互。
        wheelScrollIdleWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.wheelScrollIdleWork = nil
                self.setCardsScrolling(false)
            }
        }
        wheelScrollIdleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: work)
    }

    private func stopWheelScrollIdleTimer() {
        wheelScrollIdleWork?.cancel()
        wheelScrollIdleWork = nil
    }

    private func setCardsScrolling(_ scrolling: Bool) {
        guard isScrollingCards != scrolling else { return }
        isScrollingCards = scrolling
        for visible in collectionView.visibleItems() {
            (visible as? ClipboardCardItem)?.setScrollInteractionSuppressed(scrolling)
        }
    }

    @objc private func scrollBoundsDidChange() {
        updateHorizontalScrollEdgeFade()
        guard targetVisible, hasMoreItems, !isLoadingPage else { return }
        let visibleMaxX = scrollView.contentView.bounds.maxX
        let contentWidth = collectionView.bounds.width
        // Start a single bounded page well before the viewport hits the end.
        // Fast keyboard/wheel scrolling can cross two cards in one callback.
        let viewportWidth = scrollView.contentView.bounds.width
        let lookahead = max(viewportWidth * 2, CGFloat(Self.pageLookaheadCards) * (Self.cardWidth + 12))
        if contentWidth > 0 && (contentWidth - visibleMaxX) < lookahead {
            loadNextPage()
        }
    }

    /// 将渐隐遮罩挂在固定坐标的 scrollView.layer 上并按状态差分更新，避免滑动每帧重建 mask 与触发 clipView 离屏重绘。
    private func updateHorizontalScrollEdgeFade() {
        guard let hostLayer = scrollView.layer, let docView = scrollView.documentView else { return }
        let clipBounds = scrollView.contentView.bounds
        let visibleSpan = clipBounds.width
        let contentSpan = docView.bounds.width
        let leadingOverflow = visibleSpan > 60 && contentSpan > visibleSpan + 2 && clipBounds.minX > 2
        let trailingOverflow = visibleSpan > 60 && contentSpan > visibleSpan + 2 && (contentSpan - clipBounds.maxX) > 2
        let size = scrollView.bounds.size

        if lastEdgeMaskState.leading == leadingOverflow
            && lastEdgeMaskState.trailing == trailingOverflow
            && lastEdgeMaskState.size == size {
            return
        }
        lastEdgeMaskState = (leadingOverflow, trailingOverflow, size)

        guard leadingOverflow || trailingOverflow else {
            if hostLayer.mask != nil { hostLayer.mask = nil }
            return
        }

        let fadeFraction = min(0.12, 28.0 / max(1, size.width))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        scrollEdgeMask.frame = CGRect(origin: .zero, size: size)
        scrollEdgeMask.startPoint = CGPoint(x: 0.0, y: 0.5)
        scrollEdgeMask.endPoint = CGPoint(x: 1.0, y: 0.5)
        let clear = NSColor.black.withAlphaComponent(0.0).cgColor
        let opaque = NSColor.black.cgColor
        scrollEdgeMask.colors = [
            leadingOverflow ? clear : opaque,
            opaque,
            opaque,
            trailingOverflow ? clear : opaque
        ]
        scrollEdgeMask.locations = [
            0.0,
            NSNumber(value: Float(fadeFraction)),
            NSNumber(value: Float(1.0 - fadeFraction)),
            1.0
        ]
        if hostLayer.mask !== scrollEdgeMask {
            hostLayer.mask = scrollEdgeMask
        }
        CATransaction.commit()
    }

    private func loadNextPage() {
        guard hasMoreItems, !isLoadingPage else { return }
        isLoadingPage = true
        let generation = reloadGeneration
        let offset = items.count
        let (kind, pinnedOnly) = currentFilterParams()
        let sourceApp = selectedSourceApp
        let query = searchQuery

        let fixture = fixtureDatabase
        // Share the cancellable generation/handle with replacement queries.
        // A stale page must neither append nor hold up the current search.
        reloadTask = Task { @MainActor [weak self] in
            let queryStarted = CACurrentMediaTime()
            let nextBatch: [ClipboardItem]
            if let fixture {
                nextBatch = await fixture.fetchItemsAsync(limit: Self.pageSize, offset: offset,
                    kind: kind, pinnedOnly: pinnedOnly, sourceAppName: sourceApp, search: query)
            } else {
                nextBatch = await ClipboardDatabase.sharedFetchItemsAsync(limit: Self.pageSize, offset: offset,
                    kind: kind, pinnedOnly: pinnedOnly, sourceAppName: sourceApp, search: query)
            }
            guard let self, !Task.isCancelled, self.targetVisible, self.reloadGeneration == generation else { return }
            self.lastPagingQueryMS = (CACurrentMediaTime() - queryStarted) * 1000
            self.reloadTask = nil
            defer { self.isLoadingPage = false }
            if nextBatch.isEmpty {
                self.hasMoreItems = false
                return
            }
            let applyStarted = CACurrentMediaTime()
            let existingIDs = Set(self.items.map(\.eventID))
            guard nextBatch.allSatisfy({ !existingIDs.contains($0.eventID) }) else {
                // A new event can arrive between the old page and this OFFSET.
                // Re-read the current extent by identity rather than append
                // duplicates (historyDidChange will also reconcile).
                Task { @MainActor [weak self] in
                    guard let self, self.targetVisible, self.reloadGeneration == generation else { return }
                    self.reloadItems(selectFirst: false)
                }
                return
            }
            let startIdx = self.items.count
            self.items.append(contentsOf: nextBatch)
            self.hasMoreItems = self.items.count < self.totalMatchingCount
            let newPaths = Set((startIdx..<self.items.count).map { IndexPath(item: $0, section: 0) })
            self.collectionView.insertItems(at: newPaths)
            self.lastPagingApplyMS = (CACurrentMediaTime() - applyStarted) * 1000
        }
    }

    private func refreshSourceAppPopup(_ apps: [String]) {
        availableSourceApps = apps
        if let current = selectedSourceApp, apps.contains(current) {
            appFilterButton.title = current
            appFilterButton.tone = .accent
        } else {
            selectedSourceApp = nil
            appFilterButton.title = L("全部来源", "All Apps")
            appFilterButton.tone = .subtle
        }
    }

    // MARK: - Actions & Paste

    private func selectedItems() -> [ClipboardItem] {
        let indices = collectionView.selectionIndexPaths.map(\.item).sorted()
        return indices.compactMap { items.indices.contains($0) ? items[$0] : nil }
    }

    private func pasteSelection(asPlainText: Bool = false, copyOnly: Bool = false) {
        var targets = selectedItems()
        if targets.isEmpty, let first = items.first {
            targets = [first]
        }
        guard !targets.isEmpty else { return }
        paste(targets, asPlainText: asPlainText, copyOnly: copyOnly)
    }

    private func paste(_ targets: [ClipboardItem], asPlainText: Bool = false, copyOnly: Bool = false) {
        guard fixtureDatabase == nil, targetVisible, !isReplacingQuery, !targets.isEmpty else { return }
        invalidatePendingPaste()
        suppressNextHistoryReload = true
        let ok = ClipboardMonitorService.shared.writeToPasteboard(targets, asPlainText: asPlainText)
        suppressNextHistoryReload = false
        guard ok else { return }
        let shouldDirectPaste = !copyOnly && AppSettings.shared.clipboardDirectPaste
        let writtenCount = ClipboardMonitorService.shared.lastSelfWriteChangeCount
        let targetApp = previousApp
        let nativeWindow = previousKeyWindow
        let externalWindow = previousExternalWindow
        let targetValid = originalTargetValid
        let generation = pasteGeneration
        let foreground = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let ownPID = NSRunningApplication.current.processIdentifier
        let canRestore = targetValid && targetApp != nil &&
            (foreground == targetApp?.processIdentifier || (foreground == ownPID && NSApp.keyWindow === panel)) &&
            (targetApp?.processIdentifier != ownPID || NSApp.keyWindow === panel || NSApp.keyWindow === nativeWindow)

        dismiss(immediate: shouldDirectPaste) { [weak self, weak nativeWindow] in
            guard let self, shouldDirectPaste, generation == self.pasteGeneration else { return }
            guard PermissionManager.isGranted(.accessibility) else {
                self.reportPasteFallback(writtenCount: writtenCount)
                if !self.hasPromptedAccessibilityForPaste {
                    self.hasPromptedAccessibilityForPaste = true
                    _ = PermissionManager.requestAccessibilityPrompt()
                }
                return
            }
            guard canRestore, let targetApp, !targetApp.isTerminated else {
                self.reportPasteFallback(writtenCount: writtenCount)
                return
            }
            self.beginBoundPaste(app: targetApp, nativeWindow: nativeWindow, externalWindow: externalWindow,
                                 writtenCount: writtenCount, generation: generation)
        }
    }

    private func updatePasteDestinationLabel() {
        let formattedTotal = DisplayFormatters.decimal(totalMatchingCount)
        let count = L("共 \(formattedTotal) 条", "\(formattedTotal) items")
        guard fixtureDatabase == nil, AppSettings.shared.clipboardDirectPaste else {
            countLabel.stringValue = count
            countLabel.toolTip = nil
            return
        }
        let knownWindow = previousApp?.processIdentifier == NSRunningApplication.current.processIdentifier
            ? previousKeyWindow != nil : previousExternalWindow != nil
        guard originalTargetValid, knownWindow, let name = previousApp?.localizedName else {
            countLabel.stringValue = count + " · " + L("仅复制", "Copy only")
            countLabel.toolTip = L("未确认原粘贴目标，将仅复制", "Original paste destination not verified; copy only")
            return
        }
        let shortName = String(name.prefix(16)) + (name.count > 16 ? "…" : "")
        countLabel.stringValue = count + " · → " + shortName
        countLabel.toolTip = L("自动粘贴目标：\(name)", "Direct paste destination: \(name)")
    }

    private func focusedAXWindow(pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    @objc private func pasteTargetAppDidActivate(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        let pid = app.processIdentifier
        let own = NSRunningApplication.current.processIdentifier
        if targetVisible && pid != previousApp?.processIdentifier && pid != own {
            originalTargetValid = false
            updatePasteDestinationLabel()
        }
        if let expected = pendingPastePID {
            if pid == expected { pendingPasteSawTarget = true }
            else if pendingPasteSawTarget || pid != own {
                invalidatePendingPaste(report: true)
            }
        }
    }

    private var pendingWrittenCount: Int?
    private func invalidatePendingPaste(report: Bool = false) {
        let oldCount = pendingWrittenCount
        pasteGeneration &+= 1
        pendingPastePID = nil
        pendingWrittenCount = nil
        pendingPasteSawTarget = false
        if let monitor = pendingPasteGlobalMonitor { NSEvent.removeMonitor(monitor); pendingPasteGlobalMonitor = nil }
        if let monitor = pendingPasteLocalMonitor { NSEvent.removeMonitor(monitor); pendingPasteLocalMonitor = nil }
        if report, let oldCount { reportPasteFallback(writtenCount: oldCount) }
    }

    private func reportPasteFallback(writtenCount: Int) {
        let feedback = ClipboardDirectPastePolicy.fallbackFeedback(clipboardMatches: NSPasteboard.general.changeCount == writtenCount)
        DynamicIslandHUD.shared.showStatus(symbol: feedback.symbol, title: feedback.title,
                                           detail: feedback.detail, accentColor: .systemOrange)
    }

    private func beginBoundPaste(app: NSRunningApplication, nativeWindow: NSWindow?, externalWindow: AXUIElement?,
                                 writtenCount: Int, generation: Int) {
        let pid = app.processIdentifier
        let ownPID = NSRunningApplication.current.processIdentifier
        let isNative = pid == ownPID
        let foreground = NSWorkspace.shared.frontmostApplication?.processIdentifier
        guard generation == pasteGeneration, NSPasteboard.general.changeCount == writtenCount,
              foreground == pid || foreground == ownPID,
              isNative ? (nativeWindow?.isVisible == true) : externalWindow != nil else {
            reportPasteFallback(writtenCount: writtenCount); return
        }
        pendingPastePID = pid
        pendingWrittenCount = writtenCount
        pendingPasteSawTarget = foreground == pid
        let eventMask: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        pendingPasteGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: eventMask) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.pasteGeneration == generation else { return }
                self.invalidatePendingPaste(report: true)
            }
        }
        pendingPasteLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: eventMask) { [weak self] event in
            if let self, self.pasteGeneration == generation { self.invalidatePendingPaste(report: true) }
            return event
        }
        if isNative {
            nativeWindow?.makeKeyAndOrderFront(nil)
        } else if foreground != pid {
            // At most once, as part of the original explicit paste. Never reactivate
            // after waiting or after another user interaction.
            app.activate(options: [.activateIgnoringOtherApps])
        }
        let deadline = CACurrentMediaTime() + 0.24
        waitForBoundPaste(app: app, nativeWindow: nativeWindow, externalWindow: externalWindow,
                          writtenCount: writtenCount, generation: generation, deadline: deadline)
    }

    private func waitForBoundPaste(app: NSRunningApplication, nativeWindow: NSWindow?, externalWindow: AXUIElement?,
                                   writtenCount: Int, generation: Int, deadline: Double) {
        guard generation == pasteGeneration else { return }
        let pid = app.processIdentifier
        let ownPID = NSRunningApplication.current.processIdentifier
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let isFront = front == pid
        if isFront { pendingPasteSawTarget = true }
        let intentMatches = isFront || (!pendingPasteSawTarget && front == ownPID)
        var windowMatches = false
        if isFront {
            if pid == ownPID {
                windowMatches = nativeWindow != nil && NSApp.keyWindow === nativeWindow && nativeWindow?.isVisible == true
            } else if let externalWindow, let focused = focusedAXWindow(pid: pid) {
                windowMatches = CFEqual(externalWindow, focused)
            }
        }
        // AX may block briefly; sample the clipboard, target and time *after* it returns.
        let decision = ClipboardDirectPastePolicy.decide(generationMatches: generation == pasteGeneration,
            clipboardMatches: NSPasteboard.general.changeCount == writtenCount,
            targetExists: !app.isTerminated, intentMatches: intentMatches,
            isFrontmost: isFront && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
            windowMatches: windowMatches, timedOut: CACurrentMediaTime() >= deadline)
        switch decision {
        case .deliver:
            invalidatePendingPaste()
            // No delayed/global key events: send both to this exact process only.
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                  NSPasteboard.general.changeCount == writtenCount, !app.isTerminated,
                  pid != ownPID || (nativeWindow != nil && NSApp.keyWindow === nativeWindow) else {
                reportPasteFallback(writtenCount: writtenCount); return
            }
            if !ClipboardMonitorService.postCommandV(to: pid) { reportPasteFallback(writtenCount: writtenCount) }
        case .cancel:
            invalidatePendingPaste(report: true)
        case .wait:
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self, weak nativeWindow] in
                self?.waitForBoundPaste(app: app, nativeWindow: nativeWindow, externalWindow: externalWindow,
                                        writtenCount: writtenCount, generation: generation, deadline: deadline)
            }
        }
    }

    // MARK: - Reuse Finder X Built-in FilePreviewController (Spacebar Preview)

    private func toggleQuickPreview(for item: ClipboardItem? = nil) {
        guard fixtureDatabase == nil, targetVisible, !isReplacingQuery else { return }
        guard let target = item ?? selectedItems().first else { return }
        let urls = previewURLs(for: target)
        guard !urls.isEmpty else { return }
        let targetEventID = target.eventID
        let sourceFrameProvider: () -> NSRect? = { [weak self] in
            guard let self, let panel = self.panel, panel.isVisible else { return nil }
            let ip: IndexPath?
            if let idx = self.items.firstIndex(where: { $0.eventID == targetEventID }) {
                ip = IndexPath(item: idx, section: 0)
            } else {
                ip = self.collectionView.selectionIndexPaths.first
            }
            guard let ip, let cardView = self.collectionView.item(at: ip)?.view else { return nil }
            let rectInWindow = cardView.convert(cardView.bounds, to: nil)
            return panel.convertToScreen(rectInWindow)
        }
        // Activate Finder X briefly so QLPreviewPanel / CodePreviewPanel takes focus cleanly above the drawer
        NSApp.activate(ignoringOtherApps: true)
        FilePreviewController.shared.toggle(urls, relativeTo: panel, sourceFrameProvider: sourceFrameProvider)
    }

    private func previewURLs(for item: ClipboardItem) -> [URL] {
        switch item.kind {
        case .file:
            let existing = item.resolvedFileURLs().filter { FileManager.default.fileExists(atPath: $0.path) }
            if !existing.isEmpty { return existing }
            return writeTempPreviewFile(for: item, text: item.resolvedFileURLs().map(\.path).joined(separator: "\n"), ext: "txt")
        case .image:
            if let path = item.filePath, FileManager.default.fileExists(atPath: path) {
                return [URL(fileURLWithPath: path)]
            }
            if let data = item.resolvedData() {
                return writeTempPreviewData(for: item, data: data, ext: "png")
            }
            return []
        case .richText:
            if item.storageKind == .file, let path = item.filePath, FileManager.default.fileExists(atPath: path) {
                return [URL(fileURLWithPath: path)]
            }
            if let data = item.resolvedData(), item.pasteboardType == .rtf {
                return writeTempPreviewData(for: item, data: data, ext: "rtf")
            }
            return writeTempPreviewFile(for: item, text: item.resolvedPlainText(), ext: "txt")
        case .text, .link, .color:
            let text = item.resolvedPlainText()
            let ext = detectPreviewExtension(for: text)
            return writeTempPreviewFile(for: item, text: text, ext: ext)
        }
    }

    private func detectPreviewExtension(for text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if (trimmed.hasPrefix("{") && trimmed.hasSuffix("}")) || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]")),
           let data = trimmed.data(using: .utf8),
           (try? JSONSerialization.jsonObject(with: data)) != nil {
            return "json"
        }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("<!doctype html") || lower.hasPrefix("<html") {
            return "html"
        }
        if trimmed.hasPrefix("# ") || trimmed.hasPrefix("## ") || trimmed.contains("\n```") {
            return "md"
        }
        return "txt"
    }

    private func writeTempPreviewFile(for item: ClipboardItem, text: String, ext: String) -> [URL] {
        guard let data = text.data(using: .utf8) else { return [] }
        return writeTempPreviewData(for: item, data: data, ext: ext)
    }

    private func writeTempPreviewData(for item: ClipboardItem, data: Data, ext: String) -> [URL] {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("FinderXClipboardPreview", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safeTitle = item.displayTitle
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        let fileURL = dir.appendingPathComponent("\(safeTitle)-\(item.contentID.prefix(8)).\(ext)")
        do {
            try data.write(to: fileURL, options: .atomic)
            return [fileURL]
        } catch {
            return []
        }
    }

    // MARK: - Keyboard Handling

    private func handleKeyEvent(_ event: NSEvent) -> Bool {
        guard targetVisible else { return true }
        if transitionShield != nil { settleOpeningTransition() }
        // 原地编辑标题时将按键完全交给输入框及输入法，避免误触发粘贴/删除/预览/关闭抽屉
        if isEditingTitle {
            return false
        }

        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let keyCode = event.keyCode
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        // Escape: clear search or dismiss drawer
        if keyCode == 53 {
            if !searchQuery.isEmpty {
                searchQuery = ""
                searchField.stringValue = ""
                reloadItems(selectFirst: true)
                return true
            }
            dismiss()
            return true
        }

        // Cmd+F: focus search field
        if flags == .command && chars == "f" {
            panel?.makeFirstResponder(searchField)
            return true
        }

        // While a new query is pending, text input remains native but stale cards cannot
        // be pasted, deleted, or previewed by keyboard.
        if isReplacingQuery {
            let editingSearch = (panel?.firstResponder as? NSTextView)?.delegate === searchField
            if editingSearch && ![36, 76, 125].contains(keyCode) { return false }
            return true
        }

        // Quick paste modifier + 1...9
        let quickFlag = AppSettings.shared.clipboardQuickPasteModifier.eventFlag
        if flags == quickFlag, let digit = Int(chars), (1...9).contains(digit) {
            let idx = digit - 1
            if items.indices.contains(idx) {
                paste([items[idx]], asPlainText: false, copyOnly: false)
                return true
            }
        }

        // If typing in search field, let Enter jump to paste first item
        let isEditingSearch = (panel?.firstResponder as? NSTextView)?.delegate === searchField
        if isEditingSearch {
            if keyCode == 36 || keyCode == 76 { // Return
                pasteSelection(asPlainText: flags.contains(.shift), copyOnly: false)
                return true
            }
            if keyCode == 125 { // Down arrow -> move focus to cards
                panel?.makeFirstResponder(collectionView)
                return true
            }
            return false
        }

        // Navigation & actions when cards focused
        switch keyCode {
        case 48: // Tab / Shift-Tab -> cycle Liquid Glass category filter
            let step = flags.contains(.shift) ? -1 : 1
            let count = filterTagOrder.count
            let nextIdx = (selectedFilterTag + step + count) % count
            filterCategoryBar.select(index: nextIdx, animated: true)
            selectFilterTag(filterTagOrder[nextIdx])
            return true
        case 123: // Left arrow
            moveSelection(delta: -1, animated: !event.isARepeat)
            return true
        case 124: // Right arrow
            moveSelection(delta: 1, animated: !event.isARepeat)
            return true
        case 36, 76: // Return / Enter
            pasteSelection(asPlainText: flags.contains(.shift), copyOnly: false)
            return true
        case 49: // Spacebar -> reuse Finder X built-in FilePreviewController
            if flags.isEmpty {
                toggleQuickPreview()
                return true
            }
        case 51, 117: // Delete / Forward delete
            deleteSelectedItems()
            return true
        default:
            break
        }

        if flags == .command && chars == "c" {
            pasteSelection(asPlainText: false, copyOnly: true)
            return true
        }
        if flags == .command && chars == "e" {
            if let first = selectedItems().first {
                beginEditingTitle(for: first)
            }
            return true
        }
        if flags == .command && chars == "p" {
            if let first = selectedItems().first {
                database.togglePinAsync(eventID: first.eventID) { [weak self] _ in
                    self?.reloadItems(selectFirst: false)
                }
            }
            return true
        }
        return false
    }

    private func moveSelection(delta: Int, animated: Bool = true) {
        guard !items.isEmpty else { return }
        let sortedSelected = collectionView.selectionIndexPaths.map(\.item).sorted()
        let current = (delta > 0 ? sortedSelected.last : sortedSelected.first) ?? 0
        if delta > 0 && hasMoreItems && current >= items.count - Self.pageLookaheadCards {
            loadNextPage()
        }
        let next = max(0, min(items.count - 1, current + delta))
        let ip = IndexPath(item: next, section: 0)
        guard next != current || collectionView.selectionIndexPaths.isEmpty else { return }
        collectionView.selectionIndexPaths = [ip]
        scrollItemIntoView(at: next, animated: animated)
    }

    private func scrollItemIntoView(at index: Int, animated: Bool) {
        // Flow layout is a fixed, single horizontal row. A keyboard repeat
        // must not force a full layout merely to locate the next card.
        let ip = IndexPath(item: index, section: 0)
        let margin: CGFloat = ClipboardDrawerGeometry.collectionHorizontalInset
        let itemFrame: NSRect
        if let attrs = collectionView.layoutAttributesForItem(at: ip), attrs.frame.width > 0 {
            itemFrame = attrs.frame
        } else {
            let spacing: CGFloat = (collectionView.collectionViewLayout as? NSCollectionViewFlowLayout)?.minimumLineSpacing ?? 12
            let x = margin + CGFloat(index) * (Self.cardWidth + spacing)
            itemFrame = NSRect(x: x, y: 6, width: Self.cardWidth, height: Self.cardHeight)
        }

        let clipView = scrollView.contentView
        let visibleRect = clipView.bounds
        let docWidth = max(collectionView.bounds.width, itemFrame.maxX + margin)
        let maxX = max(0, docWidth - visibleRect.width)

        let targetX: CGFloat
        if itemFrame.minX - margin < visibleRect.minX {
            targetX = max(0, itemFrame.minX - margin)
        } else if itemFrame.maxX + margin > visibleRect.maxX {
            targetX = min(maxX, itemFrame.maxX + margin - visibleRect.width)
        } else {
            return
        }

        scrollView.smoothScrollTo(x: targetX, animated: animated)
    }

    private func deleteSelectedItems() {
        let targets = selectedItems()
        guard !targets.isEmpty else { return }
        database.deleteEventsAsync(eventIDs: targets.map(\.eventID)) { [weak self] in
            self?.reloadItems(selectFirst: true)
        }
    }

    private func buildContextMenu(for item: ClipboardItem) -> NSMenu {
        let menu = NSMenu()

        let previewItem = NSMenuItem(title: L("快速预览 (空格)", "Quick Preview (Space)"), action: #selector(ctxPreview(_:)), keyEquivalent: "")
        previewItem.target = self
        previewItem.representedObject = item
        menu.addItem(previewItem)
        menu.addItem(.separator())

        let pasteItem = NSMenuItem(title: L("粘贴 (↩)", "Paste (↩)"), action: #selector(ctxPaste(_:)), keyEquivalent: "")
        pasteItem.target = self
        pasteItem.representedObject = item
        menu.addItem(pasteItem)

        let plainItem = NSMenuItem(title: L("粘贴为纯文本 (⇧↩)", "Paste as Plain Text (⇧↩)"), action: #selector(ctxPastePlain(_:)), keyEquivalent: "")
        plainItem.target = self
        plainItem.representedObject = item
        menu.addItem(plainItem)

        let copyItem = NSMenuItem(title: L("仅复制到剪贴板 (⌘C)", "Copy to Clipboard Only (⌘C)"), action: #selector(ctxCopyOnly(_:)), keyEquivalent: "")
        copyItem.target = self
        copyItem.representedObject = item
        menu.addItem(copyItem)

        if item.kind == .image, let ocr = item.ocrText, !ocr.isEmpty {
            let ocrItem = NSMenuItem(title: L("复制识别文字 (OCR)", "Copy OCR Text"), action: #selector(ctxCopyOCR(_:)), keyEquivalent: "")
            ocrItem.target = self
            ocrItem.representedObject = ocr
            menu.addItem(ocrItem)
        }

        if item.kind == .file, let firstURL = item.resolvedFileURLs().first {
            let revealItem = NSMenuItem(title: L("在 Finder X 中定位", "Reveal in Finder X"), action: #selector(ctxRevealInFinderX(_:)), keyEquivalent: "")
            revealItem.target = self
            revealItem.representedObject = firstURL
            menu.addItem(revealItem)
        }

        menu.addItem(.separator())

        let renameTitle = item.hasCustomTitle
            ? L("修改标题 (⌘E)", "Edit Title (⌘E)")
            : L("添加标题 / 备注 (⌘E)", "Add Title / Note (⌘E)")
        let renameItem = NSMenuItem(title: renameTitle, action: #selector(ctxEditTitle(_:)), keyEquivalent: "")
        renameItem.target = self
        renameItem.representedObject = item
        menu.addItem(renameItem)

        let pinTitle = item.isPinned ? L("取消收藏 (⌘P)", "Remove Favorite (⌘P)") : L("收藏此条目 (⌘P)", "Add to Favorites (⌘P)")
        let pinItem = NSMenuItem(title: pinTitle, action: #selector(ctxTogglePin(_:)), keyEquivalent: "")
        pinItem.target = self
        pinItem.representedObject = item
        menu.addItem(pinItem)

        let delItem = NSMenuItem(title: L("删除 (⌫)", "Delete (⌫)"), action: #selector(ctxDelete(_:)), keyEquivalent: "")
        delItem.target = self
        delItem.representedObject = item
        menu.addItem(delItem)

        return menu
    }

    @objc private func ctxPreview(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? ClipboardItem else { return }
        toggleQuickPreview(for: item)
    }

    @objc private func ctxPaste(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? ClipboardItem else { return }
        paste([item], asPlainText: false, copyOnly: false)
    }

    @objc private func ctxPastePlain(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? ClipboardItem else { return }
        paste([item], asPlainText: true, copyOnly: false)
    }

    @objc private func ctxCopyOnly(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? ClipboardItem else { return }
        paste([item], asPlainText: false, copyOnly: true)
    }

    @objc private func ctxCopyOCR(_ sender: NSMenuItem) {
        guard fixtureDatabase == nil, let text = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        dismiss()
    }

    @objc private func ctxRevealInFinderX(_ sender: NSMenuItem) {
        guard fixtureDatabase == nil, let url = sender.representedObject as? URL else { return }
        dismiss { [weak self] in
            self?.onRevealFileInFinderX?(url.deletingLastPathComponent(), [url])
        }
    }

    @objc private func ctxEditTitle(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? ClipboardItem else { return }
        // 等右键菜单完全收起后再将焦点切入原地输入框
        DispatchQueue.main.async { [weak self] in
            self?.beginEditingTitle(for: item)
        }
    }

    private func beginEditingTitle(for item: ClipboardItem) {
        commitActiveTitleEditingIfNeeded()
        guard let idx = items.firstIndex(where: { $0.eventID == item.eventID }) else { return }
        let ip = IndexPath(item: idx, section: 0)
        collectionView.selectionIndexPaths = [ip]
        scrollItemIntoView(at: idx, animated: false)
        collectionView.layoutSubtreeIfNeeded()
        panel?.makeKey()
        if let cell = collectionView.item(at: ip) as? ClipboardCardItem {
            editingTitleEventID = item.eventID
            cell.beginTitleEditing()
        }
    }

    private func commitActiveTitleEditingIfNeeded() {
        guard isEditingTitle else { return }
        for visible in collectionView.visibleItems() {
            if let card = visible as? ClipboardCardItem, card.isEditingTitle {
                card.finishTitleEditing(commit: true)
                return
            }
        }
        editingTitleEventID = nil
    }

    private func commitCustomTitle(for eventID: String, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !searchQuery.isEmpty {
            pendingReloadAfterTitleEdit = true
            database.updateCustomTitleAsync(eventID: eventID, title: trimmed)
            return
        }
        // 主线程先乐观更新卡片显示，再异步落盘避免阻塞交互。
        if let idx = items.firstIndex(where: { $0.eventID == eventID }) {
            items[idx].customTitle = trimmed
            let ip = IndexPath(item: idx, section: 0)
            if let cell = collectionView.item(at: ip) as? ClipboardCardItem {
                cell.configure(with: items[idx], index: idx, quickModifier: AppSettings.shared.clipboardQuickPasteModifier)
            }
        }
        database.updateCustomTitleAsync(eventID: eventID, title: trimmed)
    }

    @objc private func ctxTogglePin(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? ClipboardItem else { return }
        database.togglePinAsync(eventID: item.eventID) { [weak self] _ in
            self?.reloadItems(selectFirst: false)
        }
    }

    @objc private func ctxDelete(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? ClipboardItem else { return }
        database.deleteEventsAsync(eventIDs: [item.eventID]) { [weak self] in
            self?.reloadItems(selectFirst: true)
        }
    }

    // MARK: - Header Controls

    private func selectFilterTag(_ tag: Int) {
        guard selectedFilterTag != tag else { return }
        selectedFilterTag = tag
        reloadItems(selectFirst: true)
    }

    @objc private func appFilterClicked(_ sender: NSButton) {
        var menuItems: [GlassMorphMenuItem] = [
            .sectionHeader(L("来源应用", "Source App")),
            .action(
                title: L("全部来源", "All Apps"),
                symbol: "square.grid.2x2",
                isSelected: selectedSourceApp == nil
            ) { [weak self] in
                self?.selectedSourceApp = nil
                self?.reloadItems(selectFirst: true)
                FinderHaptics.tap()
            }
        ]
        if !availableSourceApps.isEmpty {
            menuItems.append(.separator())
            for app in availableSourceApps {
                menuItems.append(.action(
                    title: app,
                    symbol: "app",
                    isSelected: selectedSourceApp == app
                ) { [weak self] in
                    self?.selectedSourceApp = app
                    self?.reloadItems(selectFirst: true)
                    FinderHaptics.tap()
                })
            }
        }
        let menu = GlassMorphMenu.present(items: menuItems, from: sender, preferredWidth: 236, alignment: .trailing)
        guard let menu else { return }
        let (kind, pinnedOnly) = currentFilterParams()
        let search = searchQuery
        let apps = availableSourceApps
        let fixture = fixtureDatabase
        Task { @MainActor [weak menu] in
            let counts: ClipboardDatabase.SourceFilterCounts?
            if let fixture {
                counts = await fixture.sourceFilterCountsAsync(kind: kind, pinnedOnly: pinnedOnly, search: search)
            } else {
                counts = await ClipboardDatabase.sharedSourceFilterCountsAsync(kind: kind, pinnedOnly: pinnedOnly, search: search)
            }
            guard let menu, let counts else { return }
            func label(_ count: Int) -> String {
                L("\(count) 条", count == 1 ? "1 item" : "\(count) items")
            }
            var hints: [Int: String] = [0: label(counts.total)]
            for (index, app) in apps.enumerated() {
                hints[index + 1] = label(counts.bySource[app] ?? 0)
            }
            menu.updateTrailingHints(hints)
        }
    }

    @objc private func searchChanged() {
        guard searchQuery != searchField.stringValue else { return }
        searchQuery = searchField.stringValue
        reloadItems(selectFirst: true, debounce: true)
    }

    @objc private func togglePinDrawerClicked() {
        isDrawerPinned.toggle()
        if fixtureDatabase == nil { AppStorage.clipboardDrawerPinned = isDrawerPinned }
        syncPinDrawerButton()
    }

    private func syncPinDrawerButton() {
        pinDrawerButton.title = isDrawerPinned ? L("已固定", "Pinned") : L("固定", "Pin")
        pinDrawerButton.setSymbol(isDrawerPinned ? "pin.fill" : "pin")
        pinDrawerButton.tone = isDrawerPinned ? .accent : .subtle
    }

    @objc private func settingsClicked() {
        guard fixtureDatabase == nil else { return }
        dismiss {
            SettingsWindowController.shared.showClipboardSettings()
        }
    }

    @objc private func closeClicked() {
        dismiss()
    }

    @objc private func historyDidChange() {
        guard targetVisible, !suppressNextHistoryReload else { return }
        if isEditingTitle {
            pendingReloadAfterTitleEdit = true
            return
        }
        reloadItems(selectFirst: false, debounce: isReplacingQuery)
    }

    @objc private func settingsDidChange(_ note: Notification) {
        guard note.affectsSettingsDomain(.clipboard, .appearance, .language, .typography) else { return }
        glassBackdrop?.applyCurrentSettings()
        panel?.sharingType = AppSettings.shared.clipboardShowDuringScreenShare ? .readOnly : .none
        if targetVisible {
            updatePasteDestinationLabel()
            collectionView.reloadData()
        }
    }

    // MARK: - Outside Click Dismiss

    private func shouldDismissForClick(at screenPoint: NSPoint, eventWindow: NSWindow?) -> Bool {
        guard targetVisible, !isDrawerPinned, let panel = self.panel else { return false }
        // Do not auto-dismiss while macOS native screenshot UI is active
        if !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.screencaptureui").isEmpty {
            return false
        }
        if let win = eventWindow {
            if win === panel { return false }
            if win.parent === panel || win.sheetParent === panel { return false }
            // Do not dismiss when interacting with context menus or pop-up menus
            if win.level == .popUpMenu || win.level == .mainMenu { return false }
        }
        if panel.frame.contains(screenPoint) { return false }
        // Do not dismiss when interacting with Finder X's preview window
        for win in NSApp.windows where win.isVisible && FilePreviewController.shared.isPreviewWindow(win, openedFrom: panel) {
            if win.frame.contains(screenPoint) { return false }
        }
        if QLPreviewPanel.sharedPreviewPanelExists(),
           let ql = QLPreviewPanel.shared(),
           ql.isVisible,
           ql.frame.contains(screenPoint) {
            return false
        }
        return true
    }

    private func installOutsideClickMonitor() {
        removeOutsideClickMonitor()
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let pt = NSEvent.mouseLocation
                if self.shouldDismissForClick(at: pt, eventWindow: nil) {
                    self.lastOutsideDismissTime = CACurrentMediaTime()
                    self.dismiss()
                }
            }
        }
        localOutsideClickMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            guard let self else { return event }
            let pt = NSEvent.mouseLocation
            if self.shouldDismissForClick(at: pt, eventWindow: event.window) {
                self.lastOutsideDismissTime = CACurrentMediaTime()
                self.dismiss()
            }
            return event
        }
    }

    private func removeOutsideClickMonitor() {
        if let m = outsideClickMonitor {
            NSEvent.removeMonitor(m)
            outsideClickMonitor = nil
        }
        if let m = localOutsideClickMonitor {
            NSEvent.removeMonitor(m)
            localOutsideClickMonitor = nil
        }
    }

    // MARK: - NSCollectionViewDataSource

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        items.count
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let cell = collectionView.makeItem(withIdentifier: ClipboardCardItem.reuseID, for: indexPath) as! ClipboardCardItem
        let item = items[indexPath.item]
        cell.setScrollInteractionSuppressed(isScrollingCards)
        cell.configure(with: item, index: indexPath.item, quickModifier: AppSettings.shared.clipboardQuickPasteModifier)
        cell.onDoubleClick = { [weak self] in
            self?.paste([item], asPlainText: false, copyOnly: false)
        }
        cell.onTogglePin = { [weak self] in
            guard let self, self.targetVisible, !self.isReplacingQuery else { return }
            self.database.togglePinAsync(eventID: item.eventID) { [weak self] _ in
                self?.reloadItems(selectFirst: false)
            }
        }
        cell.onPastePlain = { [weak self] in
            if item.kind == .file || item.kind == .image {
                self?.paste([item], asPlainText: false, copyOnly: true)
            } else {
                self?.paste([item], asPlainText: true, copyOnly: false)
            }
        }
        cell.onCopyOCR = { [weak self] in
            guard let self, self.fixtureDatabase == nil, self.targetVisible, !self.isReplacingQuery else { return }
            guard let ocr = item.ocrText, !ocr.isEmpty else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(ocr, forType: .string)
            self.dismiss()
        }
        cell.onPreview = { [weak self] in
            self?.toggleQuickPreview(for: item)
        }
        cell.onContextMenu = { [weak self] _ in
            guard let self, self.targetVisible, !self.isReplacingQuery else { return nil }
            return self.buildContextMenu(for: item)
        }
        cell.onCommitCustomTitle = { [weak self] newTitle in
            self?.commitCustomTitle(for: item.eventID, title: newTitle)
        }
        cell.onTitleEditingChanged = { [weak self] editing in
            guard let self else { return }
            if editing {
                self.editingTitleEventID = item.eventID
            } else if self.editingTitleEventID == item.eventID {
                self.editingTitleEventID = nil
                if self.targetVisible {
                    self.panel?.makeFirstResponder(self.collectionView)
                }
                if self.pendingReloadAfterTitleEdit {
                    self.pendingReloadAfterTitleEdit = false
                    self.reloadItems(selectFirst: false)
                }
            }
        }
        return cell
    }
}


#if DEBUG
/// Read-only geometry from the exact production cell, used by isolated
/// fixture tests. No clipboard access, input posting or settings writes.
@MainActor
struct ClipboardCardVisualState {
    let view: NSView
    let cardSize: CGSize
    let bodyFrame: CGRect
    let footerFrame: CGRect
    let kindFrame: CGRect
    let detailFrame: CGRect
    let shortcutFrame: CGRect
    let actionsFrame: CGRect
    let visibleBodyFrames: [CGRect]
    let actionsVisible: Bool
    let footerAlpha: CGFloat
    let kindColor: NSColor
    let detailColor: NSColor
    let shortcutColor: NSColor
    let text: String
    let textVisible: Bool
    let detail: String
    let textCellSize: CGSize
    let wraps: Bool
    let truncatesLastVisibleLine: Bool
}

extension ClipboardCardItem {
    fileprivate func visualState() -> ClipboardCardVisualState {
        view.layoutSubtreeIfNeeded()
        func rect(_ child: NSView) -> CGRect { child.convert(child.bounds, to: view) }
        let cell = textBodyLabel.cell
        var kindColor = NSColor.labelColor
        var detailColor = NSColor.labelColor
        var shortcutColor = NSColor.labelColor
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            kindColor = kindPill.textColor?.usingColorSpace(.sRGB) ?? .labelColor
            detailColor = footerLabel.textColor?.usingColorSpace(.sRGB) ?? .labelColor
            shortcutColor = shortcutPill.textColor?.usingColorSpace(.sRGB) ?? .labelColor
        }
        return ClipboardCardVisualState(view: view, cardSize: view.bounds.size,
            bodyFrame: rect(bodyContainer), footerFrame: rect(footerRow),
            kindFrame: rect(kindPill), detailFrame: rect(footerLabel),
            shortcutFrame: rect(shortcutPill), actionsFrame: rect(quickActionPill),
            visibleBodyFrames: bodyContainer.subviews.filter { !$0.isHidden }.map(rect),
            actionsVisible: isQuickBarVisible && !quickActionPill.isHidden,
            footerAlpha: footerRow.alphaValue, kindColor: kindColor, detailColor: detailColor,
            shortcutColor: shortcutColor, text: textBodyLabel.stringValue,
            textVisible: !textBodyLabel.isHidden, detail: footerLabel.stringValue,
            textCellSize: cell?.cellSize(forBounds: textBodyLabel.bounds) ?? .zero,
            wraps: cell?.wraps == true,
            truncatesLastVisibleLine: cell?.truncatesLastVisibleLine == true)
    }
}

/// A real card mounted without requiring a live database or screen window.
@MainActor
final class ClipboardCardVisualFixture {
    private let card: ClipboardCardItem
    fileprivate init(size: CGSize, item: ClipboardItem) {
        card = ClipboardCardItem()
        card.view.frame = CGRect(origin: .zero, size: size)
        card.configure(with: item, index: 0, quickModifier: .command)
    }
    var view: NSView { card.view }
    var state: ClipboardCardVisualState { card.visualState() }
    func configure(_ item: ClipboardItem) {
        card.prepareForReuse()
        card.configure(with: item, index: 0, quickModifier: .command)
    }
    func setSelected(_ selected: Bool) {
        card.settleVisualFixtureSelection(selected)
    }
}

extension ClipboardCardItem {
    fileprivate func settleVisualFixtureSelection(_ selected: Bool) {
        isSelected = selected
        // Drive the same selection layout without waiting for animations on
        // an unpresented card; the drawer test exercises the animated path.
        updateQuickActionBarVisibility(animated: false)
        view.layoutSubtreeIfNeeded()
    }
}

extension ClipboardDrawerController {
    static func makeCardVisualFixture(item: ClipboardItem) -> ClipboardCardVisualFixture {
        ClipboardCardVisualFixture(size: NSSize(width: cardWidth, height: cardHeight), item: item)
    }

    func visualFixtureCard(at index: Int) -> ClipboardCardVisualState? {
        precondition(fixtureDatabase != nil)
        panel?.contentView?.layoutSubtreeIfNeeded()
        return (collectionView.item(at: IndexPath(item: index, section: 0)) as? ClipboardCardItem)?.visualState()
    }

    struct PerformanceFixtureState {
        let total: Int
        let loaded: Int
        let selectedIndex: Int?
        let query: String
        let loading: Bool
        let windowVisible: Bool
        let transitionActive: Bool
        let scrollX: CGFloat
        let maxScrollX: CGFloat
        let liveCells: Int
        let openSetupMS: Double
        let openBuildMS: Double
        let openPresentationMS: Double
        let queryMS: Double
        let applyMS: Double
        let firstPageReadyMS: Double
        let transitionReadyMS: Double
        let pagingQueryMS: Double
        let pagingApplyMS: Double
    }

    static func makePerformanceFixture(database: ClipboardDatabase) -> ClipboardDrawerController {
        let temp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        let allowedPrefix = temp.appendingPathComponent("FinderXClipboardExpandedFixture-").path
        let location = database.storageDirectory.resolvingSymlinksInPath().path
        precondition(location.hasPrefix(allowedPrefix), "Only a temporary synthetic clipboard database is allowed")
        return ClipboardDrawerController(fixtureDatabase: database)
    }

    var performanceState: PerformanceFixtureState {
        precondition(fixtureDatabase != nil)
        return PerformanceFixtureState(total: totalMatchingCount, loaded: items.count,
            selectedIndex: collectionView.selectionIndexPaths.first?.item,
            query: searchQuery, loading: isLoadingPage,
            windowVisible: panel?.isVisible == true, transitionActive: transitionShield != nil,
            scrollX: scrollView.contentView.bounds.minX,
            maxScrollX: max(0,(scrollView.documentView?.bounds.width ?? 0)-scrollView.contentView.bounds.width),
            liveCells: collectionView.visibleItems().count, openSetupMS: lastOpenSetupMS,
            openBuildMS: lastOpenBuildMS, openPresentationMS: lastOpenPresentationMS,
            queryMS: lastPageQueryMS, applyMS: lastPageApplyMS, firstPageReadyMS: firstPageReadyMS,
            transitionReadyMS: transitionReadyMS, pagingQueryMS: lastPagingQueryMS,
            pagingApplyMS: lastPagingApplyMS)
    }

    var performanceHostView: NSView? {
        precondition(fixtureDatabase != nil)
        return panel?.contentView
    }

    var visibleSelectedEventForBenchmark: String? {
        precondition(fixtureDatabase != nil)
        guard let path = collectionView.selectionIndexPaths.first, items.indices.contains(path.item),
              let card = collectionView.item(at: path),
              collectionView.visibleRect.contains(CGPoint(x: card.view.frame.midX, y: card.view.frame.midY)) else { return nil }
        return items[path.item].eventID
    }

    func performanceSearch(_ query: String) {
        precondition(fixtureDatabase != nil)
        searchField.stringValue = query
        searchChanged()
    }

    // Direct local event dispatch exercises the production wheel path
    // without posting anything to WindowServer or the user's applications.
    @discardableResult
    func performanceWheel(_ delta: Int32) -> Bool {
        precondition(fixtureDatabase != nil)
        guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                              wheel1: delta, wheel2: 0, wheel3: 0), let event = NSEvent(cgEvent: cg) else { return false }
        scrollView.scrollWheel(with: event)
        return true
    }

    func performanceScrollToEnd() {
        precondition(fixtureDatabase != nil)
        collectionView.layoutSubtreeIfNeeded()
        scrollView.smoothScrollTo(x: performanceState.maxScrollX, animated: true)
    }

    /// Enter the real lookahead zone without actually exhausting the old page.
    func performanceApproachPageBoundary() {
        precondition(fixtureDatabase != nil)
        collectionView.layoutSubtreeIfNeeded()
        scrollView.smoothScrollTo(x: max(0, performanceState.maxScrollX - 1200), animated: false)
    }

    var performanceLoadedEventIDs: [String] {
        precondition(fixtureDatabase != nil)
        return items.map(\.eventID)
    }

    func performanceKey(_ key: UInt16, modifiers: NSEvent.ModifierFlags = [], chars: String = "", repeated: Bool = false) {
        precondition(fixtureDatabase != nil)
        // Only navigation, search focus, and Escape are permitted in this
        // fixture; no copy/paste/edit/delete keys or physical input.
        precondition([48,53,123,124,125].contains(key) || (key == 3 && modifiers == .command))
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
             timestamp: CACurrentMediaTime(), windowNumber: panel?.windowNumber ?? 0,
             context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: repeated, keyCode: key) else { return }
        collectionView.keyDown(with: event)
    }

    func performanceDispose() {
        precondition(fixtureDatabase != nil)
        dismiss(immediate: true)
        backingReleaseTask?.cancel()
        backingReleaseTask = nil
        releaseBackingIfHidden()
    }
}
#endif

import AppKit
import QuartzCore
import Vision

// MARK: - Readable Native Liquid Glass HUD Surface

/// The HUD can be over any application, not just Finder X content. Keep a
/// neutral foreground on the exact shared Dock glass; foreground contrast
/// is resolved on the glyphs, never by painting over the optical surface.
struct DynamicIslandHUDPalette {
    let dark: Bool
    let solid: Bool

    private var surface: LiquidGlassTokens.DockActivitySurface {
        .init(dark: dark, solid: solid)
    }
    // Foreground ink shares the same neutral color language as Dock.
    // The panel background itself is the common native glass, not a
    // separately painted pearl/slate scrim.
    var ink: NSColor { surface.primary }

    var contrastEdge: NSColor { dark ? .black : .white }
    var meterTrack: NSColor { ink.withAlphaComponent(solid ? 0.34 : 0.27) }
    // Hardware HUDs are light-on-glass in both appearances, unlike
    // text on the subordinate Dock activity inset. Keep the semantic ink
    // only when the user explicitly requests the accessibility solid style.
    var systemMeterInk: NSColor { solid ? ink : .white }
    var systemMeterEdge: NSColor { solid ? contrastEdge : .black }
    var meterEdgeOpacity: Float { solid ? 0.85 : 0.70 }

    func meterSegment(fraction: Double, muted: Bool) -> NSColor {
        let value = muted ? 0 : max(0, min(1, fraction))
        let base: CGFloat = solid ? 0.34 : 0.27
        return systemMeterInk.withAlphaComponent(base + (1 - base) * CGFloat(value))
    }

    func accent(_ color: NSColor) -> NSColor {
        surface.readable(color, minimum: 3.5)
    }

    @MainActor
    static func systemMeter(for view: NSView) -> Self {
        Self(dark: view.isDarkAppearance,
             solid: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
                || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast)
    }

    static func dynamicAccent(_ color: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            var value = color
            // Resolve semantic system colors against the appearance of this
            // capsule, rather than whichever app happens to be frontmost.
            appearance.performAsCurrentDrawingAppearance {
                value = Self(dark: dark, solid: false).accent(color)
            }
            return value
        }
    }
}

@MainActor
private final class SystemMeterGlyphView: NSImageView {
    func refreshMeterAppearance() {
        let palette = DynamicIslandHUDPalette.systemMeter(for: self)
        let tint = palette.systemMeterInk
        if contentTintColor != tint { contentTintColor = tint }
        if !wantsLayer { wantsLayer = true }
        if let layer, layer.shadowColor != palette.systemMeterEdge.cgColor
            || layer.shadowOpacity != palette.meterEdgeOpacity {
            // A small neutral shadow supports the white glyph on bright
            // wallpaper without adding a dark background or white outline.
            layer.shadowColor = palette.systemMeterEdge.cgColor
            layer.shadowOffset = .zero
            layer.shadowRadius = 0.8
            layer.shadowOpacity = palette.meterEdgeOpacity
            layer.masksToBounds = false
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshMeterAppearance()
    }
}

@MainActor
final class ReadableLiquidGlassCapsuleView: NSView {
    let contentContainer = NSView()
    private let dockSurface: FloatingGlassPillView
    private var readableControls: Bool
    private let specularRimLayer = CAGradientLayer()
    private let specularRimMask = CAShapeLayer()
    private var currentCornerRadius: CGFloat

    init(cornerRadius: CGFloat = 22, readableControls: Bool = false) {
        self.readableControls = readableControls
        self.currentCornerRadius = cornerRadius
        // 与 SpatialDockBarView 同源的单层原生液态玻璃外框，严禁叠加第二层 NSVisualEffectView。
        dockSurface = FloatingGlassPillView(cornerRadius: cornerRadius, systemDockMaterial: true)
        dockSurface.glassView.prefersReadableRegularStyle = readableControls
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        dockSurface.glassView.usesPhysicalPixelOutline = true
        dockSurface.layer?.allowsEdgeAntialiasing = true
        dockSurface.glassView.layer?.allowsEdgeAntialiasing = true
        dockSurface.translatesAutoresizingMaskIntoConstraints = false
        addSubview(dockSurface)
        contentContainer.wantsLayer = true
        contentContainer.layer?.masksToBounds = false
        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentContainer, positioned: .above, relativeTo: dockSurface)

        // 顶部偏亮、底部柔和的 1px 镜面液态玻璃折射外描边（挂在 dockSurface.layer，不增加 subviews）。
        specularRimLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
        specularRimLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        specularRimMask.fillColor = nil
        specularRimMask.strokeColor = NSColor.white.cgColor
        specularRimLayer.mask = specularRimMask
        dockSurface.layer?.addSublayer(specularRimLayer)
        updateSpecularRimColors()

        NSLayoutConstraint.activate([
            dockSurface.topAnchor.constraint(equalTo: topAnchor),
            dockSurface.bottomAnchor.constraint(equalTo: bottomAnchor),
            dockSurface.leadingAnchor.constraint(equalTo: leadingAnchor),
            dockSurface.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentContainer.topAnchor.constraint(equalTo: topAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: bottomAnchor),
            contentContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }

    #if DEBUG
    var testCornerRadius: CGFloat { currentCornerRadius }
    var testNativeStyle: Int? { dockSurface.glassView.nativeGlassStyleForTesting }
    var testUsesDockGlass: Bool { dockSurface.glassView.usesSystemDockMaterialForTesting
        && dockSurface.glassView.resolvedMaterial == .liquidGlass && dockSurface.glassView.resolvedClarity == 1 && !dockSurface.isHidden }
    var testForegroundSeparateFromNativeGlass: Bool { subviews.count == 2 && contentContainer.superview === self }
    #endif

    /// Text and interactive HUD content uses the native readable regular
    /// Liquid Glass so lettering stays crisp over mixed light/dark windows;
    /// hardware meters keep the exact clear Dock lens their white ink was
    /// designed for. Still a single native glass layer either way.
    func setReadableControls(_ enabled: Bool) {
        guard readableControls != enabled else { return }
        readableControls = enabled
        dockSurface.glassView.prefersReadableRegularStyle = enabled
        dockSurface.glassView.applyCurrentSettings()
    }

    func setCornerRadius(_ radius: CGFloat) {
        currentCornerRadius = radius
        dockSurface.setCornerRadius(radius)
        layoutSpecularRim()
    }

    override func layout() {
        super.layout()
        layoutSpecularRim()
    }

    private func layoutSpecularRim() {
        guard !dockSurface.isHidden, bounds.width > 4, bounds.height > 4 else {
            specularRimLayer.isHidden = true
            return
        }
        specularRimLayer.isHidden = false
        let scale = max(1, window?.backingScaleFactor ?? 2)
        let lineWidth = 1.0 / scale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        specularRimLayer.frame = bounds
        let inset = lineWidth * 0.5
        let rect = bounds.insetBy(dx: inset, dy: inset)
        let r = min(currentCornerRadius, min(rect.width, rect.height) * 0.5)
        specularRimMask.frame = bounds
        specularRimMask.lineWidth = lineWidth
        specularRimMask.path = CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
        CATransaction.commit()
    }

    private func updateSpecularRimColors() {
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = isDarkAppearance
            if reduceTransparency {
                specularRimLayer.colors = [
                    NSColor.separatorColor.cgColor,
                    NSColor.separatorColor.cgColor
                ]
            } else if dark {
                specularRimLayer.colors = [
                    NSColor.white.withAlphaComponent(0.32).cgColor,
                    NSColor.white.withAlphaComponent(0.10).cgColor,
                    NSColor.white.withAlphaComponent(0.18).cgColor
                ]
            } else {
                specularRimLayer.colors = [
                    NSColor.white.withAlphaComponent(0.82).cgColor,
                    NSColor.white.withAlphaComponent(0.28).cgColor,
                    NSColor.black.withAlphaComponent(0.08).cgColor
                ]
            }
        }
    }

    // The camera aperture is physically black. Its expanded content shares
    // that same black silhouette rather than a second optical surface.
    func setIslandContentOnly(_ enabled: Bool) {
        guard dockSurface.isHidden != enabled else { return }
        dockSurface.isHidden = enabled
        specularRimLayer.isHidden = enabled
        appearance = enabled ? NSAppearance(named: .darkAqua) : nil
    }

    func refreshAppearance() {
        if !dockSurface.isHidden {
            dockSurface.glassView.applyCurrentSettings()
            updateSpecularRimColors()
            layoutSpecularRim()
        }
        updateInkEdges(in: contentContainer)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateSpecularRimColors()
        updateInkEdges(in: contentContainer)
    }

    private func updateInkEdges(in view: NSView) {
        guard !view.isHidden else { return }
        if let meterGlyph = view as? SystemMeterGlyphView {
            meterGlyph.refreshMeterAppearance()
        } else if let meter = view as? SegmentedLiquidMeterView {
            meter.refreshMeterAppearance()
        } else if view is NSTextField || view is NSImageView {
            // Text, button labels and content icons render at native
            // sharpness. A contrast halo around glyphs reads as blur and a
            // cheap outline, so it is never applied here; only the hardware
            // meter glyph/segments above keep their own subtle edge.
            if let layer = view.layer, layer.shadowOpacity != 0 {
                layer.shadowOpacity = 0
            }
        }
        for child in view.subviews { updateInkEdges(in: child) }
    }
}

// MARK: - 16-Segment Native macOS Liquid Glass Meter Bar

@MainActor
final class SegmentedLiquidMeterView: NSView {
    private let segmentCount: Int
    private var segmentLayers: [CALayer] = []
    private var currentLevel: Double = -1
    private var currentIsMuted: Bool = false
    private var lastLayoutSize: CGSize = .zero
    private var lastPalette: (dark: Bool, solid: Bool)?

    init(segmentCount: Int = 16) {
        self.segmentCount = max(4, segmentCount)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        for _ in 0..<self.segmentCount {
            let seg = CALayer()
            seg.cornerRadius = 2.5
            seg.cornerCurve = .continuous
            layer?.addSublayer(seg)
            segmentLayers.append(seg)
        }
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        layoutSegments()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors(animated: false)
    }

    func refreshMeterAppearance() {
        let palette = DynamicIslandHUDPalette.systemMeter(for: self)
        guard lastPalette?.dark != palette.dark || lastPalette?.solid != palette.solid else { return }
        applyColors(animated: false)
    }

    func update(level: Double, isMuted: Bool, animated: Bool) {
        let clamped = max(0.0, min(1.0, level))
        guard abs(clamped - currentLevel) > 0.001 || isMuted != currentIsMuted else { return }
        currentLevel = clamped
        currentIsMuted = isMuted
        applyColors(animated: animated)
    }

    private func layoutSegments() {
        let totalW = bounds.width
        let h = bounds.height
        guard totalW > 0, h > 0, bounds.size != lastLayoutSize else { return }
        lastLayoutSize = bounds.size
        let spacing: CGFloat = 3.0
        let segW = max(2, (totalW - spacing * CGFloat(segmentCount - 1)) / CGFloat(segmentCount))
        let radius = min(2.5, h * 0.5)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, seg) in segmentLayers.enumerated() {
            let x = CGFloat(i) * (segW + spacing)
            seg.frame = CGRect(x: x, y: 0, width: segW, height: h)
            seg.cornerRadius = radius
        }
        CATransaction.commit()
    }

    private func applyColors(animated: Bool) {
        let effectiveLevel = currentIsMuted ? 0.0 : max(0.0, currentLevel)
        let exactFilled = effectiveLevel * Double(segmentCount)

        CATransaction.begin()
        if animated && !FinderMotion.shouldReduceMotion {
            CATransaction.setAnimationDuration(0.11)
            CATransaction.setAnimationTimingFunction(FinderMotion.Timing.easeOut)
        } else {
            CATransaction.setDisableActions(true)
        }

        let palette = DynamicIslandHUDPalette.systemMeter(for: self)
        lastPalette = (palette.dark, palette.solid)
        for (i, seg) in segmentLayers.enumerated() {
            let fillFraction = max(0.0, min(1.0, exactFilled - Double(i)))
            seg.backgroundColor = palette.meterSegment(fraction: fillFraction, muted: currentIsMuted).cgColor
            // Delicate opposite-tone edge only on the ink, not an extra
            // glass fill. Filled/empty levels retain their contrast on both
            // dark and bright scenes, without flattening the shared glass.
            seg.borderWidth = 1 / max(1, window?.backingScaleFactor ?? 2)
            seg.borderColor = palette.systemMeterEdge.withAlphaComponent((palette.solid ? 0.24 : 0.10) + (palette.solid ? 0.64 : 0.58) * CGFloat(fillFraction)).cgColor
            seg.shadowOpacity = 0
        }
        CATransaction.commit()
    }
    #if DEBUG
    var testSegmentColors: [NSColor] {
        segmentLayers.compactMap { $0.backgroundColor.flatMap(NSColor.init(cgColor:)) }
    }
    var testSegmentFrames: [CGRect] { segmentLayers.map(\.frame) }
    #endif

}

// MARK: - Interactive Transfer Progress Capsule View

@MainActor
private final class DynamicIslandProgressView: NSView {
    var onToggleExpand: (() -> Void)?
    var onOpenTransfers: (() -> Void)?
    var onCancel: (() -> Void)?
    var onHoverChanged: ((Bool) -> Void)?

    private let headerTapArea = NSView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private let chevronView = NSImageView()
    private let trackView = NSView()
    private let fillView = NSView()
    private var fillWidthConstraint: NSLayoutConstraint!
    private var collapsedBottomConstraint: NSLayoutConstraint!
    private var expandedBottomConstraint: NSLayoutConstraint!

    private let expandedSection = NSView()
    private let separator = NSView()
    private let expandedHintLabel = NSTextField(labelWithString: "")
    private let openTransfersButton = NSButton()
    private let cancelButton = NSButton()
    private let collapseButton = NSButton()

    private var lastSymbol: String = ""
    private var lastAccent: NSColor?
    private var lastFillWidth: CGFloat = -1
    private var isExpanded = false
    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setupUI()
    }

    required init?(coder: NSCoder) { nil }

    private func setupUI() {
        headerTapArea.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headerTapArea)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        headerTapArea.addSubview(iconView)

        titleLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerTapArea.addSubview(titleLabel)

        detailLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        detailLabel.textColor = LiquidGlassTokens.readableSecondaryText
        detailLabel.alignment = .right
        detailLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        detailLabel.setContentHuggingPriority(.required, for: .horizontal)
        detailLabel.translatesAutoresizingMaskIntoConstraints = false
        headerTapArea.addSubview(detailLabel)

        let chevCfg = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        chevronView.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(chevCfg)
        chevronView.contentTintColor = .tertiaryLabelColor
        chevronView.translatesAutoresizingMaskIntoConstraints = false
        headerTapArea.addSubview(chevronView)

        trackView.wantsLayer = true
        trackView.layer?.cornerRadius = 2.25
        trackView.translatesAutoresizingMaskIntoConstraints = false
        headerTapArea.addSubview(trackView)

        fillView.wantsLayer = true
        fillView.layer?.cornerRadius = 2.25
        fillView.translatesAutoresizingMaskIntoConstraints = false
        trackView.addSubview(fillView)

        fillWidthConstraint = fillView.widthAnchor.constraint(equalToConstant: 24)

        expandedSection.translatesAutoresizingMaskIntoConstraints = false
        expandedSection.isHidden = true
        expandedSection.alphaValue = 0
        addSubview(expandedSection)

        separator.wantsLayer = true
        separator.translatesAutoresizingMaskIntoConstraints = false
        expandedSection.addSubview(separator)

        expandedHintLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        expandedHintLabel.textColor = LiquidGlassTokens.readableSecondaryText
        expandedHintLabel.lineBreakMode = .byTruncatingMiddle
        expandedHintLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        expandedHintLabel.translatesAutoresizingMaskIntoConstraints = false
        expandedSection.addSubview(expandedHintLabel)

        configureActionButton(
            openTransfersButton,
            title: L("传输窗口", "Transfers"),
            symbol: "arrow.up.right.square",
            accent: true,
            action: #selector(openTransfersClicked)
        )
        configureActionButton(
            cancelButton,
            title: L("取消", "Cancel"),
            symbol: "xmark",
            accent: false,
            action: #selector(cancelClicked)
        )
        cancelButton.isHidden = true
        configureActionButton(
            collapseButton,
            title: L("收起", "Collapse"),
            symbol: "chevron.up",
            accent: false,
            action: #selector(collapseClicked)
        )

        let buttonRow = NSStackView(views: [expandedHintLabel, openTransfersButton, cancelButton, collapseButton])
        buttonRow.orientation = .horizontal
        buttonRow.alignment = .centerY
        buttonRow.spacing = 6
        buttonRow.translatesAutoresizingMaskIntoConstraints = false
        expandedSection.addSubview(buttonRow)

        NSLayoutConstraint.activate([
            headerTapArea.topAnchor.constraint(equalTo: topAnchor),
            headerTapArea.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerTapArea.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerTapArea.heightAnchor.constraint(equalToConstant: 46),

            iconView.leadingAnchor.constraint(equalTo: headerTapArea.leadingAnchor, constant: 15),
            iconView.centerYAnchor.constraint(equalTo: headerTapArea.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 18),
            iconView.heightAnchor.constraint(equalToConstant: 18),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            titleLabel.topAnchor.constraint(equalTo: headerTapArea.topAnchor, constant: 9),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: detailLabel.leadingAnchor, constant: -8),

            detailLabel.trailingAnchor.constraint(equalTo: chevronView.leadingAnchor, constant: -6),
            detailLabel.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),

            chevronView.trailingAnchor.constraint(equalTo: headerTapArea.trailingAnchor, constant: -14),
            chevronView.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            chevronView.widthAnchor.constraint(equalToConstant: 11),
            chevronView.heightAnchor.constraint(equalToConstant: 11),

            trackView.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            trackView.trailingAnchor.constraint(equalTo: headerTapArea.trailingAnchor, constant: -15),
            trackView.bottomAnchor.constraint(equalTo: headerTapArea.bottomAnchor, constant: -10),
            trackView.heightAnchor.constraint(equalToConstant: 4.5),

            fillView.leadingAnchor.constraint(equalTo: trackView.leadingAnchor),
            fillView.topAnchor.constraint(equalTo: trackView.topAnchor),
            fillView.bottomAnchor.constraint(equalTo: trackView.bottomAnchor),
            fillWidthConstraint,

            expandedSection.topAnchor.constraint(equalTo: headerTapArea.bottomAnchor),
            expandedSection.leadingAnchor.constraint(equalTo: leadingAnchor),
            expandedSection.trailingAnchor.constraint(equalTo: trailingAnchor),

            separator.topAnchor.constraint(equalTo: expandedSection.topAnchor, constant: 2),
            separator.leadingAnchor.constraint(equalTo: expandedSection.leadingAnchor, constant: 15),
            separator.trailingAnchor.constraint(equalTo: expandedSection.trailingAnchor, constant: -15),
            separator.heightAnchor.constraint(equalToConstant: 0.75),

            buttonRow.topAnchor.constraint(equalTo: separator.bottomAnchor, constant: 10),
            buttonRow.leadingAnchor.constraint(equalTo: expandedSection.leadingAnchor, constant: 15),
            buttonRow.trailingAnchor.constraint(equalTo: expandedSection.trailingAnchor, constant: -15),
            buttonRow.bottomAnchor.constraint(lessThanOrEqualTo: expandedSection.bottomAnchor, constant: -10)
        ])
        collapsedBottomConstraint = headerTapArea.bottomAnchor.constraint(equalTo: bottomAnchor)
        expandedBottomConstraint = expandedSection.bottomAnchor.constraint(equalTo: bottomAnchor)
        collapsedBottomConstraint.isActive = true
        expandedBottomConstraint.isActive = false

        updateColors()
    }

    private func configureActionButton(_ button: NSButton, title: String, symbol: String, accent: Bool, action: Selector) {
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.cornerRadius = 11
        button.layer?.cornerCurve = .continuous
        button.title = " \(title) "
        let symCfg = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
            .withSymbolConfiguration(symCfg)
        button.imagePosition = .imageLeading
        button.imageHugsTitle = true
        button.font = .systemFont(ofSize: 11, weight: .semibold)
        button.contentTintColor = accent ? .controlAccentColor : .secondaryLabelColor
        button.target = self
        button.action = action
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.heightAnchor.constraint(equalToConstant: 24).isActive = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance
            let palette = DynamicIslandHUDPalette(dark: isDark, solid: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
            trackView.layer?.backgroundColor = palette.meterTrack.cgColor
            separator.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.12 : 0.10).cgColor
            openTransfersButton.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.22 : 0.14).cgColor
            cancelButton.layer?.backgroundColor = NSColor.systemRed.withAlphaComponent(isDark ? 0.20 : 0.12).cgColor
            cancelButton.contentTintColor = .systemRed
            collapseButton.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.10 : 0.07).cgColor
            if let accent = lastAccent {
                let readable = DynamicIslandHUDPalette.dynamicAccent(accent)
                iconView.contentTintColor = readable
                fillView.layer?.backgroundColor = readable.cgColor
            }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        chevronView.contentTintColor = .labelColor
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        chevronView.contentTintColor = .tertiaryLabelColor
        onHoverChanged?(false)
    }

    override func mouseUp(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        // Clicking the header area (or anywhere in compact mode) toggles inline details.
        if !isExpanded || headerTapArea.frame.contains(local) {
            FinderHaptics.tap()
            onToggleExpand?()
        } else {
            super.mouseUp(with: event)
        }
    }

    func update(
        symbol: String,
        title: String,
        detail: String,
        fraction: Double?,
        accent: NSColor,
        expanded: Bool,
        animated: Bool,
        canCancel: Bool = false,
        islandContent: Bool = false
    ) {
        if lastSymbol != symbol {
            lastSymbol = symbol
            let iconCfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
            iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
                .withSymbolConfiguration(iconCfg)
        }
        if lastAccent != accent {
            lastAccent = accent
            let readable = DynamicIslandHUDPalette.dynamicAccent(accent)
            iconView.contentTintColor = readable
            effectiveAppearance.performAsCurrentDrawingAppearance {
                fillView.layer?.backgroundColor = readable.cgColor
            }
        }
        if titleLabel.stringValue != title { titleLabel.stringValue = title }
        let progressSummary = fraction.flatMap {
            $0.isFinite ? "\(Int((min(1,max(0,$0))*100).rounded()))%" : nil
        }
        let displayedDetail = islandContent && expanded ? (progressSummary ?? "") : detail
        if detailLabel.stringValue != displayedDetail { detailLabel.stringValue = displayedDetail }
        let hintText = detail.isEmpty ? L("正在传输…", "Transferring…") : detail
        if expandedHintLabel.stringValue != hintText { expandedHintLabel.stringValue = hintText }
        expandedHintLabel.isHidden = islandContent && expanded && !displayedDetail.isEmpty && hintText == displayedDetail
        cancelButton.isHidden = !canCancel

        let trackWidth: CGFloat = expanded ? 290 : 258
        let clamped = fraction.map { max(0.0, min(1.0, $0)) }
        let targetFillWidth: CGFloat = clamped.map { max(6, CGFloat($0) * trackWidth) } ?? (trackWidth * 0.32)

        if abs(targetFillWidth - lastFillWidth) > 0.5 {
            lastFillWidth = targetFillWidth
            if animated && !FinderMotion.shouldReduceMotion {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.16
                    ctx.timingFunction = FinderMotion.Timing.easeOutExpo
                    fillWidthConstraint.animator().constant = targetFillWidth
                }
            } else {
                fillWidthConstraint.constant = targetFillWidth
            }
        }

        if isExpanded != expanded {
            isExpanded = expanded
            if expanded {
                collapsedBottomConstraint.isActive = false
                expandedBottomConstraint.isActive = true
            } else {
                expandedBottomConstraint.isActive = false
                collapsedBottomConstraint.isActive = true
            }
            let chevCfg = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
            chevronView.image = NSImage(
                systemSymbolName: expanded ? "chevron.up" : "chevron.down",
                accessibilityDescription: nil
            )?.withSymbolConfiguration(chevCfg)
            if expanded {
                expandedSection.isHidden = false
                if animated && !FinderMotion.shouldReduceMotion {
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = FinderMotion.Duration.quick
                        ctx.timingFunction = FinderMotion.Timing.easeOut
                        expandedSection.animator().alphaValue = 1
                    }
                } else {
                    expandedSection.alphaValue = 1
                }
            } else {
                if animated && !FinderMotion.shouldReduceMotion {
                    NSAnimationContext.runAnimationGroup({ ctx in
                        ctx.duration = FinderMotion.Duration.fast
                        ctx.timingFunction = FinderMotion.Timing.easeIn
                        expandedSection.animator().alphaValue = 0
                    }, completionHandler: { [weak self] in
                        Task { @MainActor in
                            guard let self, !self.isExpanded else { return }
                            self.expandedSection.isHidden = true
                        }
                    })
                } else {
                    expandedSection.alphaValue = 0
                    expandedSection.isHidden = true
                }
            }
        }
    }

    @objc private func openTransfersClicked() {
        FinderHaptics.tap()
        onOpenTransfers?()
    }

    @objc private func cancelClicked() {
        FinderHaptics.tap()
        onCancel?()
    }

    @objc private func collapseClicked() {
        FinderHaptics.tap()
        onToggleExpand?()
    }
}

// MARK: - Hover-Expandable Media Micro-Control Capsule View

@MainActor
private final class DynamicIslandMediaView: NSView {
    var onHoverChanged: ((Bool) -> Void)?
    var onCommand: ((SpatialMediaCommand) -> Void)?
    var onOpenApp: (() -> Void)?

    private let headerTapArea = NSView()
    private let artworkView = NSImageView()
    private let eqContainer = NSView()
    private var eqBars: [NSView] = []
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let stateIcon = NSImageView()
    private let chevronView = NSImageView()

    private let expandedSection = NSView()
    private let separator = NSView()
    private let timelineRow = NSView()
    private let elapsedLabel = NSTextField(labelWithString: "0:00")
    private let durationLabel = NSTextField(labelWithString: "0:00")
    private let seekTrack = NSView()
    private let seekFill = NSView()
    private var seekFillWidthConstraint: NSLayoutConstraint!
    private var timelineHeightConstraint: NSLayoutConstraint!
    private var collapsedBottomConstraint: NSLayoutConstraint!
    private var expandedBottomConstraint: NSLayoutConstraint!
    private var timelineUpdateTimer: Timer?

    private let prevButton = NSButton()
    private let playPauseButton = NSButton()
    private let nextButton = NSButton()
    private let openAppButton = NSButton()

    private var trackingAreaRef: NSTrackingArea?
    private var currentTrack: SpatialMediaTrack?
    private var lastArtworkHash: Int?
    private var isExpanded = false
    private var isPlayingEq = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setupUI()
    }

    required init?(coder: NSCoder) { nil }

    private func setupUI() {
        headerTapArea.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headerTapArea)

        artworkView.wantsLayer = true
        artworkView.layer?.cornerRadius = 6
        artworkView.layer?.cornerCurve = .continuous
        artworkView.layer?.masksToBounds = true
        artworkView.imageScaling = .scaleProportionallyUpOrDown
        artworkView.isHidden = true
        artworkView.translatesAutoresizingMaskIntoConstraints = false
        headerTapArea.addSubview(artworkView)

        eqContainer.translatesAutoresizingMaskIntoConstraints = false
        headerTapArea.addSubview(eqContainer)

        let barHeights: [CGFloat] = [8, 14, 10]
        for idx in 0..<3 {
            let bar = NSView()
            bar.wantsLayer = true
            bar.layer?.cornerRadius = 1.5
            bar.translatesAutoresizingMaskIntoConstraints = false
            eqContainer.addSubview(bar)
            NSLayoutConstraint.activate([
                bar.leadingAnchor.constraint(equalTo: eqContainer.leadingAnchor, constant: CGFloat(idx) * 5.5),
                bar.bottomAnchor.constraint(equalTo: eqContainer.bottomAnchor),
                bar.widthAnchor.constraint(equalToConstant: 3),
                bar.heightAnchor.constraint(equalToConstant: barHeights[idx])
            ])
            eqBars.append(bar)
        }

        titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        subtitleLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        subtitleLabel.textColor = LiquidGlassTokens.readableSecondaryText
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let textStack = NSStackView(views: [titleLabel, subtitleLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1
        textStack.translatesAutoresizingMaskIntoConstraints = false
        headerTapArea.addSubview(textStack)

        stateIcon.translatesAutoresizingMaskIntoConstraints = false
        headerTapArea.addSubview(stateIcon)

        let chevCfg = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        chevronView.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(chevCfg)
        chevronView.contentTintColor = .tertiaryLabelColor
        chevronView.translatesAutoresizingMaskIntoConstraints = false
        headerTapArea.addSubview(chevronView)

        expandedSection.translatesAutoresizingMaskIntoConstraints = false
        expandedSection.isHidden = true
        expandedSection.alphaValue = 0
        addSubview(expandedSection)

        separator.wantsLayer = true
        separator.translatesAutoresizingMaskIntoConstraints = false
        expandedSection.addSubview(separator)

        timelineRow.translatesAutoresizingMaskIntoConstraints = false
        expandedSection.addSubview(timelineRow)

        elapsedLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        elapsedLabel.textColor = LiquidGlassTokens.readableSecondaryText
        elapsedLabel.setContentHuggingPriority(.required, for: .horizontal)
        elapsedLabel.translatesAutoresizingMaskIntoConstraints = false
        timelineRow.addSubview(elapsedLabel)

        durationLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        durationLabel.textColor = LiquidGlassTokens.readableSecondaryText
        durationLabel.alignment = .right
        durationLabel.setContentHuggingPriority(.required, for: .horizontal)
        durationLabel.translatesAutoresizingMaskIntoConstraints = false
        timelineRow.addSubview(durationLabel)

        seekTrack.wantsLayer = true
        seekTrack.layer?.cornerRadius = 2.5
        seekTrack.translatesAutoresizingMaskIntoConstraints = false
        timelineRow.addSubview(seekTrack)

        seekFill.wantsLayer = true
        seekFill.layer?.cornerRadius = 2.5
        seekFill.translatesAutoresizingMaskIntoConstraints = false
        seekTrack.addSubview(seekFill)
        seekFillWidthConstraint = seekFill.widthAnchor.constraint(equalToConstant: 0)
        timelineHeightConstraint = timelineRow.heightAnchor.constraint(equalToConstant: 20)

        configureControlButton(prevButton, symbol: "backward.fill", pointSize: 12.5, accent: false, width: 32, height: 28, action: #selector(prevClicked))
        configureControlButton(playPauseButton, symbol: "pause.fill", pointSize: 13.5, accent: true, width: 38, height: 30, action: #selector(playPauseClicked))
        configureControlButton(nextButton, symbol: "forward.fill", pointSize: 12.5, accent: false, width: 32, height: 28, action: #selector(nextClicked))
        configureControlButton(openAppButton, symbol: "arrow.up.right.square", pointSize: 11.5, accent: false, width: 28, height: 26, action: #selector(openAppClicked))
        openAppButton.toolTip = L("打开播放器", "Open Player")

        let leftSpacer = NSView()
        leftSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let rightSpacer = NSView()
        rightSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let controlsRow = NSStackView(views: [leftSpacer, prevButton, playPauseButton, nextButton, rightSpacer, openAppButton])
        controlsRow.orientation = .horizontal
        controlsRow.alignment = .centerY
        controlsRow.spacing = 8
        controlsRow.translatesAutoresizingMaskIntoConstraints = false
        expandedSection.addSubview(controlsRow)

        NSLayoutConstraint.activate([
            headerTapArea.topAnchor.constraint(equalTo: topAnchor),
            headerTapArea.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerTapArea.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerTapArea.heightAnchor.constraint(equalToConstant: 46),

            artworkView.leadingAnchor.constraint(equalTo: headerTapArea.leadingAnchor, constant: 12),
            artworkView.centerYAnchor.constraint(equalTo: headerTapArea.centerYAnchor),
            artworkView.widthAnchor.constraint(equalToConstant: 28),
            artworkView.heightAnchor.constraint(equalToConstant: 28),

            eqContainer.leadingAnchor.constraint(equalTo: headerTapArea.leadingAnchor, constant: 16),
            eqContainer.centerYAnchor.constraint(equalTo: headerTapArea.centerYAnchor),
            eqContainer.widthAnchor.constraint(equalToConstant: 16),
            eqContainer.heightAnchor.constraint(equalToConstant: 16),

            textStack.leadingAnchor.constraint(equalTo: artworkView.trailingAnchor, constant: 8),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: stateIcon.leadingAnchor, constant: -8),
            textStack.centerYAnchor.constraint(equalTo: headerTapArea.centerYAnchor),

            stateIcon.trailingAnchor.constraint(equalTo: chevronView.leadingAnchor, constant: -6),
            stateIcon.centerYAnchor.constraint(equalTo: headerTapArea.centerYAnchor),
            stateIcon.widthAnchor.constraint(equalToConstant: 15),
            stateIcon.heightAnchor.constraint(equalToConstant: 15),

            chevronView.trailingAnchor.constraint(equalTo: headerTapArea.trailingAnchor, constant: -13),
            chevronView.centerYAnchor.constraint(equalTo: headerTapArea.centerYAnchor),
            chevronView.widthAnchor.constraint(equalToConstant: 10),
            chevronView.heightAnchor.constraint(equalToConstant: 10),

            expandedSection.topAnchor.constraint(equalTo: headerTapArea.bottomAnchor),
            expandedSection.leadingAnchor.constraint(equalTo: leadingAnchor),
            expandedSection.trailingAnchor.constraint(equalTo: trailingAnchor),

            separator.topAnchor.constraint(equalTo: expandedSection.topAnchor, constant: 1),
            separator.leadingAnchor.constraint(equalTo: expandedSection.leadingAnchor, constant: 14),
            separator.trailingAnchor.constraint(equalTo: expandedSection.trailingAnchor, constant: -14),
            separator.heightAnchor.constraint(equalToConstant: 0.75),

            timelineRow.topAnchor.constraint(equalTo: separator.bottomAnchor, constant: 7),
            timelineRow.leadingAnchor.constraint(equalTo: expandedSection.leadingAnchor, constant: 14),
            timelineRow.trailingAnchor.constraint(equalTo: expandedSection.trailingAnchor, constant: -14),
            timelineHeightConstraint,

            elapsedLabel.leadingAnchor.constraint(equalTo: timelineRow.leadingAnchor),
            elapsedLabel.centerYAnchor.constraint(equalTo: timelineRow.centerYAnchor),
            elapsedLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 28),

            durationLabel.trailingAnchor.constraint(equalTo: timelineRow.trailingAnchor),
            durationLabel.centerYAnchor.constraint(equalTo: timelineRow.centerYAnchor),
            durationLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 28),

            seekTrack.leadingAnchor.constraint(equalTo: elapsedLabel.trailingAnchor, constant: 8),
            seekTrack.trailingAnchor.constraint(equalTo: durationLabel.leadingAnchor, constant: -8),
            seekTrack.centerYAnchor.constraint(equalTo: timelineRow.centerYAnchor),
            seekTrack.heightAnchor.constraint(equalToConstant: 5),

            seekFill.leadingAnchor.constraint(equalTo: seekTrack.leadingAnchor),
            seekFill.topAnchor.constraint(equalTo: seekTrack.topAnchor),
            seekFill.bottomAnchor.constraint(equalTo: seekTrack.bottomAnchor),
            seekFillWidthConstraint,

            controlsRow.topAnchor.constraint(equalTo: timelineRow.bottomAnchor, constant: 6),
            controlsRow.leadingAnchor.constraint(equalTo: expandedSection.leadingAnchor, constant: 14),
            controlsRow.trailingAnchor.constraint(equalTo: expandedSection.trailingAnchor, constant: -14),
            controlsRow.bottomAnchor.constraint(lessThanOrEqualTo: expandedSection.bottomAnchor, constant: -10),

            leftSpacer.widthAnchor.constraint(equalTo: rightSpacer.widthAnchor)
        ])
        collapsedBottomConstraint = headerTapArea.bottomAnchor.constraint(equalTo: bottomAnchor)
        expandedBottomConstraint = expandedSection.bottomAnchor.constraint(equalTo: bottomAnchor)
        collapsedBottomConstraint.isActive = true
        expandedBottomConstraint.isActive = false

        updateColors()
    }

    private func configureControlButton(
        _ button: NSButton,
        symbol: String,
        pointSize: CGFloat,
        accent: Bool,
        width: CGFloat,
        height: CGFloat,
        action: Selector
    ) {
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.cornerRadius = height * 0.5
        button.layer?.cornerCurve = .continuous
        button.title = ""
        let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(cfg)
        button.imagePosition = .imageOnly
        button.contentTintColor = accent ? .controlAccentColor : .labelColor
        button.target = self
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: width),
            button.heightAnchor.constraint(equalToConstant: height)
        ])
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance
            let palette = DynamicIslandHUDPalette(dark: isDark, solid: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
            separator.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.12 : 0.10).cgColor
            seekTrack.layer?.backgroundColor = palette.meterTrack.cgColor
            seekFill.layer?.backgroundColor = DynamicIslandHUDPalette.dynamicAccent(.controlAccentColor).cgColor
            playPauseButton.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.24 : 0.15).cgColor
            let neutralBg = NSColor.labelColor.withAlphaComponent(isDark ? 0.10 : 0.07).cgColor
            prevButton.layer?.backgroundColor = neutralBg
            nextButton.layer?.backgroundColor = neutralBg
            openAppButton.layer?.backgroundColor = neutralBg
            let eqColor = (currentTrack?.playing == true ? NSColor.controlAccentColor : NSColor.tertiaryLabelColor).cgColor
            for bar in eqBars { bar.layer?.backgroundColor = eqColor }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        chevronView.contentTintColor = .labelColor
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        chevronView.contentTintColor = .tertiaryLabelColor
        onHoverChanged?(false)
    }

    override func mouseUp(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        if isExpanded, !timelineRow.isHidden {
            let inTrack = seekTrack.convert(local, from: self)
            let hitRect = seekTrack.bounds.insetBy(dx: 0, dy: -6)
            if hitRect.contains(inTrack), let track = currentTrack, track.canPerform(.seek(0)), let duration = track.duration, duration > 0 {
                let w = max(1, seekTrack.bounds.width)
                let ratio = max(0, min(1, Double(inTrack.x / w)))
                FinderHaptics.tap()
                seekFillWidthConstraint.constant = CGFloat(ratio) * w
                elapsedLabel.stringValue = Self.formatTime(ratio * duration)
                onCommand?(.seek(ratio * duration))
                return
            }
        }
        if headerTapArea.frame.contains(local) {
            FinderHaptics.tap()
            onOpenApp?()
            return
        }
        super.mouseUp(with: event)
    }

    func update(track: SpatialMediaTrack, expanded: Bool, animated: Bool) {
        currentTrack = track
        for button in [prevButton, playPauseButton, nextButton] { button.isEnabled = track.hasVerifiedTransport }
        openAppButton.isEnabled = track.resolvedBundleID != nil
        titleLabel.stringValue = track.title
        let sourceName = track.displaySourceName
        subtitleLabel.stringValue = track.artist.isEmpty ? sourceName : "\(track.artist) · \(sourceName)"

        if let data = track.artwork, !data.isEmpty {
            let hash = data.hashValue
            if lastArtworkHash != hash {
                lastArtworkHash = hash
                artworkView.image = NSImage(data: data)
            }
            artworkView.isHidden = false
            eqContainer.isHidden = true
            stopEqualizer()
        } else {
            lastArtworkHash = nil
            artworkView.image = nil
            artworkView.isHidden = true
            eqContainer.isHidden = false
            if track.playing && !FinderMotion.shouldReduceMotion {
                startEqualizer()
            } else {
                stopEqualizer()
            }
        }

        let stateCfg = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .semibold)
        stateIcon.image = NSImage(
            systemSymbolName: track.playing ? "waveform" : "pause.fill",
            accessibilityDescription: nil
        )?.withSymbolConfiguration(stateCfg)
        stateIcon.contentTintColor = track.playing ? .controlAccentColor : .secondaryLabelColor

        let playCfg = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
        playPauseButton.image = NSImage(
            systemSymbolName: track.playing ? "pause.fill" : "play.fill",
            accessibilityDescription: track.playing ? L("暂停", "Pause") : L("播放", "Play")
        )?.withSymbolConfiguration(playCfg)

        let now = ProcessInfo.processInfo.systemUptime
        if let duration = track.duration, duration > 0, let pos = track.estimatedPosition(at: now) {
            timelineRow.isHidden = false
            timelineHeightConstraint.constant = 20
            elapsedLabel.stringValue = Self.formatTime(pos)
            durationLabel.stringValue = Self.formatTime(duration)
            let fraction = max(0, min(1, pos / duration))
            let trackW: CGFloat = max(seekTrack.bounds.width, 224)
            seekFillWidthConstraint.constant = CGFloat(fraction) * trackW
        } else {
            timelineRow.isHidden = true
            timelineHeightConstraint.constant = 0
        }

        updateColors()

        syncTimelineTimer(active: expanded && track.playing && (track.duration ?? 0) > 0 && track.position != nil)

        if isExpanded != expanded {
            isExpanded = expanded
            if expanded {
                collapsedBottomConstraint.isActive = false
                expandedBottomConstraint.isActive = true
            } else {
                expandedBottomConstraint.isActive = false
                collapsedBottomConstraint.isActive = true
            }
            let chevCfg = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
            chevronView.image = NSImage(
                systemSymbolName: expanded ? "chevron.up" : "chevron.down",
                accessibilityDescription: nil
            )?.withSymbolConfiguration(chevCfg)
            if expanded {
                expandedSection.isHidden = false
                if animated && !FinderMotion.shouldReduceMotion {
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = FinderMotion.Duration.quick
                        ctx.timingFunction = FinderMotion.Timing.easeOut
                        expandedSection.animator().alphaValue = 1
                    }
                } else {
                    expandedSection.alphaValue = 1
                }
            } else {
                if animated && !FinderMotion.shouldReduceMotion {
                    NSAnimationContext.runAnimationGroup({ ctx in
                        ctx.duration = FinderMotion.Duration.fast
                        ctx.timingFunction = FinderMotion.Timing.easeIn
                        expandedSection.animator().alphaValue = 0
                    }, completionHandler: { [weak self] in
                        Task { @MainActor in
                            guard let self, !self.isExpanded else { return }
                            self.expandedSection.isHidden = true
                        }
                    })
                } else {
                    expandedSection.alphaValue = 0
                    expandedSection.isHidden = true
                }
            }
        }
    }

    func preferredSize(for track: SpatialMediaTrack, expanded: Bool) -> NSSize {
        if expanded {
            let hasTimeline = (track.duration ?? 0) > 0 && track.position != nil
            return NSSize(width: 344, height: hasTimeline ? 124 : 102)
        }
        let textWidth = max(titleLabel.intrinsicContentSize.width, subtitleLabel.intrinsicContentSize.width)
        let pillWidth = max(248, min(344, ceil(textWidth + 104)))
        return NSSize(width: pillWidth, height: 46)
    }

    func startEqualizer() {
        guard !isPlayingEq else { return }
        isPlayingEq = true
        let durations: [CFTimeInterval] = [0.46, 0.34, 0.52]
        let minScales: [CGFloat] = [0.35, 0.28, 0.40]
        for (idx, bar) in eqBars.enumerated() {
            guard let layer = bar.layer else { continue }
            let anim = CABasicAnimation(keyPath: "transform.scale.y")
            anim.fromValue = minScales[idx % minScales.count]
            anim.toValue = 1.0
            anim.duration = durations[idx % durations.count]
            anim.autoreverses = true
            anim.repeatCount = .infinity
            anim.timingFunction = FinderMotion.Timing.easeInEaseOut
            layer.add(anim, forKey: "finderx.hud.media.eq")
        }
    }

    private func syncTimelineTimer(active: Bool) {
        if active {
            guard timelineUpdateTimer == nil else { return }
            timelineUpdateTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.tickTimeline()
                }
            }
        } else {
            stopTimelineTimer()
        }
    }

    func stopTimelineTimer() {
        timelineUpdateTimer?.invalidate()
        timelineUpdateTimer = nil
    }

    private func tickTimeline() {
        guard isExpanded, let track = currentTrack, track.playing,
              let duration = track.duration, duration > 0,
              let pos = track.estimatedPosition(at: ProcessInfo.processInfo.systemUptime) else {
            stopTimelineTimer()
            return
        }
        elapsedLabel.stringValue = Self.formatTime(pos)
        durationLabel.stringValue = Self.formatTime(duration)
        let fraction = max(0, min(1, pos / duration))
        let trackW: CGFloat = max(seekTrack.bounds.width, 224)
        seekFillWidthConstraint.constant = CGFloat(fraction) * trackW
    }

    func stopEqualizer() {
        guard isPlayingEq else { return }
        isPlayingEq = false
        for bar in eqBars {
            bar.layer?.removeAnimation(forKey: "finderx.hud.media.eq")
        }
    }

    private static func formatTime(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%d:%02d", mins, secs)
    }

    @objc private func prevClicked() {
        guard currentTrack?.canPerform(.previous) == true else { return }
        FinderHaptics.tap()
        onCommand?(.previous)
    }

    @objc private func playPauseClicked() {
        guard currentTrack?.canPerform(.toggle) == true else { return }
        FinderHaptics.tap()
        onCommand?(.toggle)
    }

    @objc private func nextClicked() {
        guard currentTrack?.canPerform(.next) == true else { return }
        FinderHaptics.tap()
        onCommand?(.next)
    }

    @objc private func openAppClicked() {
        guard currentTrack?.resolvedBundleID != nil else { return }
        FinderHaptics.tap()
        onOpenApp?()
    }
}

// MARK: - Hover-Expandable Upcoming Meeting Capsule View

@MainActor
private final class DynamicIslandMeetingView: NSView {
    var onHoverChanged: ((Bool) -> Void)?
    var onJoinMeeting: (() -> Void)?
    var onOpenCalendar: (() -> Void)?
    var onDismiss: (() -> Void)?

    private let headerTapArea = NSView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private let chevronView = NSImageView()

    private let expandedSection = NSView()
    private let separator = NSView()
    private let joinButton = NSButton()
    private let calendarButton = NSButton()
    private let dismissButton = NSButton()

    private var trackingAreaRef: NSTrackingArea?
    private var isExpanded = false
    private var hasMeetingURL = false
    private var collapsedBottomConstraint: NSLayoutConstraint!
    private var expandedBottomConstraint: NSLayoutConstraint!

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setupUI()
    }

    required init?(coder: NSCoder) { nil }

    private func setupUI() {
        headerTapArea.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headerTapArea)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        headerTapArea.addSubview(iconView)

        titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        detailLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        detailLabel.textColor = LiquidGlassTokens.readableSecondaryText
        detailLabel.lineBreakMode = .byTruncatingTail
        detailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let textStack = NSStackView(views: [titleLabel, detailLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1
        textStack.translatesAutoresizingMaskIntoConstraints = false
        headerTapArea.addSubview(textStack)

        let chevCfg = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        chevronView.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(chevCfg)
        chevronView.contentTintColor = .tertiaryLabelColor
        chevronView.translatesAutoresizingMaskIntoConstraints = false
        headerTapArea.addSubview(chevronView)

        expandedSection.translatesAutoresizingMaskIntoConstraints = false
        expandedSection.isHidden = true
        expandedSection.alphaValue = 0
        addSubview(expandedSection)

        separator.wantsLayer = true
        separator.translatesAutoresizingMaskIntoConstraints = false
        expandedSection.addSubview(separator)

        configurePillButton(joinButton, title: L("一键入会", "Join Meeting"), symbol: "video.fill", accent: true, action: #selector(joinClicked))
        configurePillButton(calendarButton, title: L("打开日历", "Calendar"), symbol: "calendar", accent: false, action: #selector(calendarClicked))
        configurePillButton(dismissButton, title: "", symbol: "xmark", accent: false, action: #selector(dismissClicked))
        dismissButton.toolTip = L("关闭提醒", "Dismiss")

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let actionRow = NSStackView(views: [joinButton, calendarButton, spacer, dismissButton])
        actionRow.orientation = .horizontal
        actionRow.alignment = .centerY
        actionRow.spacing = 6
        actionRow.translatesAutoresizingMaskIntoConstraints = false
        expandedSection.addSubview(actionRow)

        NSLayoutConstraint.activate([
            headerTapArea.topAnchor.constraint(equalTo: topAnchor),
            headerTapArea.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerTapArea.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerTapArea.heightAnchor.constraint(equalToConstant: 46),

            iconView.leadingAnchor.constraint(equalTo: headerTapArea.leadingAnchor, constant: 15),
            iconView.centerYAnchor.constraint(equalTo: headerTapArea.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 18),
            iconView.heightAnchor.constraint(equalToConstant: 18),

            textStack.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: chevronView.leadingAnchor, constant: -8),
            textStack.centerYAnchor.constraint(equalTo: headerTapArea.centerYAnchor),

            chevronView.trailingAnchor.constraint(equalTo: headerTapArea.trailingAnchor, constant: -14),
            chevronView.centerYAnchor.constraint(equalTo: headerTapArea.centerYAnchor),
            chevronView.widthAnchor.constraint(equalToConstant: 10),
            chevronView.heightAnchor.constraint(equalToConstant: 10),

            expandedSection.topAnchor.constraint(equalTo: headerTapArea.bottomAnchor),
            expandedSection.leadingAnchor.constraint(equalTo: leadingAnchor),
            expandedSection.trailingAnchor.constraint(equalTo: trailingAnchor),

            separator.topAnchor.constraint(equalTo: expandedSection.topAnchor, constant: 1),
            separator.leadingAnchor.constraint(equalTo: expandedSection.leadingAnchor, constant: 14),
            separator.trailingAnchor.constraint(equalTo: expandedSection.trailingAnchor, constant: -14),
            separator.heightAnchor.constraint(equalToConstant: 0.75),

            actionRow.topAnchor.constraint(equalTo: separator.bottomAnchor, constant: 10),
            actionRow.leadingAnchor.constraint(equalTo: expandedSection.leadingAnchor, constant: 14),
            actionRow.trailingAnchor.constraint(equalTo: expandedSection.trailingAnchor, constant: -14),
            actionRow.bottomAnchor.constraint(lessThanOrEqualTo: expandedSection.bottomAnchor, constant: -10)
        ])
        collapsedBottomConstraint = headerTapArea.bottomAnchor.constraint(equalTo: bottomAnchor)
        expandedBottomConstraint = expandedSection.bottomAnchor.constraint(equalTo: bottomAnchor)
        collapsedBottomConstraint.isActive = true
        expandedBottomConstraint.isActive = false

        updateColors()
    }

    private func configurePillButton(_ button: NSButton, title: String, symbol: String, accent: Bool, action: Selector) {
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.cornerRadius = 12
        button.layer?.cornerCurve = .continuous
        button.title = title.isEmpty ? "" : " \(title) "
        let symCfg = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
            .withSymbolConfiguration(symCfg)
        button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        button.imageHugsTitle = true
        button.font = .systemFont(ofSize: 11, weight: .semibold)
        button.contentTintColor = accent ? .systemGreen : .secondaryLabelColor
        button.target = self
        button.action = action
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.heightAnchor.constraint(equalToConstant: 24).isActive = true
        if title.isEmpty {
            button.widthAnchor.constraint(equalToConstant: 24).isActive = true
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance
            separator.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.12 : 0.10).cgColor
            joinButton.layer?.backgroundColor = NSColor.systemGreen.withAlphaComponent(isDark ? 0.24 : 0.15).cgColor
            let neutralBg = NSColor.labelColor.withAlphaComponent(isDark ? 0.10 : 0.07).cgColor
            calendarButton.layer?.backgroundColor = neutralBg
            dismissButton.layer?.backgroundColor = neutralBg
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        chevronView.contentTintColor = .labelColor
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        chevronView.contentTintColor = .tertiaryLabelColor
        onHoverChanged?(false)
    }

    override func mouseUp(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        if headerTapArea.frame.contains(local) {
            FinderHaptics.tap()
            if hasMeetingURL { onJoinMeeting?() } else { onOpenCalendar?() }
            return
        }
        super.mouseUp(with: event)
    }

    func update(title: String, detail: String, hasMeetingURL: Bool, expanded: Bool, animated: Bool) {
        self.hasMeetingURL = hasMeetingURL
        titleLabel.stringValue = title
        detailLabel.stringValue = detail
        joinButton.isHidden = !hasMeetingURL

        let iconCfg = NSImage.SymbolConfiguration(pointSize: 14.5, weight: .semibold)
        let symbol = hasMeetingURL ? "video.fill" : "calendar.badge.clock"
        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
            .withSymbolConfiguration(iconCfg)
        iconView.contentTintColor = DynamicIslandHUDPalette.dynamicAccent(hasMeetingURL ? .systemGreen : .systemOrange)

        if isExpanded != expanded {
            isExpanded = expanded
            if expanded {
                collapsedBottomConstraint.isActive = false
                expandedBottomConstraint.isActive = true
            } else {
                expandedBottomConstraint.isActive = false
                collapsedBottomConstraint.isActive = true
            }
            let chevCfg = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
            chevronView.image = NSImage(
                systemSymbolName: expanded ? "chevron.up" : "chevron.down",
                accessibilityDescription: nil
            )?.withSymbolConfiguration(chevCfg)
            if expanded {
                expandedSection.isHidden = false
                if animated && !FinderMotion.shouldReduceMotion {
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = FinderMotion.Duration.quick
                        ctx.timingFunction = FinderMotion.Timing.easeOut
                        expandedSection.animator().alphaValue = 1
                    }
                } else {
                    expandedSection.alphaValue = 1
                }
            } else {
                if animated && !FinderMotion.shouldReduceMotion {
                    NSAnimationContext.runAnimationGroup({ ctx in
                        ctx.duration = FinderMotion.Duration.fast
                        ctx.timingFunction = FinderMotion.Timing.easeIn
                        expandedSection.animator().alphaValue = 0
                    }, completionHandler: { [weak self] in
                        Task { @MainActor in
                            guard let self, !self.isExpanded else { return }
                            self.expandedSection.isHidden = true
                        }
                    })
                } else {
                    expandedSection.alphaValue = 0
                    expandedSection.isHidden = true
                }
            }
        }
    }

    func preferredSize(expanded: Bool) -> NSSize {
        if expanded { return NSSize(width: 348, height: 96) }
        let textWidth = max(titleLabel.intrinsicContentSize.width, detailLabel.intrinsicContentSize.width)
        let pillWidth = max(256, min(348, ceil(textWidth + 86)))
        return NSSize(width: pillWidth, height: 46)
    }

    @objc private func joinClicked() {
        FinderHaptics.tap()
        onJoinMeeting?()
    }

    @objc private func calendarClicked() {
        FinderHaptics.tap()
        onOpenCalendar?()
    }

    @objc private func dismissClicked() {
        FinderHaptics.tap()
        onDismiss?()
    }
}

// MARK: - Dynamic Island & System HUD Controller

/// Native adaptive Liquid Glass Dynamic Island and system HUD.
/// 支持：
/// - 两层优先级与状态恢复（如传输期间调节音量，短暂显示音量后自动恢复最新传输进度）
/// - 连续弹簧物理（打断/反向/重入时继承位置与速度，不硬重置 transform）
/// - 可交互传输胶囊（点击展开内联详情与「传输窗口」快捷入口，音量/亮度保持鼠标穿透）
@MainActor
final class DynamicIslandHUD {
    static let shared = DynamicIslandHUD()
    static let didBecomeIdle = Notification.Name("FinderX.DynamicIslandHUD.didBecomeIdle")

    /// Passive discovery must never replace any current HUD content, including
    /// a fading capsule or a transfer whose progress was temporarily covered.
    static func permitsPassivePresentation(enabled: Bool, isPresenting: Bool,
                                           isPanelVisible: Bool, hasProgress: Bool) -> Bool {
        enabled && !isPresenting && !isPanelVisible && !hasProgress
    }

    /// When a transient overlay (volume/brightness/status) expires while a persistent
    /// Live Activity (e.g., active file transfer) is still running, restore it instead of dismissing.
    static func shouldRestorePersistentProgress(hasPersistentProgress: Bool, isTransientMode: Bool) -> Bool {
        hasPersistentProgress && isTransientMode
    }

    private struct PersistentProgressState {
        let id: String
        let symbol: String
        let title: String
        let detail: String
        let fraction: Double?
        let accent: NSColor
        let onOpenDetails: (() -> Void)?
        let onCancel: (() -> Void)?
    }

    private struct MeetingBannerState {
        let id = UUID()
        let title: String
        let detail: String
        let meetingURL: URL?
    }

    private enum Mode {
        case status(symbol: String, title: String, detail: String?, accent: NSColor)
        case meter(symbol: String, label: String, level: Double, accent: NSColor, isMuted: Bool)
        case media(track: SpatialMediaTrack, expanded: Bool)
        case meeting(MeetingBannerState, expanded: Bool)
        case progress(PersistentProgressState, expanded: Bool)
        case peek(track:SpatialMediaTrack?,usage:SpatialDockResourceUsage,expanded:Bool)
        case dropZone(convertURLs: [URL]?)
        case screenshot(url: URL)
        /// 文件操作结果胶囊：单行面包屑 + 撤销 / 在访达中显示 / 关闭。
        case fileResult(HUDFileResultContent)

        var isInteractive: Bool {
            switch self {
            case .progress, .media, .meeting, .peek, .dropZone, .screenshot, .fileResult: return true
            case .status, .meter: return false
            }
        }

        var isPeek:Bool { if case .peek = self { return true };return false }

        var isTransient: Bool {
            if case .progress = self { return false }
            return true
        }
    }

    private var panel: NSPanel?
    private var glassView: ReadableLiquidGlassCapsuleView?
    private var contentHost: NSView?
    private var islandHeader: IslandNotchHeaderView?
    private var activeNotch: IslandNotchGeometry?
    private var requestedIslandFrame: CGRect?
    private var presentationScreen: NSScreen?
    private var lastNotches: [CGDirectDisplayID: IslandNotchGeometry] = [:]
    private var screenObserver: NSObjectProtocol?
    private var currentMode: Mode?
    private var nativeProgress = NativeIslandProgressCoordinator()
    private var allowsNativeProgress = true
    private var allowsAttachedNotch = true

    // Cached reusable mode containers (avoid rebuilding view trees on volume <-> progress switches)
    private var meterContainer: NSView?
    private var meterIconView: NSImageView?
    private var meterSegmentedBar: SegmentedLiquidMeterView?
    private var meterSymbol: String?
    private var meterLabel: String?

    private var progressView: DynamicIslandProgressView?
    private var mediaView: DynamicIslandMediaView?
    private var meetingView: DynamicIslandMeetingView?
    private var dropZoneView: DynamicIslandDropZoneView?
    private var screenshotCardView: DynamicIslandScreenshotCardView?
    private var transientContainer: NSView?
    private var actionPillView: HUDActionPillView?
    private var actionPillHovered = false
    private var actionPillDeadline: TimeInterval?
    private var actionPillRemaining: TimeInterval = 0
    private var actionPillDuration: TimeInterval = 6
    private var actionPillDetectsPointerOnPresent = true
    private static let actionPillResumeGrace: TimeInterval = 1.4
    private struct StatusControls {
        let icon: NSImageView
        let title: NSTextField
        let separator: NSTextField
        let detail: NSTextField
    }
    private var statusControls: StatusControls?
    private var lastStatusSymbol: String?

    // Two-slot priority & hover-expand state
    private var persistentProgress: PersistentProgressState?
    private var dockTransferVisible = false
    private var dockMusicVisible = false
    private var activeProgressID: String?
    private var isProgressExpanded = false
    private var isProgressPinnedExpanded = false
    private var activeMediaTrack: SpatialMediaTrack?
    private var isMediaHovered = false
    private var activeMeeting: MeetingBannerState?
    private var meetingActionInFlight: UUID?
    private var hasCachedMeetingContent = false
    private var isMeetingHovered = false
    private var isShowingTransient = false
    private var controlCenterPresented = false
    private var peekID:UUID?
    private var peekScreen:NSScreen?
    private var peekUsage=SpatialDockResourceUsage()
    private var peekTrack:SpatialMediaTrack?
    private var peekMeeting: SpatialDockUpcomingMeeting?
    /// 悬停 Peek 展开期间锁定外轮廓最小宽度，切歌或文本变化时保证上/停/下按钮不逃离光标。
    private var peekLockedBodyWidth: CGFloat?
    /// 记录最近一次展开态常驻胶囊宽度，供音量/亮度/输入法瞬态弹出时继承最小宽度，避免水平抽搐。
    private var lastStableExpandedWidth: CGFloat = 0
    private var dropZoneScreen: NSScreen?
    private var dropZoneDismissWork: DispatchWorkItem?
    private var dropZoneConvertURLs: [URL]?
    private var screenshotCardURL: URL?
    private var isScreenshotCardHovered = false
    private var scrollVolumeAccumulator: Float = 0
    private var scrollVolumeThrottleWork: DispatchWorkItem?
    private var peekExpanded=false
    private var peekPointerInside=false
    private var attachedMediaContent:IslandPeekContentView?
    private var peekMediaToken:UUID?
    private var peekWork:DispatchWorkItem?
    private var peekOpenControls:(()->Void)?
    private var peekContent:IslandPeekContentView?
    private var peekIsEnabled: () -> Bool = {
        AppSettings.shared.dynamicIslandHUDEnabled && AppSettings.shared.notchControlCenterHoverEnabled
    }
    private var currentModeKind: String = ""

    private struct StatusToastEntry {
        let symbol: String
        let title: String
        let detail: String?
        let accent: NSColor
        var remaining: TimeInterval
    }

    // Only the front toast spends its display budget. Covered notifications
    // retain time to be read when promoted (bounded to three).
    private var toastFrontDeadline: TimeInterval?
    private var statusToastStack: [StatusToastEntry] = []
    private var toastStackBackCards: [FloatingGlassPillView] = []
    private static let maxToastStackDepth = 3
    private static let toastStackPeekStep: CGFloat = 7.0

    private var dismissWorkItem: DispatchWorkItem?
    private var hoverCollapseWorkItem: DispatchWorkItem?
    private var presentationGeneration = 0
    private var isVisible = false
    private var equalizerBars: [NSView] = []

    private init() {}

    #if DEBUG
    /// Own panel only, not shared HUD or system volume/brightness/media monitoring.
    static func motionFixture(useAttachedNotch: Bool = true) -> DynamicIslandHUD {
        let fixture = DynamicIslandHUD()
        fixture.allowsNativeProgress = false
        fixture.allowsAttachedNotch = useAttachedNotch
        fixture.peekIsEnabled = { true }
        return fixture
    }
    var motionFixtureAttached: Bool { activeNotch != nil }
    var motionFixtureHeader: NSView? { islandHeader }
    func motionFixtureHover(_ hovered: Bool) {
        guard let panel, let root = panel.contentView as? IslandHoverRootView,
              let event = NSEvent.enterExitEvent(with: hovered ? .mouseEntered : .mouseExited,
                    location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: panel.windowNumber, context: nil, eventNumber: 0,
                    trackingNumber: 0, userData: nil) else { return }
        if hovered { root.mouseEntered(with: event) } else { root.mouseExited(with: event) }
    }
    func presentNotchMediaFixture() {
        let track = SpatialMediaTrack(source: .music, title: "Fixture music", artist: "Fixture artist",
            playing: true, duration: 180, position: 90,
            updatedAt: ProcessInfo.processInfo.systemUptime, appName: "Fixture")
        activeMediaTrack = track
        isShowingTransient = true
        present(mode: .media(track: track, expanded: false), duration: 3.6)
    }
    func presentNotchMeetingFixture() {
        let meeting = MeetingBannerState(title: "Fixture meeting", detail: "5 min", meetingURL: nil)
        activeMeeting = meeting
        isShowingTransient = true
        present(mode: .meeting(meeting, expanded: false), duration: 6)
    }
    @discardableResult
    func tryPresentMeetingFixture(title: String, meetingURL: URL?, duration: TimeInterval = 6.0,
                                  enabled: Bool = true) -> Bool {
        presentMeetingReminder(title: title, detail: "Fixture countdown", meetingURL: meetingURL,
                               duration: duration, enabled: enabled)
    }
    var motionFixtureMeetingTitle: String? { activeMeeting?.title }
    var motionFixtureMeetingHasURL: Bool { activeMeeting?.meetingURL != nil }
    var motionFixtureMeetingHovered: Bool { isMeetingHovered }
    func motionFixtureMeetingHover(_ hovered: Bool) { handleMeetingHoverChanged(hovered) }


    private(set) var motionFixtureCancelCount = 0
    func presentNotchProgressFixture(expanded: Bool = false, fraction: Double = 0.42) {
        let state = PersistentProgressState(id: "fixture", symbol: "arrow.down.circle",
            title: "Fixture transfer", detail: "\(Int(fraction*100))%", fraction: fraction, accent: .systemBlue,
            onOpenDetails: {}, onCancel: { [weak self] in self?.motionFixtureCancelCount += 1 })
        persistentProgress = state
        activeProgressID = state.id
        isShowingTransient = false
        isProgressExpanded = expanded
        present(mode: .progress(state, expanded: expanded), duration: nil)
    }

    var motionFixtureView: NSView? { panel?.contentView }

    func presentMotionFixture(step: Int) {
        switch step % 5 {
        case 0:
            let state = PersistentProgressState(id: "fixture", symbol: "arrow.down", title: "Fixture transfer",
                                                detail: "Synthetic progress", fraction: Double(step % 100)/100,
                                                accent: .systemBlue, onOpenDetails: {}, onCancel: nil)
            persistentProgress = state
            activeProgressID = state.id
            isShowingTransient = false
            present(mode: .progress(state, expanded: step % 2 == 0), duration: nil)
        case 1, 2:
            isShowingTransient = true
            present(mode: .meter(symbol: step % 2 == 0 ? "sun.max" : "speaker.wave.2", label: "Synthetic meter",
                                 level: Double((step * 17) % 100)/100, accent: .controlAccentColor, isMuted: false),
                    duration: 0.22)
        case 3:
            isShowingTransient = true
            let fixtureTrack = SpatialMediaTrack(
                source: .music, title: "Fixture track", artist: "Synthetic artist",
                playing: true, duration: 180, position: 42,
                updatedAt: ProcessInfo.processInfo.systemUptime, appName: "Fixture"
            )
            activeMediaTrack = fixtureTrack
            present(mode: .media(track: fixtureTrack, expanded: false), duration: 0.22)
        default:
            isShowingTransient = true
            present(mode: .status(symbol: "checkmark", title: "Fixture completion", detail: "Synthetic status", accent: .systemGreen), duration: 0.22)
        }
        panel?.ignoresMouseEvents = true
    }

    /// These controls drive the exact production presentation path without
    /// hardware/system events, saved preferences or the shared singleton.
    func presentMeterMotionFixture(level: Double, muted: Bool = false,
                                   symbol: String = "sun.max", duration: TimeInterval? = nil) {
        isShowingTransient = true
        present(mode: .meter(symbol: symbol, label: "Fixture meter", level: level,
                             accent: .controlAccentColor, isMuted: muted), duration: duration)
    }

    var motionFixturePanel: NSPanel? { panel }
    var motionFixtureMode: String { currentModeKind }
    func presentNotchPeekFixture(screen:NSScreen,track:SpatialMediaTrack?,expanded:Bool) {
        if peekID==nil { peekID=UUID() }
        peekScreen=screen;peekTrack=track;peekUsage = .init(cpu:35,memory:62,gpu:19)
        peekExpanded=expanded;peekPointerInside=true;presentPeek()
    }
    func updateNotchPeekTrackFixture(_ track: SpatialMediaTrack?) { updatePeekTrack(track) }
    var motionFixtureProgressID: String? { activeProgressID }
    private(set) var motionFixtureGeometryPasses = 0
    var motionFixtureStatusControls: (title: NSTextField, detail: NSTextField)? {
        statusControls.map { ($0.title, $0.detail) }
    }
    var motionFixtureGlassStyle: Int? { glassView?.testNativeStyle }
    var motionFixtureUsesDockGlass: Bool { glassView?.testUsesDockGlass == true }
    var motionFixtureForegroundSeparate: Bool { glassView?.testForegroundSeparateFromNativeGlass == true }
    var motionFixtureMeter: SegmentedLiquidMeterView? { meterSegmentedBar }
    var motionFixtureMeterIcon: NSImageView? { meterIconView }
    var motionFixtureToastStackCount: Int { statusToastStack.count }
    var motionFixtureVisibleBackCardCount: Int { toastStackBackCards.filter { !$0.isHidden }.count }

    func presentStatusToastFixture(
        symbol: String = "checkmark.circle",
        title: String,
        detail: String? = nil,
        accentColor: NSColor = .controlAccentColor,
        duration: TimeInterval = 4.0
    ) {
        enqueueStatusToast(
            symbol: symbol,
            title: title,
            detail: detail,
            accentColor: accentColor,
            duration: duration
        )
    }

    func motionFixtureTriggerCurrentToastExpiry() {
        promoteNextStackedToastOrDismiss(wasTransient: true)
    }

    /// Presents the actionable file-result pill through the production path,
    /// bypassing the shared HUD and saved preferences.
    func presentFileResultFixture(_ content: HUDFileResultContent, duration: TimeInterval = 6.0) {
        actionPillDetectsPointerOnPresent = false
        presentFileResult(content, duration: duration)
    }
    var motionFixtureActionPill: HUDActionPillView? { actionPillView }
    var motionFixtureActionPillHovered: Bool { actionPillHovered }
    var motionFixtureDismissScheduled: Bool { dismissWorkItem != nil }
    var motionFixtureIsVisible: Bool { isVisible }
    var motionFixtureIgnoresMouseEvents: Bool { panel?.ignoresMouseEvents ?? true }
    var motionFixtureStatusWidth: CGFloat? { currentModeKind == "status" ? panel?.frame.width : nil }
    func motionFixtureActionPillHover(_ hovered: Bool) {
        guard let view = actionPillView,
              let event = NSEvent.enterExitEvent(with: hovered ? .mouseEntered : .mouseExited,
                    location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: panel?.windowNumber ?? 0, context: nil, eventNumber: 0,
                    trackingNumber: 0, userData: nil) else { return }
        if hovered { view.mouseEntered(with: event) } else { view.mouseExited(with: event) }
    }

    func dismissMotionFixture() {
        actionPillView = nil
        dismissImmediately()
        panel?.contentView = nil
        panel?.close()
        panel = nil
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        islandHeader = nil
        currentMode = nil
        glassView = nil
        contentHost = nil
        toastStackBackCards.removeAll()
        statusToastStack.removeAll()
        meterContainer = nil
        meterIconView = nil
        meterSegmentedBar = nil
        meterSymbol = nil
        meterLabel = nil
        progressView = nil
        mediaView = nil
        meetingView = nil
        transientContainer = nil
        statusControls = nil
        lastStatusSymbol = nil
        equalizerBars.removeAll()
    }
    #endif

    // MARK: - Public API

    /// 显示轻量级状态提示（风扇切档、撤销/重做文件移动、复制成功、隐藏文件切换等）
    /// 连续触发多条状态提示时按 Bencho Toast Stack 堆叠最多 3 层，前一条自然退居后层并在当前条过期后回升。
    func showStatus(
        symbol: String,
        title: String,
        detail: String? = nil,
        accentColor: NSColor = .controlAccentColor,
        duration: TimeInterval = 2.0
    ) {
        guard !controlCenterPresented, AppSettings.shared.dynamicIslandHUDEnabled else { return }
        enqueueStatusToast(
            symbol: symbol,
            title: title,
            detail: detail,
            accentColor: accentColor,
            duration: duration
        )
    }

    private func enqueueStatusToast(
        symbol: String,
        title: String,
        detail: String?,
        accentColor: NSColor,
        duration: TimeInterval
    ) {
        let now = ProcessInfo.processInfo.systemUptime
        let budget = duration.isFinite ? max(0.4, duration) : 2.0
        let entry = StatusToastEntry(symbol: symbol, title: title, detail: detail,
                                     accent: accentColor, remaining: budget)
        if isVisible && currentModeKind == "status" {
            if !statusToastStack.isEmpty {
                statusToastStack[0].remaining = max(0, (toastFrontDeadline ?? now) - now)
            }
            // Identical repeated updates refresh the front rather than queueing
            // several copies of the same status.
            var remaining = statusToastStack.filter {
                $0.remaining > 0 && !($0.symbol == symbol && $0.title == title && $0.detail == detail)
            }
            remaining.insert(entry, at: 0)
            statusToastStack = Array(remaining.prefix(Self.maxToastStackDepth))
        } else {
            statusToastStack = [entry]
        }
        toastFrontDeadline = now + budget
        isShowingTransient = true
        isProgressExpanded = false
        present(mode: .status(symbol: symbol, title: title, detail: detail, accent: accentColor),
                duration: budget)
    }

    /// Only start an informational capsule when the HUD is completely idle.
    /// Existing APIs/priority/animations remain unchanged; normal status, meter,
    /// media and progress can still immediately preempt this passive status.
    @discardableResult
    func tryShowPassiveStatus(symbol: String, title: String, detail: String? = nil,
                              accentColor: NSColor = .controlAccentColor, duration: TimeInterval = 2.0) -> Bool {
        // Passive music shoulders are interruptible, not a permanent lease
        // which blocks discovery reminders for the entire duration of playback.
        let compactMusic = currentModeKind == "peek" && peekID != nil && peekTrack != nil && !peekExpanded && !peekPointerInside
        guard Self.permitsPassivePresentation(
            enabled: AppSettings.shared.dynamicIslandHUDEnabled, isPresenting: isVisible && !compactMusic,
            isPanelVisible: panel?.isVisible == true && !compactMusic, hasProgress: !dockTransferVisible && (activeProgressID != nil || persistentProgress != nil)
        ) else { return false }
        showStatus(symbol: symbol, title: title, detail: detail, accentColor: accentColor, duration: duration)
        return isVisible
    }

    /// Shows a brief informational status (e.g. Bluetooth output switch) without interrupting an actively hovered or expanded HUD.
    @discardableResult
    func tryShowNonInterruptingStatus(symbol: String, title: String, detail: String? = nil,
                                      accentColor: NSColor = .controlAccentColor, duration: TimeInterval = 1.8) -> Bool {
        guard AppSettings.shared.dynamicIslandHUDEnabled else { return false }
        if isVisible && (isMediaHovered || isMeetingHovered || isProgressExpanded || isProgressPinnedExpanded ||
                         (peekExpanded && peekPointerInside)) {
            return false
        }
        showStatus(symbol: symbol, title: title, detail: detail, accentColor: accentColor, duration: duration)
        return isVisible
    }

    /// 文件操作完成后的可操作结果胶囊：面包屑 + 撤销 + 在访达中显示 + 关闭。
    /// 鼠标悬停在胶囊上时暂停自动消失，移开后继续倒计时。
    func showFileResult(
        kind: HUDFileResultKind,
        title: String,
        breadcrumb: String,
        countText: String? = nil,
        undoTitle: String? = nil,
        onUndo: (() -> Void)? = nil,
        revealURLs: [URL] = [],
        revealTitle: String = L("在访达中显示", "Show in Finder"),
        duration: TimeInterval = 6.0
    ) {
        guard !controlCenterPresented, AppSettings.shared.dynamicIslandHUDEnabled else { return }
        presentFileResult(HUDFileResultContent(
            symbol: kind.symbol, title: title, breadcrumb: breadcrumb, countText: countText,
            accent: kind.accent, undoTitle: undoTitle, onUndo: onUndo,
            revealURLs: revealURLs, revealTitle: revealTitle
        ), duration: duration)
    }

    private func presentFileResult(_ content: HUDFileResultContent, duration: TimeInterval) {
        clearToastStack()
        actionPillHovered = false
        actionPillView?.resetPointerState()
        actionPillDuration = duration.isFinite ? max(1.0, duration) : 6.0
        isShowingTransient = true
        isProgressExpanded = false
        present(mode: .fileResult(content), duration: actionPillDuration)
        actionPillDeadline = ProcessInfo.processInfo.systemUptime + actionPillDuration
        actionPillRemaining = actionPillDuration
        // 新结果出现时若指针已停在胶囊上，直接保持，不让它在光标下溜走。
        if actionPillDetectsPointerOnPresent, let panel, panel.isVisible, panel.frame.contains(NSEvent.mouseLocation) {
            handleActionPillHover(true)
        }
    }

    private func ensureActionPillView() -> HUDActionPillView {
        if let actionPillView { return actionPillView }
        let view = HUDActionPillView(frame: .zero)
        actionPillView = view
        return view
    }

    private func handleActionPillHover(_ hovered: Bool) {
        guard currentModeKind == "fileResult", isVisible else { return }
        if hovered {
            guard !actionPillHovered else { return }
            actionPillHovered = true
            let now = ProcessInfo.processInfo.systemUptime
            actionPillRemaining = max(0, (actionPillDeadline ?? now) - now)
            dismissWorkItem?.cancel()
            dismissWorkItem = nil
        } else {
            guard actionPillHovered else { return }
            actionPillHovered = false
            scheduleActionPillDismiss(after: max(Self.actionPillResumeGrace, actionPillRemaining))
        }
    }

    private func scheduleActionPillDismiss(after delay: TimeInterval) {
        dismissWorkItem?.cancel()
        let generation = presentationGeneration
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.presentationGeneration == generation, self.currentModeKind == "fileResult" else { return }
            if self.actionPillHovered { return }
            self.promoteNextStackedToastOrDismiss(wasTransient: true)
        }
        dismissWorkItem = work
        actionPillDeadline = ProcessInfo.processInfo.systemUptime + delay
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func dismissActionPill() {
        guard currentModeKind == "fileResult" else { return }
        actionPillHovered = false
        dismissWorkItem?.cancel()
        dismissWorkItem = nil
        promoteNextStackedToastOrDismiss(wasTransient: true)
    }

    /// 显示原生液态玻璃分段刻度音量 / 亮度悬浮胶囊（若当前有进行中的传输任务，结束后自动恢复）
    func showMeter(
        symbol: String,
        label: String,
        level: Double,
        accentColor: NSColor = .controlAccentColor,
        isMuted: Bool = false,
        duration: TimeInterval = 1.55
    ) {
        guard !controlCenterPresented, AppSettings.shared.dynamicIslandHUDEnabled,
              AppSettings.shared.systemMediaVolumeHUDEnabled else { return }
        let clamped = max(0.0, min(1.0, level))
        isShowingTransient = true
        isProgressExpanded = false
        present(
            mode: .meter(symbol: symbol, label: label, level: clamped, accent: accentColor, isMuted: isMuted),
            duration: duration
        )
    }

    /// 显示顶部正在播放媒体胶囊（支持悬停直达展开迷你播放控制卡）
    func showMedia(
        track: SpatialMediaTrack,
        duration: TimeInterval = 3.6
    ) {
        guard !controlCenterPresented, AppSettings.shared.dynamicIslandHUDEnabled,
              AppSettings.shared.systemMediaVolumeHUDEnabled,
              !SpatialDockController.shared.isShowingActivity(.music) else { return }
        // The peek already subscribes to the selected current track. Do not
        // overwrite it with per-provider events (which may describe another app).
        if peekID != nil { return }
        hoverCollapseWorkItem?.cancel()
        hoverCollapseWorkItem = nil
        activeMediaTrack = track
        isShowingTransient = true
        isProgressExpanded = false
        let keepExpanded = isMediaHovered && currentModeKind == "media" && isVisible
        present(
            mode: .media(track: track, expanded: keepExpanded),
            duration: keepExpanded ? nil : duration
        )
    }

    /// 兼容旧签名：显示顶部正在播放媒体胶囊
    func showMedia(
        title: String,
        artist: String,
        isPlaying: Bool,
        appName: String,
        duration: TimeInterval = 3.6
    ) {
        let source: SpatialMediaSource
        switch appName.lowercased() {
        case let s where s.contains("music") && !s.contains("qq") && !s.contains("youtube"): source = .music
        case let s where s.contains("spotify"): source = .spotify
        case let s where s.contains("qq"): source = .qqMusic
        default: source = .system
        }
        let track = SpatialMediaTrack(
            source: source,
            title: title,
            artist: artist,
            playing: isPlaying,
            duration: nil,
            position: nil,
            updatedAt: ProcessInfo.processInfo.systemUptime,
            appName: appName
        )
        showMedia(track: track, duration: duration)
    }

    /// 显示临近日程会议胶囊（悬停展开一键入会与打开日历微控）
    /// Calendar reminders are passive: never replace an existing transient,
    /// especially a meeting that the user is currently reading or hovering.
    @discardableResult
    func showMeeting(
        title: String,
        detail: String,
        meetingURL: URL?,
        duration: TimeInterval = 6.0
    ) -> Bool {
        presentMeetingReminder(title: title, detail: detail, meetingURL: meetingURL,
                               duration: duration, enabled: AppSettings.shared.dynamicIslandHUDEnabled)
    }

    private func presentMeetingReminder(title: String, detail: String, meetingURL: URL?,
                                        duration: TimeInterval, enabled: Bool) -> Bool {
        guard !controlCenterPresented, enabled, !(isVisible && (isShowingTransient || currentModeKind == "meeting" ||
                                      isProgressExpanded || isProgressPinnedExpanded || (peekExpanded && peekPointerInside))) else { return false }
        hoverCollapseWorkItem?.cancel()
        hoverCollapseWorkItem = nil
        let state = MeetingBannerState(title: title, detail: detail, meetingURL: meetingURL)
        activeMeeting = state
        isMeetingHovered = false
        isShowingTransient = true
        isProgressExpanded = false
        present(mode: .meeting(state, expanded: false), duration: duration)
        let accepted = isVisible && currentModeKind == "meeting" && activeMeeting != nil
        if !accepted {
            activeMeeting = nil
            isShowingTransient = false
        }
        return accepted
    }

    /// Revocation/disable must remove private meeting content and all hit
    /// targets immediately, even if the user had expanded or hovered it.
    /// Leave an unrelated active HUD alone; restore any underlying transfer.
    var hasVisibleMeetingReminder: Bool {
        isVisible && currentModeKind == "meeting" && activeMeeting != nil
    }

    func clearMeetingReminder() {
        guard hasCachedMeetingContent || activeMeeting != nil || currentModeKind == "meeting" else { return }
        let wasVisible = currentModeKind == "meeting" && (isVisible || panel?.isVisible == true)
        scrubMeetingContent()
        if currentModeKind == "meeting" { currentModeKind = "" }
        guard wasVisible else { return }
        presentationGeneration += 1
        dismissWorkItem?.cancel(); dismissWorkItem = nil
        hoverCollapseWorkItem?.cancel(); hoverCollapseWorkItem = nil
        panel?.ignoresMouseEvents = true
        panel?.orderOut(nil)
        isVisible = false
        isShowingTransient = false
        currentModeKind = ""
        if !dockTransferVisible, let active = persistentProgress {
            present(mode: .progress(active, expanded: isProgressExpanded), duration: nil)
        }
    }

    private func scrubMeetingContent() {
        activeMeeting = nil
        meetingActionInFlight = nil
        hasCachedMeetingContent = false
        isMeetingHovered = false
        meetingView?.update(title: "", detail: "", hasMeetingURL: false, expanded: false, animated: false)
        meetingView?.isHidden = true
        if currentModeKind == "meeting" {
            currentMode = nil
            islandHeader?.update(symbol: "calendar", value: "", title: "", interactive: false)
        }
    }

    /// Transfer progress has one sustained presentation. Keep its underlying
    /// data so fullscreen, a hidden/disabled Dock, or a replaced slot can
    /// restore the original HUD without waiting for another progress event.
    func setDockTransferVisible(_ visible:Bool) {
        guard dockTransferVisible != visible else{return}
        dockTransferVisible=visible
        if visible {
            nativeProgress.end()
            if isVisible,currentModeKind=="progress",!isShowingTransient {dismissAnimated()}
        } else if AppSettings.shared.dynamicIslandHUDEnabled,!isShowingTransient,let state=persistentProgress {
            present(mode:.progress(state,expanded:false),duration:nil)
        }
    }

    /// 显示持续的实时进度 Live Activity（文件传输、批量压缩等）
    /// 若当前正被音量/亮度等瞬态胶囊短暂覆盖，仅静默更新后台进度快照，待瞬态结束后无缝恢复。
    func showProgress(
        id: String,
        symbol: String,
        title: String,
        detail: String,
        fraction: Double?,
        accentColor: NSColor = .controlAccentColor,
        onOpenDetails: (() -> Void)? = nil,
        onCancel: (() -> Void)? = nil
    ) {
        guard AppSettings.shared.dynamicIslandHUDEnabled else { return }
        let state = PersistentProgressState(
            id: id,
            symbol: symbol,
            title: title,
            detail: detail,
            fraction: fraction,
            accent: accentColor,
            onOpenDetails: onOpenDetails,
            onCancel: onCancel
        )
        persistentProgress = state
        activeProgressID = id
        if controlCenterPresented {
            if let nativeID = nativeProgress.activeID, nativeID != id { nativeProgress.end() }
            nativeProgress.updateIfActive(id:id,symbol:symbol,fraction:fraction,canCancel:onCancel != nil)
            return
        }
        if dockTransferVisible {return}

        // Respect active transient overlay (e.g., volume scrubbing) — restore seamlessly once it finishes.
        if isShowingTransient && isVisible {
            if let nativeID = nativeProgress.activeID, nativeID != id { nativeProgress.end() }
            nativeProgress.updateIfActive(id: id, symbol: symbol, fraction: fraction, canCancel: onCancel != nil)
            return
        }

        present(mode: .progress(state, expanded: isProgressExpanded), duration: nil)
    }

    static func canFinishProgress(activeID: String?, requestedID: String, allTransfersFinished: Bool) -> Bool {
        allTransfersFinished || activeID == requestedID || activeID == nil
    }

    /// 将进行中的 Live Activity 胶囊平滑形变为完成/错误状态并在短暂展示后收起
    func finishProgress(
        id: String,
        symbol: String,
        title: String,
        detail: String? = nil,
        accentColor: NSColor = .systemGreen,
        duration: TimeInterval = 2.2,
        allTransfersFinished: Bool = false
    ) {
        // Concurrent rows may finish in an order different from their last HUD
        // update. The final transfer must release stale progress ownership.
        guard Self.canFinishProgress(activeID: activeProgressID, requestedID: id,
                                     allTransfersFinished: allTransfersFinished) else { return }
        nativeProgress.end()
        activeProgressID = nil
        persistentProgress = nil
        isProgressExpanded = false
        isShowingTransient = true
        guard AppSettings.shared.dynamicIslandHUDEnabled else {
            if currentModeKind == "progress" { dismissImmediately() }
            return
        }
        FinderHaptics.alignment()
        present(
            mode: .status(symbol: symbol, title: title, detail: detail, accent: accentColor),
            duration: duration
        )
    }

    /// An idle physical camera interaction uses the very same HUD window.
    /// Existing progress/media/meeting presentations keep ownership, rather
    /// than creating a second floating window on top of their activity.
    func beginNotchPeek(screen:NSScreen,usage:SpatialDockResourceUsage,openControls:@escaping()->Void) {
        guard !controlCenterPresented,AppSettings.shared.dynamicIslandHUDEnabled,
              !IslandPresentationPolicy.supportsNativeIsland(model:IslandPresentationPolicy.hardwareModel),
              notchGeometry(for:screen) != nil else { return }
        if isVisible, currentModeKind != "media" {
            if activeNotch != nil { handleIslandHover(true) }
            return
        }
        guard peekID == nil else { return }
        // A hover arriving during a transient track-change HUD joins the same
        // window and becomes the user-owned peek, rather than starting a
        // separate presentation or expiring under the pointer.
        hoverCollapseWorkItem?.cancel(); hoverCollapseWorkItem=nil
        isMediaHovered=false;isShowingTransient=false
        let id=UUID()
        peekID=id;peekScreen=screen;peekUsage=usage;peekTrack=SpatialDockMediaService.shared.currentTrack()
        peekMeeting = nil
        peekLockedBodyWidth = nil
        peekOpenControls=openControls;peekExpanded=false;peekPointerInside=true
        presentPeek()
        let work=DispatchWorkItem{ [weak self] in
            guard let self,self.peekID==id else { return }
            self.setPeekExpanded(true)
        }
        peekWork=work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.045,execute:work)
        // 按需在后台查询未来 30 分钟内已授权临近会议（绝不弹 TCC 弹窗），用于支持音乐 + 会议 Duo 双栏。
        SpatialDockSystemActivityProvider.queryUpcomingMeetingForControlCenter(horizon: 30 * 60) { [weak self] meeting in
            guard let self, self.peekID == id else { return }
            self.peekMeeting = meeting
            if self.currentModeKind == "peek", self.peekExpanded {
                self.presentPeek()
            }
        }
        // Keep the shared cache subscription while the user-owned music
        // shoulder survives. No private poll/monitor; release on expiry,
        // preemption, disable, sleep, lock, or Dock taking ownership.
        peekMediaToken=SpatialDockMediaService.shared.subscribe { [weak self] track,_ in
            guard let self,self.peekID==id else { return }
            self.updatePeekTrack(track)
        }
    }
    private func presentPeek() {
        guard peekID != nil else {return}
        present(mode:.peek(track:peekTrack,usage:peekUsage,expanded:peekExpanded),duration:nil)
    }

    private var keepsCompactMusicPeek: Bool {
        peekTrack != nil && !dockMusicVisible
    }

    private func updatePeekTrack(_ track: SpatialMediaTrack?) {
        guard peekID != nil, peekTrack != track else { return }
        peekTrack = track
        if currentModeKind != "peek" {
            // A higher-priority HUD temporarily owns the same panel. Cache
            // only the selected track; never replace the active notice.
            if track == nil { releasePeek() }
            return
        }
        if !peekExpanded, !peekPointerInside, track == nil {
            cancelNotchPeek()
        } else {
            presentPeek()
        }
    }

    /// The Dock and island share one passive music activity, not two permanent
    /// animated surfaces. An explicit hover still works when the Dock owns it.
    func setDockMusicVisible(_ visible: Bool) {
        guard dockMusicVisible != visible else { return }
        dockMusicVisible = visible
        if visible, peekID != nil, !peekExpanded, !peekPointerInside, peekTrack != nil {
            cancelNotchPeek()
        }
    }
    private func setPeekExpanded(_ expanded:Bool) {
        guard peekID != nil else { return }
        peekWork?.cancel();peekWork=nil
        guard peekExpanded != expanded else { return }
        if !expanded { peekLockedBodyWidth = nil }
        peekExpanded=expanded;presentPeek()
    }
    var hasActiveNotchPeek: Bool { peekID != nil && currentModeKind == "peek" }

    func updateNotchPeekPointer(_ point:CGPoint,clicked:Bool=false) {
        guard peekID != nil,currentModeKind == "peek",let panel,let screen=peekScreen,let geometry=activeNotch else{return}
        let camera=ControlCenterPlacement.notchRect(screen:screen.frame,notch:geometry)
        let inside=ControlCenterHoverPolicy.keepsOpen(pinned:false,card:panel.frame,notch:camera,point:point)
        if clicked && !inside {
            if keepsCompactMusicPeek {
                handlePeekHover(false)
            } else {
                cancelNotchPeek()
            }
            return
        }
        handlePeekHover(inside)
    }
    private func handlePeekHover(_ hovered:Bool) {
        guard let id=peekID,peekPointerInside != hovered else{return}
        peekPointerInside=hovered
        peekWork?.cancel();peekWork=nil
        if hovered { setPeekExpanded(true);return }
        let fold=DispatchWorkItem{ [weak self] in
            guard let self,self.peekID==id else{return}
            self.setPeekExpanded(false)
            guard !self.keepsCompactMusicPeek else { return }
            let close=DispatchWorkItem { [weak self] in
                guard let self,self.peekID==id,!self.peekExpanded,!self.peekPointerInside,
                      !self.keepsCompactMusicPeek else{return}
                self.cancelNotchPeek()
            }
            self.peekWork=close
            // Give a music shoulder time to communicate the fold even when
            // the Dock owns music. An idle controls peek still closes quickly.
            DispatchQueue.main.asyncAfter(deadline:.now()+(self.peekTrack == nil ? 0.20:1.0),execute:close)
        }
        peekWork=fold
        DispatchQueue.main.asyncAfter(deadline:.now()+0.24,execute:fold)
    }
    func updateNotchPeekUsage(_ usage:SpatialDockResourceUsage) {
        guard peekID != nil,peekUsage != usage else{return}
        peekUsage=usage
        if peekExpanded,peekTrack==nil,peekMeeting==nil { peekContent?.update(track:nil,usage:usage,meeting:nil) }
    }
    private func releasePeek() {
        guard peekID != nil else{return}
        peekID=nil;peekScreen=nil;peekTrack=nil;peekMeeting=nil;peekLockedBodyWidth=nil;peekExpanded=false;peekPointerInside=false
        peekOpenControls=nil;peekWork?.cancel();peekWork=nil
        if let token=peekMediaToken { peekMediaToken=nil;SpatialDockMediaService.shared.unsubscribe(token) }
        peekContent?.releaseMedia()
        if currentMode?.isPeek == true { currentMode=nil; currentModeKind="" }
    }
    func cancelNotchPeek() {
        guard peekID != nil else{return}
        let wasPresenting = currentModeKind == "peek"
        releasePeek()
        if wasPresenting { dismissAnimated() }
    }

    /// The expanded control center owns the AppKit top surface. Keep the
    /// live transfer snapshot but retire expired transient content.
    /// Compact music / media that Control Center temporarily hid, restored when it closes.
    private var controlCenterSuspendedMusic: (screen: NSScreen?, track: SpatialMediaTrack)?

    func setControlCenterPresented(_ presented: Bool, restore: Bool = true) {
        guard controlCenterPresented != presented else { return }
        controlCenterPresented = presented
        if presented {
            if let track = peekTrack ?? activeMediaTrack {
                controlCenterSuspendedMusic = (peekScreen ?? panel?.screen ?? presentationScreen, track)
            } else {
                controlCenterSuspendedMusic = nil
            }
            releasePeek()
            releaseInteractiveOverlayResources()
            attachedMediaContent?.releaseMedia();attachedMediaContent?.isHidden=true
            presentationGeneration += 1
            dismissWorkItem?.cancel(); dismissWorkItem = nil
            hoverCollapseWorkItem?.cancel(); hoverCollapseWorkItem = nil
            clearToastStack()
            scrubMeetingContent()
            activeMediaTrack = nil; isMediaHovered = false
            isProgressExpanded = false; isProgressPinnedExpanded = false
            isShowingTransient = false; isVisible = false
            stopEqualizerAnimation(); mediaView?.stopEqualizer(); mediaView?.stopTimelineTimer()
            currentMode = nil; currentModeKind = ""
            islandHeader?.stopMediaMotion()
            panel?.ignoresMouseEvents = true; panel?.orderOut(nil)
        } else {
            isShowingTransient = false
            if restore, AppSettings.shared.dynamicIslandHUDEnabled, !dockTransferVisible, let state = persistentProgress {
                controlCenterSuspendedMusic = nil
                present(mode: .progress(state, expanded: false), duration: nil)
            } else if restore, AppSettings.shared.dynamicIslandHUDEnabled, restoreCompactMusicAfterControlCenter() {
                // Compact music / media is visible again.
            } else if restore {
                controlCenterSuspendedMusic = nil
                notifyIdle()
            } else {
                controlCenterSuspendedMusic = nil
            }
        }
    }

    /// Restores the compact music shoulder (or the media capsule when no notch
    /// peek is available) after Control Center gives the top surface back.
    @discardableResult
    private func restoreCompactMusicAfterControlCenter() -> Bool {
        let remembered = controlCenterSuspendedMusic
        controlCenterSuspendedMusic = nil
        guard !dockMusicVisible else { return false }
        let live = SpatialDockMediaService.shared.currentTrack(keepsPaused: true)
        guard let track = live ?? remembered?.track else { return false }
        let screen = remembered?.screen
            ?? NSScreen.screens.first(where: { notchGeometry(for: $0) != nil })
            ?? panel?.screen
            ?? NSScreen.main
        guard let screen else { return false }
        if peekIsEnabled(), notchGeometry(for: screen) != nil,
           !IslandPresentationPolicy.supportsNativeIsland(model: IslandPresentationPolicy.hardwareModel) {
            let id = UUID()
            peekID = id
            peekScreen = screen
            peekTrack = track
            peekMeeting = nil
            peekLockedBodyWidth = nil
            peekOpenControls = nil
            peekExpanded = false
            peekPointerInside = false
            isShowingTransient = false
            presentPeek()
            // subscribe() publishes immediately. When the shared cache has not
            // observed playback yet, that first nil must not erase the track
            // Control Center hid. Later nil updates still clear a stopped song.
            let ignoreInitialNil = live == nil
            var awaitingSeed = true
            peekMediaToken = SpatialDockMediaService.shared.subscribe(keepsPaused: true) { [weak self] track, _ in
                guard let self, self.peekID == id else { return }
                if awaitingSeed {
                    awaitingSeed = false
                    if track == nil && ignoreInitialNil { return }
                }
                self.updatePeekTrack(track)
            }
            return isVisible && currentModeKind == "peek"
        }
        guard AppSettings.shared.systemMediaVolumeHUDEnabled,
              !SpatialDockController.shared.isShowingActivity(.music) else { return false }
        activeMediaTrack = track
        isShowingTransient = true
        present(mode: .media(track: track, expanded: false), duration: 3.6)
        return isVisible && currentModeKind == "media"
    }

    /// 输入法自动切换瞬态提示：融入灵动岛瞬态层，避免与独立输入法小窗双窗重叠。
    func showInputSource(badge: String, name: String, appName: String?) {
        guard !controlCenterPresented, AppSettings.shared.dynamicIslandHUDEnabled else { return }
        let title = badge.isEmpty ? name : "\(badge) · \(name)"
        showStatus(
            symbol: "keyboard",
            title: title,
            detail: appName,
            accentColor: .controlAccentColor,
            duration: 1.4
        )
    }

    /// 拖动文件逼近屏幕顶部中央热区时弹性展开三区靶区（暂存架 / 隔空投送 / 快转压缩）。
    func beginNotchDropZone(on screen: NSScreen) {
        guard !controlCenterPresented,
              AppSettings.shared.dynamicIslandHUDEnabled,
              AppSettings.shared.notchDropZoneEnabled else { return }
        dropZoneDismissWork?.cancel()
        dropZoneDismissWork = nil
        dropZoneScreen = screen
        if currentModeKind == "dropZone" && dropZoneConvertURLs == nil && isVisible { return }
        dropZoneConvertURLs = nil
        isShowingTransient = true
        present(mode: .dropZone(convertURLs: nil), duration: nil)
    }

    /// 左键拖拽结束回调：若用户未将文件松手在靶区内且未进入快转动作栏，则短延迟后以临界阻尼退场收起。
    func notifyExternalFileDragEnded() {
        guard currentModeKind == "dropZone", dropZoneConvertURLs == nil else { return }
        dropZoneDismissWork?.cancel()
        let gen = presentationGeneration
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.currentModeKind == "dropZone", self.dropZoneConvertURLs == nil,
                  self.presentationGeneration == gen else { return }
            self.dropZoneDismissWork = nil
            self.dropZoneScreen = nil
            self.dismissAnimated()
        }
        dropZoneDismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: work)
    }

    /// 捕获新截图后在顶部灵动岛呈现 4 秒轻预览卡片（支持直接拖出缩略图及 OCR / AirDrop / 留架）。
    func showScreenshotPreview(url: URL) {
        guard !controlCenterPresented,
              AppSettings.shared.dynamicIslandHUDEnabled,
              AppSettings.shared.islandScreenshotPreviewEnabled,
              FileManager.default.fileExists(atPath: url.path) else { return }
        dropZoneDismissWork?.cancel()
        dropZoneDismissWork = nil
        dropZoneConvertURLs = nil
        screenshotCardURL = url
        isScreenshotCardHovered = false
        isShowingTransient = true
        present(mode: .screenshot(url: url), duration: 4.0)
    }

    private func handleDropZoneAction(_ zone: DynamicIslandDropZoneView.Zone, urls: [URL]) {
        dropZoneDismissWork?.cancel()
        dropZoneDismissWork = nil
        let validURLs = urls.filter { $0.isFileURL && FileManager.default.fileExists(atPath: $0.path) }
        guard !validURLs.isEmpty else {
            dismissAnimated()
            return
        }
        switch zone {
        case .shelf:
            dropZoneConvertURLs = nil
            dropZoneScreen = nil
            let added = FileShelfService.shared.add(urls: validURLs)
            showStatus(
                symbol: "tray.and.arrow.down.fill",
                title: L("已收入暂存架", "Added to Shelf"),
                detail: added > 0 ? L("\(added) 项", "\(added) item(s)") : L("已在暂存架中", "Already in Shelf"),
                accentColor: .controlAccentColor,
                duration: 1.8
            )
        case .airDrop:
            dropZoneConvertURLs = nil
            dropZoneScreen = nil
            let anchorWindow = panel
            dismissAnimated()
            AirDropCoordinator.shared.send(validURLs, from: anchorWindow)
        case .quickConvert:
            let actions = DynamicIslandDropZoneView.quickActions(for: validURLs)
            guard !actions.isEmpty else {
                dropZoneConvertURLs = nil
                dropZoneScreen = nil
                showStatus(
                    symbol: "exclamationmark.triangle.fill",
                    title: L("不支持该格式快转", "Unsupported Format"),
                    detail: L("支持图片、PDF 与视频文件", "Supports Image, PDF & Video"),
                    accentColor: .systemOrange,
                    duration: 2.0
                )
                return
            }
            dropZoneConvertURLs = validURLs
            present(mode: .dropZone(convertURLs: validURLs), duration: 8.0)
        }
    }

    private func executeDropZoneQuickConvert(action: MediaQuickAction, urls: [URL]) {
        dropZoneDismissWork?.cancel()
        dropZoneDismissWork = nil
        dropZoneConvertURLs = nil
        dropZoneScreen = nil
        showStatus(
            symbol: action.symbolName,
            title: L("正在处理…", "Processing…"),
            detail: action.menuTitle,
            accentColor: .controlAccentColor,
            duration: 10.0
        )
        Task.detached(priority: .userInitiated) {
            let result = MediaQuickActionService.executeSync(action: action, urls: urls)
            await MainActor.run {
                DynamicIslandHUD.shared.showStatus(
                    symbol: result.outputURLs.isEmpty ? "exclamationmark.triangle.fill" : "checkmark.circle.fill",
                    title: result.outputURLs.isEmpty ? L("快转未完成", "Conversion Incomplete") : L("快转完成", "Done"),
                    detail: result.summaryText,
                    accentColor: result.outputURLs.isEmpty ? .systemOrange : .systemGreen,
                    duration: 2.6
                )
            }
        }
    }

    private func handleScreenshotHoverChanged(_ hovered: Bool) {
        guard isVisible, currentModeKind == "screenshot" else { return }
        isScreenshotCardHovered = hovered
        if hovered {
            dismissWorkItem?.cancel()
            dismissWorkItem = nil
        } else {
            let gen = presentationGeneration
            let work = DispatchWorkItem { [weak self] in
                guard let self, !self.isScreenshotCardHovered, self.currentModeKind == "screenshot",
                      self.presentationGeneration == gen else { return }
                self.promoteNextStackedToastOrDismiss(wasTransient: true)
            }
            dismissWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
        }
    }

    private func runScreenshotOCR(for url: URL) {
        dismissAnimated()
        showStatus(
            symbol: "text.viewfinder",
            title: L("正在识别文字…", "Recognizing Text…"),
            detail: url.lastPathComponent,
            accentColor: .controlAccentColor,
            duration: 6.0
        )
        Task.detached(priority: .userInitiated) {
            let recognized = Self.performScreenshotOCROffMain(at: url)
            await MainActor.run {
                if let text = recognized, !text.isEmpty {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    DynamicIslandHUD.shared.showStatus(
                        symbol: "checkmark.circle.fill",
                        title: L("已复制识别文字", "Copied OCR Text"),
                        detail: String(text.replacingOccurrences(of: "\n", with: " ").prefix(28)),
                        accentColor: .systemGreen,
                        duration: 2.2
                    )
                } else {
                    DynamicIslandHUD.shared.showStatus(
                        symbol: "text.viewfinder",
                        title: L("未识别到文字", "No Text Found"),
                        detail: url.lastPathComponent,
                        accentColor: .secondaryLabelColor,
                        duration: 1.8
                    )
                }
            }
        }
    }

    nonisolated private static func performScreenshotOCROffMain(at url: URL) -> String? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
            let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            let joined = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            return joined.isEmpty ? nil : joined
        } catch {
            return nil
        }
    }

    private func releaseInteractiveOverlayResources() {
        dropZoneDismissWork?.cancel()
        dropZoneDismissWork = nil
        dropZoneConvertURLs = nil
        dropZoneScreen = nil
        screenshotCardURL = nil
        isScreenshotCardHovered = false
        dropZoneView?.reset()
        screenshotCardView?.releaseResources()
    }

    func dismissImmediately() {
        releasePeek()
        releaseInteractiveOverlayResources()
        attachedMediaContent?.releaseMedia();attachedMediaContent?.isHidden=true
        presentationGeneration += 1
        dismissWorkItem?.cancel()
        dismissWorkItem = nil
        hoverCollapseWorkItem?.cancel()
        hoverCollapseWorkItem = nil
        nativeProgress.end()
        activeProgressID = nil
        persistentProgress = nil
        isProgressExpanded = false
        isProgressPinnedExpanded = false
        activeMediaTrack = nil
        isMediaHovered = false
        scrubMeetingContent()
        clearToastStack()
        isShowingTransient = false
        stopEqualizerAnimation()
        mediaView?.stopEqualizer()
        mediaView?.stopTimelineTimer()
        isVisible = false
        currentMode = nil
        if let layer = glassView?.layer {
            FinderMotion.clearSpringTracks(for: layer)
            layer.removeAllAnimations()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.transform = CATransform3DIdentity
            CATransaction.commit()
        }
        islandHeader?.stopMediaMotion()
        panel?.ignoresMouseEvents = true
        panel?.orderOut(nil)
        // Explicit dismissal is not an idle invitation to present another HUD.
    }

    func recoverOrphanedNativeActivities() { nativeProgress.recoverOrphans() }
    var nativeCleanupPending: Bool { nativeProgress.hasPendingCleanup }
    func finishNativeForTermination() async { await nativeProgress.finishForTermination() }

    func handleNativeAction(token: String, cancel: Bool) {
        guard !token.isEmpty, nativeProgress.matches(token: token),
              let state = persistentProgress, state.id == nativeProgress.activeID else { return }
        if cancel { state.onCancel?() } else { openTransferDetails() }
    }

    private func notifyIdle() {
        NotificationCenter.default.post(name: Self.didBecomeIdle, object: self)
    }

    // MARK: - Interactive Hover & Micro-Control Actions

    private func toggleProgressExpanded() {
        guard let active = persistentProgress, !isShowingTransient else { return }
        hoverCollapseWorkItem?.cancel()
        hoverCollapseWorkItem = nil
        isProgressExpanded.toggle()
        isProgressPinnedExpanded = isProgressExpanded
        present(mode: .progress(active, expanded: isProgressExpanded), duration: nil)
    }

    private func handleProgressHoverChanged(_ hovered: Bool) {
        guard let active = persistentProgress, !isShowingTransient, currentModeKind == "progress" else { return }
        hoverCollapseWorkItem?.cancel()
        hoverCollapseWorkItem = nil
        if hovered {
            guard !isProgressExpanded else { return }
            isProgressExpanded = true
            present(mode: .progress(active, expanded: true), duration: nil)
        } else {
            guard isProgressExpanded, !isProgressPinnedExpanded else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self, let active = self.persistentProgress,
                      !self.isShowingTransient, self.currentModeKind == "progress",
                      !self.isProgressPinnedExpanded else { return }
                self.isProgressExpanded = false
                self.present(mode: .progress(active, expanded: false), duration: nil)
            }
            hoverCollapseWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.30, execute: work)
        }
    }

    private func handleMediaHoverChanged(_ hovered: Bool) {
        guard currentModeKind == "media", let track = activeMediaTrack, isVisible else { return }
        hoverCollapseWorkItem?.cancel()
        hoverCollapseWorkItem = nil
        isMediaHovered = hovered
        if hovered {
            dismissWorkItem?.cancel()
            dismissWorkItem = nil
            present(mode: .media(track: track, expanded: true), duration: nil)
        } else {
            let work = DispatchWorkItem { [weak self] in
                guard let self, !self.isMediaHovered, self.currentModeKind == "media",
                      let track = self.activeMediaTrack, self.isVisible else { return }
                self.present(mode: .media(track: track, expanded: false), duration: 1.6)
            }
            hoverCollapseWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
        }
    }

    /// Update a currently visible media card from a verified snapshot without
    /// starting a new transient notification or extending its lifetime.
    func refreshCurrentMediaTrack(_ track: SpatialMediaTrack) {
        guard currentModeKind == "media", isVisible, let current = activeMediaTrack,
              current.matchesTransportTrack(track) else { return }
        activeMediaTrack = track
        if activeNotch != nil {
            if isMediaHovered { attachedMediaContent?.update(track:track,usage:.init()) }
            else {
                islandHeader?.update(symbol:"record.circle",value:"",
                    title:[track.title,track.artist].filter{ !$0.isEmpty }.joined(separator:" · "),
                    artworkData:track.artwork,interactive:true,
                    trailingSymbol:track.playing ? "waveform":"pause.fill",mediaPlaying:track.playing,mediaSource:track.source)
            }
        } else { mediaView?.update(track: track, expanded: isMediaHovered, animated: false) }
    }

    private func performMediaCommand(_ command: SpatialMediaCommand) {
        guard let track = activeMediaTrack, track.canPerform(command) else { return }
        // Never flip play/pause before dispatch is accepted and real playback
        // is confirmed. A failed/mismatched command must keep the original UI.
        SpatialDockMediaService.shared.perform(command, source: track.source, expectedBundleID: track.resolvedBundleID) { [weak self] success in
            guard let self, self.currentModeKind == "media", self.isVisible,
                  let current = self.activeMediaTrack, current.matchesTransportTrack(track) else { return }
            if !success {
                self.mediaView?.update(track: current, expanded: self.isMediaHovered, animated: false)
                NSSound.beep()
            }
        }
    }

    private func openActiveMediaPlayer() {
        guard let track = activeMediaTrack, let bundleID = track.resolvedBundleID else { return }
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: appURL, configuration: config) { _, _ in }
        }
    }

    private func handleMeetingHoverChanged(_ hovered: Bool) {
        guard currentModeKind == "meeting", let meeting = activeMeeting, isVisible else { return }
        hoverCollapseWorkItem?.cancel()
        hoverCollapseWorkItem = nil
        isMeetingHovered = hovered
        if hovered {
            dismissWorkItem?.cancel()
            dismissWorkItem = nil
            present(mode: .meeting(meeting, expanded: true), duration: nil)
        } else {
            let work = DispatchWorkItem { [weak self] in
                guard let self, !self.isMeetingHovered, self.currentModeKind == "meeting",
                      let meeting = self.activeMeeting, self.isVisible else { return }
                self.present(mode: .meeting(meeting, expanded: false), duration: 2.0)
            }
            hoverCollapseWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
        }
    }

    private func dismissMeetingAndRestoreIfNeeded() {
        guard isVisible, currentModeKind == "meeting", activeMeeting != nil else { return }
        hoverCollapseWorkItem?.cancel()
        hoverCollapseWorkItem = nil
        dismissWorkItem?.cancel()
        dismissWorkItem = nil
        activeMeeting = nil
        meetingActionInFlight = nil
        isMeetingHovered = false
        isShowingTransient = false
        if !dockTransferVisible, let active = persistentProgress {
            present(mode: .progress(active, expanded: isProgressExpanded), duration: nil)
        } else {
            dismissAnimated()
        }
    }

    private func joinActiveMeeting() {
        performAuthorizedMeetingAction(openLink: true)
    }

    private func openCalendarApp() {
        performAuthorizedMeetingAction(openLink: false)
    }

    private func performAuthorizedMeetingAction(openLink: Bool) {
        guard isVisible, currentModeKind == "meeting", let meeting = activeMeeting,
              meetingActionInFlight == nil else { return }
        let id = meeting.id
        meetingActionInFlight = id
        SpatialDockSystemActivityProvider.validateCalendarReadAccess { [weak self] authorized in
            Task { @MainActor [weak self] in
                guard let self, self.meetingActionInFlight == id else { return }
                self.meetingActionInFlight = nil
                guard self.isVisible, self.currentModeKind == "meeting",
                      let current = self.activeMeeting, current.id == id else { return }
                guard authorized else {
                    self.clearMeetingReminder()
                    return
                }
                if openLink, let url = current.meetingURL {
                    NSWorkspace.shared.open(url)
                } else if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
                    let config = NSWorkspace.OpenConfiguration()
                    config.activates = true
                    NSWorkspace.shared.openApplication(at: appURL, configuration: config) { _, _ in }
                }
                self.dismissMeetingAndRestoreIfNeeded()
            }
        }
    }

    private func openTransferDetails() {
        let handler = persistentProgress?.onOpenDetails
        if isProgressExpanded {
            isProgressExpanded = false
            isProgressPinnedExpanded = false
            if let active = persistentProgress, !isShowingTransient {
                present(mode: .progress(active, expanded: false), duration: nil)
            }
        }
        if let handler {
            handler()
        } else {
            NSApp.activate(ignoringOtherApps: true)
            TransferWindowController.shared.showWindow(nil)
            TransferWindowController.shared.window?.makeKeyAndOrderFront(nil)
        }
    }

    // MARK: - Core Presentation & Continuous Spring Morph

    private func present(mode: Mode, duration: TimeInterval?) {
        if !mode.isPeek {
            if peekID != nil, keepsCompactMusicPeek {
                // Suspend just the presentation for volume, transfer, or a
                // meeting. Keep the one cache subscription while the other
                // activity owns the window, so restoration uses the live song.
                peekWork?.cancel(); peekWork=nil
                peekExpanded=false; peekPointerInside=false
                peekContent?.releaseMedia(); peekContent?.isHidden=true
            } else { releasePeek() }
        }
        if case .media = mode {} else { attachedMediaContent?.releaseMedia();attachedMediaContent?.isHidden=true }
        guard !controlCenterPresented else { isShowingTransient = false; return }
        // A non-meeting transient (e.g. volume) may still preempt a reminder.
        // Drop the old meeting's model and cached action/text rather than
        // allowing a later stale mouse event to open its URL.
        if case .meeting = mode {
            hasCachedMeetingContent = true
        } else if hasCachedMeetingContent || activeMeeting != nil || currentModeKind == "meeting" {
            scrubMeetingContent()
        }
        if case .dropZone = mode {} else {
            dropZoneDismissWork?.cancel()
            dropZoneDismissWork = nil
            dropZoneConvertURLs = nil
            dropZoneScreen = nil
        }
        if case .screenshot = mode {} else {
            screenshotCardURL = nil
            isScreenshotCardHovered = false
            screenshotCardView?.releaseResources()
        }
        let screen: NSScreen?
        if mode.isPeek { screen = peekScreen }
        else if case .dropZone = mode { screen = dropZoneScreen ?? targetScreen() }
        else { screen = targetScreen() }
        let notch = screen.flatMap { notchGeometry(for: $0) }
        let displayID = (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        let nativeDisplay = displayID.map { CGDisplayIsBuiltin($0) != 0 } ?? false
        if allowsNativeProgress, case .progress(let state, _) = mode,
           nativeProgress.present(id: state.id, symbol: state.symbol, fraction: state.fraction,
                                  canCancel: state.onCancel != nil, onNativeDisplay: nativeDisplay,
                                  onLost: { [weak self] id in
                                      guard let self, self.activeProgressID == id,
                                            !self.dockTransferVisible, !self.isShowingTransient,
                                            AppSettings.shared.dynamicIslandHUDEnabled,
                                            let state = self.persistentProgress else { return }
                                      self.present(mode: .progress(state, expanded: false), duration: nil)
                                  }) {
            // The accepted native activity owns this progress. No parallel
            // AppKit progress panel, even if the system later chooses menu bar.
            clearToastStack()
            dismissWorkItem?.cancel()
            dismissWorkItem = nil
            hoverCollapseWorkItem?.cancel()
            hoverCollapseWorkItem = nil
            presentationGeneration += 1
            isVisible = false
            currentModeKind = "nativeProgress"
            currentMode = mode
            islandHeader?.stopMediaMotion()
            panel?.orderOut(nil)
            return
        }
        ensurePanel()
        guard let panel, let glassView, let contentHost else { return }
        presentationGeneration += 1

        dismissWorkItem?.cancel()
        dismissWorkItem = nil

        currentMode = mode
        presentationScreen = screen
        // Do not paint over a real Dynamic Island owned by ActivityKit.
        // Older physical notches use the attached compatibility header.
        let attached = allowsAttachedNotch && notch != nil && !IslandPresentationPolicy.supportsNativeIsland(model: IslandPresentationPolicy.hardwareModel)
        let wasAttached = activeNotch != nil
        let previousModeKind = currentModeKind
        activeNotch = attached ? notch : nil
        let isStatusMode: Bool
        if case .status = mode {
            isStatusMode = true
        } else {
            isStatusMode = false
            clearToastStack()
        }
        let targetSize = buildOrUpdateContent(for: mode, in: contentHost)
        let showBody: Bool
        switch mode {
        case .progress(_, let expanded), .media(_, let expanded), .meeting(_, let expanded), .peek(_,_,let expanded): showBody = expanded
        case .meter: showBody = false
        case .status, .dropZone, .screenshot, .fileResult: showBody = true
        }
        let stackBackCount = (!attached && isStatusMode) ? max(0, min(Self.maxToastStackDepth - 1, statusToastStack.count - 1)) : 0
        let stackExtraHeight = CGFloat(stackBackCount) * Self.toastStackPeekStep
        let targetFrame: NSRect
        if let activeNotch, let screen {
            targetFrame = activeNotch.frame(on: screen.frame, body: showBody ? targetSize : nil)
        } else {
            var frame = computeTopDockedFrame(for: targetSize, screen: screen)
            if stackExtraHeight > 0 {
                frame.origin.y -= stackExtraHeight
                frame.size.height += stackExtraHeight
            }
            targetFrame = frame
        }
        let islandTargetChanged = requestedIslandFrame.map { !rectsNearlyEqual($0, targetFrame) } ?? true
        let animateIslandMorph = attached && wasAttached && isVisible &&
            mode.isInteractive && previousModeKind == currentModeKind && !FinderMotion.shouldReduceMotion
        requestedIslandFrame = attached ? targetFrame : nil
        configureIsland(mode: mode, showBody: showBody, targetFrame: targetFrame,
                        preferredBodySize: targetSize, animateBody: animateIslandMorph,
                        stackBackCount: stackBackCount)

        let desiredIgnoresMouse = !mode.isInteractive
        if panel.ignoresMouseEvents != desiredIgnoresMouse {
            panel.ignoresMouseEvents = desiredIgnoresMouse
        }

        glassView.setReadableControls(currentModeKind != "meter")
        glassView.refreshAppearance()

        let frameChanged = !rectsNearlyEqual(panel.frame, targetFrame)

        if !isVisible {
            let wasOnScreen = panel.isVisible
            isVisible = true
            if frameChanged {
                panel.setFrame(targetFrame, display: true)
            }
            panel.contentView?.layoutSubtreeIfNeeded()
            if !wasOnScreen { panel.orderFrontRegardless() }

            if FinderMotion.shouldReduceMotion || attached {
                panel.alphaValue = 1
            } else {
                animateContinuousEntrance(panel: panel, glassView: glassView, resuming: wasOnScreen)
            }
        } else {
            // The entrance already targets identity. Retarget only if the
            // model actually differs; a burst of meter values must not start
            // three new spring animations per update.
            if !attached, !FinderMotion.shouldReduceMotion, let layer = glassView.layer,
               !CATransform3DIsIdentity(layer.transform) {
                animateCapsuleTransformSpring(
                    layer: layer,
                    fallbackScaleX: 1.0,
                    fallbackScaleY: 1.0,
                    fallbackTranslationY: 0.0,
                    targetScaleX: 1.0,
                    targetScaleY: 1.0,
                    targetTranslationY: 0.0,
                    stiffness: 440,
                    damping: 30,
                    mass: 0.85
                )
            }

            if FinderMotion.shouldReduceMotion || (attached && !animateIslandMorph) {
                if frameChanged { panel.setFrame(targetFrame, display: true) }
                panel.contentView?.layoutSubtreeIfNeeded()
                if panel.alphaValue < 0.99 { panel.alphaValue = 1 }
            } else if attached {
                // A single window morphs around its fixed physical top.
                // Repeated meter/progress events do not restart this animation.
                if frameChanged && islandTargetChanged {
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = 0.20
                        context.timingFunction = FinderMotion.Timing.easeOutExpo
                        panel.animator().setFrame(targetFrame, display: true)
                    }
                } else if !frameChanged {
                    panel.contentView?.layoutSubtreeIfNeeded()
                }
                if panel.alphaValue < 0.99 { panel.alphaValue = 1 }
            } else if frameChanged || panel.alphaValue < 0.99 {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.22
                    ctx.timingFunction = FinderMotion.Timing.easeOutExpo
                    if frameChanged {
                        panel.animator().setFrame(targetFrame, display: true)
                    }
                    if panel.alphaValue < 0.99 {
                        panel.animator().alphaValue = 1
                    }
                }
            }
        }

        islandHeader?.refreshMediaMotion()
        if let duration {
            let generation = presentationGeneration
            let wasTransient = mode.isTransient
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.presentationGeneration == generation else { return }
                self.promoteNextStackedToastOrDismiss(wasTransient: wasTransient)
            }
            dismissWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
        }
    }

    private func rectsNearlyEqual(_ a: NSRect, _ b: NSRect) -> Bool {
        abs(a.origin.x - b.origin.x) < 0.5
            && abs(a.origin.y - b.origin.y) < 0.5
            && abs(a.size.width - b.size.width) < 0.5
            && abs(a.size.height - b.size.height) < 0.5
    }

    private func ensurePanel() {
        if panel != nil { return }

        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 272, height: 44),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = FinderOverlayLevel.dynamicIslandHUD
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.animationBehavior = .none

        let root = IslandHoverRootView(frame: NSRect(x: 0, y: 0, width: 272, height: 44))
        root.wantsLayer = true
        p.contentView = root

        let glass = ReadableLiquidGlassCapsuleView(cornerRadius: 22)
        glass.frame = root.bounds
        glass.translatesAutoresizingMaskIntoConstraints = true
        root.addSubview(glass)
        root.body = glass
        let header = IslandNotchHeaderView(frame: .zero)
        root.addSubview(header, positioned: .below, relativeTo: glass)
        root.header = header
        header.isHidden = true
        header.onPress = { [weak self] in self?.handleIslandPress() }
        root.onHover = { [weak self] hovered in self?.handleIslandHover(hovered) }
        root.onScrollWheel = { [weak self] deltaY in self?.handleIslandScrollVolume(deltaY: deltaY) }
        self.islandHeader = header

        let host = NSView()
        host.translatesAutoresizingMaskIntoConstraints = false
        glass.contentContainer.addSubview(host)

        let bodyBottom = host.bottomAnchor.constraint(equalTo: glass.contentContainer.bottomAnchor)
        // The child may switch from 46 to 124 pt before the window frame
        // changes. The final layout still fills the glass, but this flexible
        // transition pin prevents conflicting required constraints mid-morph.
        bodyBottom.priority = NSLayoutConstraint.Priority(999)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: glass.contentContainer.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: glass.contentContainer.trailingAnchor),
            host.topAnchor.constraint(equalTo: glass.contentContainer.topAnchor),
            bodyBottom
        ])

        self.panel = p
        self.glassView = glass
        self.contentHost = host
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isVisible, let mode = self.currentMode else { return }
                // Existing expiry stays authoritative; only reflow geometry.
                self.presentationScreen = nil
                self.repositionVisibleIsland(mode: mode)
            }
        }
    }

    // MARK: - Top-Docked Geometry (Notch-Aware)

    private func targetScreen() -> NSScreen? {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        if isVisible, let id = presentationScreen?.deviceDescription[key] as? NSNumber,
           let screen = NSScreen.screens.first(where: { ($0.deviceDescription[key] as? NSNumber) == id }) {
            return screen
        }
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func notchGeometry(for screen: NSScreen) -> IslandNotchGeometry? {
        let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        if let geometry = IslandNotchGeometry(frame: screen.frame, safeTop: screen.safeAreaInsets.top,
                left: screen.auxiliaryTopLeftArea, right: screen.auxiliaryTopRightArea) {
            if let id { lastNotches[id] = geometry }
            return geometry
        }
        // Some fullscreen/menu-bar transitions temporarily omit auxiliary
        // areas. Only reuse a measured gap if its coordinates still fit.
        if let id, let cached = lastNotches[id], screen.safeAreaInsets.top > 0,
           abs(cached.height-screen.safeAreaInsets.top) < 1,
           abs(cached.center-screen.frame.midX) < 2 { return cached }
        return nil
    }

    /// 悬停顶部灵动岛滚动滚轮微调系统音量：30ms 节流合并步进并走后台 CoreAudio 异步写入，不增加任何全局轮询。
    private func handleIslandScrollVolume(deltaY: CGFloat) {
        guard AppSettings.shared.dynamicIslandHUDEnabled,
              AppSettings.shared.islandScrollVolumeEnabled,
              !controlCenterPresented else { return }
        let step = Float(max(-0.08, min(0.08, deltaY * 0.008)))
        scrollVolumeAccumulator += step
        guard scrollVolumeThrottleWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.scrollVolumeThrottleWork = nil
            let delta = self.scrollVolumeAccumulator
            self.scrollVolumeAccumulator = 0
            guard abs(delta) >= 0.002 else { return }
            SystemHUDMonitorService.shared.adjustOutputVolume(by: delta) { [weak self] state in
                guard let self, let vol = state.volume else { return }
                let symbol: String
                if state.isMuted || vol <= 0.001 { symbol = "speaker.slash.fill" }
                else if vol < 0.33 { symbol = "speaker.wave.1.fill" }
                else if vol < 0.67 { symbol = "speaker.wave.2.fill" }
                else { symbol = "speaker.wave.3.fill" }
                self.showMeter(symbol: symbol, label: L("音量", "Volume"), level: Double(vol), accentColor: .controlAccentColor, isMuted: state.isMuted)
            }
        }
        scrollVolumeThrottleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03, execute: work)
    }

    private func computeTopDockedFrame(for size: NSSize, screen: NSScreen?) -> NSRect {
        guard let screen else { return NSRect(x: 400, y: 800, width: size.width, height: size.height) }
        // 多屏及窄幅副屏下按 visibleFrame 水平夹紧，防止无刘海悬浮胶囊越界或被侧边 Dock 截断。
        let visible = screen.visibleFrame
        let clampedWidth = min(size.width, max(180, visible.width - 16))
        let top = min(visible.maxY, screen.frame.maxY - screen.safeAreaInsets.top)
        let idealX = (screen.frame.midX - clampedWidth / 2).rounded()
        let clampedX = max(visible.minX + 8, min(idealX, visible.maxX - clampedWidth - 8))
        return CGRect(x: clampedX, y: (top - size.height - 8).rounded(),
                      width: clampedWidth, height: size.height)
    }

    private func configureIsland(mode: Mode, showBody: Bool, targetFrame: CGRect, preferredBodySize: CGSize,
                                 animateBody: Bool = false, stackBackCount: Int = 0) {
        guard let panel, let root = panel.contentView as? IslandHoverRootView,
              let header = islandHeader, let glassView else { return }
        let attached = activeNotch != nil
        let wasBodyVisible = root.bodyVisible
        if attached && !root.attached, let layer = glassView.layer {
            FinderMotion.clearSpringTracks(for: layer)
            layer.removeAllAnimations()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            layer.transform = CATransform3DIdentity
            CATransaction.commit()
        }
        let headerHeight = activeNotch?.height ?? 0
        let stackInset = (!attached && stackBackCount > 0) ? CGFloat(stackBackCount) * Self.toastStackPeekStep : 0
        let bodyVisible = !attached || showBody
        let bodyTargetSize = attached
            ? CGSize(width: max(1, targetFrame.width - 2*(activeNotch?.shoulderFlare ?? 0)),
                     height: showBody ? preferredBodySize.height : 0)
            : preferredBodySize
        let geometryChanged = root.attached != attached || root.headerHeight != headerHeight ||
            root.stackBottomInset != stackInset || root.bodyVisible != bodyVisible || root.bodyTargetSize != bodyTargetSize
        if geometryChanged {
            #if DEBUG
            motionFixtureGeometryPasses += 1
            #endif
            root.attached = attached
            root.layer?.masksToBounds = attached
            root.headerHeight = headerHeight
            root.stackBottomInset = stackInset
            root.bodyVisible = bodyVisible
            root.bodyTargetSize = bodyTargetSize
        }
        root.tracksIsland = attached && mode.isInteractive
        if header.isHidden == attached { header.isHidden = !attached }
        if glassView.isHidden == bodyVisible { glassView.isHidden = !bodyVisible }
        glassView.setIslandContentOnly(attached)
        let targetLevel: NSWindow.Level = attached ? .init(rawValue: NSWindow.Level.mainMenu.rawValue+3) : .statusBar
        if panel.level != targetLevel { panel.level = targetLevel }
        if panel.hasShadow == attached { panel.hasShadow = !attached }
        if attached, let activeNotch {
            if header.geometry != activeNotch { header.geometry = activeNotch }
            header.showsShoulders = !showBody
            switch mode {
            case .progress(let state, _):
                let value = state.fraction.flatMap { $0.isFinite ? "\(Int((min(1,max(0,$0))*100).rounded()))%" : nil } ?? "…"
                header.update(symbol: state.symbol, value: value, title: state.title, interactive: true)
            case .media(let track, _):
                header.update(symbol: "record.circle",
                              value: "", title: [track.title, track.artist].filter { !$0.isEmpty }.joined(separator: " · "),
                              artworkData: track.artwork, interactive: true,
                              trailingSymbol: track.playing ? "waveform" : "pause.fill", mediaPlaying: track.playing, mediaSource: track.source)
                if !showBody { mediaView?.stopEqualizer(); mediaView?.stopTimelineTimer() }
            case .meeting(let meeting, _):
                header.update(symbol: "calendar", value: "", title: meeting.title + " · " + meeting.detail, interactive: true, trailingSymbol: "clock")
            case .meter(let symbol, let label, let value, _, let muted):
                header.update(symbol: symbol, value: muted ? "0%" : "\(Int((min(1,max(0,value))*100).rounded()))%", title: label)
            case .peek(let track,_,_):
                if let track {
                    header.update(symbol:"record.circle",value:"",title:[track.title,track.artist].filter{ !$0.isEmpty }.joined(separator:" · "),artworkData:track.artwork,interactive:true,trailingSymbol:track.playing ? "waveform" : "pause.fill",mediaPlaying:track.playing,mediaSource:track.source)
                } else {
                    header.update(symbol:"waveform.path.ecg",value:"",title:L("控制中心","Control Center"),interactive:true,trailingSymbol:"slider.horizontal.3")
                }
            case .status(let symbol, let title, let detail, _):
                header.update(symbol: symbol, value: detail ?? "", title: title)
            case .dropZone(let convertURLs):
                header.update(
                    symbol: convertURLs == nil ? "tray.and.arrow.down.fill" : "wand.and.stars",
                    value: "",
                    title: convertURLs == nil ? L("投递到灵动岛", "Drop into Island") : L("选择快转操作", "Quick Convert"),
                    interactive: true
                )
            case .screenshot(let url):
                header.update(
                    symbol: "camera.viewfinder",
                    value: "",
                    title: L("新截图", "New Screenshot") + " · " + url.lastPathComponent,
                    interactive: true
                )
            case .fileResult(let content):
                header.update(symbol: content.symbol, value: content.breadcrumb, title: content.title)
            }
        }
        // Size the real glass content before the window changes. In compact
        // mode retain the last usable body frame rather than constraining it
        // to zero (hidden Auto Layout rows still carry constraints).
        if geometryChanged && root.bodyVisible {
            let bodyWidth = attached ? max(1, root.bodyTargetSize.width) : targetFrame.width
            let bottomInset = root.stackBottomInset
            glassView.frame = CGRect(x: (targetFrame.width-bodyWidth)/2, y: bottomInset,
                                    width: bodyWidth, height: max(1, targetFrame.height - root.headerHeight - bottomInset))
        }
        if geometryChanged || toastStackBackCards.filter({ !$0.isHidden }).count != (attached ? 0 : stackBackCount) {
            updateToastStackBackCards(count: attached ? 0 : stackBackCount, frontFrame: glassView.frame, animated: isVisible)
        }
        // Shape always follows the real window bounds via root.layout() while
        // the WindowServer animates. A meter/progress-only update does not
        // reassign the body frame or invalidate that layout.
        if geometryChanged {
            if header.frame != root.bounds { header.frame = root.bounds }
            root.needsLayout = true
        }
        // Animate the controls, never the camera bridge. A frame resized
        // immediately avoids stealing clicks in an invisible expanding canvas.
        if animateBody, showBody, !wasBodyVisible {
            glassView.alphaValue = 0.65
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.14
                context.timingFunction = FinderMotion.Timing.easeOut
                glassView.animator().alphaValue = 1
            }
        } else if glassView.alphaValue < 1 {
            glassView.alphaValue = 1
        }
    }

    private func repositionVisibleIsland(mode: Mode) {
        guard let panel, let host = contentHost else { return }
        let screen: NSScreen?
        if mode.isPeek { screen = peekScreen }
        else if case .dropZone = mode { screen = dropZoneScreen ?? targetScreen() }
        else { screen = targetScreen() }
        presentationScreen = screen
        activeNotch = !allowsAttachedNotch || IslandPresentationPolicy.supportsNativeIsland(model: IslandPresentationPolicy.hardwareModel)
            ? nil : screen.flatMap { notchGeometry(for: $0) }
        let size = buildOrUpdateContent(for: mode, in: host)
        let showBody: Bool
        switch mode {
        case .progress(_, let expanded), .media(_, let expanded), .meeting(_, let expanded), .peek(_,_,let expanded): showBody = expanded
        case .meter: showBody = false
        case .status, .dropZone, .screenshot, .fileResult: showBody = true
        }
        let frame = activeNotch.flatMap { g in screen.map { g.frame(on: $0.frame, body: showBody ? size : nil) } }
            ?? computeTopDockedFrame(for: size, screen: screen)
        requestedIslandFrame = activeNotch != nil ? frame : nil
        configureIsland(mode: mode, showBody: showBody, targetFrame: frame, preferredBodySize: size)
        panel.setFrame(frame, display: true)
        panel.contentView?.layoutSubtreeIfNeeded()
        islandHeader?.refreshMediaMotion()
    }

    private func handleIslandHover(_ hovered: Bool) {
        guard activeNotch != nil, isVisible else { return }
        switch currentModeKind {
        case "progress": handleProgressHoverChanged(hovered)
        case "media": handleMediaHoverChanged(hovered)
        case "meeting": handleMeetingHoverChanged(hovered)
        case "peek": break // The controller's screen-space tracker owns this state; resizing must not synthesize leave events.
        default: break
        }
    }

    private func handleIslandPress() {
        guard isVisible else { return }
        switch currentModeKind {
        case "progress": openTransferDetails()
        case "media": openActiveMediaPlayer()
        case "meeting": handleMeetingHoverChanged(true)
        case "peek": peekOpenControls?()
        default: break
        }
    }

    // MARK: - Content Builders (Reusable Containers)

    private func activateOnly(_ active: NSView, in host: NSView) {
        for sub in host.subviews where sub !== active {
            sub.isHidden = true
            sub.removeFromSuperview()
        }
        if active.superview !== host {
            host.addSubview(active)
            NSLayoutConstraint.activate([
                active.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                active.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                active.topAnchor.constraint(equalTo: host.topAnchor),
                active.bottomAnchor.constraint(equalTo: host.bottomAnchor)
            ])
        }
        if active.isHidden { active.isHidden = false }
    }

    private func ensureMeterContainer(in host: NSView) -> NSView {
        if let existing = meterContainer { return existing }
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false


        let iconView = SystemMeterGlyphView()
        iconView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(iconView)

        let segBar = SegmentedLiquidMeterView(segmentCount: 16)
        segBar.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(segBar)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            iconView.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 26),
            iconView.heightAnchor.constraint(equalToConstant: 24),

            segBar.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 12),
            segBar.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            segBar.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            segBar.heightAnchor.constraint(equalToConstant: 5)
        ])

        meterContainer = container
        meterIconView = iconView
        meterSegmentedBar = segBar
        return container
    }

    private func ensureProgressView(in host: NSView) -> DynamicIslandProgressView {
        if let existing = progressView { return existing }
        let view = DynamicIslandProgressView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.onToggleExpand = { [weak self] in self?.toggleProgressExpanded() }
        view.onOpenTransfers = { [weak self] in self?.openTransferDetails() }
        view.onCancel = { [weak self] in self?.persistentProgress?.onCancel?() }
        view.onHoverChanged = { [weak self] hovered in
            guard let self, self.activeNotch == nil else { return }
            self.handleProgressHoverChanged(hovered)
        }

        progressView = view
        return view
    }

    private func ensureMediaView(in host: NSView) -> DynamicIslandMediaView {
        if let existing = mediaView { return existing }
        let view = DynamicIslandMediaView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.onHoverChanged = { [weak self] hovered in
            guard let self, self.activeNotch == nil else { return }
            self.handleMediaHoverChanged(hovered)
        }
        view.onCommand = { [weak self] cmd in self?.performMediaCommand(cmd) }
        view.onOpenApp = { [weak self] in self?.openActiveMediaPlayer() }

        mediaView = view
        return view
    }

    private func ensureMeetingView(in host: NSView) -> DynamicIslandMeetingView {
        if let existing = meetingView { return existing }
        let view = DynamicIslandMeetingView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.onHoverChanged = { [weak self] hovered in
            guard let self, self.activeNotch == nil else { return }
            self.handleMeetingHoverChanged(hovered)
        }
        view.onJoinMeeting = { [weak self] in self?.joinActiveMeeting() }
        view.onOpenCalendar = { [weak self] in self?.openCalendarApp() }
        view.onDismiss = { [weak self] in self?.dismissMeetingAndRestoreIfNeeded() }

        meetingView = view
        return view
    }

    private func ensureTransientContainer(in host: NSView) -> NSView {
        if let existing = transientContainer { return existing }
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false

        transientContainer = container
        return container
    }

    private func buildOrUpdateContent(for mode: Mode, in host: NSView) -> NSSize {
        switch mode {
        case .peek(let track,let usage,let expanded):
            stopEqualizerAnimation();mediaView?.stopEqualizer();mediaView?.stopTimelineTimer()
            currentModeKind="peek"
            guard expanded else {
                peekContent?.releaseMedia()
                peekContent?.isHidden=true
                return .zero
            }
            let content=peekContent ?? IslandPeekContentView(frame:.zero)
            peekContent=content
            content.translatesAutoresizingMaskIntoConstraints=false
            content.onOpenControls={ [weak self] in self?.peekOpenControls?() }
            content.onMediaCommand={ [weak self] expected,command in
                guard let self,let current=self.peekTrack,current.matchesTransportTrack(expected),current.canPerform(command) else{return}
                SpatialDockMediaService.shared.perform(command,source:current.source,expectedBundleID:current.resolvedBundleID){ _ in }
            }
            content.onOpenPlayer={ [weak self] in
                guard let self,let id=self.peekTrack?.resolvedBundleID,
                      let url=NSWorkspace.shared.urlForApplication(withBundleIdentifier:id) else{return false}
                self.cancelNotchPeek()
                let config=NSWorkspace.OpenConfiguration();config.activates=true
                NSWorkspace.shared.openApplication(at:url,configuration:config){ _,_ in }
                return true
            }
            content.onJoinMeeting = { [weak self] meeting in
                SpatialDockSystemActivityProvider.validateCalendarReadAccess { permitted in
                    DispatchQueue.main.async {
                        guard let self else { return }
                        self.cancelNotchPeek()
                        guard permitted else { return }
                        if let url = meeting.meetingURL {
                            NSWorkspace.shared.open(url)
                        } else if let calURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
                            NSWorkspace.shared.openApplication(at: calURL, configuration: .init()) { _, _ in }
                        }
                    }
                }
            }
            activateOnly(content,in:host)
            let activePeekMeeting = peekMeeting
            content.update(track: track, usage: usage, meeting: activePeekMeeting)
            let naturalWidth: CGFloat
            let naturalHeight: CGFloat
            if track != nil && activePeekMeeting != nil {
                naturalWidth = 444; naturalHeight = 58
            } else if track != nil {
                naturalWidth = 292; naturalHeight = 58
            } else if activePeekMeeting != nil {
                naturalWidth = 316; naturalHeight = 52
            } else {
                naturalWidth = 256; naturalHeight = 52
            }
            // 悬停展开期间锁定外轮廓最小宽度，防止切歌或会议更新引起上/停/下按钮逃离光标。
            let lockedWidth = max(peekLockedBodyWidth ?? 0, naturalWidth)
            peekLockedBodyWidth = lockedWidth
            lastStableExpandedWidth = lockedWidth
            return CGSize(width: lockedWidth, height: naturalHeight)
        case .dropZone(let convertURLs):
            stopEqualizerAnimation(); mediaView?.stopEqualizer(); mediaView?.stopTimelineTimer()
            currentModeKind = "dropZone"
            let view = dropZoneView ?? DynamicIslandDropZoneView(frame: .zero)
            dropZoneView = view
            view.translatesAutoresizingMaskIntoConstraints = false
            view.onDropFiles = { [weak self] zone, urls in
                self?.handleDropZoneAction(zone, urls: urls)
            }
            view.onSelectQuickAction = { [weak self] action, urls in
                self?.executeDropZoneQuickConvert(action: action, urls: urls)
            }
            view.onCancel = { [weak self] in
                self?.dropZoneConvertURLs = nil
                self?.dropZoneScreen = nil
                self?.dismissAnimated()
            }
            activateOnly(view, in: host)
            view.configure(convertURLs: convertURLs, attachedToBlackNotch: activeNotch != nil)
            glassView?.setCornerRadius(DynamicIslandDropZoneView.dropZoneGeometry.outerRadius)
            let sz = CGSize(width: convertURLs == nil ? 356 : 368, height: 68)
            lastStableExpandedWidth = sz.width
            return sz
        case .fileResult(let content):
            stopEqualizerAnimation()
            mediaView?.stopEqualizer()
            mediaView?.stopTimelineTimer()
            meterContainer?.isHidden = true
            progressView?.isHidden = true
            mediaView?.isHidden = true
            meetingView?.isHidden = true
            currentModeKind = "fileResult"
            let view = ensureActionPillView()
            activateOnly(view, in: host)
            view.configure(with: content)
            view.onClose = { [weak self] in self?.dismissActionPill() }
            view.onHoverChanged = { [weak self] hovered in self?.handleActionPillHover(hovered) }
            glassView?.setCornerRadius(20)
            return NSSize(width: view.preferredWidth(), height: HUDActionPillView.height)

        case .screenshot(let url):
            stopEqualizerAnimation(); mediaView?.stopEqualizer(); mediaView?.stopTimelineTimer()
            currentModeKind = "screenshot"
            let view = screenshotCardView ?? DynamicIslandScreenshotCardView(frame: .zero)
            screenshotCardView = view
            view.translatesAutoresizingMaskIntoConstraints = false
            view.onHoverChanged = { [weak self] hovered in
                self?.handleScreenshotHoverChanged(hovered)
            }
            view.onOCR = { [weak self] targetURL in
                self?.runScreenshotOCR(for: targetURL)
            }
            view.onAirDrop = { [weak self] targetURL in
                let anchor = self?.panel
                self?.dismissAnimated()
                AirDropCoordinator.shared.send([targetURL], from: anchor)
            }
            view.onKeepInShelf = { [weak self] in
                self?.dismissAnimated()
            }
            activateOnly(view, in: host)
            view.configure(url: url, attachedToBlackNotch: activeNotch != nil)
            glassView?.setCornerRadius(20)
            let sz = CGSize(width: 356, height: 62)
            lastStableExpandedWidth = sz.width
            return sz
        case .status(let symbol, let title, let detail, let accent):
            stopEqualizerAnimation()
            mediaView?.stopEqualizer()
            mediaView?.stopTimelineTimer()
            meterContainer?.isHidden = true
            progressView?.isHidden = true
            mediaView?.isHidden = true
            meetingView?.isHidden = true
            currentModeKind = "status"

            let container = ensureTransientContainer(in: host)
            activateOnly(container, in: host)
            let controls: StatusControls
            if let existing = statusControls {
                controls = existing
            } else {
                let row = NSStackView()
                row.orientation = .horizontal
                row.alignment = .centerY
                row.spacing = 8
                row.detachesHiddenViews = true
                row.translatesAutoresizingMaskIntoConstraints = false
                container.addSubview(row)

                let iconView = NSImageView()
                iconView.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([
                    iconView.widthAnchor.constraint(equalToConstant: 20),
                    iconView.heightAnchor.constraint(equalToConstant: 20)
                ])
                row.addArrangedSubview(iconView)

                let titleLabel = NSTextField(labelWithString: "")
                titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
                titleLabel.textColor = .labelColor
                titleLabel.lineBreakMode = .byTruncatingTail
                row.addArrangedSubview(titleLabel)

                let dot = NSTextField(labelWithString: "·")
                dot.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
                dot.textColor = .tertiaryLabelColor
                row.addArrangedSubview(dot)

                let detailLabel = NSTextField(labelWithString: "")
                detailLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
                detailLabel.textColor = LiquidGlassTokens.readableSecondaryText
                detailLabel.lineBreakMode = .byTruncatingTail
                row.addArrangedSubview(detailLabel)
                NSLayoutConstraint.activate([
                    row.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
                    row.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -16),
                    row.centerYAnchor.constraint(equalTo: container.centerYAnchor)
                ])
                controls = StatusControls(icon: iconView, title: titleLabel, separator: dot, detail: detailLabel)
                statusControls = controls
            }
            if lastStatusSymbol != symbol || controls.title.stringValue != title {
                lastStatusSymbol = symbol
                controls.icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
                    .withSymbolConfiguration(.init(pointSize: 15, weight: .semibold))
            }
            let tint = DynamicIslandHUDPalette.dynamicAccent(accent)
            if controls.icon.contentTintColor != tint { controls.icon.contentTintColor = tint }
            if controls.title.stringValue != title { controls.title.stringValue = title }
            let detailText = detail ?? ""
            let hasDetail = !detailText.isEmpty
            if controls.detail.stringValue != detailText { controls.detail.stringValue = detailText }
            if controls.separator.isHidden == hasDetail { controls.separator.isHidden = !hasDetail }
            if controls.detail.isHidden == hasDetail { controls.detail.isHidden = !hasDetail }
            let extraWidth: CGFloat = hasDetail ? controls.detail.intrinsicContentSize.width + 22 : 0
            let hasUnderlyingPersistent = (persistentProgress != nil && !dockTransferVisible) || peekID != nil || activeMediaTrack != nil
            let inheritedMinWidth: CGFloat = (hasUnderlyingPersistent && activeNotch == nil) ? min(368, lastStableExpandedWidth) : 156
            let totalWidth = max(max(156, inheritedMinWidth), min(368, ceil(controls.title.intrinsicContentSize.width + extraWidth + 64)))
            glassView?.setCornerRadius(20)
            return NSSize(width: totalWidth, height: 40)

        case .meter(let symbol, let label, let level, _, let isMuted):
            stopEqualizerAnimation()
            mediaView?.stopEqualizer()
            mediaView?.stopTimelineTimer()
            transientContainer?.isHidden = true
            progressView?.isHidden = true
            mediaView?.isHidden = true
            meetingView?.isHidden = true

            let hasUnderlyingPersistent = (persistentProgress != nil && !dockTransferVisible) || peekID != nil || activeMediaTrack != nil
            let pillWidth: CGFloat = (hasUnderlyingPersistent && activeNotch == nil) ? max(272, min(360, lastStableExpandedWidth)) : 272
            let pillHeight: CGFloat = 44
            let wasMeter = (currentModeKind == "meter")
            currentModeKind = "meter"
            if activeNotch != nil {
                // Compact volume/brightness owns only the two shoulders.
                // No offscreen segmented meter, layer animations or glass.
                meterContainer?.isHidden = true
                return NSSize(width: pillWidth, height: pillHeight)
            }

            let container = ensureMeterContainer(in: host)
            activateOnly(container, in: host)

            if let iconView = meterIconView, let segBar = meterSegmentedBar {
                if meterSymbol != symbol || meterLabel != label {
                    meterSymbol = symbol
                    meterLabel = label
                    let iconCfg = NSImage.SymbolConfiguration(pointSize: 19, weight: .semibold)
                    iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
                        .withSymbolConfiguration(iconCfg)
                }
                segBar.update(level: level, isMuted: isMuted, animated: wasMeter)
            }

            glassView?.setCornerRadius(pillHeight * 0.5)
            return NSSize(width: pillWidth, height: pillHeight)

        case .media(let track, let expanded):
            stopEqualizerAnimation()
            transientContainer?.isHidden = true
            meterContainer?.isHidden = true
            progressView?.isHidden = true
            meetingView?.isHidden = true

            let wasMedia = (currentModeKind == "media")
            currentModeKind = "media"
            if activeNotch != nil {
                mediaView?.isHidden=true;mediaView?.stopEqualizer();mediaView?.stopTimelineTimer()
                guard expanded else {
                    attachedMediaContent?.releaseMedia();attachedMediaContent?.isHidden=true
                    return .zero
                }
                let content=attachedMediaContent ?? IslandPeekContentView(frame:.zero)
                attachedMediaContent=content
                content.translatesAutoresizingMaskIntoConstraints=false
                content.onMediaCommand={ [weak self] expected,command in
                    guard let self,let active=self.activeMediaTrack,active.matchesTransportTrack(expected) else{return}
                    self.performMediaCommand(command)
                }
                content.onOpenPlayer={ [weak self] in
                    guard let self,self.activeMediaTrack?.resolvedBundleID != nil else{return false}
                    self.openActiveMediaPlayer();return true
                }
                activateOnly(content,in:host)
                content.update(track:track,usage:.init())
                return CGSize(width:292,height:58)
            }
            attachedMediaContent?.releaseMedia()
            let view = ensureMediaView(in: host)
            activateOnly(view, in: host)
            view.update(track: track, expanded: expanded, animated: wasMedia)
            let size = view.preferredSize(for: track, expanded: expanded)
            glassView?.setCornerRadius(expanded ? 20 : 23)
            return size

        case .meeting(let meeting, let expanded):
            stopEqualizerAnimation()
            mediaView?.stopEqualizer()
            mediaView?.stopTimelineTimer()
            transientContainer?.isHidden = true
            meterContainer?.isHidden = true
            progressView?.isHidden = true
            mediaView?.isHidden = true

            let wasMeeting = (currentModeKind == "meeting")
            currentModeKind = "meeting"
            if activeNotch != nil && !expanded {
                meetingView?.isHidden = true
                return NSSize(width: 0, height: 0)
            }

            let view = ensureMeetingView(in: host)
            activateOnly(view, in: host)
            view.update(
                title: meeting.title,
                detail: meeting.detail,
                hasMeetingURL: meeting.meetingURL != nil,
                expanded: expanded,
                animated: wasMeeting
            )
            let size = view.preferredSize(expanded: expanded)
            glassView?.setCornerRadius(expanded ? 20 : 23)
            return size

        case .progress(let state, let expanded):
            stopEqualizerAnimation()
            mediaView?.stopEqualizer()
            mediaView?.stopTimelineTimer()
            transientContainer?.isHidden = true
            meterContainer?.isHidden = true
            mediaView?.isHidden = true
            meetingView?.isHidden = true

            let wasProgress = (currentModeKind == "progress")
            currentModeKind = "progress"
            if activeNotch != nil && !expanded {
                progressView?.isHidden = true
                return NSSize(width: 0, height: 0)
            }

            let view = ensureProgressView(in: host)
            activateOnly(view, in: host)
            view.update(
                symbol: state.symbol,
                title: state.title,
                detail: state.detail,
                fraction: state.fraction,
                accent: state.accent,
                expanded: expanded,
                animated: wasProgress,
                canCancel: state.onCancel != nil,
                islandContent: activeNotch != nil
            )

            let pillWidth: CGFloat = expanded ? 348 : 316
            let pillHeight: CGFloat = expanded ? 100 : 46
            glassView?.setCornerRadius(expanded ? 20 : 23)
            return NSSize(width: pillWidth, height: pillHeight)
        }
    }

    private func startEqualizerAnimation() {
        let durations: [CFTimeInterval] = [0.46, 0.34, 0.52]
        let minScales: [CGFloat] = [0.35, 0.28, 0.40]
        for (idx, bar) in equalizerBars.enumerated() {
            guard let layer = bar.layer else { continue }
            let anim = CABasicAnimation(keyPath: "transform.scale.y")
            anim.fromValue = minScales[idx % minScales.count]
            anim.toValue = 1.0
            anim.duration = durations[idx % durations.count]
            anim.autoreverses = true
            anim.repeatCount = .infinity
            anim.timingFunction = FinderMotion.Timing.easeInEaseOut
            layer.add(anim, forKey: "finderx.hud.eq")
        }
    }

    private func stopEqualizerAnimation() {
        for bar in equalizerBars {
            bar.layer?.removeAnimation(forKey: "finderx.hud.eq")
        }
        equalizerBars.removeAll()
    }

    // MARK: - Continuous Spring Entrance & Dismiss (Velocity-Inheriting, Zero Reset)

    private func animateCapsuleTransformSpring(
        layer: CALayer,
        fallbackScaleX: CGFloat,
        fallbackScaleY: CGFloat,
        fallbackTranslationY: CGFloat,
        targetScaleX: CGFloat,
        targetScaleY: CGFloat,
        targetTranslationY: CGFloat,
        stiffness: CGFloat,
        damping: CGFloat,
        mass: CGFloat,
        extraVelocityY: CGFloat = 0
    ) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var targetTransform = CATransform3DMakeTranslation(0, targetTranslationY, 0)
        targetTransform = CATransform3DScale(targetTransform, targetScaleX, targetScaleY, 1.0)
        layer.transform = targetTransform
        CATransaction.commit()

        FinderMotion.animateSpringScalar(
            layer: layer,
            keyPath: "transform.scale.x",
            fallbackFrom: fallbackScaleX,
            to: targetScaleX,
            stiffness: stiffness,
            damping: damping,
            mass: mass,
            animationKey: "finderx.hud.scaleX"
        )
        FinderMotion.animateSpringScalar(
            layer: layer,
            keyPath: "transform.scale.y",
            fallbackFrom: fallbackScaleY,
            to: targetScaleY,
            stiffness: stiffness,
            damping: damping,
            mass: mass,
            animationKey: "finderx.hud.scaleY"
        )
        FinderMotion.animateSpringScalar(
            layer: layer,
            keyPath: "transform.translation.y",
            fallbackFrom: fallbackTranslationY,
            to: targetTranslationY,
            stiffness: stiffness,
            damping: damping,
            mass: mass,
            animationKey: "finderx.hud.ty",
            extraInitialVelocity: extraVelocityY
        )
    }

    private func animateContinuousEntrance(panel: NSPanel, glassView: ReadableLiquidGlassCapsuleView, resuming: Bool) {
        if !resuming { panel.alphaValue = 0 }
        guard let layer = glassView.layer else {
            panel.alphaValue = 1
            return
        }

        animateCapsuleTransformSpring(
            layer: layer,
            fallbackScaleX: 0.86,
            fallbackScaleY: 0.78,
            fallbackTranslationY: 8.0,
            targetScaleX: 1.0,
            targetScaleY: 1.0,
            targetTranslationY: 0.0,
            stiffness: 440,
            damping: 29,
            mass: 0.85,
            extraVelocityY: -28.0
        )
        FinderMotion.fadeWindow(panel, to: 1, duration: FinderMotion.Duration.quick, timing: FinderMotion.Timing.easeOut)
    }

    // MARK: - Bencho Toast Stack Helpers

    private func clearToastStack() {
        toastFrontDeadline = nil
        statusToastStack.removeAll()
        for card in toastStackBackCards {
            card.alphaValue = 0
            card.isHidden = true
        }
        if let root = panel?.contentView as? IslandHoverRootView {
            root.stackBottomInset = 0
        }
    }

    private func promoteNextStackedToastOrDismiss(wasTransient: Bool) {
        if currentModeKind == "status", !statusToastStack.isEmpty {
            statusToastStack.removeFirst()
            statusToastStack.removeAll { $0.remaining <= 0 }
            if let next = statusToastStack.first {
                let remaining = max(0.4, next.remaining)
                toastFrontDeadline = ProcessInfo.processInfo.systemUptime + remaining
                present(
                    mode: .status(symbol: next.symbol, title: next.title, detail: next.detail, accent: next.accent),
                    duration: remaining
                )
                return
            }
            clearToastStack()
        }
        isShowingTransient = false
        if Self.shouldRestorePersistentProgress(
            hasPersistentProgress: !dockTransferVisible && persistentProgress != nil,
            isTransientMode: wasTransient
        ), let active = persistentProgress {
            present(mode: .progress(active, expanded: isProgressExpanded), duration: nil)
        } else {
            dismissAnimated()
        }
    }

    private func updateToastStackBackCards(count: Int, frontFrame: CGRect, animated: Bool) {
        guard let root = panel?.contentView as? IslandHoverRootView, let glassView else { return }
        let clamped = max(0, min(Self.maxToastStackDepth - 1, count))
        while toastStackBackCards.count < clamped {
            let card = FloatingGlassPillView(cornerRadius: 20, systemDockMaterial: true)
            card.glassView.usesPhysicalPixelOutline = true
            card.wantsLayer = true
            card.layer?.allowsEdgeAntialiasing = true
            card.translatesAutoresizingMaskIntoConstraints = true
            card.alphaValue = 0
            card.isHidden = true
            let anchor: NSView = toastStackBackCards.last ?? glassView
            root.addSubview(card, positioned: .below, relativeTo: anchor)
            toastStackBackCards.append(card)
        }
        for (idx, card) in toastStackBackCards.enumerated() {
            if idx < clamped {
                let depth = idx + 1
                let scaleX = max(0.84, 1.0 - CGFloat(depth) * 0.065)
                let cardW = (frontFrame.width * scaleX).rounded()
                let cardX = (frontFrame.midX - cardW * 0.5).rounded()
                let cardY = max(0, frontFrame.minY - CGFloat(depth) * Self.toastStackPeekStep)
                let targetFrame = CGRect(x: cardX, y: cardY, width: cardW, height: frontFrame.height)
                let targetAlpha: CGFloat = depth == 1 ? 0.72 : 0.46
                let wasHidden = card.isHidden
                card.isHidden = false
                if animated && !FinderMotion.shouldReduceMotion {
                    if wasHidden {
                        card.frame = frontFrame
                        card.alphaValue = 0
                    }
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = 0.22
                        ctx.timingFunction = FinderMotion.Timing.easeOutExpo
                        card.animator().frame = targetFrame
                        card.animator().alphaValue = targetAlpha
                    }
                } else {
                    card.frame = targetFrame
                    card.alphaValue = targetAlpha
                }
            } else {
                card.alphaValue = 0
                card.isHidden = true
            }
        }
    }

    private func dismissAnimated() {
        if currentModeKind != "peek", peekID != nil, keepsCompactMusicPeek,
           !controlCenterPresented, peekIsEnabled() {
            // Restore the compact music activity after a temporary HUD.
            // The current playback may have changed while it was suspended.
            attachedMediaContent?.releaseMedia();attachedMediaContent?.isHidden=true
            isShowingTransient=false; isProgressExpanded=false; isProgressPinnedExpanded=false
            isMediaHovered=false; isMeetingHovered=false
            presentPeek()
            return
        }
        releasePeek()
        attachedMediaContent?.releaseMedia();attachedMediaContent?.isHidden=true
        guard isVisible, let panel, let glassView else { return }
        hoverCollapseWorkItem?.cancel()
        hoverCollapseWorkItem = nil
        isVisible = false
        isShowingTransient = false
        isProgressExpanded = false
        isProgressPinnedExpanded = false
        isMediaHovered = false
        isMeetingHovered = false
        clearToastStack()
        if currentModeKind == "meeting" {
            activeMeeting = nil
            meetingActionInFlight = nil
            currentMode = nil
        }
        panel.ignoresMouseEvents = true
        releaseInteractiveOverlayResources()
        lastStableExpandedWidth = 0
        islandHeader?.stopMediaMotion()
        stopEqualizerAnimation()
        mediaView?.stopEqualizer()
        mediaView?.stopTimelineTimer()
        let generation = presentationGeneration

        if FinderMotion.shouldReduceMotion || activeNotch != nil {
            panel.orderOut(nil)
            notifyIdle()
            return
        }

        if let layer = glassView.layer {
            // 使用临界阻尼 retreat 预设驱动收起形变，彻底消除退场过冲与回弹。
            let retreat = FinderMotion.SpringPreset.retreat
            animateCapsuleTransformSpring(
                layer: layer,
                fallbackScaleX: 1.0,
                fallbackScaleY: 1.0,
                fallbackTranslationY: 0.0,
                targetScaleX: 0.88,
                targetScaleY: 0.78,
                targetTranslationY: 7.0,
                stiffness: retreat.stiffness,
                damping: retreat.damping,
                mass: retreat.mass
            )
        }

        FinderMotion.fadeWindow(panel, to: 0, duration: FinderMotion.Duration.medium, timing: FinderMotion.Timing.easeIn) { [weak self] in
            Task { @MainActor in
                guard let self, !self.isVisible, self.presentationGeneration == generation else { return }
                self.panel?.orderOut(nil)
                if let layer = self.glassView?.layer {
                    FinderMotion.clearSpringTracks(for: layer)
                    layer.removeAllAnimations()
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    layer.transform = CATransform3DIdentity
                    CATransaction.commit()
                }
                self.notifyIdle()
            }
        }
    }
}

// MARK: - 顶部灵动岛三区文件拖放靶区（暂存架 / 隔空投送 / 快转压缩）

/// 严守单轮廓规范：物理黑刘海内仅使用纯黑底 + 语义浅槽高亮，绝不嵌套第二层毛玻璃。
@MainActor
final class DynamicIslandDropZoneView: NSView {
    static let dropZoneGeometry = LiquidGlassTokens.ContainerGeometry(
        outerRadius: LiquidGlassTokens.Radius.popover,
        inset: LiquidGlassTokens.Spacing.control
    )
    enum Zone: Int, CaseIterable {
        case shelf = 0
        case airDrop = 1
        case quickConvert = 2

        var title: String {
            switch self {
            case .shelf: return L("暂存架", "Shelf")
            case .airDrop: return L("隔空投送", "AirDrop")
            case .quickConvert: return L("快转 / 压缩", "Convert")
            }
        }

        var symbol: String {
            switch self {
            case .shelf: return "tray.and.arrow.down.fill"
            case .airDrop: return "dot.radiowaves.left.and.right"
            case .quickConvert: return "wand.and.stars"
            }
        }

        var accent: NSColor {
            switch self {
            case .shelf: return .controlAccentColor
            case .airDrop: return .systemTeal
            case .quickConvert: return .systemOrange
            }
        }
    }

    private final class DropSlotView: NSView {
        let zone: Zone
        var onDrop: ((Zone, [URL]) -> Void)?
        private let iconView = NSImageView()
        private let titleLabel = NSTextField(labelWithString: "")
        private var isHighlightedDrop = false
        private var attachedToBlackNotch = true

        init(zone: Zone) {
            self.zone = zone
            super.init(frame: .zero)
            wantsLayer = true
            layer?.cornerRadius = DynamicIslandDropZoneView.dropZoneGeometry.innerRadius
            layer?.cornerCurve = .continuous
            layer?.cornerCurve = .continuous
            registerForDraggedTypes([.fileURL])

            iconView.image = NSImage(systemSymbolName: zone.symbol, accessibilityDescription: zone.title)?
                .withSymbolConfiguration(.init(pointSize: 16, weight: .semibold))
            iconView.translatesAutoresizingMaskIntoConstraints = false
            addSubview(iconView)

            titleLabel.stringValue = zone.title
            titleLabel.font = .systemFont(ofSize: 11, weight: .semibold)
            titleLabel.alignment = .center
            titleLabel.lineBreakMode = .byTruncatingTail
            titleLabel.translatesAutoresizingMaskIntoConstraints = false
            addSubview(titleLabel)

            NSLayoutConstraint.activate([
                iconView.topAnchor.constraint(equalTo: topAnchor, constant: 10),
                iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
                iconView.widthAnchor.constraint(equalToConstant: 20),
                iconView.heightAnchor.constraint(equalToConstant: 20),

                titleLabel.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 4),
                titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
                titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4)
            ])
            refreshStyle()
        }

        required init?(coder: NSCoder) { nil }

        func applyHostStyle(attachedToBlackNotch: Bool) {
            self.attachedToBlackNotch = attachedToBlackNotch
            isHighlightedDrop = false
            refreshStyle()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            refreshStyle()
        }

        private func refreshStyle() {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                let fg: NSColor = attachedToBlackNotch ? .white : .labelColor
                titleLabel.textColor = isHighlightedDrop ? zone.accent : fg.withAlphaComponent(0.92)
                iconView.contentTintColor = isHighlightedDrop ? zone.accent : zone.accent.withAlphaComponent(0.92)
                if isHighlightedDrop {
                    layer?.backgroundColor = zone.accent.withAlphaComponent(0.24).cgColor
                    layer?.borderWidth = 1.0
                    layer?.borderColor = zone.accent.withAlphaComponent(0.75).cgColor
                } else {
                    let baseFill: NSColor = attachedToBlackNotch
                        ? NSColor.white.withAlphaComponent(0.08)
                        : NSColor.labelColor.withAlphaComponent(0.06)
                    let baseBorder: NSColor = attachedToBlackNotch
                        ? NSColor.white.withAlphaComponent(0.14)
                        : NSColor.labelColor.withAlphaComponent(0.10)
                    layer?.backgroundColor = baseFill.cgColor
                    layer?.borderWidth = 0.5
                    layer?.borderColor = baseBorder.cgColor
                }
            }
        }

        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            guard sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) else { return [] }
            isHighlightedDrop = true
            refreshStyle()
            FinderHaptics.alignment()
            return .copy
        }

        override func draggingExited(_ sender: NSDraggingInfo?) {
            isHighlightedDrop = false
            refreshStyle()
        }

        override func draggingEnded(_ sender: NSDraggingInfo) {
            isHighlightedDrop = false
            refreshStyle()
        }

        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            isHighlightedDrop = false
            refreshStyle()
            let urls = (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
            guard !urls.isEmpty else { return false }
            onDrop?(zone, urls)
            return true
        }
    }

    private final class QuickActionPillButton: NSButton {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    var onDropFiles: ((Zone, [URL]) -> Void)?
    var onSelectQuickAction: ((MediaQuickAction, [URL]) -> Void)?
    var onCancel: (() -> Void)?

    private let dropZonesStack = NSStackView()
    private var slotViews: [DropSlotView] = []
    private let convertBarStack = NSStackView()
    private var actionMap: [ObjectIdentifier: MediaQuickAction] = [:]
    private var pendingConvertURLs: [URL] = []

    /// 根据文件类型筛选最多 3 个最常用即时快转/压缩动作。
    static func quickActions(for urls: [URL]) -> [(title: String, action: MediaQuickAction)] {
        let files = urls.filter { url in
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && !isDir.boolValue
        }
        guard !files.isEmpty else { return [] }
        if files.allSatisfy(MediaQuickActionService.isImage) {
            return [
                (L("智能压缩", "Compress"), .compressImageStandard),
                (L("转 JPG", "To JPG"), .convertImage(.jpeg)),
                (L("清 EXIF", "Strip EXIF"), .stripImageMetadata)
            ]
        }
        if files.allSatisfy(MediaQuickActionService.isPDF) {
            if files.count >= 2 {
                return [
                    (L("合并 PDF", "Merge PDF"), .mergePDFs),
                    (L("轻量压缩", "Compress"), .compressPDF)
                ]
            }
            return [
                (L("轻量压缩", "Compress"), .compressPDF),
                (L("导出 PNG", "To PNG"), .pdfToPNGs)
            ]
        }
        if files.allSatisfy(MediaQuickActionService.isVideo) {
            return [
                (L("压 720p", "720p MP4"), .compressVideo720p),
                (L("提 M4A", "Extract M4A"), .extractAudioM4A)
            ]
        }
        return []
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        dropZonesStack.orientation = .horizontal
        dropZonesStack.alignment = .centerY
        dropZonesStack.distribution = .fillEqually
        dropZonesStack.spacing = 8
        dropZonesStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(dropZonesStack)

        for zone in Zone.allCases {
            let slot = DropSlotView(zone: zone)
            slot.heightAnchor.constraint(equalToConstant: 52).isActive = true
            slot.onDrop = { [weak self] z, urls in
                self?.onDropFiles?(z, urls)
            }
            dropZonesStack.addArrangedSubview(slot)
            slotViews.append(slot)
        }

        convertBarStack.orientation = .horizontal
        convertBarStack.alignment = .centerY
        convertBarStack.spacing = 6
        convertBarStack.translatesAutoresizingMaskIntoConstraints = false
        convertBarStack.isHidden = true
        addSubview(convertBarStack)

        NSLayoutConstraint.activate([
            dropZonesStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.dropZoneGeometry.inset),
            dropZonesStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.dropZoneGeometry.inset),
            dropZonesStack.centerYAnchor.constraint(equalTo: centerYAnchor),

            convertBarStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.dropZoneGeometry.inset),
            convertBarStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.dropZoneGeometry.inset),
            convertBarStack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }

    func configure(convertURLs: [URL]?, attachedToBlackNotch: Bool) {
        appearance = attachedToBlackNotch ? NSAppearance(named: .darkAqua) : nil
        for slot in slotViews { slot.applyHostStyle(attachedToBlackNotch: attachedToBlackNotch) }

        if let urls = convertURLs, !urls.isEmpty {
            pendingConvertURLs = urls
            dropZonesStack.isHidden = true
            convertBarStack.isHidden = false
            rebuildConvertActions(for: urls, attachedToBlackNotch: attachedToBlackNotch)
        } else {
            pendingConvertURLs = []
            actionMap.removeAll()
            dropZonesStack.isHidden = false
            convertBarStack.isHidden = true
        }
    }

    func reset() {
        pendingConvertURLs = []
        actionMap.removeAll()
        for v in convertBarStack.arrangedSubviews {
            convertBarStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
    }

    private func rebuildConvertActions(for urls: [URL], attachedToBlackNotch: Bool) {
        actionMap.removeAll()
        for v in convertBarStack.arrangedSubviews {
            convertBarStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        let actions = Self.quickActions(for: urls)
        for entry in actions {
            let btn = QuickActionPillButton(title: entry.title, target: self, action: #selector(quickActionClicked(_:)))
            btn.isBordered = false
            btn.wantsLayer = true
            btn.layer?.cornerRadius = 9
            btn.layer?.cornerCurve = .continuous
            btn.font = .systemFont(ofSize: 11.5, weight: .semibold)
            btn.image = NSImage(systemSymbolName: entry.action.symbolName, accessibilityDescription: entry.title)?
                .withSymbolConfiguration(.init(pointSize: 11.5, weight: .semibold))
            btn.imagePosition = .imageLeading
            btn.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(attachedToBlackNotch ? 0.24 : 0.16).cgColor
            btn.layer?.borderWidth = 0.5
            btn.layer?.borderColor = NSColor.systemOrange.withAlphaComponent(0.50).cgColor
            btn.contentTintColor = attachedToBlackNotch ? .white : .labelColor
            btn.heightAnchor.constraint(equalToConstant: 34).isActive = true
            actionMap[ObjectIdentifier(btn)] = entry.action
            convertBarStack.addArrangedSubview(btn)
        }
        let cancelBtn = QuickActionPillButton(title: "", target: self, action: #selector(cancelClicked))
        cancelBtn.isBordered = false
        cancelBtn.wantsLayer = true
        cancelBtn.layer?.cornerRadius = 9
        cancelBtn.layer?.cornerCurve = .continuous
        cancelBtn.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: L("取消", "Cancel"))?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
        cancelBtn.imagePosition = .imageOnly
        cancelBtn.layer?.backgroundColor = (attachedToBlackNotch ? NSColor.white : NSColor.labelColor).withAlphaComponent(0.10).cgColor
        cancelBtn.contentTintColor = attachedToBlackNotch ? .white : .secondaryLabelColor
        cancelBtn.widthAnchor.constraint(equalToConstant: 28).isActive = true
        cancelBtn.heightAnchor.constraint(equalToConstant: 34).isActive = true
        convertBarStack.addArrangedSubview(cancelBtn)
    }

    @objc private func quickActionClicked(_ sender: NSButton) {
        guard let action = actionMap[ObjectIdentifier(sender)], !pendingConvertURLs.isEmpty else { return }
        onSelectQuickAction?(action, pendingConvertURLs)
    }

    @objc private func cancelClicked() {
        onCancel?()
    }
}

// MARK: - 4 秒新截图轻预览卡片（缩略图支持直接拖出 + OCR / AirDrop / 留架）

@MainActor
private final class DynamicIslandScreenshotCardView: NSView, NSDraggingSource {
    private final class CardActionButton: NSButton {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    var onHoverChanged: ((Bool) -> Void)?
    var onOCR: ((URL) -> Void)?
    var onAirDrop: ((URL) -> Void)?
    var onKeepInShelf: (() -> Void)?

    private let thumbView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let ocrButton = CardActionButton()
    private let airDropButton = CardActionButton()
    private let keepButton = CardActionButton()

    private var currentURL: URL?
    private var thumbWork: DispatchWorkItem?
    private var trackingAreaRef: NSTrackingArea?
    private var dragStartPoint: NSPoint?
    private var dragStarted = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        thumbView.wantsLayer = true
        thumbView.layer?.cornerRadius = 8
        thumbView.layer?.cornerCurve = .continuous
        thumbView.layer?.masksToBounds = true
        thumbView.imageScaling = .scaleProportionallyUpOrDown
        thumbView.translatesAutoresizingMaskIntoConstraints = false
        thumbView.toolTip = L("按住缩略图可直接拖出到任意应用", "Drag thumbnail directly into any app")
        addSubview(thumbView)

        titleLabel.stringValue = L("新截图", "New Screenshot")
        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        subtitleLabel.font = .systemFont(ofSize: 10.5, weight: .regular)
        subtitleLabel.lineBreakMode = .byTruncatingMiddle
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(subtitleLabel)

        setupAction(ocrButton, title: "OCR", symbol: "text.viewfinder", action: #selector(ocrClicked))
        setupAction(airDropButton, title: "AirDrop", symbol: "dot.radiowaves.left.and.right", action: #selector(airDropClicked))
        setupAction(keepButton, title: L("留架", "Keep"), symbol: "tray.fill", action: #selector(keepClicked))

        let btnRow = NSStackView(views: [ocrButton, airDropButton, keepButton])
        btnRow.orientation = .horizontal
        btnRow.alignment = .centerY
        btnRow.spacing = 4
        btnRow.translatesAutoresizingMaskIntoConstraints = false
        addSubview(btnRow)

        NSLayoutConstraint.activate([
            thumbView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            thumbView.centerYAnchor.constraint(equalTo: centerYAnchor),
            thumbView.widthAnchor.constraint(equalToConstant: 44),
            thumbView.heightAnchor.constraint(equalToConstant: 44),

            btnRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            btnRow.centerYAnchor.constraint(equalTo: centerYAnchor),

            titleLabel.leadingAnchor.constraint(equalTo: thumbView.trailingAnchor, constant: 8),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: btnRow.leadingAnchor, constant: -6),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 13),

            subtitleLabel.leadingAnchor.constraint(equalTo: thumbView.trailingAnchor, constant: 8),
            subtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: btnRow.leadingAnchor, constant: -6),
            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2)
        ])
    }

    required init?(coder: NSCoder) { nil }

    private func setupAction(_ button: NSButton, title: String, symbol: String, action: Selector) {
        button.title = " " + title + " "
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.cornerRadius = 8
        button.layer?.cornerCurve = .continuous
        button.font = .systemFont(ofSize: 10.5, weight: .semibold)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
        button.imagePosition = .imageLeading
        button.imageHugsTitle = true
        button.target = self
        button.action = action
        button.heightAnchor.constraint(equalToConstant: 24).isActive = true
        button.widthAnchor.constraint(greaterThanOrEqualToConstant: 52).isActive = true
    }

    func configure(url: URL, attachedToBlackNotch: Bool) {
        releaseResources()
        currentURL = url
        appearance = attachedToBlackNotch ? NSAppearance(named: .darkAqua) : nil
        let fg: NSColor = attachedToBlackNotch ? .white : .labelColor
        let subFg: NSColor = attachedToBlackNotch ? NSColor.white.withAlphaComponent(0.68) : .secondaryLabelColor
        titleLabel.textColor = fg
        subtitleLabel.textColor = subFg
        subtitleLabel.stringValue = url.lastPathComponent

        let pillBg = (attachedToBlackNotch ? NSColor.white : NSColor.labelColor).withAlphaComponent(0.11).cgColor
        for btn in [ocrButton, airDropButton, keepButton] {
            btn.layer?.backgroundColor = pillBg
            btn.contentTintColor = fg
        }
        ocrButton.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.24).cgColor
        ocrButton.contentTintColor = attachedToBlackNotch ? .white : .controlAccentColor

        // 后台异步解码 88px 缩略图，关闭或销毁时立即取消并清空位图引用。
        let targetPath = url.path
        var work: DispatchWorkItem!
        work = DispatchWorkItem { [weak self] in
            if work.isCancelled { return }
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 88,
                kCGImageSourceShouldCache: false
            ]
            let cg: CGImage?
            if let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) {
                cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
            } else {
                cg = nil
            }
            if work.isCancelled { return }
            DispatchQueue.main.async {
                guard let self, !work.isCancelled, self.currentURL?.path == targetPath else { return }
                self.thumbWork = nil
                if let cg {
                    self.thumbView.image = NSImage(cgImage: cg, size: NSSize(width: 44, height: 44))
                } else {
                    self.thumbView.image = NSWorkspace.shared.icon(forFile: targetPath)
                }
            }
        }
        thumbWork = work
        DispatchQueue.global(qos: .utility).async(execute: work)
    }

    func releaseResources() {
        thumbWork?.cancel()
        thumbWork = nil
        thumbView.image = nil
        currentURL = nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef { removeTrackingArea(existing) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if thumbView.frame.insetBy(dx: -4, dy: -4).contains(pt) {
            dragStartPoint = pt
            dragStarted = false
        } else {
            dragStartPoint = nil
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard !dragStarted, let start = dragStartPoint, let url = currentURL,
              FileManager.default.fileExists(atPath: url.path) else { return }
        let pt = convert(event.locationInWindow, from: nil)
        guard hypot(pt.x - start.x, pt.y - start.y) >= 4 else { return }
        dragStarted = true
        let draggingItem = NSDraggingItem(pasteboardWriter: url as NSURL)
        draggingItem.setDraggingFrame(thumbView.frame, contents: thumbView.image ?? NSWorkspace.shared.icon(forFile: url.path))
        beginDraggingSession(with: [draggingItem], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        dragStartPoint = nil
        dragStarted = false
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .move, .link] : [.copy]
    }

    @objc private func ocrClicked() {
        guard let url = currentURL else { return }
        onOCR?(url)
    }

    @objc private func airDropClicked() {
        guard let url = currentURL else { return }
        onAirDrop?(url)
    }

    @objc private func keepClicked() {
        onKeepInShelf?()
    }
}

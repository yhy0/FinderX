import AppKit
import QuartzCore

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
private final class ReadableLiquidGlassCapsuleView: NSView {
    let contentContainer = NSView()
    private let dockSurface: FloatingGlassPillView

    init(cornerRadius: CGFloat = 22) {
        // Exactly the same wrapper and glass configuration as SpatialDockBarView.
        // Do not tint, diffuse, or insert another backdrop over this surface.
        dockSurface = FloatingGlassPillView(cornerRadius: cornerRadius, systemDockMaterial: true)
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
    var testNativeStyle: Int? { dockSurface.glassView.nativeGlassStyleForTesting }
    var testUsesDockGlass: Bool { dockSurface.glassView.usesSystemDockMaterialForTesting
        && dockSurface.glassView.resolvedMaterial == .liquidGlass && dockSurface.glassView.resolvedClarity == 1 }
    var testForegroundSeparateFromNativeGlass: Bool { subviews.count == 2 && contentContainer.superview === self }
    #endif

    func setCornerRadius(_ radius: CGFloat) { dockSurface.setCornerRadius(radius) }
    func refreshAppearance() {
        dockSurface.glassView.applyCurrentSettings()
        updateInkEdges(in: contentContainer)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateInkEdges(in: contentContainer)
    }

    private func updateInkEdges(in view: NSView) {
        guard !view.isHidden else { return }
        if let meterGlyph = view as? SystemMeterGlyphView {
            meterGlyph.refreshMeterAppearance()
        } else if let meter = view as? SegmentedLiquidMeterView {
            meter.refreshMeterAppearance()
        } else if view is NSTextField || view is NSImageView {
            if !view.wantsLayer { view.wantsLayer = true }
            let edge = DynamicIslandHUDPalette(dark: isDarkAppearance, solid: false).contrastEdge.cgColor
            if let layer = view.layer, layer.shadowColor != edge || layer.shadowOpacity != 0.85 {
                // Do not invalidate existing foreground layers for every
                // repeat hardware key event; only new glyphs or appearance changes.
                layer.shadowColor = edge
                layer.shadowOffset = .zero
                layer.shadowRadius = 0.8
                layer.shadowOpacity = 0.85
                layer.masksToBounds = false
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

    private let headerTapArea = NSView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private let chevronView = NSImageView()
    private let trackView = NSView()
    private let fillView = NSView()
    private var fillWidthConstraint: NSLayoutConstraint!

    private let expandedSection = NSView()
    private let separator = NSView()
    private let expandedHintLabel = NSTextField(labelWithString: "")
    private let openTransfersButton = NSButton()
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
            collapseButton,
            title: L("收起", "Collapse"),
            symbol: "chevron.up",
            accent: false,
            action: #selector(collapseClicked)
        )

        let buttonRow = NSStackView(views: [expandedHintLabel, openTransfersButton, collapseButton])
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
            expandedSection.bottomAnchor.constraint(equalTo: bottomAnchor),

            separator.topAnchor.constraint(equalTo: expandedSection.topAnchor, constant: 2),
            separator.leadingAnchor.constraint(equalTo: expandedSection.leadingAnchor, constant: 15),
            separator.trailingAnchor.constraint(equalTo: expandedSection.trailingAnchor, constant: -15),
            separator.heightAnchor.constraint(equalToConstant: 0.75),

            buttonRow.topAnchor.constraint(equalTo: separator.bottomAnchor, constant: 10),
            buttonRow.leadingAnchor.constraint(equalTo: expandedSection.leadingAnchor, constant: 15),
            buttonRow.trailingAnchor.constraint(equalTo: expandedSection.trailingAnchor, constant: -15),
            buttonRow.bottomAnchor.constraint(lessThanOrEqualTo: expandedSection.bottomAnchor, constant: -10)
        ])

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
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        chevronView.contentTintColor = .tertiaryLabelColor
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
        animated: Bool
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
        if detailLabel.stringValue != detail { detailLabel.stringValue = detail }

        let hintText = detail.isEmpty ? L("正在传输…", "Transferring…") : detail
        if expandedHintLabel.stringValue != hintText { expandedHintLabel.stringValue = hintText }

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

    @objc private func collapseClicked() {
        FinderHaptics.tap()
        onToggleExpand?()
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
    }

    private enum Mode {
        case status(symbol: String, title: String, detail: String?, accent: NSColor)
        case meter(symbol: String, label: String, level: Double, accent: NSColor, isMuted: Bool)
        case media(title: String, artist: String, isPlaying: Bool, appName: String)
        case progress(PersistentProgressState, expanded: Bool)

        var isInteractive: Bool {
            if case .progress = self { return true }
            return false
        }

        var isTransient: Bool {
            if case .progress = self { return false }
            return true
        }
    }

    private var panel: NSPanel?
    private var glassView: ReadableLiquidGlassCapsuleView?
    private var contentHost: NSView?

    // Cached reusable mode containers (avoid rebuilding view trees on volume <-> progress switches)
    private var meterContainer: NSView?
    private var meterIconView: NSImageView?
    private var meterSegmentedBar: SegmentedLiquidMeterView?
    private var meterSymbol: String?
    private var meterLabel: String?

    private var progressView: DynamicIslandProgressView?
    private var transientContainer: NSView?

    // Two-slot priority state
    private var persistentProgress: PersistentProgressState?
    private var dockTransferVisible=false
    private var activeProgressID: String?
    private var isProgressExpanded = false
    private var isShowingTransient = false
    private var currentModeKind: String = ""

    private var dismissWorkItem: DispatchWorkItem?
    private var presentationGeneration = 0
    private var isVisible = false
    private var equalizerBars: [NSView] = []

    private init() {}

    #if DEBUG
    /// Own panel only, not shared HUD or system volume/brightness/media monitoring.
    static func motionFixture() -> DynamicIslandHUD { DynamicIslandHUD() }

    var motionFixtureView: NSView? { panel?.contentView }

    func presentMotionFixture(step: Int) {
        switch step % 5 {
        case 0:
            let state = PersistentProgressState(id: "fixture", symbol: "arrow.down", title: "Fixture transfer",
                                                detail: "Synthetic progress", fraction: Double(step % 100)/100,
                                                accent: .systemBlue, onOpenDetails: {})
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
            present(mode: .media(title: "Fixture track", artist: "Synthetic artist", isPlaying: true, appName: "Fixture"), duration: 0.22)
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
    var motionFixtureGlassStyle: Int? { glassView?.testNativeStyle }
    var motionFixtureUsesDockGlass: Bool { glassView?.testUsesDockGlass == true }
    var motionFixtureForegroundSeparate: Bool { glassView?.testForegroundSeparateFromNativeGlass == true }
    var motionFixtureMeter: SegmentedLiquidMeterView? { meterSegmentedBar }
    var motionFixtureMeterIcon: NSImageView? { meterIconView }

    func dismissMotionFixture() {
        dismissImmediately()
        panel?.contentView = nil
        panel?.close()
        panel = nil
        glassView = nil
        contentHost = nil
        meterContainer = nil
        meterIconView = nil
        meterSegmentedBar = nil
        meterSymbol = nil
        meterLabel = nil
        progressView = nil
        transientContainer = nil
        equalizerBars.removeAll()
    }
    #endif

    // MARK: - Public API

    /// 显示轻量级状态提示（风扇切档、撤销/重做文件移动、复制成功、隐藏文件切换等）
    func showStatus(
        symbol: String,
        title: String,
        detail: String? = nil,
        accentColor: NSColor = .controlAccentColor,
        duration: TimeInterval = 2.0
    ) {
        guard AppSettings.shared.dynamicIslandHUDEnabled else { return }
        isShowingTransient = true
        isProgressExpanded = false
        present(
            mode: .status(symbol: symbol, title: title, detail: detail, accent: accentColor),
            duration: duration
        )
    }

    /// Only start an informational capsule when the HUD is completely idle.
    /// Existing APIs/priority/animations remain unchanged; normal status, meter,
    /// media and progress can still immediately preempt this passive status.
    @discardableResult
    func tryShowPassiveStatus(symbol: String, title: String, detail: String? = nil,
                              accentColor: NSColor = .controlAccentColor, duration: TimeInterval = 2.0) -> Bool {
        guard Self.permitsPassivePresentation(
            enabled: AppSettings.shared.dynamicIslandHUDEnabled, isPresenting: isVisible,
            isPanelVisible: panel?.isVisible == true, hasProgress: !dockTransferVisible && (activeProgressID != nil || persistentProgress != nil)
        ) else { return false }
        showStatus(symbol: symbol, title: title, detail: detail, accentColor: accentColor, duration: duration)
        return isVisible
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
        guard AppSettings.shared.dynamicIslandHUDEnabled,
              AppSettings.shared.systemMediaVolumeHUDEnabled else { return }
        let clamped = max(0.0, min(1.0, level))
        isShowingTransient = true
        isProgressExpanded = false
        present(
            mode: .meter(symbol: symbol, label: label, level: clamped, accent: accentColor, isMuted: isMuted),
            duration: duration
        )
    }

    /// 显示顶部正在播放媒体胶囊（Apple Music / Spotify）
    func showMedia(
        title: String,
        artist: String,
        isPlaying: Bool,
        appName: String,
        duration: TimeInterval = 3.2
    ) {
        guard AppSettings.shared.dynamicIslandHUDEnabled,
              AppSettings.shared.systemMediaVolumeHUDEnabled,
              !SpatialDockController.shared.isShowingActivity(.music) else {return}
        isShowingTransient = true
        isProgressExpanded = false
        present(
            mode: .media(title: title, artist: artist, isPlaying: isPlaying, appName: appName),
            duration: duration
        )
    }

    /// Transfer progress has one sustained presentation. Keep its underlying
    /// data so fullscreen, a hidden/disabled Dock, or a replaced slot can
    /// restore the original HUD without waiting for another progress event.
    func setDockTransferVisible(_ visible:Bool) {
        guard dockTransferVisible != visible else{return}
        dockTransferVisible=visible
        if visible {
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
        onOpenDetails: (() -> Void)? = nil
    ) {
        guard AppSettings.shared.dynamicIslandHUDEnabled else { return }
        let state = PersistentProgressState(
            id: id,
            symbol: symbol,
            title: title,
            detail: detail,
            fraction: fraction,
            accent: accentColor,
            onOpenDetails: onOpenDetails
        )
        persistentProgress = state
        activeProgressID = id
        if dockTransferVisible {return}

        // Respect active transient overlay (e.g., volume scrubbing) — restore seamlessly once it finishes.
        if isShowingTransient && isVisible {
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

    func dismissImmediately() {
        presentationGeneration += 1
        dismissWorkItem?.cancel()
        dismissWorkItem = nil
        activeProgressID = nil
        persistentProgress = nil
        isProgressExpanded = false
        isShowingTransient = false
        stopEqualizerAnimation()
        isVisible = false
        if let layer = glassView?.layer {
            FinderMotion.clearSpringTracks(for: layer)
            layer.removeAllAnimations()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.transform = CATransform3DIdentity
            CATransaction.commit()
        }
        panel?.ignoresMouseEvents = true
        panel?.orderOut(nil)
        // Explicit dismissal is not an idle invitation to present another HUD.
    }

    private func notifyIdle() {
        NotificationCenter.default.post(name: Self.didBecomeIdle, object: self)
    }

    // MARK: - Interactive Transfer Capsule Actions

    private func toggleProgressExpanded() {
        guard let active = persistentProgress, !isShowingTransient else { return }
        isProgressExpanded.toggle()
        present(mode: .progress(active, expanded: isProgressExpanded), duration: nil)
    }

    private func openTransferDetails() {
        let handler = persistentProgress?.onOpenDetails
        if isProgressExpanded {
            isProgressExpanded = false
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
        ensurePanel()
        guard let panel, let glassView, let contentHost else { return }
        presentationGeneration += 1

        dismissWorkItem?.cancel()
        dismissWorkItem = nil

        let targetSize = buildOrUpdateContent(for: mode, in: contentHost)
        let targetFrame = computeTopDockedFrame(for: targetSize)

        let desiredIgnoresMouse = !mode.isInteractive
        if panel.ignoresMouseEvents != desiredIgnoresMouse {
            panel.ignoresMouseEvents = desiredIgnoresMouse
        }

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

            if FinderMotion.shouldReduceMotion {
                panel.alphaValue = 1
            } else {
                animateContinuousEntrance(panel: panel, glassView: glassView, resuming: wasOnScreen)
            }
        } else {
            // The entrance already targets identity. Retarget only if the
            // model actually differs; a burst of meter values must not start
            // three new spring animations per update.
            if !FinderMotion.shouldReduceMotion, let layer = glassView.layer,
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

            if FinderMotion.shouldReduceMotion {
                if frameChanged { panel.setFrame(targetFrame, display: true) }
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

        if let duration {
            let generation = presentationGeneration
            let wasTransient = mode.isTransient
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.presentationGeneration == generation else { return }
                self.isShowingTransient = false
                if Self.shouldRestorePersistentProgress(
                    hasPersistentProgress: !self.dockTransferVisible && self.persistentProgress != nil,
                    isTransientMode: wasTransient
                ), let active = self.persistentProgress {
                    self.present(mode: .progress(active, expanded: self.isProgressExpanded), duration: nil)
                } else {
                    self.dismissAnimated()
                }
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
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.animationBehavior = .none

        let root = NSView(frame: NSRect(x: 0, y: 0, width: 272, height: 44))
        root.wantsLayer = true
        p.contentView = root

        let glass = ReadableLiquidGlassCapsuleView(cornerRadius: 22)
        glass.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(glass)

        let host = NSView()
        host.translatesAutoresizingMaskIntoConstraints = false
        glass.contentContainer.addSubview(host)

        NSLayoutConstraint.activate([
            glass.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            glass.topAnchor.constraint(equalTo: root.topAnchor),
            glass.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            host.leadingAnchor.constraint(equalTo: glass.contentContainer.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: glass.contentContainer.trailingAnchor),
            host.topAnchor.constraint(equalTo: glass.contentContainer.topAnchor),
            host.bottomAnchor.constraint(equalTo: glass.contentContainer.bottomAnchor)
        ])

        self.panel = p
        self.glassView = glass
        self.contentHost = host
    }

    // MARK: - Top-Docked Geometry (Notch-Aware)

    private func computeTopDockedFrame(for size: NSSize) -> NSRect {
        let mouseLoc = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLoc) })
            ?? NSScreen.main
            ?? NSScreen.screens.first

        guard let screen else {
            return NSRect(x: 400, y: 800, width: size.width, height: size.height)
        }

        let hasNotch: Bool
        var minNotchWidth: CGFloat = 0
        if #available(macOS 12.0, *),
           let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea,
           left.width > 0, right.width > 0 {
            hasNotch = true
            let gap = screen.frame.width - left.width - right.width
            if gap > 60 {
                minNotchWidth = gap + 24
            }
        } else {
            hasNotch = false
        }

        let width = max(size.width, minNotchWidth)
        let height = size.height
        let x = round(screen.frame.midX - width / 2)

        var topBoundary = screen.visibleFrame.maxY
        if #available(macOS 12.0, *), screen.safeAreaInsets.top > 0 {
            topBoundary = min(topBoundary, screen.frame.maxY - screen.safeAreaInsets.top)
        }
        let y = round(topBoundary - height - (hasNotch ? 6 : 8))

        return NSRect(x: x, y: y, width: width, height: height)
    }

    // MARK: - Content Builders (Reusable Containers)

    private func ensureMeterContainer(in host: NSView) -> NSView {
        if let existing = meterContainer { return existing }
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(container)
        NSLayoutConstraint.activate([
            container.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            container.topAnchor.constraint(equalTo: host.topAnchor),
            container.bottomAnchor.constraint(equalTo: host.bottomAnchor)
        ])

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
        host.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            view.topAnchor.constraint(equalTo: host.topAnchor),
            view.bottomAnchor.constraint(equalTo: host.bottomAnchor)
        ])
        progressView = view
        return view
    }

    private func ensureTransientContainer(in host: NSView) -> NSView {
        if let existing = transientContainer { return existing }
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(container)
        NSLayoutConstraint.activate([
            container.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            container.topAnchor.constraint(equalTo: host.topAnchor),
            container.bottomAnchor.constraint(equalTo: host.bottomAnchor)
        ])
        transientContainer = container
        return container
    }

    private func buildOrUpdateContent(for mode: Mode, in host: NSView) -> NSSize {
        switch mode {
        case .status(let symbol, let title, let detail, let accent):
            stopEqualizerAnimation()
            meterContainer?.isHidden = true
            progressView?.isHidden = true
            currentModeKind = "status"

            let container = ensureTransientContainer(in: host)
            container.isHidden = false
            container.subviews.forEach { $0.removeFromSuperview() }

            let row = NSStackView()
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8
            row.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(row)

            let iconCfg = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
            let iconView = NSImageView()
            iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
                .withSymbolConfiguration(iconCfg)
            iconView.contentTintColor = DynamicIslandHUDPalette.dynamicAccent(accent)
            iconView.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                iconView.widthAnchor.constraint(equalToConstant: 20),
                iconView.heightAnchor.constraint(equalToConstant: 20)
            ])
            row.addArrangedSubview(iconView)

            let titleLabel = NSTextField(labelWithString: title)
            titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
            titleLabel.textColor = .labelColor
            titleLabel.lineBreakMode = .byTruncatingTail
            row.addArrangedSubview(titleLabel)

            var extraWidth: CGFloat = 0
            if let detail, !detail.isEmpty {
                let dot = NSTextField(labelWithString: "·")
                dot.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
                dot.textColor = .tertiaryLabelColor
                row.addArrangedSubview(dot)

                let detailLabel = NSTextField(labelWithString: detail)
                detailLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
                detailLabel.textColor = LiquidGlassTokens.readableSecondaryText
                detailLabel.lineBreakMode = .byTruncatingTail
                row.addArrangedSubview(detailLabel)

                extraWidth = detailLabel.intrinsicContentSize.width + 22
            }

            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
                row.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -16),
                row.centerYAnchor.constraint(equalTo: container.centerYAnchor)
            ])

            let titleWidth = titleLabel.intrinsicContentSize.width
            let totalWidth = max(156, min(368, ceil(titleWidth + extraWidth + 64)))
            glassView?.setCornerRadius(20)
            return NSSize(width: totalWidth, height: 40)

        case .meter(let symbol, let label, let level, _, let isMuted):
            stopEqualizerAnimation()
            transientContainer?.isHidden = true
            progressView?.isHidden = true

            let pillWidth: CGFloat = 272
            let pillHeight: CGFloat = 44
            let wasMeter = (currentModeKind == "meter")
            currentModeKind = "meter"

            let container = ensureMeterContainer(in: host)
            container.isHidden = false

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

        case .media(let title, let artist, let isPlaying, let appName):
            stopEqualizerAnimation()
            meterContainer?.isHidden = true
            progressView?.isHidden = true
            currentModeKind = "media"

            let container = ensureTransientContainer(in: host)
            container.isHidden = false
            container.subviews.forEach { $0.removeFromSuperview() }

            let eqContainer = NSView()
            eqContainer.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(eqContainer)

            var bars: [NSView] = []
            let barHeights: [CGFloat] = isPlaying ? [8, 14, 10] : [5, 5, 5]
            for idx in 0..<3 {
                let bar = NSView()
                bar.wantsLayer = true
                bar.layer?.cornerRadius = 1.5
                bar.layer?.backgroundColor = (isPlaying ? NSColor.controlAccentColor : NSColor.tertiaryLabelColor).cgColor
                bar.translatesAutoresizingMaskIntoConstraints = false
                eqContainer.addSubview(bar)
                NSLayoutConstraint.activate([
                    bar.leadingAnchor.constraint(equalTo: eqContainer.leadingAnchor, constant: CGFloat(idx) * 5.5),
                    bar.bottomAnchor.constraint(equalTo: eqContainer.bottomAnchor),
                    bar.widthAnchor.constraint(equalToConstant: 3),
                    bar.heightAnchor.constraint(equalToConstant: barHeights[idx])
                ])
                bars.append(bar)
            }
            equalizerBars = bars

            let titleLabel = NSTextField(labelWithString: title)
            titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
            titleLabel.textColor = .labelColor
            titleLabel.lineBreakMode = .byTruncatingTail

            let subText = artist.isEmpty ? appName : "\(artist) · \(appName)"
            let artistLabel = NSTextField(labelWithString: subText)
            artistLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
            artistLabel.textColor = LiquidGlassTokens.readableSecondaryText
            artistLabel.lineBreakMode = .byTruncatingTail

            let textStack = NSStackView(views: [titleLabel, artistLabel])
            textStack.orientation = .vertical
            textStack.alignment = .leading
            textStack.spacing = 1
            textStack.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(textStack)

            let stateIcon = NSImageView()
            let stateCfg = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .semibold)
            stateIcon.image = NSImage(
                systemSymbolName: isPlaying ? "waveform" : "pause.fill",
                accessibilityDescription: nil
            )?.withSymbolConfiguration(stateCfg)
            stateIcon.contentTintColor = isPlaying ? .controlAccentColor : .secondaryLabelColor
            stateIcon.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(stateIcon)

            NSLayoutConstraint.activate([
                eqContainer.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
                eqContainer.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                eqContainer.widthAnchor.constraint(equalToConstant: 16),
                eqContainer.heightAnchor.constraint(equalToConstant: 16),

                textStack.leadingAnchor.constraint(equalTo: eqContainer.trailingAnchor, constant: 10),
                textStack.trailingAnchor.constraint(lessThanOrEqualTo: stateIcon.leadingAnchor, constant: -10),
                textStack.centerYAnchor.constraint(equalTo: container.centerYAnchor),

                stateIcon.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
                stateIcon.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                stateIcon.widthAnchor.constraint(equalToConstant: 16),
                stateIcon.heightAnchor.constraint(equalToConstant: 16)
            ])

            if isPlaying && !FinderMotion.shouldReduceMotion {
                startEqualizerAnimation()
            }

            let textWidth = max(titleLabel.intrinsicContentSize.width, artistLabel.intrinsicContentSize.width)
            let pillWidth = max(236, min(344, ceil(textWidth + 84)))
            glassView?.setCornerRadius(23)
            return NSSize(width: pillWidth, height: 46)

        case .progress(let state, let expanded):
            stopEqualizerAnimation()
            transientContainer?.isHidden = true
            meterContainer?.isHidden = true

            let wasProgress = (currentModeKind == "progress")
            currentModeKind = "progress"

            let view = ensureProgressView(in: host)
            view.isHidden = false
            view.update(
                symbol: state.symbol,
                title: state.title,
                detail: state.detail,
                fraction: state.fraction,
                accent: state.accent,
                expanded: expanded,
                animated: wasProgress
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

    private func dismissAnimated() {
        guard isVisible, let panel, let glassView else { return }
        isVisible = false
        isShowingTransient = false
        isProgressExpanded = false
        panel.ignoresMouseEvents = true
        stopEqualizerAnimation()
        let generation = presentationGeneration

        if FinderMotion.shouldReduceMotion {
            panel.orderOut(nil)
            notifyIdle()
            return
        }

        if let layer = glassView.layer {
            animateCapsuleTransformSpring(
                layer: layer,
                fallbackScaleX: 1.0,
                fallbackScaleY: 1.0,
                fallbackTranslationY: 0.0,
                targetScaleX: 0.88,
                targetScaleY: 0.78,
                targetTranslationY: 7.0,
                stiffness: 380,
                damping: 32,
                mass: 0.90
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

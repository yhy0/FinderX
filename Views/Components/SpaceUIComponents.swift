import AppKit
import Foundation
import QuartzCore

final class VolumeCapacityBar: NSView {
    enum SemanticMode {
        /// Higher is fuller/worse (disk used %: >= 90% red, >= 80% orange, else blue).
        case usage
        /// Higher is healthier/better (SSD remaining life, battery %: < 20% red, < 50% orange, >= 50% blue).
        case remainingHealth
        /// Fan speed %: >= 90% orange, else blue.
        case fanLoad
    }

    var semanticMode: SemanticMode = .usage { didSet { if oldValue != semanticMode { needsDisplay = true } } }
    var fraction: Double = 0 {
        didSet {
            guard oldValue != fraction else { return }
            let delta = abs(fraction - oldValue)
            needsDisplay = true
            if delta >= 0.12 && fraction > 0.01 {
                wake()
            }
        }
    }
    var isEmphasized: Bool = false { didSet { if oldValue != isEmphasized { needsDisplay = true } } }
    /// Optional explicit fill color override (replaces legacy WidgetMeterBar).
    var tintColor: NSColor? = nil { didSet { if oldValue != tintColor { needsDisplay = true } } }

    private let sweepLayer = CAGradientLayer()
    private var didInstallSweep = false

    func wake() {
        guard !FinderMotion.shouldReduceMotion, bounds.width > 12, fraction > 0.01 else { return }
        wantsLayer = true
        guard let root = layer else { return }
        if !didInstallSweep {
            didInstallSweep = true
            root.masksToBounds = true
            sweepLayer.startPoint = CGPoint(x: 0, y: 0.5)
            sweepLayer.endPoint = CGPoint(x: 1, y: 0.5)
            sweepLayer.locations = [0.0, 0.35, 0.5, 0.65, 1.0]
            sweepLayer.colors = [
                NSColor.white.withAlphaComponent(0).cgColor,
                NSColor.white.withAlphaComponent(0.24).cgColor,
                NSColor.white.withAlphaComponent(0.68).cgColor,
                NSColor.white.withAlphaComponent(0.24).cgColor,
                NSColor.white.withAlphaComponent(0).cgColor
            ]
            sweepLayer.opacity = 0
            root.addSublayer(sweepLayer)
        }
        root.cornerRadius = bounds.height / 2
        let fillW = max(bounds.height, bounds.width * CGFloat(min(1, max(0, fraction))))
        let sweepW = max(24, fillW * 0.45)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sweepLayer.frame = CGRect(x: -sweepW, y: 0, width: sweepW, height: bounds.height)
        CATransaction.commit()

        let move = CABasicAnimation(keyPath: "position.x")
        move.fromValue = -sweepW * 0.5
        move.toValue = fillW + sweepW * 0.5
        move.duration = 0.56
        move.timingFunction = FinderMotion.Timing.easeOutExpo

        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0.0, 0.85, 0.65, 0.0]
        fade.keyTimes = [0.0, 0.24, 0.72, 1.0]
        fade.duration = 0.56

        let group = CAAnimationGroup()
        group.animations = [move, fade]
        group.duration = 0.56
        group.isRemovedOnCompletion = true
        sweepLayer.removeAnimation(forKey: "finderMotion.volumeWake")
        sweepLayer.add(group, forKey: "finderMotion.volumeWake")
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = isDarkAppearance
        let barHeight = min(bounds.height, 6.0)
        let barRect = NSRect(
            x: bounds.minX,
            y: bounds.midY - barHeight / 2,
            width: bounds.width,
            height: barHeight
        )
        let radius = barHeight / 2
        let trackColor = isEmphasized
            ? NSColor.white.withAlphaComponent(0.28)
            : LiquidGlassTokens.progressTrackColor(isDark: isDark)
        trackColor.setFill()
        NSBezierPath(roundedRect: barRect, xRadius: radius, yRadius: radius).fill()
        guard fraction > 0 else { return }
        let clamped = min(1, max(0, fraction))
        let fill = NSRect(x: barRect.minX, y: barRect.minY, width: max(barHeight, barRect.width * clamped), height: barHeight)
        let fillPath = NSBezierPath(roundedRect: fill, xRadius: radius, yRadius: radius)

        NSGraphicsContext.saveGraphicsState()
        fillPath.addClip()

        if isEmphasized {
            NSColor.white.withAlphaComponent(0.92).setFill()
            fillPath.fill()
        } else if let tintColor {
            tintColor.setFill()
            fillPath.fill()
        } else {
            let fillColor: NSColor
            switch semanticMode {
            case .usage:
                if clamped >= 0.90 {
                    fillColor = .systemRed
                } else if clamped >= 0.80 {
                    fillColor = .systemOrange
                } else {
                    fillColor = .controlAccentColor
                }
            case .remainingHealth:
                if clamped < 0.20 {
                    fillColor = .systemRed
                } else if clamped < 0.50 {
                    fillColor = .systemOrange
                } else {
                    fillColor = .systemGreen
                }
            case .fanLoad:
                fillColor = clamped >= 0.90 ? .systemOrange : .controlAccentColor
            }
            fillColor.setFill()
            fillPath.fill()
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// Clean adaptive light/dark card container: crisp and flat at rest (no permanent milky sheen/glow stacks),
/// while interactive cards reveal a subtle hover micro-lift, cursor-tracked surface lens spotlight, and rim glint.
final class SpaceRoundedCardView: NSView {
    let explicitGeometry: LiquidGlassTokens.ContainerGeometry?
    private let cornerRadius: CGFloat
    private let showsBorder: Bool
    private let isInteractive: Bool
    private let castsShadow: Bool
    private let groupedCell: Bool

    private var hoverTrackingArea: NSTrackingArea?
    private var isHovered = false
    private var ambientTintColor: NSColor?

    // Subtle top-edge inner glass highlight (hidden in solid / reduce-transparency modes).
    private let topSpecularLayer = CAGradientLayer()

    // Hover-only optical layers (installed only when `isInteractive == true`, completely hidden at rest).
    private var opticalHostLayer: CALayer?
    private var spotlightLayer: CAGradientLayer?
    private var rimGlintView: GlassRimGlintView?
    private var flowBorderView: BorderFlowLightView?
    private static let spotlightRadius: CGFloat = 120

    init(cornerRadius: CGFloat = LiquidGlassTokens.Radius.card, showsBorder: Bool = true, isInteractive: Bool = false, castsShadow: Bool = false, groupedCell: Bool = false) {
        self.explicitGeometry = nil
        self.cornerRadius = cornerRadius <= LiquidGlassTokens.Radius.small ? LiquidGlassTokens.Radius.small : LiquidGlassTokens.Radius.card
        self.showsBorder = showsBorder
        self.isInteractive = isInteractive
        self.castsShadow = castsShadow
        self.groupedCell = groupedCell
        super.init(frame: .zero)
        commonInit()
    }

    init(geometry: LiquidGlassTokens.ContainerGeometry, showsBorder: Bool = true, isInteractive: Bool = false, castsShadow: Bool = false, groupedCell: Bool = false) {
        self.explicitGeometry = geometry
        self.cornerRadius = geometry.outerRadius
        self.showsBorder = showsBorder
        self.isInteractive = isInteractive
        self.castsShadow = castsShadow
        self.groupedCell = groupedCell
        super.init(frame: .zero)
        commonInit()
    }

    private func commonInit() {
        wantsLayer = true
        configureLayer()
        if !groupedCell { setupTopSpecularLayer() }
        if isInteractive && !groupedCell {
            setupInteractiveOpticalLayers()
        }
        updateColors()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(settingsDidChange(_:)),
            name: .appSettingsDidChange,
            object: nil
        )
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func settingsDidChange(_ notification: Notification) {
        guard notification.affectsSettingsDomain(.appearance) else { return }
        updateColors()
    }

    private func configureLayer() {
        guard let root = layer else { return }
        root.cornerRadius = cornerRadius
        root.cornerCurve = .continuous
        root.masksToBounds = !castsShadow
        root.borderWidth = showsBorder && !groupedCell ? 1.0 : 0
    }

    private func setupTopSpecularLayer() {
        guard let root = layer else { return }
        topSpecularLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
        topSpecularLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
        topSpecularLayer.locations = [0.0, 0.14, 0.86, 1.0]
        topSpecularLayer.zPosition = 2
        root.addSublayer(topSpecularLayer)
    }

    private func setupInteractiveOpticalLayers() {
        guard let root = layer else { return }

        let host = CALayer()
        host.cornerRadius = cornerRadius
        host.cornerCurve = .continuous
        host.masksToBounds = true
        host.zPosition = -1
        root.insertSublayer(host, at: 0)
        opticalHostLayer = host

        let spot = CAGradientLayer()
        spot.type = .radial
        spot.startPoint = CGPoint(x: 0.5, y: 0.5)
        spot.endPoint = CGPoint(x: 1.0, y: 1.0)
        spot.locations = [0.0, 0.45, 1.0]
        spot.bounds = CGRect(
            x: 0,
            y: 0,
            width: Self.spotlightRadius * 2,
            height: Self.spotlightRadius * 2
        )
        spot.opacity = 0
        spot.isHidden = true
        host.addSublayer(spot)
        spotlightLayer = spot

        let glint = GlassRimGlintView(
            cornerRadius: cornerRadius,
            lineWidth: 1.5,
            glowRadius: 115,
            tintColor: .controlAccentColor
        )
        glint.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glint)
        NSLayoutConstraint.activate([
            glint.topAnchor.constraint(equalTo: topAnchor),
            glint.bottomAnchor.constraint(equalTo: bottomAnchor),
            glint.leadingAnchor.constraint(equalTo: leadingAnchor),
            glint.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
        rimGlintView = glint

        let flow = BorderFlowLightView(cornerRadius: cornerRadius, restingLineWidth: 1.25)
        flow.translatesAutoresizingMaskIntoConstraints = false
        flow.setAccessibilityElement(false)
        addSubview(flow)
        NSLayoutConstraint.activate([
            flow.topAnchor.constraint(equalTo: topAnchor),
            flow.bottomAnchor.constraint(equalTo: bottomAnchor),
            flow.leadingAnchor.constraint(equalTo: leadingAnchor),
            flow.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
        flowBorderView = flow
    }

    private var canShowOpticalLens: Bool {
        guard isInteractive && !groupedCell else { return false }
        guard AppSettings.shared.backgroundMaterial != .solid else { return false }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return false }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency else { return false }
        return true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard isInteractive else { return }
        refreshTrackingArea(&hoverTrackingArea, options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect])
    }

    override func mouseDown(with event: NSEvent) {
        if isInteractive {
            triggerFlowPulse()
        }
        super.mouseDown(with: event)
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        guard isInteractive else { return }
        isHovered = true
        if groupedCell { updateColors(); return }
        updateBorderForState()
        FinderMotion.animateHoverLift(self, hovering: true, offsetY: 1.5, animated: true, animationKey: "fx.bentoHoverLift")
        if canShowOpticalLens, let spot = spotlightLayer {
            let pt = convert(event.locationInWindow, from: nil)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            spot.position = pt
            spot.isHidden = false
            CATransaction.commit()

            CATransaction.begin()
            CATransaction.setAnimationDuration(0.16)
            CATransaction.setAnimationTimingFunction(FinderMotion.Timing.easeOut)
            spot.opacity = 1.0
            CATransaction.commit()
        }
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        guard isInteractive, isHovered, canShowOpticalLens, let spot = spotlightLayer else { return }
        let pt = convert(event.locationInWindow, from: nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        spot.position = pt
        if spot.isHidden {
            spot.isHidden = false
            spot.opacity = 1.0
        }
        CATransaction.commit()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        guard isInteractive else { return }
        isHovered = false
        if groupedCell { updateColors(); return }
        updateBorderForState()
        FinderMotion.animateHoverLift(self, hovering: false, offsetY: 1.5, animated: true, animationKey: "fx.bentoHoverLift")
        if let spot = spotlightLayer {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.22)
            CATransaction.setAnimationTimingFunction(FinderMotion.Timing.easeOutExpo)
            CATransaction.setCompletionBlock { [weak self] in
                guard let self, !self.isHovered else { return }
                self.spotlightLayer?.isHidden = true
            }
            spot.opacity = 0.0
            CATransaction.commit()
        }
    }

    override func layout() {
        super.layout()
        configureLayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let inset = min(max(6, cornerRadius * 0.8), bounds.width * 0.25)
        topSpecularLayer.frame = CGRect(
            x: inset,
            y: max(0, bounds.height - 1.5),
            width: max(0, bounds.width - inset * 2),
            height: 1.0
        )
        if let host = opticalHostLayer {
            host.frame = bounds
            host.cornerRadius = cornerRadius
            host.cornerCurve = .continuous
        }
        CATransaction.commit()
        if let rim = rimGlintView, let flow = flowBorderView,
           subviews.count < 2 || subviews[subviews.count - 2] !== rim || subviews.last !== flow {
            addSubview(rim, positioned: .above, relativeTo: nil)
            addSubview(flow, positioned: .above, relativeTo: nil)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        configureLayer()
        updateColors()
    }

    /// Plays a one-shot perimeter comet flow pulse on interactive cards.
    func triggerFlowPulse() {
        flowBorderView?.triggerPulse()
    }

    /// Tints the hover-only lens spotlight and rim glint on interactive cards while keeping the resting surface flat and clean.
    func setAmbientTint(_ color: NSColor?, intensity: CGFloat = 1.0, animated: Bool = true) {
        guard ambientTintColor != color else { return }
        ambientTintColor = color
        rimGlintView?.setTintColor(color ?? .controlAccentColor)
        flowBorderView?.setTintColor(color)
        updateSpotlightColors()
    }

    private func updateBorderForState() {
        guard showsBorder else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance
            if isHovered {
                let tint = ambientTintColor ?? .controlAccentColor
                let border = isDark
                    ? (tint.blended(withFraction: 0.65, of: .white) ?? .white).withAlphaComponent(0.30)
                    : (tint.blended(withFraction: 0.35, of: .black) ?? tint).withAlphaComponent(0.28)
                layer?.borderColor = border.cgColor
            } else {
                layer?.borderColor = LiquidGlassTokens.cardBorderColor(isDark: isDark).cgColor
            }
        }
    }

    private func updateSpotlightColors() {
        guard let spot = spotlightLayer else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance
            let tint = ambientTintColor ?? .controlAccentColor
            let center: NSColor
            let mid: NSColor
            if isDark {
                center = (tint.blended(withFraction: 0.72, of: .white) ?? .white).withAlphaComponent(0.14)
                mid = (tint.blended(withFraction: 0.55, of: .white) ?? .white).withAlphaComponent(0.045)
            } else {
                center = tint.withAlphaComponent(0.085)
                mid = tint.withAlphaComponent(0.028)
            }
            let clear = mid.withAlphaComponent(0).cgColor
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            spot.colors = [center.cgColor, mid.cgColor, clear]
            CATransaction.commit()
        }
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if groupedCell {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer?.backgroundColor = isHovered ? NSColor.labelColor.withAlphaComponent(0.045).cgColor : NSColor.clear.cgColor
                layer?.borderWidth = 0
                CATransaction.commit()
                return
            }
            let isDark = isDarkAppearance
            layer?.backgroundColor = LiquidGlassTokens.cardFillColor(isDark: isDark).cgColor
            let solidOrReduced = AppSettings.shared.backgroundMaterial == .solid
                || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            let specColor = LiquidGlassTokens.cardTopSpecularColor(isDark: isDark)
            let clearSpec = specColor.withAlphaComponent(0).cgColor
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            topSpecularLayer.isHidden = solidOrReduced || !showsBorder
            topSpecularLayer.colors = [clearSpec, specColor.cgColor, specColor.cgColor, clearSpec]
            CATransaction.commit()
            updateBorderForState()
            updateSpotlightColors()
        }
    }
}

/// Spacedrive-inspired pill button shared across Space Cleanup, App Uninstaller, and Desktop Widgets.
final class SpacePillButton: NSButton {
    enum Tone {
        case subtle
        case accent
        case destructive
    }

    var tone: Tone {
        didSet { updateStyle() }
    }

    private var isHovered = false {
        didSet { if oldValue != isHovered { updateStyle() } }
    }
    private var trackingRef: NSTrackingArea?

    override var isEnabled: Bool {
        didSet { updateStyle() }
    }

    override var title: String {
        didSet {
            updateImagePosition()
            updateStyle()
            invalidateIntrinsicContentSize()
        }
    }

    init(title: String = "", symbol: String? = nil, tone: Tone = .subtle) {
        self.tone = tone
        super.init(frame: .zero)
        self.isBordered = false
        self.bezelStyle = .inline
        self.alignment = .center
        self.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .medium)
        self.imageHugsTitle = true
        self.wantsLayer = true
        self.layer?.cornerRadius = LiquidGlassTokens.Radius.small
        self.layer?.cornerCurve = .continuous
        self.layer?.borderWidth = 1
        self.title = title
        if let symbol {
            setSymbol(symbol)
        } else {
            updateImagePosition()
        }
        self.translatesAutoresizingMaskIntoConstraints = false
        self.heightAnchor.constraint(equalToConstant: 26).isActive = true
        updateStyle()
    }

    required init?(coder: NSCoder) { nil }

    func setSymbol(_ name: String) {
        let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
        self.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        updateImagePosition()
        updateStyle()
    }

    private func updateImagePosition() {
        if image == nil {
            self.imagePosition = .noImage
        } else if title.isEmpty {
            self.imagePosition = .imageOnly
        } else {
            self.imagePosition = .imageLeading
        }
    }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        if image != nil && title.isEmpty {
            return NSSize(width: max(base.width + 12, 30), height: 26)
        }
        let horizontalPad: CGFloat = (image != nil) ? 18 : 16
        return NSSize(width: max(base.width + horizontalPad, 30), height: 26)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        refreshTrackingArea(&trackingRef)
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else {
            super.mouseDown(with: event)
            return
        }
        FinderMotion.animatePressDown(self, scale: 0.965)
        super.mouseDown(with: event)
        FinderMotion.animatePressUp(self)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateStyle()
    }

    private func updateStyle() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance
            let fg: NSColor
            let bg: NSColor
            let border: NSColor

            if !isEnabled {
                fg = NSColor.labelColor.withAlphaComponent(0.32)
                bg = NSColor.labelColor.withAlphaComponent(isDark ? 0.04 : 0.03)
                border = NSColor.separatorColor.withAlphaComponent(0.30)
            } else {
                switch tone {
                case .subtle:
                    fg = .labelColor
                    bg = isDark
                        ? NSColor.white.withAlphaComponent(isHovered ? 0.12 : 0.07)
                        : NSColor.black.withAlphaComponent(isHovered ? 0.085 : 0.045)
                    border = isDark
                        ? NSColor.white.withAlphaComponent(isHovered ? 0.22 : 0.14)
                        : NSColor.black.withAlphaComponent(isHovered ? 0.20 : 0.12)
                case .accent:
                    fg = .white
                    let base = NSColor.controlAccentColor
                    let hoveredColor = base.blended(withFraction: isDark ? 0.12 : 0.10, of: isDark ? .white : .black) ?? base
                    bg = isHovered ? hoveredColor : base
                    border = isHovered ? hoveredColor : base
                case .destructive:
                    fg = .white
                    bg = NSColor.systemRed.withAlphaComponent(isHovered ? 0.98 : 0.88)
                    border = NSColor.systemRed.withAlphaComponent(isHovered ? 1.0 : 0.92)
                }
            }

            CATransaction.begin()
            CATransaction.setAnimationDuration(0.14)
            CATransaction.setAnimationTimingFunction(FinderMotion.Timing.easeOut)
            layer?.backgroundColor = bg.cgColor
            layer?.borderColor = border.cgColor
            CATransaction.commit()
            contentTintColor = fg
            let weight: NSFont.Weight = (tone == .destructive || tone == .accent) ? .semibold : .medium
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: LiquidGlassTokens.FontSize.secondary + 1, weight: weight),
                .foregroundColor: fg
            ]
            attributedTitle = NSAttributedString(string: title, attributes: attrs)
        }
    }
}

/// Compact native-style status indicator cell (6pt semantic dot + label) used in tables and inline stacks.
final class SpaceStatusBadgeCell: NSTableCellView {
    private let dotView = NSView()
    private let label = NSTextField(labelWithString: "")
    private var badgeColor: NSColor = .secondaryLabelColor

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { updateColors() }
    }

    init() {
        super.init(frame: .zero)
        setContentHuggingPriority(.defaultHigh, for: .horizontal)
        setContentHuggingPriority(.defaultHigh, for: .vertical)

        dotView.wantsLayer = true
        dotView.layer?.cornerRadius = 3
        dotView.translatesAutoresizingMaskIntoConstraints = false

        label.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        label.alignment = .left
        label.lineBreakMode = .byTruncatingTail
        label.usesSingleLineMode = true
        label.maximumNumberOfLines = 1
        label.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        label.setContentHuggingPriority(.defaultHigh, for: .vertical)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false

        addSubview(dotView)
        addSubview(label)

        let fitTrailing = label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4)
        fitTrailing.priority = NSLayoutConstraint.Priority(749)
        let fitTop = label.topAnchor.constraint(equalTo: topAnchor, constant: 2)
        fitTop.priority = NSLayoutConstraint.Priority(749)
        let fitBottom = label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2)
        fitBottom.priority = NSLayoutConstraint.Priority(749)

        NSLayoutConstraint.activate([
            dotView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            dotView.centerYAnchor.constraint(equalTo: centerYAnchor),
            dotView.widthAnchor.constraint(equalToConstant: 6),
            dotView.heightAnchor.constraint(equalToConstant: 6),

            label.leadingAnchor.constraint(equalTo: dotView.trailingAnchor, constant: 6),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
            fitTrailing,
            label.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 2),
            label.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -2),
            fitTop,
            fitBottom,
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }

    func configure(text: String, color: NSColor, tooltip: String?) {
        label.stringValue = text
        badgeColor = color
        toolTip = tooltip ?? text
        updateColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isEmphasized = (backgroundStyle == .emphasized)
            if isEmphasized {
                dotView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.92).cgColor
                label.textColor = .white
            } else {
                dotView.layer?.backgroundColor = badgeColor.cgColor
                label.textColor = .labelColor
            }
        }
    }
}

/// Shared settings card, row, and section header builders used by Settings, Clipboard Settings, and Onboarding.
@MainActor
// MARK: - Unified Modern Search Field (Liquid Glass / Rounded Capsule Style)

private final class FinderSearchFieldCell: NSSearchFieldCell {
    var horizontalPadding: CGFloat = 9
    var iconSize: CGFloat = 13

    override func searchButtonRect(forBounds rect: NSRect) -> NSRect {
        let y = floor((rect.height - iconSize) / 2.0)
        return NSRect(x: rect.minX + horizontalPadding, y: y, width: iconSize, height: iconSize)
    }

    override func cancelButtonRect(forBounds rect: NSRect) -> NSRect {
        let size = iconSize
        let y = floor((rect.height - size) / 2.0)
        return NSRect(x: rect.maxX - horizontalPadding - size, y: y, width: size, height: size)
    }

    override func searchTextRect(forBounds rect: NSRect) -> NSRect {
        let left = horizontalPadding + iconSize + 6
        let right = horizontalPadding + iconSize + 6
        let textHeight = (font?.ascender ?? 12) - (font?.descender ?? -3) + 3
        let y = floor((rect.height - textHeight) / 2.0)
        return NSRect(x: rect.minX + left, y: max(2, y), width: max(20, rect.width - left - right), height: min(rect.height - 4, textHeight))
    }

    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        searchTextRect(forBounds: rect)
    }

    override func edit(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, event: NSEvent?) {
        super.edit(withFrame: searchTextRect(forBounds: rect), in: controlView, editor: textObj, delegate: delegate, event: event)
    }

    override func select(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, start selStart: Int, length selLength: Int) {
        super.select(withFrame: searchTextRect(forBounds: rect), in: controlView, editor: textObj, delegate: delegate, start: selStart, length: selLength)
    }

    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        super.drawInterior(withFrame: cellFrame, in: controlView)
    }
}

/// Unified modern search input shared across FilePane, SpaceCleanup, ClipboardDrawer, ArchivePreview, and SpotlightSearch.
@MainActor
final class FinderSearchField: NSSearchField {
    enum Style {
        case compact // 26pt height, 12pt font — matches SpacePillButton & nav bars
        case inline  // 24pt height, 11.5pt font — fits inside 32pt pane navBar
        case hero    // 36pt height, 15pt font — Spotlight-style prominent search bar

        var height: CGFloat {
            switch self {
            case .compact: return 26
            case .inline: return 24
            case .hero: return 36
            }
        }

        var cornerRadius: CGFloat {
            switch self {
            case .compact, .inline: return LiquidGlassTokens.Radius.small
            case .hero: return LiquidGlassTokens.Radius.card
            }
        }

        var fontSize: CGFloat {
            switch self {
            case .compact, .inline: return LiquidGlassTokens.FontSize.body
            case .hero: return 15
            }
        }

        var iconSize: CGFloat {
            switch self {
            case .compact, .inline: return 13
            case .hero: return 16
            }
        }

        var horizontalPadding: CGFloat {
            switch self {
            case .compact, .inline: return 9
            case .hero: return 12
            }
        }
    }

    private let style: Style
    private let topSpecularLayer = CAGradientLayer()
    private var rimGlintView: GlassRimGlintView?
    private var isHovered = false {
        didSet { if oldValue != isHovered { updateChrome(animated: true) } }
    }
    private var isFocused = false {
        didSet { if oldValue != isFocused { updateChrome(animated: true) } }
    }
    private var trackingRef: NSTrackingArea?

    override class var cellClass: AnyClass? {
        get { FinderSearchFieldCell.self }
        set {}
    }

    init(style: Style = .compact) {
        self.style = style
        super.init(frame: .zero)
        configure()
    }

    required init?(coder: NSCoder) {
        self.style = .compact
        super.init(coder: coder)
        configure()
    }

    private func configure() {
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        isBezeled = false
        isBordered = false
        drawsBackground = false
        focusRingType = .none
        font = .systemFont(ofSize: style.fontSize, weight: .regular)
        textColor = .labelColor
        lineBreakMode = .byClipping
        usesSingleLineMode = true
        sendsSearchStringImmediately = true

        layer?.cornerRadius = style.cornerRadius
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        layer?.masksToBounds = false

        topSpecularLayer.startPoint = CGPoint(x: 0, y: 0.5)
        topSpecularLayer.endPoint = CGPoint(x: 1, y: 0.5)
        topSpecularLayer.locations = [0.0, 0.18, 0.82, 1.0]
        layer?.addSublayer(topSpecularLayer)

        if style == .hero {
            let glint = GlassRimGlintView(
                cornerRadius: style.cornerRadius,
                lineWidth: 1.5,
                glowRadius: 120
            )
            glint.translatesAutoresizingMaskIntoConstraints = false
            addSubview(glint)
            NSLayoutConstraint.activate([
                glint.topAnchor.constraint(equalTo: topAnchor),
                glint.bottomAnchor.constraint(equalTo: bottomAnchor),
                glint.leadingAnchor.constraint(equalTo: leadingAnchor),
                glint.trailingAnchor.constraint(equalTo: trailingAnchor)
            ])
            rimGlintView = glint
        }

        if let cell = self.cell as? FinderSearchFieldCell {
            cell.horizontalPadding = style.horizontalPadding
            cell.iconSize = style.iconSize
            cell.isScrollable = true
            cell.wraps = false

            let symCfg = NSImage.SymbolConfiguration(pointSize: style.iconSize - 1.5, weight: .medium)
            if let searchBtn = cell.searchButtonCell {
                searchBtn.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: L("搜索", "Search"))?
                    .withSymbolConfiguration(symCfg)
                searchBtn.alternateImage = searchBtn.image
                searchBtn.imageScaling = .scaleProportionallyDown
            }
            if let cancelBtn = cell.cancelButtonCell {
                cancelBtn.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: L("清除", "Clear"))?
                    .withSymbolConfiguration(symCfg)
                cancelBtn.alternateImage = cancelBtn.image
                cancelBtn.imageScaling = .scaleProportionallyDown
            }
        }

        heightAnchor.constraint(equalToConstant: style.height).isActive = true
        updateChrome(animated: false)
    }

    override var intrinsicContentSize: NSSize {
        var sz = super.intrinsicContentSize
        sz.height = style.height
        return sz
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let inset = min(max(6, style.cornerRadius * 0.7), bounds.width * 0.25)
        topSpecularLayer.frame = CGRect(
            x: inset,
            y: max(0, bounds.height - 1),
            width: max(0, bounds.width - inset * 2),
            height: 1
        )
        CATransaction.commit()
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { isFocused = true }
        return ok
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        isFocused = false
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        refreshTrackingArea(&trackingRef)
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateChrome(animated: false)
    }

    private func updateChrome(animated: Bool) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance
            let bg: NSColor
            let border: NSColor
            let borderW: CGFloat
            let specAlpha: CGFloat
            let shadowOpacity: Float

            if isFocused {
                bg = isDark
                    ? NSColor.controlBackgroundColor.withAlphaComponent(0.90)
                    : NSColor.textBackgroundColor
                border = NSColor.controlAccentColor
                borderW = 1.5
                specAlpha = 0
                shadowOpacity = 0.0
            } else if isHovered {
                bg = isDark
                    ? NSColor.white.withAlphaComponent(0.10)
                    : NSColor.black.withAlphaComponent(0.06)
                border = isDark
                    ? NSColor.white.withAlphaComponent(0.22)
                    : NSColor.black.withAlphaComponent(0.20)
                borderW = 1.0
                specAlpha = 0
                shadowOpacity = 0.0
            } else {
                bg = isDark
                    ? NSColor.white.withAlphaComponent(0.07)
                    : NSColor.black.withAlphaComponent(0.045)
                border = isDark
                    ? NSColor.white.withAlphaComponent(0.14)
                    : NSColor.black.withAlphaComponent(0.13)
                borderW = 1.0
                specAlpha = 0
                shadowOpacity = 0.0
            }
            _ = specAlpha

            CATransaction.begin()
            CATransaction.setAnimationDuration(animated ? 0.15 : 0.0)
            CATransaction.setAnimationTimingFunction(FinderMotion.Timing.easeOut)
            layer?.backgroundColor = bg.cgColor
            layer?.borderColor = border.cgColor
            layer?.borderWidth = borderW
            layer?.shadowOpacity = shadowOpacity
            topSpecularLayer.isHidden = true
            CATransaction.commit()
        }
    }
}

// MARK: - 通用基础视图组件（消除各模块重复的私有子类）

/// 顶部原点翻转文档视图（供 NSScrollView.documentView 共享）。
final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}

/// 适配液态玻璃的原生浮动滚动视图：始终使用 macOS 原生 `.overlay` 浮动滚动条（外接鼠标也不退回
/// 不透明旧式灰槽），并随深浅色外观自动切换 `.light` / `.dark` 原生滑块风格。
class GlassScrollView: NSScrollView {
    override var scrollerStyle: NSScroller.Style {
        get { .overlay }
        set { super.scrollerStyle = .overlay }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureGlassScrollView()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureGlassScrollView()
    }

    private func configureGlassScrollView() {
        super.scrollerStyle = .overlay
        drawsBackground = false
        borderType = .noBorder
        autohidesScrollers = true
        syncScrollerKnobStyle()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        syncScrollerKnobStyle()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        super.scrollerStyle = .overlay
        syncScrollerKnobStyle()
    }

    func syncScrollerKnobStyle() {
        scrollerKnobStyle = isDarkAppearance ? .light : .dark
    }

    /// 构造带原生浮动液态玻璃滚动条的 `NSTextView` 滚动容器（替代 `NSTextView.scrollableTextView()`）。
    static func makeScrollableTextView() -> GlassScrollView {
        let scroll = GlassScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        let textView = NSTextView()
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        scroll.documentView = textView
        return scroll
    }
}

/// 监听深浅色外观变化的轻量容器视图。
final class AppearanceAwareView: NSView {
    var onAppearanceChanged: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChanged?()
    }
}

/// 支持右键点击自动聚焦行并弹出上下文菜单、以及自定义快捷键回调的通用表格视图。
final class ContextMenuTableView: NSTableView {
    var onKeyDown: ((NSEvent) -> Bool)?
    var menuProvider: ((Int) -> NSMenu?)?

    override func keyDown(with event: NSEvent) {
        if onKeyDown?(event) != true {
            super.keyDown(with: event)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        window?.makeFirstResponder(self)
        let row = row(at: convert(event.locationInWindow, from: nil))
        if row >= 0, !selectedRowIndexes.contains(row) {
            selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        return menuProvider?(row)
    }
}

/// 支持右键点击自动聚焦行并弹出上下文菜单、以及自定义快捷键回调的通用树形大纲视图。
final class ContextMenuOutlineView: NSOutlineView {
    var onKeyDown: ((NSEvent) -> Bool)?
    var menuProvider: ((Int) -> NSMenu?)?

    override func keyDown(with event: NSEvent) {
        if onKeyDown?(event) != true {
            super.keyDown(with: event)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        window?.makeFirstResponder(self)
        let row = row(at: convert(event.locationInWindow, from: nil))
        if row >= 0, !selectedRowIndexes.contains(row) {
            selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        return menuProvider?(row)
    }
}

extension NSTableView {
    /// AppKit keeps a reuse queue for detached row views, separate from the
    /// cells. Always drain that queue before creating another custom row.
    func reusableRowView<Row: NSTableRowView>(_ create: @autoclosure () -> Row) -> Row {
        let identifier = NSUserInterfaceItemIdentifier("FinderX.Row.\(Row.self)")
        if let row = makeView(withIdentifier: identifier, owner: nil) as? Row {
            return row
        }
        let row = create()
        row.identifier = identifier
        return row
    }
}

/// Rounded-capsule list row view that harmonizes selection pills with Finder X's rounded zebra/tag rows
/// and adds a restrained optical top-edge highlight on emphasized selections.
final class GlassListRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        let pillRect = bounds.insetBy(dx: 6, dy: 1.5)
        guard pillRect.width > 0, pillRect.height > 0 else { return }
        let cornerRadius: CGFloat = 7
        let path = NSBezierPath(roundedRect: pillRect, xRadius: cornerRadius, yRadius: cornerRadius)
        let isDark = isDarkAppearance

        if isEmphasized {
            NSColor.controlAccentColor.setFill()
            path.fill()
        } else {
            let fill = isDark ? NSColor.white.withAlphaComponent(0.12) : NSColor.black.withAlphaComponent(0.08)
            fill.setFill()
            path.fill()
        }
    }
}

/// 统一的轻量折线面积趋势图（供系统状态大盘与桌面监控小组件共享）。
/// 支持采样帧之间的平滑曲线插值过渡，避免数值更新时折线硬跳。
/// One 60Hz, short-lived render clock shared by live charts. It is idle when no
/// interpolation is pending, and never drives sensor acquisition.
@MainActor
final class StatusGraphMotionClock: NSObject {
    static let shared = StatusGraphMotionClock()
    private var callbacks: [ObjectIdentifier: () -> Bool] = [:]
    private var timer: Timer?

    func register(_ owner: AnyObject, _ step: @escaping () -> Bool) {
        callbacks[ObjectIdentifier(owner)] = step
        guard timer == nil else { return }
        let next = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { t.invalidate(); return }
                self.tick()
            }
        }
        next.tolerance = 0.001
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    func unregister(_ owner: AnyObject) {
        callbacks.removeValue(forKey: ObjectIdentifier(owner))
        stopIfIdle()
    }

    @objc private func tick() {
        for (key, step) in Array(callbacks) where callbacks[key] != nil {
            if !step() { callbacks.removeValue(forKey: key) }
        }
        stopIfIdle()
    }

    private func stopIfIdle() {
        guard callbacks.isEmpty else { return }
        timer?.invalidate()
        timer = nil
    }
}

final class TelemetrySparklineView: NSView {
    var values: [Double] = [] {
        didSet {
            if oldValue == values { return }
            if FinderMotion.shouldReduceMotion || !canAnimateChart || displayValues.count != values.count || values.count < 2 {
                stopInterpolation()
                displayValues = values
                needsDisplay = true
            } else {
                // A new telemetry sample shifts time forward. Move the old history
                // left and append the new sample rather than changing old samples vertically.
                if oldValue.count == values.count, Array(oldValue.dropFirst()) == Array(values.dropLast()),
                   displayValues == oldValue, let last = values.last {
                    scrollingHistory = oldValue + [last]
                    scrollProgress = 0
                } else { scrollingHistory = nil }
                startValues = displayValues
                targetValues = values
                animStartTime = CACurrentMediaTime()
                startInterpolationIfNeeded()
            }
        }
    }
    var maxValue: Double? = 100
    var lineColor: NSColor? = nil { didSet { needsDisplay = true } }

    private var displayValues: [Double] = []
    private var startValues: [Double] = []
    private var targetValues: [Double] = []
    private var scrollingHistory: [Double]?
    private var scrollProgress: Double = 0
    private var canAnimateChart: Bool {
        !isHiddenOrHasHiddenAncestor && window?.isVisible == true && window?.occlusionState.contains(.visible) == true
    }
    private var animStartTime: CFTimeInterval = 0
    private let animDuration: CFTimeInterval = 0.28

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            stopInterpolation()
            displayValues = values
        }
    }

    private func stopInterpolation() {
        StatusGraphMotionClock.shared.unregister(self)
        scrollingHistory = nil
    }

    private func startInterpolationIfNeeded() {
        StatusGraphMotionClock.shared.register(self) { [weak self] in self?.stepInterpolation() ?? false }
    }

    private func stepInterpolation() -> Bool {
        guard canAnimateChart, !FinderMotion.shouldReduceMotion else {
            displayValues = values
            scrollingHistory = nil
            needsDisplay = true
            return false
        }
        let elapsed = CACurrentMediaTime() - animStartTime
        let rawT = min(1.0, max(0.0, elapsed / animDuration))
        let eased = 1.0 - pow(1.0 - rawT, 3.0)
        scrollProgress = eased
        if startValues.count == targetValues.count {
            displayValues = zip(startValues, targetValues).map { s, t in s + (t - s) * eased }
        } else { displayValues = targetValues }
        needsDisplay = true
        if rawT >= 1.0 {
            displayValues = targetValues
            scrollingHistory = nil
            return false
        }
        return true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let plotted = scrollingHistory ?? (displayValues.count >= 2 ? displayValues : values)
        guard plotted.count >= 2 else { return }
        let bounds = self.bounds.insetBy(dx: 1, dy: 2)
        guard bounds.width > 4, bounds.height > 4 else { return }

        let ceiling = max(maxValue ?? (plotted.max() ?? 1), 1)
        let stepX = bounds.width / CGFloat(max((scrollingHistory == nil ? plotted.count : plotted.count - 1) - 1, 1))
        let offsetX = scrollingHistory == nil ? 0 : CGFloat(scrollProgress) * stepX
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: bounds).addClip()
        defer { NSGraphicsContext.restoreGraphicsState() }

        let linePath = NSBezierPath()
        let fillPath = NSBezierPath()
        for (idx, val) in plotted.enumerated() {
            let x = bounds.minX + CGFloat(idx) * stepX - offsetX
            let norm = min(1, max(0, val / ceiling))
            let y = bounds.minY + CGFloat(norm) * bounds.height
            let pt = NSPoint(x: x, y: y)
            if idx == 0 {
                linePath.move(to: pt)
                fillPath.move(to: NSPoint(x: x, y: bounds.minY))
                fillPath.line(to: pt)
            } else {
                linePath.line(to: pt)
                fillPath.line(to: pt)
            }
        }
        fillPath.line(to: NSPoint(x: bounds.minX + CGFloat(plotted.count - 1) * stepX - offsetX, y: bounds.minY))
        fillPath.close()

        let resolvedColor = lineColor ?? .controlAccentColor
        let gradient = NSGradient(
            starting: resolvedColor.withAlphaComponent(0.32),
            ending: resolvedColor.withAlphaComponent(0.03)
        )
        gradient?.draw(in: fillPath, angle: 270)

        resolvedColor.withAlphaComponent(0.94).setStroke()
        linePath.lineWidth = 1.7
        linePath.lineJoinStyle = .round
        linePath.lineCapStyle = .round
        linePath.stroke()
    }
}

/// 统一的卡片底部路径状态栏（替代列表行悬浮 tooltip，支持单行展示、中段省略、文本选中与一键复制）。
@MainActor
final class SpacePathFooterBar: NSView {
    private let topSeparator = SoftSeparatorView(axis: .horizontal)
    private let iconView = NSImageView()
    private let pathLabel = NSTextField(labelWithString: "")
    private let copyButton = NSButton()
    private var currentPath: String?
    private var resetCopyWorkItem: DispatchWorkItem?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) { nil }

    private func setup() {
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        topSeparator.translatesAutoresizingMaskIntoConstraints = false

        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        pathLabel.font = .monospacedSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular)
        pathLabel.textColor = LiquidGlassTokens.readableSecondaryText
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.usesSingleLineMode = true
        pathLabel.isSelectable = true
        pathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pathLabel.translatesAutoresizingMaskIntoConstraints = false

        copyButton.bezelStyle = .inline
        copyButton.isBordered = false
        copyButton.imagePosition = .imageOnly
        copyButton.target = self
        copyButton.action = #selector(copyClicked)
        copyButton.toolTip = L("复制完整路径", "Copy Full Path")
        copyButton.setAccessibilityLabel(L("复制完整路径", "Copy Full Path"))
        copyButton.isHidden = true
        copyButton.translatesAutoresizingMaskIntoConstraints = false
        applyCopyButtonIcon(copied: false)

        addSubview(topSeparator)
        addSubview(iconView)
        addSubview(pathLabel)
        addSubview(copyButton)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 26),

            topSeparator.topAnchor.constraint(equalTo: topAnchor),
            topSeparator.leadingAnchor.constraint(equalTo: leadingAnchor),
            topSeparator.trailingAnchor.constraint(equalTo: trailingAnchor),
            topSeparator.heightAnchor.constraint(equalToConstant: 1),

            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 13),
            iconView.heightAnchor.constraint(equalToConstant: 13),

            pathLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            pathLabel.trailingAnchor.constraint(equalTo: copyButton.leadingAnchor, constant: -6),
            pathLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            copyButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            copyButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            copyButton.widthAnchor.constraint(equalToConstant: 24),
            copyButton.heightAnchor.constraint(equalToConstant: 24)
        ])

        setPath(nil)
        updateAppearance()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(settingsDidChange(_:)),
            name: .appSettingsDidChange,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func settingsDidChange(_ notification: Notification) {
        guard notification.affectsSettingsDomain(.appearance, .typography, .language) else { return }
        updateAppearance()
    }

    func setURL(_ url: URL?, placeholder: String = L("选中任意项目可在底部查看完整路径", "Select an item to view its full path")) {
        guard let url else {
            setPath(nil, placeholder: placeholder)
            return
        }
        currentPath = url.path
        iconView.image = FileIconCache.shared.icon(forPath: url.path, pointSize: 16)
        iconView.contentTintColor = nil
        pathLabel.stringValue = url.path
        pathLabel.toolTip = url.path
        pathLabel.textColor = LiquidGlassTokens.readableSecondaryText
        copyButton.isHidden = false
    }

    func setPath(_ path: String?, placeholder: String = L("选中任意项目可在底部查看完整路径", "Select an item to view its full path")) {
        guard let path, !path.isEmpty else {
            currentPath = nil
            let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .regular)
            iconView.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
            iconView.contentTintColor = .tertiaryLabelColor
            pathLabel.stringValue = placeholder
            pathLabel.toolTip = placeholder
            pathLabel.textColor = LiquidGlassTokens.readableSecondaryText
            copyButton.isHidden = true
            return
        }
        currentPath = path
        iconView.image = FileIconCache.shared.icon(forPath: path, pointSize: 16)
        iconView.contentTintColor = nil
        pathLabel.stringValue = path
        pathLabel.toolTip = path
        pathLabel.textColor = LiquidGlassTokens.readableSecondaryText
        copyButton.isHidden = false
    }

    @objc private func copyClicked() {
        guard let path = currentPath, !path.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(path, forType: .string)
        applyCopyButtonIcon(copied: true)
        FinderMotion.triggerSymbolFeedback(on: copyButton, kind: .pop)
        resetCopyWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.applyCopyButtonIcon(copied: false)
        }
        resetCopyWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1, execute: work)
    }

    private func applyCopyButtonIcon(copied: Bool) {
        let cfg = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .medium)
        let symbol = copied ? "checkmark" : "doc.on.doc"
        copyButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        copyButton.contentTintColor = copied ? .systemGreen : .secondaryLabelColor
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    private func updateAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance
            let solidOrReduced = AppSettings.shared.backgroundMaterial == .solid
                || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            if solidOrReduced {
                layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.035 : 0.025).cgColor
            } else {
                layer?.backgroundColor = NSColor.white.withAlphaComponent(isDark ? 0.03 : 0.14).cgColor
            }
        }
    }
}

// MARK: - Native Segmented Category Switcher (macOS 26 Liquid Glass / macOS 13-15 Native)

/// Native `NSSegmentedControl`-backed category switcher that automatically renders macOS 26
/// Liquid Glass capsule tracks and refractive floating lens pills, with native AppKit fallback on macOS 13-15.
@MainActor
final class SpaceCategoryPillBar: NSView {
    private let segmentedControl = NSSegmentedControl()
    private var fallback: SpaceFrostedCategoryControl?
    private var fallbackMaterial: AppBackgroundMaterial?
    private var rendererConstraints: [NSLayoutConstraint] = []
    private var items: [(title: String, symbol: String?)] = []
    private let forcedFallbackMaterial: AppBackgroundMaterial?
    /// Optional total title padding, applied to both the native renderer
    /// and legacy material renderer. Other bars keep their system default.
    private let segmentTitlePadding: CGFloat?
    private(set) var selectedIndex: Int = 0
    var onSelect: ((Int) -> Void)?
    var onWillReplaceRenderer: (() -> Void)?

    init(
        titles: [String],
        controlSize: NSControl.ControlSize = .regular,
        fontSize: CGFloat? = nil,
        forcedFallbackMaterial: AppBackgroundMaterial? = nil,
        segmentTitlePadding: CGFloat? = nil
    ) {
        self.forcedFallbackMaterial = forcedFallbackMaterial
        self.segmentTitlePadding = segmentTitlePadding
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let resolvedFontSize: CGFloat = fontSize ?? {
            switch controlSize {
            case .large: return 13.5
            case .small: return 11
            case .mini: return 10
            default: return 12
            }
        }()

        segmentedControl.trackingMode = .selectOne
        segmentedControl.segmentStyle = .automatic
        segmentedControl.segmentDistribution = .fit
        segmentedControl.controlSize = controlSize
        segmentedControl.font = .systemFont(ofSize: resolvedFontSize, weight: .medium)
        // macOS 26+: capsule borderShape; macOS 27+: `.tabs` role unlocks the native
        // Liquid Glass capsule track + chromatic refractive floating lens pill (as in Apple Music).
        // Set via runtime selectors so older macOS 15/26 SDKs still compile cleanly.
        NativeControlShape.applyCapsule(to: segmentedControl)
        if segmentedControl.responds(to: NSSelectorFromString("setRole:")) {
            segmentedControl.setValue(NSNumber(value: 1), forKey: "role")
        }
        segmentedControl.target = self
        segmentedControl.action = #selector(segmentChanged(_:))
        segmentedControl.translatesAutoresizingMaskIntoConstraints = false
        segmentedControl.setContentHuggingPriority(.required, for: .horizontal)
        segmentedControl.setContentCompressionResistancePriority(.required, for: .horizontal)
        updateRenderer()
        NotificationCenter.default.addObserver(
            self, selector: #selector(appearanceSettingsChanged(_:)),
            name: .appSettingsDidChange, object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(accessibilitySettingsChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil
        )

        updateTitles(titles)
        if !titles.isEmpty {
            selectedIndex = 0
            segmentedControl.selectedSegment = 0
        }
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc private func appearanceSettingsChanged(_ note: Notification) {
        guard note.affectsSettingsDomain(.appearance) else { return }
        updateRenderer()
    }

    @objc private func accessibilitySettingsChanged() { updateRenderer() }

    private func updateRenderer() {
        let material = forcedFallbackMaterial ?? AppSettings.shared.backgroundMaterial
        let useNative: Bool = {
            if #available(macOS 26, *), forcedFallbackMaterial == nil,
               material == .liquidGlass,
               !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
                return true
            }
            return false
        }()
        let resolvedFallback: AppBackgroundMaterial = material == .solid ? .solid : .frostedGlass
        if useNative, segmentedControl.superview === self { return }
        if !useNative, fallback != nil, fallbackMaterial == resolvedFallback { return }
        let focus = focusBeforeReplacingRenderer()
        NSLayoutConstraint.deactivate(rendererConstraints)
        segmentedControl.removeFromSuperview()
        fallback?.removeFromSuperview()
        fallback = nil
        fallbackMaterial = nil

        let renderer: NSView
        if useNative {
            renderer = segmentedControl
        } else {
            let control = SpaceFrostedCategoryControl(
                controlSize: segmentedControl.controlSize,
                font: segmentedControl.font ?? .systemFont(ofSize: 12, weight: .medium),
                material: resolvedFallback,
                segmentTitlePadding: segmentTitlePadding
            )
            control.onSelect = { [weak self] index in self?.userSelected(index) }
            control.updateItems(items, selectedIndex: selectedIndex)
            fallback = control
            fallbackMaterial = resolvedFallback
            renderer = control
        }
        renderer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(renderer)
        rendererConstraints = [
            renderer.leadingAnchor.constraint(equalTo: leadingAnchor),
            renderer.trailingAnchor.constraint(equalTo: trailingAnchor),
            renderer.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
            renderer.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
            renderer.centerYAnchor.constraint(equalTo: centerYAnchor)
        ]
        NSLayoutConstraint.activate(rendererConstraints)
        invalidateIntrinsicContentSize()
        restoreRendererFocus(focus)
    }

    /// Preserve focus only if the old renderer owned it. A containing header
    /// may intentionally park focus before replacement; respect that decision.
    private func focusBeforeReplacingRenderer() -> Int? {
        let oldResponder = window?.firstResponder as? NSView
        let hadFocus = oldResponder.map { $0 === self || $0.isDescendant(of: self) } ?? false
        let index = oldResponder.flatMap { fallback?.focusedIndex(for: $0) } ?? selectedIndex
        onWillReplaceRenderer?()
        guard hadFocus, let current = window?.firstResponder as? NSView,
              current === self || current.isDescendant(of: self) else { return nil }
        return index
    }

    private func restoreRendererFocus(_ index: Int?) {
        guard let index, !items.isEmpty, !isHiddenOrHasHiddenAncestor, let window else { return }
        let clamped = min(max(0, index), items.count - 1)
        if let button = fallback?.buttonForFocus(at: clamped) {
            window.makeFirstResponder(button)
        } else if segmentedControl.superview === self {
            window.makeFirstResponder(segmentedControl)
        }
    }

    override var intrinsicContentSize: NSSize {
        let size = fallback?.intrinsicContentSize ?? segmentedControl.intrinsicContentSize
        let minHeight: CGFloat = segmentedControl.controlSize == .large ? 34 : 26
        return NSSize(width: size.width, height: max(size.height, minHeight))
    }

    func updateTitles(_ titles: [String]) {
        updateItems(titles.map { ($0, nil) })
    }

    func updateItems(_ items: [(title: String, symbol: String?)]) {
        self.items = items
        segmentedControl.segmentCount = items.count
        let symSize: CGFloat = segmentedControl.controlSize == .small ? 10.5 : 11.5
        let symCfg = NSImage.SymbolConfiguration(pointSize: symSize, weight: .medium)
        for (idx, item) in items.enumerated() {
            segmentedControl.setLabel(item.title, forSegment: idx)
            if let symbol = item.symbol,
               let img = NSImage(systemSymbolName: symbol, accessibilityDescription: item.title)?.withSymbolConfiguration(symCfg) {
                segmentedControl.setImage(img, forSegment: idx)
                segmentedControl.setImageScaling(.scaleProportionallyDown, forSegment: idx)
            } else {
                segmentedControl.setImage(nil, forSegment: idx)
            }
            if let padding = segmentTitlePadding, let font = segmentedControl.font {
                let textWidth = (item.title as NSString).size(withAttributes: [.font: font]).width
                let iconWidth = segmentedControl.image(forSegment: idx).map { $0.size.width + 5 } ?? 0
                // Native AppKit still owns the track, selection, hit testing
                // and focus. Only the matching measured per-segment width
                // is tightened; the labels keep their original legibility.
                segmentedControl.setWidth(max(40, ceil(textWidth + iconWidth) + padding), forSegment: idx)
            }
        }
        if items.isEmpty {
            selectedIndex = 0
            segmentedControl.selectedSegment = -1
        } else {
            let clamped = min(max(selectedIndex, 0), items.count - 1)
            selectedIndex = clamped
            segmentedControl.selectedSegment = clamped
        }
        let focus = fallback != nil ? focusBeforeReplacingRenderer() : nil
        fallback?.updateItems(items, selectedIndex: selectedIndex)
        invalidateIntrinsicContentSize()
        restoreRendererFocus(focus)
    }

    func select(index: Int, animated: Bool) {
        guard index >= 0, index < segmentedControl.segmentCount else { return }
        selectedIndex = index
        segmentedControl.selectedSegment = index
        fallback?.select(index: index, animated: animated)
    }

    @objc private func segmentChanged(_ sender: NSSegmentedControl) {
        userSelected(sender.selectedSegment)
    }

    private func userSelected(_ index: Int) {
        guard index >= 0, index < items.count, index != selectedIndex else { return }
        select(index: index, animated: true)
        onSelect?(index)
    }
}

/// Shared compatibility renderer: an AppKit frosted track and the existing
/// selection capsule, instead of the old rectangular segmented-control bezel.
@MainActor
private final class SpaceFrostedCategoryControl: NSView {
    private let surface: GlassSurfaceView
    private let selection: GlassSelectionCapsuleView
    private let font: NSFont
    private let controlSize: NSControl.ControlSize
    private let trackHeight: CGFloat
    private let segmentTitlePadding: CGFloat
    private var buttons: [NSButton] = []
    private var widths: [CGFloat] = []
    private var selectedIndex = 0
    var onSelect: ((Int) -> Void)?

    init(controlSize: NSControl.ControlSize, font: NSFont, material: AppBackgroundMaterial, segmentTitlePadding: CGFloat? = nil) {
        self.controlSize = controlSize
        self.font = font
        self.segmentTitlePadding = segmentTitlePadding ?? 26
        let height: CGFloat
        switch controlSize {
        case .large: height = 32
        case .small: height = 22
        case .mini: height = 20
        default: height = 24
        }
        trackHeight = height
        surface = GlassSurfaceView(role: .floatingPill, cornerRadius: height / 2, materialOverride: material)
        selection = GlassSelectionCapsuleView(cornerRadius: (height - 4) / 2, allowsNativeGlass: false)
        super.init(frame: .zero)
        addSubview(surface)
        surface.contentContainer.addSubview(selection)
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize {
        NSSize(width: widths.reduce(4, +), height: trackHeight)
    }

    func updateItems(_ items: [(title: String, symbol: String?)], selectedIndex: Int) {
        buttons.forEach { $0.removeFromSuperview() }
        buttons = []
        widths = []
        let symSize: CGFloat = controlSize == .small ? 10.5 : 11.5
        let symCfg = NSImage.SymbolConfiguration(pointSize: symSize, weight: .medium)
        for (index, item) in items.enumerated() {
            let button = NSButton(title: item.title, target: self, action: #selector(buttonPressed(_:)))
            button.tag = index
            button.font = font
            button.controlSize = controlSize
            button.isBordered = false
            button.setButtonType(.momentaryChange)
            button.setAccessibilityRole(.radioButton)
            button.setAccessibilityLabel(item.title)
            button.imagePosition = .imageLeading
            if let name = item.symbol {
                button.image = NSImage(systemSymbolName: name, accessibilityDescription: item.title)?.withSymbolConfiguration(symCfg)
            }
            let titleWidth = (item.title as NSString).size(withAttributes: [.font: font]).width
            let imageWidth = button.image.map { $0.size.width + 5 } ?? 0
            widths.append(max(40, ceil(titleWidth + imageWidth) + segmentTitlePadding))
            surface.contentContainer.addSubview(button)
            buttons.append(button)
        }
        self.selectedIndex = selectedIndex
        updateSelectionState()
        invalidateIntrinsicContentSize()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        surface.frame = bounds
        var x: CGFloat = 2
        for (index, button) in buttons.enumerated() {
            button.frame = NSRect(x: x, y: 2, width: widths[index], height: trackHeight - 4)
            x += widths[index]
        }
        selection.frame = selectedFrame
    }

    private var selectedFrame: NSRect {
        guard buttons.indices.contains(selectedIndex) else { return .zero }
        return buttons[selectedIndex].frame
    }

    private func updateSelectionState() {
        for (index, button) in buttons.enumerated() {
            let selected = index == selectedIndex
            // The selected capsule conveys selection; all labels retain
            // primary semantic contrast on frosted light/dark surfaces.
            button.contentTintColor = .labelColor
            button.setAccessibilityValue(NSNumber(value: selected))
        }
        selection.isHidden = buttons.isEmpty
    }

    func select(index: Int, animated: Bool) {
        let oldFrame = selection.frame
        selectedIndex = index
        updateSelectionState()
        let newFrame = selectedFrame
        if animated, !oldFrame.isEmpty, !newFrame.isEmpty {
            FinderMotion.animateIndicatorFrame(selection, from: oldFrame, to: newFrame, preset: .indicator) { [weak selection] in
                selection?.layoutSpecular()
            }
        } else {
            FinderMotion.cancelIndicatorFrameAnimation(on: selection)
            selection.frame = newFrame
        }
    }

    func focusedIndex(for responder: NSView) -> Int? {
        buttons.firstIndex { responder === $0 || responder.isDescendant(of: $0) }
    }

    func buttonForFocus(at index: Int) -> NSButton? {
        guard buttons.indices.contains(index) else { return nil }
        return buttons[index]
    }

    @objc private func buttonPressed(_ button: NSButton) { onSelect?(button.tag) }
}

// MARK: - Rolling Number Odometer Label

/// Reusable per-character vertical slot-roll odometer label for KPI metrics and live byte counters.
/// Keeps unchanged characters static while rolling changed digits smoothly up or down with zero horizontal jitter.
@MainActor
final class RollingNumberLabel: NSView {
    private struct Slot {
        var character: Character
        let container: CALayer
        var textLayer: CATextLayer
        var width: CGFloat
    }

    var font: NSFont {
        didSet {
            if oldValue != font {
                recomputeMetrics()
                rebuildSlots(for: currentText, animated: false, oldText: currentText)
                invalidateIntrinsicContentSize()
            }
        }
    }

    var textColor: NSColor = .labelColor {
        didSet {
            if oldValue != textColor {
                refreshTextLayerColors()
            }
        }
    }

    var alignment: NSTextAlignment = .left {
        didSet {
            if oldValue != alignment {
                layoutSlotFrames()
            }
        }
    }

    var stringValue: String {
        get { currentText }
        set { setText(newValue, animated: false) }
    }

    private var currentText: String = ""
    private let compactTextLayer = CATextLayer()
    private var isCompact = false
    private var slots: [Slot] = []
    private var lineHeight: CGFloat = 28
    private var uniformDigitWidth: CGFloat = 14
    private var cachedTotalWidth: CGFloat = 0

    init(initialText: String = "—", font: NSFont? = nil, textColor: NSColor = .labelColor) {
        self.font = font ?? Self.makeRoundedTabularFont(size: 22, weight: .bold)
        self.textColor = textColor
        super.init(frame: .zero)
        wantsLayer = true
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        recomputeMetrics()
        currentText = initialText
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        updateFullValue()
        compactTextLayer.isHidden = true
        compactTextLayer.isWrapped = false
        compactTextLayer.truncationMode = .middle
        layer?.addSublayer(compactTextLayer)
        rebuildSlots(for: initialText, animated: false, oldText: "")
    }

    required init?(coder: NSCoder) { nil }

    static func makeRoundedTabularFont(size: CGFloat, weight: NSFont.Weight = .bold) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        let roundedDesc = base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor
        let tabularDesc = roundedDesc.addingAttributes([
            .featureSettings: [
                [
                    NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
                    NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector
                ]
            ]
        ])
        return NSFont(descriptor: tabularDesc, size: size)
            ?? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
    }

    enum RollDirection {
        case auto
        case up
        case down
    }

    func setText(_ newText: String, animated: Bool = true, direction: RollDirection = .auto) {
        let oldText = currentText
        guard newText != oldText else { return }
        currentText = newText
        updateFullValue()

        let shouldAnimate = animated
            && !isCompact
            && !oldText.isEmpty
            && oldText != "—"
            && !FinderMotion.shouldReduceMotion
            && window != nil
            && !isHiddenOrHasHiddenAncestor
        rebuildSlots(for: newText, animated: shouldAnimate, oldText: oldText, direction: direction)
        invalidateIntrinsicContentSize()
    }

    private func updateFullValue() {
        setAccessibilityValue(currentText)
        setAccessibilityLabel(currentText)
        toolTip = currentText.isEmpty ? nil : currentText
    }

    private func updateCompactText() {
        var resolved = textColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            resolved = textColor.usingColorSpace(.extendedSRGB) ?? textColor
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = .byTruncatingMiddle
        compactTextLayer.string = NSAttributedString(string: currentText, attributes: [
            .font: font, .foregroundColor: resolved, .paragraphStyle: paragraph
        ])
        compactTextLayer.contentsScale = currentBackingScale
        compactTextLayer.alignmentMode = alignment == .center ? .center : alignment == .right ? .right : .left
    }

    #if DEBUG
    var usesCompactTextForFixture: Bool { isCompact }
    #endif

    override var intrinsicContentSize: NSSize {
        NSSize(width: max(12, ceil(cachedTotalWidth)), height: lineHeight)
    }

    override func layout() {
        super.layout()
        ensureRootLayerConfigured()
        if slots.isEmpty && !currentText.isEmpty {
            rebuildSlots(for: currentText, animated: false, oldText: "")
        } else {
            layoutSlotFrames()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        ensureRootLayerConfigured()
        updateBackingScale()
        if slots.isEmpty && !currentText.isEmpty {
            rebuildSlots(for: currentText, animated: false, oldText: "")
        } else {
            refreshTextLayerColors()
            layoutSlotFrames()
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateBackingScale()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTextLayerColors()
    }

    private var currentBackingScale: CGFloat {
        window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
    }

    private func ensureRootLayerConfigured() {
        guard let root = layer else { return }
        root.masksToBounds = true
        root.contentsScale = currentBackingScale
    }

    private func recomputeMetrics() {
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        var maxW: CGFloat = 0
        for d in "0123456789" {
            let w = (String(d) as NSString).size(withAttributes: attrs).width
            if w > maxW { maxW = w }
        }
        uniformDigitWidth = ceil(max(maxW, font.pointSize * 0.54))
        lineHeight = ceil(font.ascender - font.descender + font.leading + 2)
    }

    private func advanceWidth(for ch: Character) -> CGFloat {
        if ch.isASCII && ch.isNumber {
            return uniformDigitWidth
        }
        let w = (String(ch) as NSString).size(withAttributes: [.font: font]).width
        return ceil(max(w, 2))
    }

    private func attributedCharacter(_ ch: Character) -> NSAttributedString {
        var resolvedColor = textColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            resolvedColor = textColor.usingColorSpace(.extendedSRGB) ?? textColor
        }
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        return NSAttributedString(
            string: String(ch),
            attributes: [
                .font: font,
                .foregroundColor: resolvedColor,
                .paragraphStyle: para
            ]
        )
    }

    private func makeTextLayer(for ch: Character, size: CGSize) -> CATextLayer {
        let tl = CATextLayer()
        tl.contentsScale = currentBackingScale
        tl.alignmentMode = .center
        tl.isWrapped = false
        tl.truncationMode = .none
        tl.string = attributedCharacter(ch)
        tl.frame = CGRect(origin: .zero, size: size)
        return tl
    }

    private func extractFirstNumber(from text: String) -> Double? {
        var buf = ""
        var seenDigit = false
        var seenDot = false
        for ch in text {
            if ch.isASCII && ch.isNumber {
                buf.append(ch)
                seenDigit = true
            } else if ch == "." && seenDigit && !seenDot {
                buf.append(ch)
                seenDot = true
            } else if seenDigit {
                break
            }
        }
        return Double(buf)
    }

    static func extractTimeSeconds(from text: String) -> Double? {
        let parts = text.split { !$0.isNumber && $0 != ":" }
        for token in parts where token.contains(":") {
            let comps = token.split(separator: ":").compactMap { Double($0) }
            if comps.count == 2 {
                return comps[0] * 60 + comps[1]
            } else if comps.count == 3 {
                return comps[0] * 3600 + comps[1] * 60 + comps[2]
            }
        }
        return nil
    }

    private func rebuildSlots(for newText: String, animated: Bool, oldText: String, direction: RollDirection = .auto) {
        wantsLayer = true
        guard let root = layer else { return }
        ensureRootLayerConfigured()

        let newChars = Array(newText)
        let oldChars = Array(oldText)
        let rollUp: Bool = {
            switch direction {
            case .up: return true
            case .down: return false
            case .auto:
                if let oldSec = Self.extractTimeSeconds(from: oldText),
                   let newSec = Self.extractTimeSeconds(from: newText),
                   oldSec != newSec {
                    return newSec > oldSec
                }
                if let oldNum = extractFirstNumber(from: oldText),
                   let newNum = extractFirstNumber(from: newText),
                   oldNum != newNum {
                    return newNum > oldNum
                }
                return true
            }
        }()

        // Fast path: identical length -> animate only the characters that actually changed
        if animated && slots.count == newChars.count && oldChars.count == newChars.count {
            var changedOrder = 0
            for idx in 0..<newChars.count {
                let newCh = newChars[idx]
                let oldCh = slots[idx].character
                guard newCh != oldCh else { continue }

                let slotW = advanceWidth(for: newCh)
                let size = CGSize(width: slotW, height: lineHeight)
                let container = slots[idx].container
                let oldLayer = slots[idx].textLayer
                let newLayer = makeTextLayer(for: newCh, size: size)
                container.addSublayer(newLayer)

                slots[idx].character = newCh
                slots[idx].textLayer = newLayer
                slots[idx].width = slotW

                let delay = min(0.08, Double(changedOrder) * 0.018)
                changedOrder += 1
                animateSlotTransition(
                    outgoing: oldLayer,
                    incoming: newLayer,
                    rollUp: rollUp,
                    delay: delay
                )
            }
            layoutSlotFrames()
            return
        }

        // Full rebuild (initial load, length change, or non-animated)
        for slot in slots {
            slot.container.removeAllAnimations()
            slot.container.removeFromSuperlayer()
        }
        slots.removeAll(keepingCapacity: true)

        var animIdx = 0
        for ch in newChars {
            let w = advanceWidth(for: ch)
            let size = CGSize(width: w, height: lineHeight)
            let container = CALayer()
            container.masksToBounds = true
            container.contentsScale = currentBackingScale
            container.frame = CGRect(origin: .zero, size: size)

            let tl = makeTextLayer(for: ch, size: size)
            container.addSublayer(tl)
            root.addSublayer(container)

            slots.append(Slot(character: ch, container: container, textLayer: tl, width: w))

            if animated && ch.isASCII && ch.isNumber {
                let delay = min(0.08, Double(animIdx) * 0.016)
                animIdx += 1
                animateSlotEntry(incoming: tl, rollUp: rollUp, delay: delay)
            }
        }
        layoutSlotFrames()
    }

    private func animateSlotTransition(
        outgoing: CATextLayer,
        incoming: CATextLayer,
        rollUp: Bool,
        delay: CFTimeInterval
    ) {
        let travel = lineHeight * 0.88
        let midY = lineHeight * 0.5
        let timing = FinderMotion.Timing.easeOutExpo
        let duration: CFTimeInterval = 0.34
        let beginTime = CACurrentMediaTime() + delay

        CATransaction.begin()
        CATransaction.setCompletionBlock {
            outgoing.removeFromSuperlayer()
        }

        let outMove = CABasicAnimation(keyPath: "position.y")
        outMove.fromValue = midY
        outMove.toValue = midY + (rollUp ? travel : -travel)
        outMove.duration = duration
        outMove.beginTime = beginTime
        outMove.timingFunction = timing
        outMove.fillMode = .forwards
        outMove.isRemovedOnCompletion = false

        let outFade = CABasicAnimation(keyPath: "opacity")
        outFade.fromValue = 1.0
        outFade.toValue = 0.0
        outFade.duration = duration * 0.72
        outFade.beginTime = beginTime
        outFade.timingFunction = timing
        outFade.fillMode = .forwards
        outFade.isRemovedOnCompletion = false

        outgoing.add(outMove, forKey: "fx.rollOutY")
        outgoing.add(outFade, forKey: "fx.rollOutAlpha")

        let inMove = CABasicAnimation(keyPath: "position.y")
        inMove.fromValue = midY + (rollUp ? -travel : travel)
        inMove.toValue = midY
        inMove.duration = duration
        inMove.beginTime = beginTime
        inMove.timingFunction = timing
        inMove.fillMode = .backwards

        let inFade = CABasicAnimation(keyPath: "opacity")
        inFade.fromValue = 0.0
        inFade.toValue = 1.0
        inFade.duration = duration * 0.85
        inFade.beginTime = beginTime
        inFade.timingFunction = timing
        inFade.fillMode = .backwards

        incoming.add(inMove, forKey: "fx.rollInY")
        incoming.add(inFade, forKey: "fx.rollInAlpha")

        CATransaction.commit()
    }

    private func animateSlotEntry(incoming: CATextLayer, rollUp: Bool, delay: CFTimeInterval) {
        let travel = lineHeight * 0.72
        let midY = lineHeight * 0.5
        let timing = FinderMotion.Timing.easeOutExpo
        let duration: CFTimeInterval = 0.30
        let beginTime = CACurrentMediaTime() + delay

        let inMove = CABasicAnimation(keyPath: "position.y")
        inMove.fromValue = midY + (rollUp ? -travel : travel)
        inMove.toValue = midY
        inMove.duration = duration
        inMove.beginTime = beginTime
        inMove.timingFunction = timing
        inMove.fillMode = .backwards

        let inFade = CABasicAnimation(keyPath: "opacity")
        inFade.fromValue = 0.0
        inFade.toValue = 1.0
        inFade.duration = duration * 0.85
        inFade.beginTime = beginTime
        inFade.timingFunction = timing
        inFade.fillMode = .backwards

        incoming.add(inMove, forKey: "fx.rollEntryY")
        incoming.add(inFade, forKey: "fx.rollEntryAlpha")
    }

    private func layoutSlotFrames() {
        let totalW = slots.reduce(CGFloat(0)) { $0 + $1.width }
        cachedTotalWidth = totalW

        let originX: CGFloat
        switch alignment {
        case .right:
            originX = max(0, bounds.width - totalW)
        case .center:
            originX = max(0, (bounds.width - totalW) * 0.5)
        default:
            originX = 0
        }
        let originY = max(0, floor((bounds.height - lineHeight) * 0.5))

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        isCompact = bounds.width > 0 && totalW > bounds.width + 0.5
        compactTextLayer.isHidden = !isCompact
        if isCompact {
            updateCompactText()
            compactTextLayer.frame = CGRect(x: 0, y: originY, width: bounds.width, height: lineHeight)
        }
        var x = originX
        for slot in slots {
            slot.container.isHidden = isCompact
            slot.container.frame = CGRect(x: x, y: originY, width: slot.width, height: lineHeight)
            slot.textLayer.frame = CGRect(x: 0, y: 0, width: slot.width, height: lineHeight)
            x += slot.width
        }
        CATransaction.commit()
    }

    private func updateBackingScale() {
        let scale = currentBackingScale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.contentsScale = scale
        for slot in slots {
            slot.container.contentsScale = scale
            slot.textLayer.contentsScale = scale
        }
        CATransaction.commit()
    }

    private func refreshTextLayerColors() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for slot in slots {
            slot.textLayer.string = attributedCharacter(slot.character)
        }
        if isCompact { updateCompactText() }
        CATransaction.commit()
    }
}

// MARK: - Shared Icon Badge & Scroll Edge Fade

/// Reusable rounded SF Symbol icon badge with automatic light/dark CGColor refresh.
/// Pass `tint: nil` for a restrained neutral macOS Liquid Glass badge.
@MainActor
final class TintedIconBadgeView: NSView {
    private let iconView = NSImageView()
    private var tintColor: NSColor?
    private let fillAlpha: CGFloat
    private let borderAlpha: CGFloat
    private let badgeCornerRadius: CGFloat

    init(
        symbol: String = "",
        tint: NSColor? = nil,
        size: CGFloat = 24,
        cornerRadius: CGFloat = 7,
        symbolPointSize: CGFloat = 11.5,
        symbolWeight: NSFont.Weight = .semibold,
        fillAlpha: CGFloat = 0.14,
        borderAlpha: CGFloat = 0.26
    ) {
        self.tintColor = tint
        self.fillAlpha = fillAlpha
        self.borderAlpha = borderAlpha
        self.badgeCornerRadius = cornerRadius
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size),
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        if !symbol.isEmpty {
            configure(symbol: symbol, tint: tint, pointSize: symbolPointSize, weight: symbolWeight)
        } else {
            applyAppearance()
        }
    }

    required init?(coder: NSCoder) { nil }

    func configure(
        symbol: String,
        tint: NSColor? = nil,
        pointSize: CGFloat = 11.5,
        weight: NSFont.Weight = .semibold
    ) {
        tintColor = tint
        let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        iconView.contentTintColor = tint ?? .secondaryLabelColor
        applyAppearance()
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = badgeCornerRadius
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 0.75
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance
            layer?.cornerRadius = badgeCornerRadius
            layer?.cornerCurve = .continuous
            layer?.borderWidth = 0.75
            if let tintColor {
                layer?.backgroundColor = tintColor.withAlphaComponent(fillAlpha).cgColor
                layer?.borderColor = tintColor.withAlphaComponent(borderAlpha).cgColor
            } else {
                layer?.backgroundColor = (isDark
                    ? NSColor.white.withAlphaComponent(0.08)
                    : NSColor.black.withAlphaComponent(0.045)).cgColor
                layer?.borderColor = (isDark
                    ? NSColor.white.withAlphaComponent(0.14)
                    : NSColor.black.withAlphaComponent(0.08)).cgColor
            }
        }
    }
}

/// Shared helper for subtle gradient scroll-edge fading on vertical or horizontal NSScrollViews.
enum ScrollEdgeFadeHelper {
    enum Axis {
        case vertical
        case horizontal
    }

    static func update(
        scrollView: NSScrollView,
        maskLayer: CAGradientLayer,
        axis: Axis,
        fadePixels: CGFloat = 24,
        maxFadeFraction: CGFloat = 0.16
    ) {
        let clipView = scrollView.contentView
        guard let clipLayer = clipView.layer, let docView = scrollView.documentView else { return }
        let visibleBounds = clipView.bounds

        let visibleSpan: CGFloat
        let contentSpan: CGFloat
        let leadingOverflow: Bool
        let trailingOverflow: Bool
        let minSpan: CGFloat

        switch axis {
        case .vertical:
            visibleSpan = visibleBounds.height
            contentSpan = docView.bounds.height
            leadingOverflow = visibleBounds.minY > 2
            trailingOverflow = (contentSpan - visibleBounds.maxY) > 2
            minSpan = 40
        case .horizontal:
            visibleSpan = visibleBounds.width
            contentSpan = docView.bounds.width
            leadingOverflow = visibleBounds.minX > 2
            trailingOverflow = (contentSpan - visibleBounds.maxX) > 2
            minSpan = 60
        }

        guard visibleSpan > minSpan, contentSpan > visibleSpan + 2, (leadingOverflow || trailingOverflow) else {
            if clipLayer.mask != nil { clipLayer.mask = nil }
            return
        }

        let fadeFraction = min(maxFadeFraction, fadePixels / visibleSpan)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        maskLayer.frame = clipLayer.bounds
        switch axis {
        case .vertical:
            maskLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
            maskLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        case .horizontal:
            maskLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
            maskLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
        }
        let clear = NSColor.black.withAlphaComponent(0.0).cgColor
        let opaque = NSColor.black.cgColor
        maskLayer.colors = [
            leadingOverflow ? clear : opaque,
            opaque,
            opaque,
            trailingOverflow ? clear : opaque
        ]
        maskLayer.locations = [
            0.0,
            NSNumber(value: Float(fadeFraction)),
            NSNumber(value: Float(1.0 - fadeFraction)),
            1.0
        ]
        if clipLayer.mask !== maskLayer {
            clipLayer.mask = maskLayer
        }
        CATransaction.commit()
    }
}

/// Shared compact Liquid Glass KPI stat card (replaces duplicated SpaceStatCardView / InputMetricCard).
@MainActor
/// A group owns one material; its children are information cells, not
/// separate floating cards. Keep the original views and actions intact.
final class GroupedMetricStrip: NSView {
    private let surface: SpaceRoundedCardView?
    private let stack = NSStackView()
    private(set) var metricCells: [NSView] = []

    init(ownSurface: Bool = true) {
        surface = ownSurface ? SpaceRoundedCardView(showsBorder: true) : nil
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let host: NSView = surface.map { $0 as NSView } ?? self
        if let surface {
            surface.translatesAutoresizingMaskIntoConstraints = false
            addSubview(surface)
            NSLayoutConstraint.activate([
                surface.leadingAnchor.constraint(equalTo: leadingAnchor),
                surface.trailingAnchor.constraint(equalTo: trailingAnchor),
                surface.topAnchor.constraint(equalTo: topAnchor),
                surface.bottomAnchor.constraint(equalTo: bottomAnchor)
            ])
        }
        stack.orientation = .horizontal
        stack.alignment = .top
        stack.distribution = .fill
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            stack.topAnchor.constraint(equalTo: host.topAnchor),
            stack.bottomAnchor.constraint(equalTo: host.bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }

    func setMetrics(_ cells: [NSView], primaryWeight: CGFloat = 1.2) {
        precondition(metricCells.isEmpty && !cells.isEmpty)
        metricCells = cells
        for (i, cell) in cells.enumerated() {
            cell.translatesAutoresizingMaskIntoConstraints = false
            cell.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            stack.addArrangedSubview(cell)
            cell.heightAnchor.constraint(equalTo: stack.heightAnchor).isActive = true
            if i > 0 {
                cell.widthAnchor.constraint(equalTo: cells[0].widthAnchor,
                                            multiplier: 1 / max(1, primaryWeight)).isActive = true
                let separator = SoftSeparatorView(axis: .vertical)
                separator.translatesAutoresizingMaskIntoConstraints = false
                addSubview(separator)
                NSLayoutConstraint.activate([
                    separator.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
                    separator.widthAnchor.constraint(equalToConstant: 1),
                    separator.topAnchor.constraint(equalTo: topAnchor, constant: 10),
                    separator.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10)
                ])
            }
        }
    }
}

final class SpaceMetricStatCardView: NSView {
    private let surface: SpaceRoundedCardView
    private let titleLabel = NSTextField(labelWithString: "")
    private let valueLabel: RollingNumberLabel
    private let subtitleLabel = NSTextField(labelWithString: "")

    init(title: String, initialValue: String = "—", valueWeight: NSFont.Weight = .bold, cornerRadius: CGFloat = LiquidGlassTokens.Radius.card,
         grouped: Bool = false, primary: Bool = false) {
        self.surface = SpaceRoundedCardView(cornerRadius: cornerRadius, showsBorder: !grouped, isInteractive: !grouped, groupedCell: grouped)
        self.valueLabel = RollingNumberLabel(
            initialText: initialValue,
            font: RollingNumberLabel.makeRoundedTabularFont(size: grouped ? (primary ? 26 : 18) : LiquidGlassTokens.FontSize.title, weight: valueWeight),
            textColor: .labelColor
        )
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        surface.translatesAutoresizingMaskIntoConstraints = false
        addSubview(surface)

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        titleLabel.textColor = LiquidGlassTokens.readableSecondaryText
        titleLabel.toolTip = title
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.lineBreakMode = .byTruncatingTail

        valueLabel.translatesAutoresizingMaskIntoConstraints = false

        subtitleLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        subtitleLabel.textColor = LiquidGlassTokens.readableSecondaryText
        subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subtitleLabel.lineBreakMode = .byTruncatingTail

        let stack = NSStackView(views: [titleLabel, valueLabel, subtitleLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 3
        stack.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(stack)

        NSLayoutConstraint.activate([
            surface.topAnchor.constraint(equalTo: topAnchor),
            surface.bottomAnchor.constraint(equalTo: bottomAnchor),
            surface.leadingAnchor.constraint(equalTo: leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: surface.topAnchor, constant: grouped ? 8 : 10),
            stack.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: grouped ? -8 : -10),
            stack.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -12)
        ])
    }

    required init?(coder: NSCoder) { nil }

    func update(title: String? = nil, value: String, subtitle: String, accentColor: NSColor? = nil) {
        if let title { titleLabel.stringValue = title; titleLabel.toolTip = title }
        valueLabel.textColor = accentColor ?? .labelColor
        valueLabel.setText(value, animated: true)
        subtitleLabel.stringValue = subtitle
        subtitleLabel.toolTip = subtitle
    }
}

// MARK: - Shared KPI Card Factory

extension SpaceRoundedCardView {
    /// Unified interactive KPI card with tinted icon badge, title, primary value view, and optional footer.
    @MainActor
    static func makeKPICard(
        title: String,
        symbol: String,
        tint: NSColor? = nil,
        valueView: NSView,
        footLabel: NSTextField? = nil,
        grouped: Bool = false
    ) -> SpaceRoundedCardView {
        let card = SpaceRoundedCardView(
            cornerRadius: LiquidGlassTokens.Radius.card,
            showsBorder: !grouped,
            isInteractive: !grouped,
            groupedCell: grouped
        )

        let hasFoot = (footLabel != nil)
        let badge: NSView
        if grouped {
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config) ?? NSImage())
            icon.contentTintColor = LiquidGlassTokens.readableSecondaryText
            icon.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([icon.widthAnchor.constraint(equalToConstant: 16), icon.heightAnchor.constraint(equalToConstant: 16)])
            badge = icon
        } else {
            badge = TintedIconBadgeView(symbol: symbol, tint: tint, size: hasFoot ? 22 : 20,
                cornerRadius: LiquidGlassTokens.Radius.small, symbolPointSize: LiquidGlassTokens.FontSize.secondary, symbolWeight: .semibold)
        }

        let titleLbl = NSTextField(labelWithString: title)
        titleLbl.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
        titleLbl.textColor = LiquidGlassTokens.readableSecondaryText
        titleLbl.toolTip = title
        titleLbl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLbl.lineBreakMode = .byTruncatingTail

        let topRow = NSStackView(views: [badge, titleLbl])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = hasFoot ? 7 : 6

        if let footLabel {
            topRow.translatesAutoresizingMaskIntoConstraints = false
            valueView.translatesAutoresizingMaskIntoConstraints = false

            footLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
            footLabel.textColor = LiquidGlassTokens.readableSecondaryText
            footLabel.lineBreakMode = .byTruncatingTail
            footLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            footLabel.setContentCompressionResistancePriority(.required, for: .vertical)
            footLabel.setContentHuggingPriority(.required, for: .vertical)
            footLabel.translatesAutoresizingMaskIntoConstraints = false

            topRow.setContentHuggingPriority(.required, for: .vertical)
            topRow.setContentCompressionResistancePriority(.required, for: .vertical)

            let upperSpacer = NSView()
            let lowerSpacer = NSView()
            upperSpacer.translatesAutoresizingMaskIntoConstraints = false
            lowerSpacer.translatesAutoresizingMaskIntoConstraints = false

            for v in [topRow, upperSpacer, valueView, lowerSpacer, footLabel] {
                card.addSubview(v)
            }

            NSLayoutConstraint.activate([
                topRow.topAnchor.constraint(equalTo: card.topAnchor, constant: grouped ? 8 : 12),
                topRow.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: LiquidGlassTokens.Spacing.related),
                topRow.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -LiquidGlassTokens.Spacing.related),

                upperSpacer.topAnchor.constraint(equalTo: topRow.bottomAnchor),
                upperSpacer.heightAnchor.constraint(greaterThanOrEqualToConstant: grouped ? 2 : 4),

                valueView.topAnchor.constraint(equalTo: upperSpacer.bottomAnchor),
                valueView.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: LiquidGlassTokens.Spacing.related),
                valueView.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -LiquidGlassTokens.Spacing.related),

                lowerSpacer.topAnchor.constraint(equalTo: valueView.bottomAnchor),
                lowerSpacer.heightAnchor.constraint(equalTo: upperSpacer.heightAnchor),

                footLabel.topAnchor.constraint(equalTo: lowerSpacer.bottomAnchor),
                footLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: LiquidGlassTokens.Spacing.related),
                footLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -LiquidGlassTokens.Spacing.related),
                footLabel.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: grouped ? -8 : -12)
            ])
        } else {
            let vStack = NSStackView(views: [topRow, valueView])
            vStack.orientation = .vertical
            vStack.alignment = .leading
            vStack.spacing = grouped ? 4 : 6
            vStack.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(vStack)

            NSLayoutConstraint.activate([
                vStack.topAnchor.constraint(equalTo: card.topAnchor, constant: grouped ? 6 : 10),
                vStack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: grouped ? -6 : -10),
                vStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
                vStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12)
            ])
        }
        return card
    }
}

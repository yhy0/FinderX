import AppKit
import Foundation
import QuartzCore

/// Reusable capacity / share / health progress bar with automatic warning color thresholds.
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
            let delta = abs(fraction - oldValue)
            needsDisplay = true
            if delta >= 0.12 && fraction > 0.01 {
                wake()
            }
        }
    }
    var isEmphasized: Bool = false { didSet { if oldValue != isEmphasized { needsDisplay = true } } }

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
        move.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)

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
        let radius = bounds.height / 2
        let trackColor = isEmphasized
            ? NSColor.white.withAlphaComponent(0.28)
            : NSColor.secondaryLabelColor.withAlphaComponent(0.18)
        trackColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        guard fraction > 0 else { return }
        let clamped = min(1, max(0, fraction))
        let fill = NSRect(x: bounds.minX, y: bounds.minY, width: max(bounds.height, bounds.width * clamped), height: bounds.height)
        let color: NSColor
        if isEmphasized {
            color = NSColor.white.withAlphaComponent(0.92)
        } else {
            switch semanticMode {
            case .usage:
                if clamped >= 0.90 {
                    color = .systemRed
                } else if clamped >= 0.80 {
                    color = .systemOrange
                } else {
                    color = .controlAccentColor
                }
            case .remainingHealth:
                if clamped < 0.20 {
                    color = .systemRed
                } else if clamped < 0.50 {
                    color = .systemOrange
                } else {
                    color = .controlAccentColor
                }
            case .fanLoad:
                color = clamped >= 0.90 ? .systemOrange : .controlAccentColor
            }
        }
        let fillPath = NSBezierPath(roundedRect: fill, xRadius: radius, yRadius: radius)
        color.setFill()
        fillPath.fill()

        NSGraphicsContext.saveGraphicsState()
        fillPath.addClip()
        let specRect = NSRect(x: fill.minX, y: fill.midY, width: fill.width, height: fill.height * 0.5)
        NSGradient(starting: NSColor.white.withAlphaComponent(0.32), ending: NSColor.white.withAlphaComponent(0.0))?
            .draw(in: specRect, angle: 270)
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// Adaptive light/dark rounded card container shared across Space Cleanup, App Uninstaller, and Orphan Leftovers views.
final class SpaceRoundedCardView: NSView {
    private let cornerRadius: CGFloat
    private let showsBorder: Bool

    init(cornerRadius: CGFloat = 10, showsBorder: Bool = true) {
        self.cornerRadius = cornerRadius
        self.showsBorder = showsBorder
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = showsBorder ? 1 : 0
        updateColors()
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(isDark ? 0.30 : 0.45).cgColor
            if showsBorder {
                layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.55).cgColor
            }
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
        self.font = .systemFont(ofSize: 11.5, weight: .medium)
        self.imageHugsTitle = true
        self.wantsLayer = true
        self.layer?.cornerRadius = 7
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
        if let existing = trackingRef { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingRef = area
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
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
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
                    bg = NSColor.labelColor.withAlphaComponent(isHovered ? (isDark ? 0.14 : 0.10) : (isDark ? 0.075 : 0.055))
                    border = NSColor.separatorColor.withAlphaComponent(isHovered ? 0.75 : 0.48)
                case .accent:
                    fg = isDark ? NSColor.white : NSColor.controlAccentColor
                    bg = NSColor.controlAccentColor.withAlphaComponent(isHovered ? (isDark ? 0.36 : 0.22) : (isDark ? 0.24 : 0.14))
                    border = NSColor.controlAccentColor.withAlphaComponent(isHovered ? 0.65 : 0.42)
                case .destructive:
                    fg = .white
                    bg = NSColor.systemRed.withAlphaComponent(isHovered ? 0.98 : 0.86)
                    border = NSColor.systemRed.withAlphaComponent(isHovered ? 1.0 : 0.90)
                }
            }

            CATransaction.begin()
            CATransaction.setAnimationDuration(0.14)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
            layer?.backgroundColor = bg.cgColor
            layer?.borderColor = border.cgColor
            CATransaction.commit()
            contentTintColor = fg
            let weight: NSFont.Weight = (tone == .destructive || tone == .accent) ? .semibold : .medium
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11.5, weight: weight),
                .foregroundColor: fg
            ]
            attributedTitle = NSAttributedString(string: title, attributes: attrs)
        }
    }
}

/// Compact pill status badge cell used in tables across Space Cleanup, App Uninstaller, and Orphan Leftovers.
final class SpaceStatusBadgeCell: NSTableCellView {
    private let pill = NSView()
    private let label = NSTextField(labelWithString: "")
    private var badgeColor: NSColor = .secondaryLabelColor

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { updateColors() }
    }

    init() {
        super.init(frame: .zero)
        pill.wantsLayer = true
        pill.layer?.cornerRadius = 5
        pill.layer?.borderWidth = 0.75
        pill.translatesAutoresizingMaskIntoConstraints = false

        label.font = .systemFont(ofSize: 10.5, weight: .semibold)
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false

        pill.addSubview(label)
        addSubview(pill)
        let tightTrailing = pill.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2)
        tightTrailing.priority = .defaultHigh
        let tightTop = pill.topAnchor.constraint(equalTo: topAnchor, constant: 1)
        tightTop.priority = .defaultHigh
        let tightBottom = pill.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1)
        tightBottom.priority = .defaultHigh

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -6),
            label.topAnchor.constraint(equalTo: pill.topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -2),

            pill.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            pill.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -2),
            tightTrailing,
            pill.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 1),
            pill.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -1),
            tightTop,
            tightBottom,
            pill.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }

    func configure(text: String, color: NSColor, tooltip: String?) {
        label.stringValue = text
        badgeColor = color
        toolTip = tooltip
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
                pill.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.20).cgColor
                pill.layer?.borderColor = NSColor.white.withAlphaComponent(0.35).cgColor
                label.textColor = .white
            } else {
                let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                pill.layer?.backgroundColor = badgeColor.withAlphaComponent(isDark ? 0.18 : 0.12).cgColor
                pill.layer?.borderColor = badgeColor.withAlphaComponent(isDark ? 0.36 : 0.28).cgColor
                label.textColor = badgeColor
            }
        }
    }
}

/// Shared settings card, row, and section header builders used by Settings, Clipboard Settings, and Onboarding.
@MainActor
enum SettingsUI {
    static func makeSectionHeader(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13, weight: .bold)
        label.textColor = .labelColor
        return label
    }

    static func makeCard(rows: [NSView], inset: CGFloat = 14, verticalPadding: CGFloat = 11) -> NSView {
        let box = SpaceRoundedCardView(cornerRadius: 10, showsBorder: true)
        box.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false

        for (idx, row) in rows.enumerated() {
            if idx > 0 {
                let sep = NSBox()
                sep.boxType = .separator
                sep.translatesAutoresizingMaskIntoConstraints = false
                stack.addArrangedSubview(sep)
                sep.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -(inset * 2)).isActive = true
                sep.leadingAnchor.constraint(equalTo: stack.leadingAnchor, constant: inset).isActive = true
            }
            let wrapper = NSView()
            wrapper.translatesAutoresizingMaskIntoConstraints = false
            row.translatesAutoresizingMaskIntoConstraints = false
            wrapper.addSubview(row)
            NSLayoutConstraint.activate([
                row.topAnchor.constraint(equalTo: wrapper.topAnchor, constant: verticalPadding),
                row.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor, constant: -verticalPadding),
                row.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: inset),
                row.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor, constant: -inset)
            ])
            stack.addArrangedSubview(wrapper)
            wrapper.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        box.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: box.topAnchor),
            stack.bottomAnchor.constraint(equalTo: box.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: box.trailingAnchor)
        ])
        return box
    }

    static func makeRow(
        title: String,
        subtitle: String?,
        control: NSView,
        titleWeight: NSFont.Weight = .regular,
        wrappingSubtitle: Bool = false
    ) -> NSView {
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 13, weight: titleWeight)
        titleLabel.textColor = .labelColor

        let leftStack = NSStackView(views: [titleLabel])
        leftStack.orientation = .vertical
        leftStack.alignment = .leading
        leftStack.spacing = 2

        if let sub = subtitle {
            let subLabel = wrappingSubtitle
                ? NSTextField(wrappingLabelWithString: sub)
                : NSTextField(labelWithString: sub)
            subLabel.font = .systemFont(ofSize: 11)
            subLabel.textColor = .secondaryLabelColor
            leftStack.addArrangedSubview(subLabel)
        }

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let row = NSStackView(views: [leftStack, spacer, control])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        return row
    }
}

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
            case .compact, .inline: return 8
            case .hero: return 10
            }
        }

        var fontSize: CGFloat {
            switch self {
            case .compact: return 12
            case .inline: return 11.5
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
        if let existing = trackingRef { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingRef = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateChrome(animated: false)
    }

    private func updateChrome(animated: Bool) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let bg: NSColor
            let border: NSColor
            let borderW: CGFloat
            let specAlpha: CGFloat
            let shadowOpacity: Float

            if isFocused {
                bg = isDark
                    ? NSColor.controlBackgroundColor.withAlphaComponent(0.76)
                    : NSColor.textBackgroundColor.withAlphaComponent(0.95)
                border = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.88 : 0.82)
                borderW = 1.4
                specAlpha = isDark ? 0.34 : 0.65
                shadowOpacity = isDark ? 0.34 : 0.22
            } else if isHovered {
                bg = NSColor.labelColor.withAlphaComponent(isDark ? 0.11 : 0.072)
                border = isDark
                    ? NSColor.white.withAlphaComponent(0.24)
                    : NSColor.black.withAlphaComponent(0.18)
                borderW = 1.0
                specAlpha = isDark ? 0.24 : 0.55
                shadowOpacity = 0.0
            } else {
                bg = NSColor.labelColor.withAlphaComponent(isDark ? 0.075 : 0.048)
                border = isDark
                    ? NSColor.white.withAlphaComponent(0.14)
                    : NSColor.black.withAlphaComponent(0.11)
                borderW = 1.0
                specAlpha = isDark ? 0.16 : 0.42
                shadowOpacity = 0.0
            }

            let specClear = NSColor.white.withAlphaComponent(0).cgColor
            let specMid = NSColor.white.withAlphaComponent(specAlpha).cgColor

            CATransaction.begin()
            CATransaction.setAnimationDuration(animated ? 0.15 : 0.0)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
            layer?.backgroundColor = bg.cgColor
            layer?.borderColor = border.cgColor
            layer?.borderWidth = borderW
            layer?.shadowColor = NSColor.controlAccentColor.cgColor
            layer?.shadowRadius = style == .hero ? 7 : 4.5
            layer?.shadowOffset = .zero
            layer?.shadowOpacity = shadowOpacity
            topSpecularLayer.colors = [specClear, specMid, specMid, specClear]
            CATransaction.commit()
        }
    }
}

// MARK: - 通用基础视图组件（消除各模块重复的私有子类）

/// 顶部原点翻转文档视图（供 NSScrollView.documentView 共享）。
final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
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

/// Rounded-capsule list row view that harmonizes selection pills with Finder X's rounded zebra/tag rows
/// and adds a restrained optical top-edge highlight on emphasized selections.
final class GlassListRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        let pillRect = bounds.insetBy(dx: 4, dy: 1)
        guard pillRect.width > 0, pillRect.height > 0 else { return }
        let cornerRadius: CGFloat = 6
        let path = NSBezierPath(roundedRect: pillRect, xRadius: cornerRadius, yRadius: cornerRadius)
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        if isEmphasized {
            let base = NSColor.controlAccentColor
            let topColor = base.blended(withFraction: isDark ? 0.12 : 0.08, of: .white) ?? base
            let bottomColor = base.blended(withFraction: isDark ? 0.06 : 0.04, of: .black) ?? base
            if let gradient = NSGradient(starting: topColor.withAlphaComponent(isDark ? 0.88 : 0.92), ending: bottomColor.withAlphaComponent(isDark ? 0.84 : 0.90)) {
                gradient.draw(in: path, angle: 90)
            } else {
                base.withAlphaComponent(0.88).setFill()
                path.fill()
            }

            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            let specRect = NSRect(x: pillRect.minX + 6, y: pillRect.minY + 0.5, width: max(0, pillRect.width - 12), height: 1.0)
            let specColor = NSColor.white.withAlphaComponent(isDark ? 0.28 : 0.36)
            if let specGradient = NSGradient(colorsAndLocations: (specColor.withAlphaComponent(0), 0.0), (specColor, 0.2), (specColor, 0.8), (specColor.withAlphaComponent(0), 1.0)) {
                specGradient.draw(in: specRect, angle: 0)
            }
            NSGraphicsContext.restoreGraphicsState()
        } else {
            let fill = isDark ? NSColor.white.withAlphaComponent(0.13) : NSColor.black.withAlphaComponent(0.08)
            fill.setFill()
            path.fill()

            let border = isDark ? NSColor.white.withAlphaComponent(0.16) : NSColor.black.withAlphaComponent(0.10)
            border.setStroke()
            path.lineWidth = 0.75
            path.stroke()
        }
    }
}

/// 统一的轻量折线面积趋势图（供系统状态大盘与桌面监控小组件共享）。
final class TelemetrySparklineView: NSView {
    var values: [Double] = [] { didSet { needsDisplay = true } }
    var maxValue: Double? = 100
    var lineColor: NSColor? = nil { didSet { needsDisplay = true } }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard values.count >= 2 else { return }
        let bounds = self.bounds.insetBy(dx: 1, dy: 2)
        guard bounds.width > 4, bounds.height > 4 else { return }

        let ceiling = max(maxValue ?? (values.max() ?? 1), 1)
        let stepX = bounds.width / CGFloat(max(values.count - 1, 1))

        let linePath = NSBezierPath()
        let fillPath = NSBezierPath()
        for (idx, val) in values.enumerated() {
            let x = bounds.minX + CGFloat(idx) * stepX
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
        fillPath.line(to: NSPoint(x: bounds.maxX, y: bounds.minY))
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

        pathLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        pathLabel.textColor = .tertiaryLabelColor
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
            copyButton.widthAnchor.constraint(equalToConstant: 22),
            copyButton.heightAnchor.constraint(equalToConstant: 20)
        ])

        setPath(nil)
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
        pathLabel.textColor = .secondaryLabelColor
        copyButton.isHidden = false
    }

    func setPath(_ path: String?, placeholder: String = L("选中任意项目可在底部查看完整路径", "Select an item to view its full path")) {
        guard let path, !path.isEmpty else {
            currentPath = nil
            let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .regular)
            iconView.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
            iconView.contentTintColor = .tertiaryLabelColor
            pathLabel.stringValue = placeholder
            pathLabel.textColor = .tertiaryLabelColor
            copyButton.isHidden = true
            return
        }
        currentPath = path
        iconView.image = FileIconCache.shared.icon(forPath: path, pointSize: 16)
        iconView.contentTintColor = nil
        pathLabel.stringValue = path
        pathLabel.textColor = .secondaryLabelColor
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
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.035 : 0.025).cgColor
        }
    }
}

// MARK: - Spacedrive-Style Category Switcher

@MainActor
private final class SpaceCategoryPillItemView: NSView {
    let index: Int
    var onClick: ((Int) -> Void)?

    private let titleLabel = NSTextField(labelWithString: "")
    private var isHovered = false {
        didSet { if oldValue != isHovered { updateTextStyle() } }
    }
    private var isSelectedItem = false
    private var trackingRef: NSTrackingArea?

    init(title: String, index: Int) {
        self.index = index
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 6

        titleLabel.stringValue = title
        titleLabel.alignment = .center
        titleLabel.lineBreakMode = .byClipping
        titleLabel.usesSingleLineMode = true
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 24),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 11),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -11),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        updateTextStyle()
    }

    required init?(coder: NSCoder) { nil }

    func setTitle(_ title: String) {
        titleLabel.stringValue = title
    }

    func setSelected(_ selected: Bool) {
        isSelectedItem = selected
        updateTextStyle()
    }

    func updateTextStyle() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let color: NSColor
            if isSelectedItem {
                color = .white
            } else if isHovered {
                color = .labelColor
            } else {
                color = .secondaryLabelColor
            }
            let weight: NSFont.Weight = isSelectedItem ? .semibold : .medium
            titleLabel.font = .systemFont(ofSize: 11.5, weight: weight)
            titleLabel.textColor = color
        }
    }

    override func mouseDown(with event: NSEvent) {
        onClick?(index)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingRef { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingRef = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateTextStyle()
    }
}

/// Spacedrive-style category switcher with a smooth sliding active pill indicator.
@MainActor
final class SpaceCategoryPillBar: NSView {
    private let indicator = NSView()
    private let stack = NSStackView()
    private var itemViews: [SpaceCategoryPillItemView] = []
    private(set) var selectedIndex: Int = 0
    var onSelect: ((Int) -> Void)?

    init(titles: [String]) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false

        indicator.wantsLayer = true
        indicator.layer?.cornerRadius = 6
        indicator.layer?.cornerCurve = .continuous
        indicator.layer?.borderWidth = 0.75
        addSubview(indicator)

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 30),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -3),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3)
        ])

        for (idx, title) in titles.enumerated() {
            let item = SpaceCategoryPillItemView(title: title, index: idx)
            item.onClick = { [weak self] clickedIdx in
                guard let self, clickedIdx != self.selectedIndex else { return }
                self.select(index: clickedIdx, animated: true)
                self.onSelect?(clickedIdx)
            }
            itemViews.append(item)
            stack.addArrangedSubview(item)
        }

        updateAppearance()
        updateButtonStyles()
    }

    required init?(coder: NSCoder) { nil }

    func updateTitles(_ titles: [String]) {
        for (idx, title) in titles.enumerated() where itemViews.indices.contains(idx) {
            itemViews[idx].setTitle(title)
        }
        updateButtonStyles()
        needsLayout = true
    }

    func select(index: Int, animated: Bool) {
        guard itemViews.indices.contains(index) else { return }
        selectedIndex = index
        updateButtonStyles()
        positionIndicator(animated: animated)
    }

    override func layout() {
        super.layout()
        positionIndicator(animated: false, forceStackLayout: true)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        updateAppearance()
        updateButtonStyles()
        positionIndicator(animated: false, forceStackLayout: true)
        DispatchQueue.main.async { [weak self] in
            self?.positionIndicator(animated: false, forceStackLayout: true)
        }
    }

    override var isHidden: Bool {
        didSet {
            if !isHidden {
                positionIndicator(animated: false, forceStackLayout: true)
            }
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
        updateButtonStyles()
    }

    private func updateAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.06 : 0.045).cgColor
            layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.45).cgColor
            indicator.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.88 : 0.92).cgColor
            indicator.layer?.borderColor = NSColor.controlAccentColor.cgColor
        }
    }

    private func updateButtonStyles() {
        for (idx, item) in itemViews.enumerated() {
            item.setSelected(idx == selectedIndex)
        }
    }

    private func positionIndicator(animated: Bool, forceStackLayout: Bool = true) {
        guard itemViews.indices.contains(selectedIndex) else { return }
        if forceStackLayout {
            stack.layoutSubtreeIfNeeded()
        }
        let targetFrame = stack.convert(itemViews[selectedIndex].frame, to: self).integral
        guard targetFrame.width > 0 else { return }
        if abs(indicator.frame.origin.x - targetFrame.origin.x) < 0.5,
           abs(indicator.frame.origin.y - targetFrame.origin.y) < 0.5,
           abs(indicator.frame.size.width - targetFrame.size.width) < 0.5,
           abs(indicator.frame.size.height - targetFrame.size.height) < 0.5 {
            return
        }
        if animated && indicator.frame.width > 0 {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.20
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                indicator.animator().frame = targetFrame
            }
        } else {
            indicator.frame = targetFrame
        }
    }
}


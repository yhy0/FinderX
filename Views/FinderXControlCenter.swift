import AppKit
import CoreAudio
import CoreGraphics

/// 刘海几何按 AppKit 屏幕坐标精确测量，不靠菜单栏高度猜测；外接屏使用状态栏按钮锚点定位。
enum ControlCenterHoverPolicy {
    static let dwell: TimeInterval = 0.20
    static let leaveGrace: TimeInterval = 0.24
    static func mayOpen(enabled: Bool, inactive: Bool, blocked: Bool, buttons: Int, target: CGRect?, point: CGPoint) -> Bool {
        enabled && !inactive && !blocked && buttons == 0 && target?.contains(point) == true
    }
    static func keepsOpen(pinned: Bool, card: CGRect, notch: CGRect?, point: CGPoint) -> Bool {
        pinned || card.insetBy(dx:-2,dy:-3).contains(point) || notch?.contains(point) == true
    }
    /// Outside clicks and hover-leave must not dismiss Control Center while the
    /// menu-bar hide confirmation or its folder-access panel is on screen.
    static func suppressesDismissal(presentingMenuBarExtrasModal: Bool) -> Bool {
        presentingMenuBarExtrasModal
    }
}

enum ControlCenterPlacement {
    static func notchRect(screen: CGRect, notch: IslandNotchGeometry) -> CGRect {
        CGRect(x: notch.center - notch.gap / 2, y: screen.maxY - notch.height,
               width: notch.gap, height: notch.height)
    }
    static func frame(screen: CGRect, visible: CGRect, size: CGSize, notch: IslandNotchGeometry?, anchor: CGRect?) -> CGRect {
        let width = min(size.width, visible.width - 16)
        let height = min(size.height, visible.height - 12)
        let center = notch?.center ?? anchor?.midX ?? visible.midX
        let top = notch.map { screen.maxY - $0.height } ?? min(visible.maxY, anchor?.minY ?? visible.maxY)
        return CGRect(x: max(visible.minX+8, min(center-width/2, visible.maxX-width-8)),
                      y: max(visible.minY+6, top-height), width: width, height: height)
    }
}

/// 控制中心可推出外置卷轻量模型（仅面板打开期间按需枚举，关闭即释放）。
private struct ControlCenterRemovableVolume: Equatable, Sendable {
    let url: URL
    let name: String
}

// MARK: - Bento 液态玻璃原生控件体系（严禁嵌套第二层 NSVisualEffectView）

/// 独立 Bento 圆角玻璃卡片：以轻透半透明表面填充 + 0.5pt 顶部镜面微边实现自然分层。
@MainActor
private final class BentoGlassCardView: NSView {
    private let cornerRadius: CGFloat
    private let specularBorderLayer = CAGradientLayer()
    private let specularBorderMask = CAShapeLayer()
    private let interactive: Bool
    private var isHovered = false
    private var isPressed = false
    private var trackingAreaRef: NSTrackingArea?
    var onClick: (() -> Void)?

    init(cornerRadius: CGFloat = FinderXControlCenter.panelGeometry.innerRadius, interactive: Bool = false) {
        self.cornerRadius = cornerRadius
        self.interactive = interactive
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = false

        specularBorderLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
        specularBorderLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        specularBorderMask.fillColor = nil
        specularBorderMask.strokeColor = NSColor.white.cgColor
        specularBorderLayer.mask = specularBorderMask
        layer?.addSublayer(specularBorderLayer)

        refreshSurface()
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        layoutBorder()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshSurface()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area = trackingAreaRef { removeTrackingArea(area) }
        guard interactive else { return }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard interactive else { return }
        isHovered = true
        refreshSurface()
    }

    override func mouseExited(with event: NSEvent) {
        guard interactive else { return }
        isHovered = false
        isPressed = false
        refreshSurface()
    }

    override func mouseDown(with event: NSEvent) {
        guard interactive, onClick != nil else {
            super.mouseDown(with: event)
            return
        }
        isPressed = true
        refreshSurface()
    }

    override func mouseUp(with event: NSEvent) {
        guard interactive, onClick != nil else {
            super.mouseUp(with: event)
            return
        }
        let wasPressed = isPressed
        isPressed = false
        refreshSurface()
        if wasPressed, bounds.contains(convert(event.locationInWindow, from: nil)) {
            onClick?()
        }
    }

    func refreshSurface() {
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = isDarkAppearance
            let fill: NSColor
            if reduceTransparency {
                fill = dark
                    ? NSColor(white: isHovered ? 0.22 : 0.18, alpha: 0.94)
                    : NSColor(white: isHovered ? 0.98 : 0.95, alpha: 0.94)
            } else if dark {
                let alpha: CGFloat = isPressed ? 0.15 : (isHovered ? 0.12 : 0.085)
                fill = NSColor.white.withAlphaComponent(alpha)
            } else {
                let alpha: CGFloat = isPressed ? 0.58 : (isHovered ? 0.52 : 0.42)
                fill = NSColor.white.withAlphaComponent(alpha)
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer?.backgroundColor = fill.cgColor
            if reduceTransparency {
                specularBorderLayer.colors = [
                    NSColor.separatorColor.cgColor,
                    NSColor.separatorColor.cgColor
                ]
            } else if dark {
                specularBorderLayer.colors = [
                    NSColor.white.withAlphaComponent(isHovered ? 0.28 : 0.20).cgColor,
                    NSColor.white.withAlphaComponent(0.06).cgColor
                ]
            } else {
                specularBorderLayer.colors = [
                    NSColor.white.withAlphaComponent(isHovered ? 0.88 : 0.78).cgColor,
                    NSColor.white.withAlphaComponent(0.28).cgColor,
                    NSColor.black.withAlphaComponent(0.08).cgColor
                ]
            }
            CATransaction.commit()
        }
    }

    private func layoutBorder() {
        guard bounds.width > 2, bounds.height > 2 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        specularBorderLayer.frame = bounds
        let lineWidth: CGFloat = 0.5
        let rect = bounds.insetBy(dx: lineWidth * 0.5, dy: lineWidth * 0.5)
        let r = min(cornerRadius, min(rect.width, rect.height) * 0.5)
        specularBorderMask.frame = bounds
        specularBorderMask.lineWidth = lineWidth
        specularBorderMask.path = CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
        CATransaction.commit()
    }
}

/// 极简无框纯图标圆钮：常态透明，hover 浮现轻透圆底。
@MainActor
private final class GlassIconCircleButton: NSButton {
    private let iconLayerView = NSImageView()
    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false
    private var isSubtleChip: Bool
    private var isActiveState = false
    private var activeAccent: NSColor = .controlAccentColor

    init(symbol: String, pointSize: CGFloat = 13, weight: NSFont.Weight = .medium, subtleChip: Bool = false, target: AnyObject?, action: Selector?) {
        self.isSubtleChip = subtleChip
        super.init(frame: .zero)
        self.title = ""
        self.isBordered = false
        self.target = target
        self.action = action
        wantsLayer = true
        layer?.cornerCurve = .continuous

        iconLayerView.imageScaling = .scaleNone
        iconLayerView.imageAlignment = .alignCenter
        iconLayerView.wantsLayer = true
        iconLayerView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconLayerView)
        NSLayoutConstraint.activate([
            iconLayerView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconLayerView.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        setSymbol(symbol, pointSize: pointSize, weight: weight)
        refreshSurface()
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        layer?.cornerRadius = min(bounds.width, bounds.height) * 0.5
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshSurface()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area = trackingAreaRef { removeTrackingArea(area) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        refreshSurface()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        refreshSurface()
    }

    func setSymbol(_ symbol: String, pointSize: CGFloat = 13, weight: NSFont.Weight = .medium) {
        iconLayerView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: accessibilityTitle())?
            .withSymbolConfiguration(.init(pointSize: pointSize, weight: weight))
    }

    func setActive(_ active: Bool, accent: NSColor = .controlAccentColor) {
        isActiveState = active
        activeAccent = accent
        refreshSurface()
    }

    func refreshSurface() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = isDarkAppearance
            let bg: NSColor
            if isActiveState {
                bg = activeAccent.withAlphaComponent(isHovered ? 0.28 : 0.20)
                iconLayerView.contentTintColor = activeAccent
            } else if isHovered {
                bg = dark ? NSColor.white.withAlphaComponent(0.14) : NSColor.black.withAlphaComponent(0.08)
                iconLayerView.contentTintColor = .labelColor
            } else if isSubtleChip {
                bg = dark ? NSColor.white.withAlphaComponent(0.09) : NSColor.black.withAlphaComponent(0.055)
                iconLayerView.contentTintColor = .secondaryLabelColor
            } else {
                bg = .clear
                iconLayerView.contentTintColor = .secondaryLabelColor
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer?.backgroundColor = bg.cgColor
            layer?.borderWidth = isActiveState ? 0.5 : (isSubtleChip ? 0.5 : 0)
            layer?.borderColor = isActiveState
                ? activeAccent.withAlphaComponent(0.42).cgColor
                : (dark ? NSColor.white.withAlphaComponent(0.10) : NSColor.white.withAlphaComponent(0.55)).cgColor
            CATransaction.commit()
        }
    }
}

/// 苹果原味状态磁贴与微胶囊按钮：未激活轻透玻璃，激活时呈现柔和语义色光晕。
@MainActor
private final class BentoStateTileButton: NSButton {
    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false
    private var isActiveState = false
    private var activeAccent: NSColor = .controlAccentColor
    private let pillCornerRadius: CGFloat

    init(title: String, symbol: String, symbolSize: CGFloat = 11, fontSize: CGFloat = 11, cornerRadius: CGFloat = 9, target: AnyObject?, action: Selector?) {
        self.pillCornerRadius = cornerRadius
        super.init(frame: .zero)
        self.title = title
        self.isBordered = false
        self.target = target
        self.action = action
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        self.font = .systemFont(ofSize: fontSize, weight: .medium)
        if !symbol.isEmpty {
            self.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
                .withSymbolConfiguration(.init(pointSize: symbolSize, weight: .medium))
            self.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
            self.imageHugsTitle = true
        }
        refreshSurface()
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshSurface()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area = trackingAreaRef { removeTrackingArea(area) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        refreshSurface()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        refreshSurface()
    }

    func setActive(_ active: Bool, accent: NSColor = .controlAccentColor) {
        isActiveState = active
        activeAccent = accent
        refreshSurface()
    }

    func refreshSurface() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = isDarkAppearance
            let bg: NSColor
            let border: NSColor
            let fg: NSColor
            if isActiveState {
                bg = activeAccent.withAlphaComponent(dark ? (isHovered ? 0.30 : 0.24) : (isHovered ? 0.24 : 0.18))
                border = activeAccent.withAlphaComponent(dark ? 0.50 : 0.44)
                fg = activeAccent
            } else {
                bg = dark
                    ? NSColor.white.withAlphaComponent(isHovered ? 0.14 : 0.08)
                    : NSColor.black.withAlphaComponent(isHovered ? 0.085 : 0.05)
                border = dark
                    ? NSColor.white.withAlphaComponent(isHovered ? 0.18 : 0.10)
                    : NSColor.white.withAlphaComponent(isHovered ? 0.72 : 0.50)
                fg = .labelColor
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer?.cornerRadius = pillCornerRadius
            layer?.cornerCurve = .continuous
            layer?.backgroundColor = bg.cgColor
            layer?.borderWidth = 0.5
            layer?.borderColor = border.cgColor
            if isActiveState {
                layer?.shadowColor = activeAccent.withAlphaComponent(dark ? 0.38 : 0.24).cgColor
                layer?.shadowRadius = 4
                layer?.shadowOpacity = 1
                layer?.shadowOffset = .zero
            } else {
                layer?.shadowOpacity = 0
            }
            CATransaction.commit()
            self.contentTintColor = fg
            let attr = NSAttributedString(
                string: title,
                attributes: [
                    .font: font ?? NSFont.systemFont(ofSize: 11, weight: .medium),
                    .foregroundColor: fg
                ]
            )
            self.attributedTitle = attr
        }
    }
}

/// 底部 4 枚等宽圆角玻璃微磁贴：基于纯 NSView 渲染（避免 NSButtonCell 覆写图层背景与压扁高度），
/// 视觉与上方 Bento 卡片完全统一：轻透玻璃底面 + 0.5pt 镜面微边 + 居中图标短字 + 悬浮提亮微弹。
@MainActor
private final class BentoQuickActionTile: NSView {
    private let iconView = NSImageView()
    private let captionLabel = NSTextField(labelWithString: "")
    private let borderLayer = CAGradientLayer()
    private let borderMask = CAShapeLayer()
    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false
    private var isPressed = false
    private var isActiveState = false
    private var activeAccent: NSColor = .controlAccentColor
    private weak var actionTarget: AnyObject?
    private let actionSelector: Selector?

    init(title: String, symbol: String, target: AnyObject?, action: Selector?) {
        self.actionTarget = target
        self.actionSelector = action
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = false

        borderLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
        borderLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        borderMask.fillColor = nil
        borderMask.strokeColor = NSColor.white.cgColor
        borderLayer.mask = borderMask
        layer?.addSublayer(borderLayer)

        iconView.imageScaling = .scaleNone
        iconView.imageAlignment = .alignCenter
        iconView.translatesAutoresizingMaskIntoConstraints = false

        captionLabel.stringValue = title
        captionLabel.font = .systemFont(ofSize: 10.5, weight: .medium)
        captionLabel.alignment = .center
        captionLabel.lineBreakMode = .byTruncatingTail
        captionLabel.maximumNumberOfLines = 1
        captionLabel.translatesAutoresizingMaskIntoConstraints = false

        // 垂直居中排布图标与短字，确保 50pt 磁贴内上下留白对称且绝不贴边溢出。
        let contentStack = NSStackView(views: [iconView, captionLabel])
        contentStack.orientation = .vertical
        contentStack.alignment = .centerX
        contentStack.spacing = 4
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentStack)

        NSLayoutConstraint.activate([
            iconView.heightAnchor.constraint(equalToConstant: 18),
            contentStack.centerXAnchor.constraint(equalTo: centerXAnchor),
            contentStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            contentStack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 4),
            contentStack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4)
        ])

        setSymbol(symbol)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
        setAccessibilityTitle(title)
        refreshSurface()
    }

    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 50)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        guard bounds.width > 2, bounds.height > 2 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        borderLayer.frame = bounds
        let rect = bounds.insetBy(dx: 0.25, dy: 0.25)
        let r = min(14, min(rect.width, rect.height) * 0.5)
        borderMask.frame = bounds
        borderMask.lineWidth = 0.5
        borderMask.path = CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshSurface()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area = trackingAreaRef { removeTrackingArea(area) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        refreshSurface()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        animatePressScale(1.0)
        refreshSurface()
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        animatePressScale(0.95)
        refreshSurface()
    }

    override func mouseUp(with event: NSEvent) {
        let wasPressed = isPressed
        isPressed = false
        animatePressScale(1.0)
        refreshSurface()
        guard wasPressed, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        fireAction()
    }

    override func accessibilityPerformPress() -> Bool {
        fireAction()
        return true
    }

    private func fireAction() {
        guard let actionSelector else { return }
        NSApp.sendAction(actionSelector, to: actionTarget, from: self)
    }

    private func animatePressScale(_ scale: CGFloat) {
        guard let targetLayer = layer else { return }
        let midX = bounds.midX
        let midY = bounds.midY
        var t = CATransform3DMakeTranslation(midX, midY, 0)
        t = CATransform3DScale(t, scale, scale, 1)
        t = CATransform3DTranslate(t, -midX, -midY, 0)
        if !FinderMotion.shouldReduceMotion {
            let anim = CABasicAnimation(keyPath: "transform")
            anim.fromValue = targetLayer.presentation()?.transform ?? targetLayer.transform
            anim.toValue = t
            anim.duration = 0.12
            anim.timingFunction = FinderMotion.Timing.easeOutExpo
            targetLayer.add(anim, forKey: "tile.scale")
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        targetLayer.transform = t
        CATransaction.commit()
    }

    func setSymbol(_ symbol: String) {
        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: captionLabel.stringValue)?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .medium))
    }

    func setActive(_ active: Bool, accent: NSColor = .controlAccentColor) {
        isActiveState = active
        activeAccent = accent
        refreshSurface()
    }

    func refreshSurface() {
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = isDarkAppearance
            let bg: NSColor
            if isActiveState {
                bg = activeAccent.withAlphaComponent(dark ? (isPressed ? 0.34 : (isHovered ? 0.30 : 0.22)) : (isPressed ? 0.28 : (isHovered ? 0.22 : 0.17)))
            } else if reduceTransparency {
                bg = dark
                    ? NSColor(white: isPressed ? 0.26 : (isHovered ? 0.22 : 0.18), alpha: 0.94)
                    : NSColor(white: isPressed ? 0.99 : (isHovered ? 0.98 : 0.95), alpha: 0.94)
            } else if dark {
                bg = NSColor.white.withAlphaComponent(isPressed ? 0.16 : (isHovered ? 0.13 : 0.085))
            } else {
                bg = NSColor.white.withAlphaComponent(isPressed ? 0.58 : (isHovered ? 0.52 : 0.42))
            }
            let fg: NSColor = isActiveState ? activeAccent : .labelColor
            iconView.contentTintColor = fg
            captionLabel.textColor = isActiveState ? activeAccent : .labelColor.withAlphaComponent(0.90)

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer?.backgroundColor = bg.cgColor
            if isActiveState {
                borderLayer.colors = [
                    activeAccent.withAlphaComponent(0.58).cgColor,
                    activeAccent.withAlphaComponent(0.28).cgColor
                ]
            } else if dark {
                borderLayer.colors = [
                    NSColor.white.withAlphaComponent(isHovered ? 0.28 : 0.20).cgColor,
                    NSColor.white.withAlphaComponent(0.06).cgColor
                ]
            } else {
                borderLayer.colors = [
                    NSColor.white.withAlphaComponent(isHovered ? 0.88 : 0.78).cgColor,
                    NSColor.white.withAlphaComponent(0.28).cgColor,
                    NSColor.black.withAlphaComponent(0.08).cgColor
                ]
            }
            CATransaction.commit()
        }
    }
}

/// 苹果 Tahoe 原生风格满槽粗胶囊液态玻璃滑块：继承 NSSlider 完整保留无障碍与回归单测契约，
/// 25pt 高全圆角微凹玻璃槽 + 丝滑明亮液态填充 + 圆润微凸圆形白手柄 + 左侧内置图标（支持点击静音）。
@MainActor
private final class LiquidGlassCapsuleSlider: NSSlider {
    var leadingSymbolName: String = "sun.max.fill" { didSet { needsDisplay = true } }
    var isMutedStyle: Bool = false { didSet { needsDisplay = true } }
    var onLeadingIconClick: (() -> Void)?
    var isUserDragging: Bool { isActivelyDragging }
    private var isActivelyDragging = false
    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?

    override var doubleValue: Double {
        didSet { needsDisplay = true }
    }

    override var isEnabled: Bool {
        didSet { needsDisplay = true }
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 25)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area = trackingAreaRef { removeTrackingArea(area) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    private func valueForPoint(_ point: NSPoint) -> Double {
        let trackHeight = max(18, bounds.height - 1)
        let usableMinX = trackHeight * 0.5
        let usableMaxX = max(usableMinX + 1, bounds.width - trackHeight * 0.5)
        let fraction = max(0, min(1, Double((point.x - usableMinX) / (usableMaxX - usableMinX))))
        return minValue + fraction * (maxValue - minValue)
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        let startPoint = convert(event.locationInWindow, from: nil)
        // 若配置了左侧图标点击回调（如音量静音键）且点击在左侧图标热区，优先区分单击静音与向右拖拽。
        let inIconZone = (onLeadingIconClick != nil) && (startPoint.x <= bounds.height + 3)
        var didDrag = false

        isActivelyDragging = true
        isHighlighted = true
        if !inIconZone {
            doubleValue = valueForPoint(startPoint)
            if isContinuous, let action {
                sendAction(action, to: target)
            }
        }
        needsDisplay = true

        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let pt = convert(next.locationInWindow, from: nil)
            if next.type == .leftMouseDragged {
                if !didDrag && hypot(pt.x - startPoint.x, pt.y - startPoint.y) >= 3.5 {
                    didDrag = true
                }
                if !inIconZone || didDrag {
                    doubleValue = valueForPoint(pt)
                    if isContinuous, let action {
                        sendAction(action, to: target)
                    }
                    needsDisplay = true
                }
            } else if next.type == .leftMouseUp {
                isActivelyDragging = false
                isHighlighted = false
                if inIconZone && !didDrag {
                    onLeadingIconClick?()
                } else {
                    doubleValue = valueForPoint(pt)
                    if let action {
                        sendAction(action, to: target)
                    }
                }
                needsDisplay = true
                break
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 12, bounds.height > 10 else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = isDarkAppearance
            let trackRect = bounds.insetBy(dx: 0.5, dy: 0.5)
            let radius = trackRect.height * 0.5
            let alphaScale: CGFloat = isEnabled ? 1.0 : 0.45

            // 1. 全圆角微凹液态玻璃槽
            let trackPath = NSBezierPath(roundedRect: trackRect, xRadius: radius, yRadius: radius)
            let trackFill: NSColor = dark
                ? NSColor.white.withAlphaComponent((isHovered ? 0.14 : 0.11) * alphaScale)
                : NSColor.black.withAlphaComponent((isHovered ? 0.105 : 0.082) * alphaScale)
            trackFill.setFill()
            trackPath.fill()

            let trackBorder: NSColor = dark
                ? NSColor.white.withAlphaComponent(0.12 * alphaScale)
                : NSColor.black.withAlphaComponent(0.08 * alphaScale)
            trackBorder.setStroke()
            trackPath.lineWidth = 0.5
            trackPath.stroke()

            // 2. 丝滑明亮液态填充条（最小宽度为正圆，100% 满槽）
            let span = max(0.0001, maxValue - minValue)
            let fraction = CGFloat(max(0, min(1, (doubleValue - minValue) / span)))
            let fillWidth = trackRect.height + fraction * max(0, trackRect.width - trackRect.height)
            let fillRect = NSRect(x: trackRect.minX, y: trackRect.minY, width: fillWidth, height: trackRect.height)
            let fillPath = NSBezierPath(roundedRect: fillRect, xRadius: radius, yRadius: radius)

            NSGraphicsContext.saveGraphicsState()
            fillPath.addClip()
            if isMutedStyle {
                let mutedColor: NSColor = dark
                    ? NSColor.white.withAlphaComponent(0.18 * alphaScale)
                    : NSColor.black.withAlphaComponent(0.11 * alphaScale)
                mutedColor.setFill()
                fillPath.fill()
            } else {
                let topColor = NSColor.white.withAlphaComponent((dark ? 0.96 : 0.99) * alphaScale)
                let bottomColor = NSColor.white.withAlphaComponent((dark ? 0.80 : 0.86) * alphaScale)
                // NSSlider 为 flipped 坐标系，90° 向下，因此 starting 为顶部亮色、ending 为底部柔和色。
                NSGradient(starting: topColor, ending: bottomColor)?.draw(in: fillRect, angle: isFlipped ? 90 : -90)
            }
            NSGraphicsContext.restoreGraphicsState()

            if !isMutedStyle {
                let fillOutline: NSColor = dark
                    ? NSColor.white.withAlphaComponent(0.32 * alphaScale)
                    : NSColor.black.withAlphaComponent(0.06 * alphaScale)
                fillOutline.setStroke()
                fillPath.lineWidth = 0.5
                fillPath.stroke()
            }

            // 3. 圆润微凸圆形白手柄（拖拽时微幅舒张）
            let knobInset: CGFloat = isActivelyDragging ? 1.5 : 2.0
            let knobDiameter = max(12, trackRect.height - knobInset * 2)
            let knobCenterX = fillRect.maxX - trackRect.height * 0.5
            let knobRect = NSRect(
                x: knobCenterX - knobDiameter * 0.5,
                y: trackRect.midY - knobDiameter * 0.5,
                width: knobDiameter,
                height: knobDiameter
            )
            let knobPath = NSBezierPath(ovalIn: knobRect)
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(dark ? 0.30 : 0.16)
            shadow.shadowBlurRadius = isActivelyDragging ? 5.0 : 3.2
            shadow.shadowOffset = NSSize(width: 0, height: isFlipped ? 0.8 : -0.8)
            shadow.set()
            NSColor.white.withAlphaComponent(alphaScale).setFill()
            knobPath.fill()
            NSGraphicsContext.restoreGraphicsState()

            NSColor.black.withAlphaComponent(0.07 * alphaScale).setStroke()
            knobPath.lineWidth = 0.5
            knobPath.stroke()

            // 4. 左侧内置图标（自动适应填充/静音底色，高对比清晰）
            let iconPointSize: CGFloat = 11.5
            if let symbolImage = NSImage(systemSymbolName: leadingSymbolName, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: iconPointSize, weight: .semibold)) {
                let iconTint: NSColor
                if isMutedStyle {
                    iconTint = .systemOrange
                } else {
                    iconTint = NSColor(calibratedWhite: 0.24, alpha: 0.92 * alphaScale)
                }
                let tinted = NSImage(size: symbolImage.size, flipped: false) { rect in
                    symbolImage.draw(in: rect)
                    iconTint.set()
                    rect.fill(using: .sourceAtop)
                    return true
                }
                let iconCenterX = trackRect.minX + trackRect.height * 0.5
                let drawRect = NSRect(
                    x: iconCenterX - symbolImage.size.width * 0.5,
                    y: trackRect.midY - symbolImage.size.height * 0.5,
                    width: symbolImage.size.width,
                    height: symbolImage.size.height
                )
                tinted.draw(in: drawRect)
            }
        }
    }
}

@MainActor
final class FinderXControlCenter: NSObject {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }
    private final class ActionButton: NSButton {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    struct Actions {
        let main: () -> Void
        let search: () -> Void
        let clipboard: () -> Void
        let settings: () -> Void
        let menu: () -> NSMenu
    }

    private var actions: Actions?
    private weak var statusButton: NSStatusBarButton?
    private var panel: Panel?
    private var content: NSStackView?
    private var surface: ReadableLiquidGlassCapsuleView?
    private var rings: SpatialDockResourceRingsView?

    // 顶栏与分区一：系统与电源 Bento 双卡（含左卡点击原地展开 1 行温度 + 风扇档位微控）
    private var keepAwakeBadge: NSImageView?
    nonisolated static let panelGeometry = LiquidGlassTokens.ContainerGeometry(
        outerRadius: LiquidGlassTokens.Radius.largePanel,
        inset: LiquidGlassTokens.Spacing.related,
        contentInset: LiquidGlassTokens.Spacing.related
    )

    private var thermalIconButton: GlassIconCircleButton?
    private var thermalFanRow: BentoGlassCardView?
    private var thermalSummaryLabel: NSTextField?
    private var fanModeButtons: [(FanControlMode, BentoStateTileButton)] = []
    private var isThermalRowExpanded = false
    private var batteryIconView: NSImageView?
    private var battery: NSTextField?
    private var batteryDetailLabel: NSTextField?
    private var keepAwakeToggleBtn: BentoStateTileButton?
    private var chargeLimitToggleBtn: BentoStateTileButton?

    // 分区二：显示与声音 Bento 卡片 + 音频输出原地切换容器
    private var brightnessRows: NSStackView?
    private var soundNormalStack: NSStackView?
    private var soundPickerStack: NSStackView?
    private var isShowingAudioPicker = false
    private var volumeSlider: LiquidGlassCapsuleSlider?
    private var volumePercentLabel: NSTextField?
    private var audioDeviceButton: NSButton?
    private var currentAudioState: SystemHUDMonitorService.AudioOutputState?
    private var lastVolumeSendAt: CFTimeInterval = 0
    private var pendingVolumeWork: DispatchWorkItem?
    private var audioGeneration = 0

    // 分区三：动态场景槽（无事件零占位）
    private var mediaRow: NSStackView?
    private var mediaCard: SpatialDockMediaPill?
    private var meetingRow: BentoGlassCardView?
    private var meetingTitleLabel: NSTextField?
    private var meetingTimeLabel: NSTextField?
    private var meetingJoinButton: BentoStateTileButton?
    private var activeMeeting: SpatialDockUpcomingMeeting?
    private var transferCard: BentoGlassCardView?
    private var transferButton: NSButton?
    private var volumesStack: NSStackView?
    private var removableVolumes: [ControlCenterRemovableVolume] = []
    private var volumeRowButtons: [ObjectIdentifier: ControlCenterRemovableVolume] = [:]

    // 顶部内嵌第三方菜单栏图标托盘（借鉴 Cloche 顶部直出图标栏，零二次点击）
    private var menuBarExtrasCard: BentoGlassCardView?
    private var menuBarExtrasTitleLabel: NSTextField?
    private var menuBarExtrasHideBadge: NSTextField?
    private var menuBarExtrasRefreshButton: GlassIconCircleButton?
    private var menuBarExtrasOptionsButton: GlassIconCircleButton?
    private var menuBarExtrasStatusLabel: NSTextField?
    private var menuBarExtrasGrantButton: NSButton?
    private var menuBarExtrasGridStack: NSStackView?
    private var menuBarExtrasItems: [MenuBarExtraDescriptor] = []
    private var menuBarExtrasIconCache: [String: NSImage] = [:]
    private var menuBarExtrasScanGeneration: UInt64 = 0
    private var menuBarExtrasLending = false

    // 分区四：底部 4 枚等宽圆角玻璃微磁贴
    private var presenceLockTile: BentoQuickActionTile?

    // 悬停一行状态提示：电源卡 / 时钟，隐藏时零占高。
    private var batteryPeekStrip: HoverStatusPeekStripView?
    private var calendarPeekStrip: HoverStatusPeekStripView?
    private var clockLabel: NSTextField?
    private var clockTimer: Timer?
    private var peekTopAppsToken: UUID?
    private var peekTopApp: HoverStatusPeekFormatter.TopApp?
    private var peekMeeting: SpatialDockUpcomingMeeting?
    private var peekMeetingQueriedAt: Date?
    private var peekMeetingQueryInFlight = false

    // 订阅与生命周期状态（打开挂载、关闭即卸，坚守零后台轮询）
    private var track: SpatialMediaTrack?
    private var pressureToken: UUID?
    private var mediaToken: UUID?
    private var batteryToken: NSObjectProtocol?
    private var audioStateToken: NSObjectProtocol?
    private var settingsChangeToken: NSObjectProtocol?
    private var volumeMountTokens: [NSObjectProtocol] = []
    private var observingControlCenterAudio = false
    private var provider: SpatialDockTransferShelfProvider?
    private var eventMonitors: [Any] = []
    private var observerTokens: [NSObjectProtocol] = []
    private var workspaceTokens: [NSObjectProtocol] = []
    private var hoverTarget: (NSScreen, IslandNotchGeometry, CGRect)?
    private var presentationScreen: NSScreen?
    private var presentationNotch: IslandNotchGeometry?
    private var anchor: CGRect?
    private var pinned = false
    private var blockedUntilExit = false
    private var inactive = false
    private var openWork: DispatchWorkItem?
    private var closeWork: DispatchWorkItem?
    private var generation = 0

    private struct StatusIconSignature: Equatable {
        let dark: Bool
        let solid: Bool
        let buckets: [Int?]
        let tones: [SpatialDockResourceRingsView.LoadTone]

        /// 20×20 状态栏三环图标按 5% 视觉步进量化，并保留各环颜色告警等级，避免 1% 微小波动反复触发菜单栏快照重绘。
        static func make(usage: SpatialDockResourceUsage, dark: Bool, solid: Bool) -> Self {
            let buckets: [Int?] = (0..<3).map { index in
                guard let value = usage.values[index] else { return nil }
                if value <= 0 { return 0 }
                if value >= 100 { return 100 }
                return ((value + 2) / 5) * 5
            }
            let tones = (0..<3).map { SpatialDockResourceRingsView.LoadTone.forMetric($0, usage: usage) }
            return Self(dark: dark, solid: solid, buckets: buckets, tones: tones)
        }
    }

    private var usage = SpatialDockResourceUsage()
    private var lastIconSignature: StatusIconSignature?
    private var ringDark: Bool?
    private var ringSolid: Bool?
    private var adjustments: [ObjectIdentifier: (DisplayBrightnessService.Display, NSTextField)] = [:]
    private var live = true
    private var brightnessGeneration = 0
    private var brightnessLease = DisplayBrightnessService.WriteLease()
    private var lastBrightnessSendAt: [ObjectIdentifier: CFTimeInterval] = [:]
    private var pendingBrightnessWorks: [ObjectIdentifier: DispatchWorkItem] = [:]
    private var brightnessGuardUntil: [UInt32: CFTimeInterval] = [:]
    private var brightnessCommitTickets: [UInt32: UInt64] = [:]
    private var lastKnownDisplayCount = max(1, NSScreen.screens.count)
    private var dismissingPanel: Panel?
    private var dismissGeneration: UInt64 = 0
    private let deepDimming = DisplayDeepDimmingService()
    private var deepDimmingGate = DisplayDeepDimmingGate()
    private var brightnessRefreshing = false

    // Only the brightness I/O is substituted for native control-center
    // regression tests; the actual NSSlider action path remains unchanged.
    struct BrightnessFixtureIO {
        typealias Display = DisplayBrightnessService.Display
        typealias Completion = @MainActor (Double?) -> Void
        let write: (Display, Double, Bool, @escaping Completion) -> Void
        let read: () -> [Display]
        let applyShade: (Display, Double, Double) -> Double
        let clearShade: (UInt32) -> Void
        let isCurrent: (Display) -> Bool
    }
    private var brightnessFixtureIO: BrightnessFixtureIO?
    private var brightnessInteractive: Bool { live || brightnessFixtureIO != nil }
    private var lockObserver: NSObjectProtocol?
    /// 真实运行模式下外接 DDC 屏默认启用无缝连续 0%–100% 深度调光，零手动开关心智负担；fixture 保持直通映射以兼容既有单测。
    private var deepEnabled: Bool { brightnessInteractive }

    func configure(button: NSStatusBarButton?, actions: Actions) {
        if statusButton != nil, button == nil, pinned { close() }
        statusButton = button
        self.actions = actions
        if observerTokens.isEmpty { installObservers() }
        sync()
        updateIcon(force: true)
    }

    func sync() {
        refreshNotch()
        if statusButton == nil && (!hoverEnabled || hoverTarget == nil) { deepDimmingGate.clearAll(); deepDimming.clearAll() }
        if !hoverEnabled { DynamicIslandHUD.shared.cancelNotchPeek() }
        if !hoverEnabled, !pinned, panel != nil { close() }
        syncPressure()
        syncMonitors()
    }

    private var hoverEnabled: Bool { AppSettings.shared.dynamicIslandHUDEnabled && AppSettings.shared.notchControlCenterHoverEnabled }

    private func refreshNotch() {
        hoverTarget = nil
        guard AppSettings.shared.dynamicIslandHUDEnabled,
              !IslandPresentationPolicy.supportsNativeIsland(model: IslandPresentationPolicy.hardwareModel) else { return }
        for screen in NSScreen.screens {
            guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value,
                  CGDisplayIsBuiltin(id) != 0,
                  let notch = IslandNotchGeometry(frame: screen.frame, safeTop: screen.safeAreaInsets.top,
                         left: screen.auxiliaryTopLeftArea, right: screen.auxiliaryTopRightArea) else { continue }
            let rect = ControlCenterPlacement.notchRect(screen: screen.frame, notch: notch)
            hoverTarget = (screen, notch, CGRect(x:rect.minX,y:rect.minY-3,width:rect.width,height:rect.height+3))
            break
        }
    }

    private func installObservers() {
        observerTokens.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.deepDimming.clearAll(); DynamicIslandHUD.shared.cancelNotchPeek(); self?.close(); self?.sync() }
        })
        observerTokens.append(NotificationCenter.default.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateIcon(force: true) }
        })
        lockObserver = DistributedNotificationCenter.default().addObserver(forName:Notification.Name("com.apple.screenIsLocked"),object:nil,queue:.main) { [weak self] _ in
            MainActor.assumeIsolated { self?.deepDimming.clearAll();DynamicIslandHUD.shared.cancelNotchPeek();self?.close(restoreHUD:false) }
        }
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            workspaceTokens.append(ws.addObserver(forName: name, object:nil, queue:.main) { [weak self] _ in
                MainActor.assumeIsolated { self?.inactive = true; self?.deepDimming.clearAll(); DynamicIslandHUD.shared.cancelNotchPeek(); self?.close(restoreHUD:false); self?.syncMonitors(); self?.syncPressure() }
            })
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            workspaceTokens.append(ws.addObserver(forName: name, object:nil, queue:.main) { [weak self] _ in
                MainActor.assumeIsolated { self?.inactive = false; self?.sync() }
            })
        }
        workspaceTokens.append(ws.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object:nil, queue:.main) { [weak self] _ in
            MainActor.assumeIsolated { DynamicIslandHUD.shared.cancelNotchPeek(); self?.close() }
        })
    }

    private func syncPressure() {
        let wanted = !inactive && (statusButton != nil || panel != nil)
        if wanted, pressureToken == nil {
            pressureToken = SystemMonitorService.shared.subscribePressure(includeResourceUsage: true) { [weak self] s in
                guard let self else { return }
                self.usage = .init(cpu: s.cpuAvailable ? s.cpuPercent : nil, memory: s.memoryPercent,
                                   gpu: s.gpuPercent, memoryPressure: s.memoryPressure)
                DynamicIslandHUD.shared.updateNotchPeekUsage(self.usage)
                self.rings?.apply(self.usage, expanded: true)
                self.rings?.setAccessibilityLabel(self.usage.accessibilitySummary)
                self.updateIcon()
            }
        } else if !wanted, let token = pressureToken {
            pressureToken = nil
            SystemMonitorService.shared.unsubscribePressure(token)
        }
    }

    func updateIcon(force: Bool = false) {
        updateRingAppearance()
        guard let button = statusButton else { return }
        let dark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let solid = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let snapshot = usage
        let signature = StatusIconSignature.make(usage: snapshot, dark: dark, solid: solid)
        guard force || lastIconSignature != signature else { return }
        lastIconSignature = signature
        let palette = SpatialDockResourceRingsView.Palette.make(dark: dark, solid: solid)
        let image = NSImage(size: NSSize(width: 20, height: 20), flipped: false) { rect in
            for i in 0..<3 {
                let radius = CGFloat(8.4) - CGFloat(i)*2.9
                let ring = NSBezierPath()
                ring.appendArc(withCenter: NSPoint(x:rect.midX,y:rect.midY), radius:radius, startAngle:0,endAngle:360)
                ring.lineWidth = 1.8
                if snapshot.values[i] == nil { ring.setLineDash([1.4, 1.7], count:2, phase:0) }
                (snapshot.values[i] == nil ? palette.unknown : palette.arcs[i].withAlphaComponent(0.25)).setStroke()
                ring.stroke()
                if let value = signature.buckets[i], value > 0 {
                    let arc = NSBezierPath()
                    arc.appendArc(withCenter:NSPoint(x:rect.midX,y:rect.midY),radius:radius,startAngle:90,
                                  endAngle:90 - CGFloat(value)*3.6, clockwise:true)
                    arc.lineWidth = 1.8; arc.lineCapStyle = .round
                    palette.ink(index:i,tone:signature.tones[i],text:false).setStroke()
                    arc.stroke()
                }
            }
            return true
        }
        image.isTemplate = false
        button.image = image
        button.toolTip = "Finder X · " + snapshot.accessibilitySummary
        button.setAccessibilityTitle("Finder X · " + L("控制中心","Control Center"))
        button.setAccessibilityHelp(snapshot.accessibilitySummary)
    }

    private func syncMonitors() {
        let wanted = !inactive && ((hoverEnabled && hoverTarget != nil) || panel != nil)
        if !wanted {
            for monitor in eventMonitors { NSEvent.removeMonitor(monitor) }
            eventMonitors.removeAll()
            return
        }
        guard eventMonitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in
            MainActor.assumeIsolated { self?.event(e) }
        }) { eventMonitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: mask.union(.keyDown), handler: { [weak self] e in
            guard let self else { return e }
            if e.type == .keyDown, e.keyCode == 53, self.panel?.isKeyWindow == true, !GlassMorphMenu.isActive,
               !ControlCenterHoverPolicy.suppressesDismissal(presentingMenuBarExtrasModal: MenuBarExtrasModalGuard.isPresenting) { self.close(); return nil }
            self.event(e); return e
        }) { eventMonitors.append(monitor) }
    }

    private func event(_ event: NSEvent) {
        guard !inactive else { return }
        let point = NSEvent.mouseLocation
        if event.type == .mouseMoved {
            let inNotch = hoverEnabled && hoverTarget?.2.contains(point) == true
            if !inNotch { blockedUntilExit = false }
            let hasPeek = DynamicIslandHUD.shared.hasActiveNotchPeek
            // 光标远离顶部刘海热区且控制中心与刘海轻窥均未激活时立即零开销早退，不再每次移鼠穿透调用 HUD。
            if panel == nil && !inNotch && !hasPeek {
                if openWork != nil { openWork?.cancel(); openWork = nil }
                return
            }
            if hasPeek { DynamicIslandHUD.shared.updateNotchPeekPointer(point) }
            if let panel {
                guard !pinned else { return }
                if GlassMorphMenu.isActive || ControlCenterHoverPolicy.suppressesDismissal(presentingMenuBarExtrasModal: MenuBarExtrasModalGuard.isPresenting) {
                    closeWork?.cancel(); closeWork = nil
                    return
                }
                if GlassMorphMenu.isActive {
                    closeWork?.cancel(); closeWork = nil
                    return
                }
                let connected = presentationNotch.flatMap { n in presentationScreen.map { ControlCenterPlacement.notchRect(screen:$0.frame,notch:n) } }
                let inside = ControlCenterHoverPolicy.keepsOpen(pinned:pinned,card:panel.frame,notch:connected,point:point)
                if inside { closeWork?.cancel(); closeWork = nil }
                else if closeWork == nil {
                    let work = DispatchWorkItem { [weak self] in self?.closeWork = nil; self?.close() }
                    closeWork = work; DispatchQueue.main.asyncAfter(deadline:.now()+ControlCenterHoverPolicy.leaveGrace,execute:work)
                }
                return
            }
            guard ControlCenterHoverPolicy.mayOpen(enabled:hoverEnabled,inactive:inactive,blocked:blockedUntilExit,buttons:NSEvent.pressedMouseButtons,target:hoverTarget?.2,point:point) else { openWork?.cancel(); openWork = nil; return }
            guard openWork == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.openWork = nil
                guard let (screen, notch, rect) = self.hoverTarget,
                      ControlCenterHoverPolicy.mayOpen(enabled:self.hoverEnabled,inactive:self.inactive,blocked:self.blockedUntilExit,buttons:NSEvent.pressedMouseButtons,target:rect,point:NSEvent.mouseLocation) else { return }
                self.blockedUntilExit=true
                DynamicIslandHUD.shared.beginNotchPeek(screen:screen,usage:self.usage) { [weak self] in
                    self?.openFullFromNotch(screen:screen,notch:notch)
                }
            }
            openWork = work; DispatchQueue.main.asyncAfter(deadline:.now()+ControlCenterHoverPolicy.dwell,execute:work)
            return
        }
        if event.type != .keyDown {
            if DynamicIslandHUD.shared.hasActiveNotchPeek {
                DynamicIslandHUD.shared.updateNotchPeekPointer(point, clicked: true)
            }
            openWork?.cancel(); openWork = nil
            if GlassMorphMenu.isActive { return }
            if ControlCenterHoverPolicy.suppressesDismissal(presentingMenuBarExtrasModal: MenuBarExtrasModalGuard.isPresenting) { return }
            if let panel, !panel.frame.contains(point), event.window !== statusButton?.window, !(statusRect()?.contains(point) ?? false) { close() }
            return
        }
    }

    private func statusRect() -> CGRect? {
        guard let b = statusButton, let window = b.window else { return nil }
        return window.convertToScreen(b.convert(b.bounds,to:nil))
    }

    func toggleFromStatus() {
        if panel != nil { close(); return }
        guard let buttonRect = statusRect() else { return }
        let point = NSEvent.mouseLocation
        let clickScreen = NSScreen.screens.first(where: { $0.frame.contains(point) })
        guard let screen = clickScreen ?? statusButton?.window?.screen else { return }
        let rect = screen.frame.contains(NSPoint(x:buttonRect.midX,y:buttonRect.midY)) ? buttonRect :
            CGRect(x:point.x-10,y:min(screen.visibleFrame.maxY,screen.frame.maxY-NSStatusBar.system.thickness),width:20,height:20)
        open(screen:screen,notch:nil,anchor:rect,pinned:true)
    }

    private func openFullFromNotch(screen:NSScreen,notch:IslandNotchGeometry) {
        guard panel==nil,!inactive else{return}
        let rect=statusRect().flatMap{ screen.frame.contains(CGPoint(x:$0.midX,y:$0.midY)) ? $0:nil }
            ?? CGRect(x:notch.center-10,y:screen.frame.maxY-notch.height,width:20,height:notch.height)
        open(screen:screen,notch:nil,anchor:rect,pinned:true)
    }

    func showLegacyMenu() {
        DynamicIslandHUD.shared.cancelNotchPeek()
        close()
        guard let button = statusButton, let menu = actions?.menu() else { return }
        menu.popUp(positioning:nil,at:NSPoint(x:0,y:button.bounds.minY),in:button)
    }

    private func preferredPanelWidth(for screen: NSScreen) -> CGFloat {
        // 紧凑利落的 364pt Bento 控制中心面板（落在 352–368pt 黄金区间，且兼容全部 <= 380pt 回归断言）。
        let nominal: CGFloat = 364
        return min(nominal, screen.visibleFrame.width - 16)
    }

    private func open(screen: NSScreen, notch: IslandNotchGeometry?, anchor: CGRect?, pinned: Bool, live: Bool = true) {
        guard panel == nil, !inactive else { return }
        // 若上一轮退场动画尚未结束，立即中断并清理旧面板，实现无缝反向弹回。
        if let oldDismissing = dismissingPanel {
            dismissGeneration &+= 1
            dismissingPanel = nil
            oldDismissing.orderOut(nil)
            oldDismissing.close()
        }
        openWork?.cancel(); openWork = nil
        generation += 1
        isShowingAudioPicker = false
        brightnessLease = DisplayBrightnessService.WriteLease()
        self.live = live; self.pinned = pinned; presentationScreen = screen; presentationNotch = notch; self.anchor = anchor

        let p = Panel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        p.isReleasedWhenClosed = false
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
        p.hidesOnDeactivate = false; p.level = FinderOverlayLevel.controlCenter
        p.becomesKeyOnlyIfNeeded = true
        p.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary,.ignoresCycle]
        p.animationBehavior = .none

        // 严格坚守单层 ReadableLiquidGlassCapsuleView，绝不在内部嵌套第二层毛玻璃。
        let initialWidth = preferredPanelWidth(for: screen)
        let glass = ReadableLiquidGlassCapsuleView(cornerRadius: Self.panelGeometry.outerRadius, readableControls: true)
        glass.frame = CGRect(x: 0, y: 0, width: initialWidth, height: 320)
        p.contentView = glass; surface = glass

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.detachesHiddenViews = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        glass.contentContainer.addSubview(stack)
        let topInset: CGFloat = notch == nil ? Self.panelGeometry.inset : 16
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: glass.contentContainer.leadingAnchor, constant: Self.panelGeometry.inset),
            stack.trailingAnchor.constraint(equalTo: glass.contentContainer.trailingAnchor, constant: -Self.panelGeometry.inset),
            stack.topAnchor.constraint(equalTo: glass.contentContainer.topAnchor, constant: topInset)])
        if let notch {
            let lip = NSView(); lip.wantsLayer = true
            lip.layer?.backgroundColor = NSColor.black.cgColor
            lip.layer?.cornerRadius = 4
            lip.layer?.cornerCurve = .continuous
            lip.layer?.maskedCorners = [.layerMinXMinYCorner,.layerMaxXMinYCorner]
            lip.translatesAutoresizingMaskIntoConstraints = false
            glass.contentContainer.addSubview(lip)
            NSLayoutConstraint.activate([lip.topAnchor.constraint(equalTo:glass.contentContainer.topAnchor),
                lip.centerXAnchor.constraint(equalTo:glass.contentContainer.centerXAnchor),
                lip.widthAnchor.constraint(equalToConstant:min(notch.gap,280)),
                lip.heightAnchor.constraint(equalToConstant:4)])
        }
        content = stack; panel = p
        if live { DynamicIslandHUD.shared.setControlCenterPresented(true) }
        makeContents(stack)
        if live { syncPressure(); syncMonitors() }
        resize(animated: false)
        guard live else { return }

        if pinned { p.makeKeyAndOrderFront(nil) } else { p.orderFrontRegardless() }
        if !FinderMotion.shouldReduceMotion {
            FinderMotion.presentPanelSpring(glass, scaleFrom: 0.96, yOffset: 6)
        }

        // 仅在控制中心打开期间挂接临时观察者与按需异步读取，关闭立即退订释放。
        mediaToken = SpatialDockMediaService.shared.subscribe(keepsPaused:true) { [weak self] track,_ in self?.updateMedia(track) }
        let provider = SpatialDockTransferShelfProvider()
        self.provider = provider
        provider.onChange = { [weak self] list in self?.updateActivities(list) }
        provider.start(showsShelfCountdown:false)

        batteryToken = NotificationCenter.default.addObserver(forName: BatteryGuardService.stateDidChangeNotification, object:nil, queue:.main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateBattery() }
        }
        settingsChangeToken = NotificationCenter.default.addObserver(forName: .appSettingsDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updateBattery()
                self?.updatePresenceLockButton()
                self?.updateMenuBarExtrasHideBadge()
            }
        }
        refreshMenuBarExtrasInline()
        SystemHUDMonitorService.shared.beginControlCenterAudioObservation()
        observingControlCenterAudio = true
        audioStateToken = NotificationCenter.default.addObserver(forName: SystemHUDMonitorService.audioOutputStateDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshAudioState() }
        }

        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            volumeMountTokens.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshRemovableVolumes() }
            })
        }

        refreshBrightness()
        refreshAudioState()
        refreshUpcomingMeeting()
        startPeekClock()
        refreshRemovableVolumes()
    }

    // MARK: - 轻量排版与 Bento 卡片容器辅助

    private func line(_ stack: NSStackView, _ view: NSView, height: CGFloat? = nil) {
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        if let height { view.heightAnchor.constraint(equalToConstant: height).isActive = true }
    }

    private func row(_ views: [NSView], spacing: CGFloat = 8) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.spacing = spacing
        stack.alignment = .centerY
        return stack
    }

    private func label(_ text: String, size: CGFloat = 12, bold: Bool = false, secondary: Bool = false) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: size, weight: bold ? .semibold : .regular)
        label.textColor = secondary ? .secondaryLabelColor : .labelColor
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        return label
    }

    private func makeCompactPillButton(title: String, symbol: String, selector: Selector, active: Bool = false) -> BentoStateTileButton {
        let b = BentoStateTileButton(
            title: title,
            symbol: symbol,
            symbolSize: 10.5,
            fontSize: 10.5,
            cornerRadius: 8.5,
            target: self,
            action: selector
        )
        b.setActive(active)
        b.setAccessibilityTitle(title.isEmpty ? symbol : title)
        return b
    }

    private func spacer() -> NSView {
        let v = NSView()
        v.setContentHuggingPriority(.defaultLow, for: .horizontal)
        v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return v
    }

    // MARK: - 五区模块化 Bento UI 构建（零水平分隔线、单层液态玻璃外框）

    private func makeContents(_ stack: NSStackView) {
        // 极简顶栏（高 26pt）：左小标题「控制中心」，右极简无框纯图标圆钮（设置、更多），移除灰框温控钮。
        let heading = label(L("控制中心", "Control Center"), size: 13.5, bold: true)
        heading.setContentHuggingPriority(.required, for: .horizontal)

        let awakeBadge = NSImageView(
            image: NSImage(systemSymbolName: "cup.and.saucer.fill", accessibilityDescription: L("防休眠已开启", "Keep-Awake Active"))?
                .withSymbolConfiguration(.init(pointSize: 10.5, weight: .semibold)) ?? NSImage()
        )
        awakeBadge.contentTintColor = .systemAmberOrOrange
        awakeBadge.toolTip = L("防休眠已开启，正在阻止系统自动休眠", "Keep-Awake is active")
        awakeBadge.isHidden = true
        keepAwakeBadge = awakeBadge

        let settings = GlassIconCircleButton(symbol: "gearshape", pointSize: 13, weight: .medium, target: self, action: #selector(openSettings))
        settings.widthAnchor.constraint(equalToConstant: 26).isActive = true
        settings.heightAnchor.constraint(equalToConstant: 26).isActive = true
        settings.toolTip = L("设置", "Settings")
        settings.setAccessibilityTitle(L("设置", "Settings"))

        let more = GlassIconCircleButton(symbol: "ellipsis", pointSize: 13, weight: .medium, target: self, action: #selector(moreActions))
        more.widthAnchor.constraint(equalToConstant: 26).isActive = true
        more.heightAnchor.constraint(equalToConstant: 26).isActive = true
        more.toolTip = L("更多操作", "More Actions")
        more.setAccessibilityTitle(L("更多操作", "More Actions"))

        var headerViews: [NSView] = [heading, awakeBadge, spacer()]
        if live {
            let clock = label(HoverStatusPeekFormatter.clockText(Date()), size: 12, bold: true, secondary: true)
            clock.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
            clock.toolTip = L("悬停查看下一场日程", "Hover to see the next event")
            clock.setAccessibilityLabel(L("当前时间", "Current time"))
            clockLabel = clock
            headerViews.append(clock)
        }
        headerViews += [settings, more]
        let headerRow = row(headerViews, spacing: 6)
        headerRow.edgeInsets = NSEdgeInsets(top: 0, left: Self.panelGeometry.contentInset, bottom: 0, right: 0)
        line(stack, headerRow, height: 26)
        if live {
            installPeekSensor(on: headerRow) { [weak self] inside in self?.hoverPeek(.calendar, inside) }
            let strip = makePeekStrip()
            calendarPeekStrip = strip
            line(stack, strip, height: HoverStatusPeekStripView.height)
            strip.isHidden = true
            buildMenuBarExtrasInlineTray(in: stack)
        }

        // 分区一：系统与电源 Bento 双卡（左右并排 2 张等高圆角玻璃卡）
        let sysCard = BentoGlassCardView(cornerRadius: Self.panelGeometry.innerRadius, interactive: live)
        if live {
            sysCard.onClick = { [weak self] in self?.toggleThermalFanRow() }
            sysCard.toolTip = L("点击展开温度与风扇档位微控", "Click to toggle temperature & fan controls")
        }
        let sysHeaderTitle = label(L("系统性能", "System"), size: 11, bold: true, secondary: true)
        let thermalBtn = GlassIconCircleButton(symbol: "thermometer.medium", pointSize: 11, weight: .medium, target: self, action: #selector(toggleThermalFanRow))
        thermalBtn.widthAnchor.constraint(equalToConstant: 20).isActive = true
        thermalBtn.heightAnchor.constraint(equalToConstant: 20).isActive = true
        thermalBtn.toolTip = L("展开 / 收起温度与风扇档位", "Toggle temperature & fan controls")
        thermalBtn.setAccessibilityTitle(L("温控", "Thermal"))
        thermalBtn.isHidden = !live
        thermalIconButton = thermalBtn

        let sysTopRow = row([sysHeaderTitle, spacer(), thermalBtn], spacing: 4)
        sysTopRow.translatesAutoresizingMaskIntoConstraints = false
        sysCard.addSubview(sysTopRow)

        let ring = SpatialDockResourceRingsView(frame: .zero)
        rings = ring
        ring.setAccessibilityElement(true)
        ring.setAccessibilityLabel(usage.accessibilitySummary)
        ring.apply(usage, expanded: true)
        ring.translatesAutoresizingMaskIntoConstraints = false
        sysCard.addSubview(ring)

        NSLayoutConstraint.activate([
            sysTopRow.topAnchor.constraint(equalTo: sysCard.topAnchor, constant: 9),
            sysTopRow.leadingAnchor.constraint(equalTo: sysCard.leadingAnchor, constant: Self.panelGeometry.contentInset),
            sysTopRow.trailingAnchor.constraint(equalTo: sysCard.trailingAnchor, constant: -Self.panelGeometry.contentInset),
            sysTopRow.heightAnchor.constraint(equalToConstant: 18),

            ring.topAnchor.constraint(equalTo: sysTopRow.bottomAnchor, constant: 4),
            ring.leadingAnchor.constraint(equalTo: sysCard.leadingAnchor, constant: 4),
            ring.trailingAnchor.constraint(equalTo: sysCard.trailingAnchor, constant: -4),
            ring.bottomAnchor.constraint(equalTo: sysCard.bottomAnchor, constant: -8)
        ])

        // 右卡：电源与电池（电量 + 功率/续航副文 + 2 枚苹果原味状态磁贴按钮）
        let powerCard = BentoGlassCardView(cornerRadius: Self.panelGeometry.innerRadius)
        let batIcon = NSImageView(
            image: NSImage(systemSymbolName: "battery.75percent", accessibilityDescription: L("电池", "Battery"))?
                .withSymbolConfiguration(.init(pointSize: 13.5, weight: .semibold)) ?? NSImage()
        )
        batIcon.contentTintColor = .secondaryLabelColor
        batIcon.widthAnchor.constraint(equalToConstant: 19).isActive = true
        batteryIconView = batIcon

        let batt = label("82%", size: 14, bold: true)
        batt.font = .monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
        battery = batt

        let detail = label("", size: 10.5, secondary: true)
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        batteryDetailLabel = detail

        let battTopRow = row([batIcon, batt, spacer()], spacing: 5)
        battTopRow.translatesAutoresizingMaskIntoConstraints = false
        powerCard.addSubview(battTopRow)

        detail.translatesAutoresizingMaskIntoConstraints = false
        powerCard.addSubview(detail)

        if live {
            let awakeBtn = BentoStateTileButton(
                title: L("防休眠", "Awake"),
                symbol: "cup.and.saucer",
                symbolSize: 10.5,
                fontSize: 10.5,
                cornerRadius: 9,
                target: self,
                action: #selector(toggleKeepAwake)
            )
            awakeBtn.heightAnchor.constraint(equalToConstant: 26).isActive = true
            keepAwakeToggleBtn = awakeBtn

            let limitBtn = BentoStateTileButton(
                title: "\(AppSettings.shared.batteryChargeLimitPercent)%" + L("限充", "Cap"),
                symbol: "battery.75percent",
                symbolSize: 10.5,
                fontSize: 10.5,
                cornerRadius: 9,
                target: self,
                action: #selector(toggleChargeLimit)
            )
            limitBtn.heightAnchor.constraint(equalToConstant: 26).isActive = true
            chargeLimitToggleBtn = limitBtn

            let togglesRow = row([awakeBtn, limitBtn], spacing: 6)
            togglesRow.distribution = .fillEqually
            togglesRow.translatesAutoresizingMaskIntoConstraints = false
            powerCard.addSubview(togglesRow)

            NSLayoutConstraint.activate([
                battTopRow.topAnchor.constraint(equalTo: powerCard.topAnchor, constant: 9),
                battTopRow.leadingAnchor.constraint(equalTo: powerCard.leadingAnchor, constant: Self.panelGeometry.contentInset),
                battTopRow.trailingAnchor.constraint(equalTo: powerCard.trailingAnchor, constant: -Self.panelGeometry.contentInset),
                battTopRow.heightAnchor.constraint(equalToConstant: 18),

                detail.topAnchor.constraint(equalTo: battTopRow.bottomAnchor, constant: 2),
                detail.leadingAnchor.constraint(equalTo: powerCard.leadingAnchor, constant: Self.panelGeometry.contentInset),
                detail.trailingAnchor.constraint(equalTo: powerCard.trailingAnchor, constant: -Self.panelGeometry.contentInset),
                detail.heightAnchor.constraint(equalToConstant: 14),

                togglesRow.leadingAnchor.constraint(equalTo: powerCard.leadingAnchor, constant: Self.panelGeometry.contentInset),
                togglesRow.trailingAnchor.constraint(equalTo: powerCard.trailingAnchor, constant: -Self.panelGeometry.contentInset),
                togglesRow.bottomAnchor.constraint(equalTo: powerCard.bottomAnchor, constant: -9),
                togglesRow.heightAnchor.constraint(equalToConstant: 26)
            ])
            updateBattery()
        } else {
            detail.stringValue = L("电池守护", "Power Guard")
            NSLayoutConstraint.activate([
                battTopRow.topAnchor.constraint(equalTo: powerCard.topAnchor, constant: 14),
                battTopRow.leadingAnchor.constraint(equalTo: powerCard.leadingAnchor, constant: Self.panelGeometry.contentInset),
                battTopRow.trailingAnchor.constraint(equalTo: powerCard.trailingAnchor, constant: -Self.panelGeometry.contentInset),

                detail.topAnchor.constraint(equalTo: battTopRow.bottomAnchor, constant: 4),
                detail.leadingAnchor.constraint(equalTo: powerCard.leadingAnchor, constant: Self.panelGeometry.contentInset),
                detail.trailingAnchor.constraint(equalTo: powerCard.trailingAnchor, constant: -Self.panelGeometry.contentInset)
            ])
        }

        sysCard.heightAnchor.constraint(equalToConstant: 86).isActive = true
        powerCard.heightAnchor.constraint(equalToConstant: 86).isActive = true
        let topDualCards = row([sysCard, powerCard], spacing: 10)
        topDualCards.distribution = .fillEqually
        line(stack, topDualCards, height: 86)
        if live {
            installPeekSensor(on: powerCard) { [weak self] inside in self?.hoverPeek(.battery, inside) }
            let strip = makePeekStrip()
            batteryPeekStrip = strip
            line(stack, strip, height: HoverStatusPeekStripView.height)
            strip.isHidden = true
        }

        // 原地展开的 1 行温度 + 风扇档位 Bento 微卡（默认隐藏占 0pt，关闭面板自动收起）
        if live {
            let thermalBox = BentoGlassCardView(cornerRadius: Self.panelGeometry.innerRadius)
            let tIcon = NSImageView(
                image: NSImage(systemSymbolName: "fanblades.fill", accessibilityDescription: L("散热", "Thermal"))?
                    .withSymbolConfiguration(.init(pointSize: 11.5, weight: .semibold)) ?? NSImage()
            )
            tIcon.contentTintColor = .secondaryLabelColor
            tIcon.widthAnchor.constraint(equalToConstant: 15).isActive = true

            let tLabel = label(L("温度读取中…", "Reading thermal…"), size: 11, secondary: true)
            tLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            thermalSummaryLabel = tLabel

            let modeSpecs: [(FanControlMode, String)] = [
                (.auto, L("自动", "Auto")),
                (.smartCool, L("智能", "Smart")),
                (.maxCool, L("全速", "Max"))
            ]
            var fanButtons: [(FanControlMode, BentoStateTileButton)] = []
            var fanViews: [NSView] = [tIcon, tLabel, spacer()]
            for (mode, title) in modeSpecs {
                let b = BentoStateTileButton(
                    title: title,
                    symbol: "",
                    fontSize: 10.5,
                    cornerRadius: 8,
                    target: self,
                    action: #selector(selectFanModeClicked(_:))
                )
                b.tag = mode.rawValue
                b.heightAnchor.constraint(equalToConstant: 22).isActive = true
                b.widthAnchor.constraint(greaterThanOrEqualToConstant: 42).isActive = true
                fanButtons.append((mode, b))
                fanViews.append(b)
            }
            fanModeButtons = fanButtons
            let tRow = row(fanViews, spacing: 5)
            tRow.translatesAutoresizingMaskIntoConstraints = false
            thermalBox.addSubview(tRow)
            NSLayoutConstraint.activate([
                tRow.leadingAnchor.constraint(equalTo: thermalBox.leadingAnchor, constant: Self.panelGeometry.contentInset),
                tRow.trailingAnchor.constraint(equalTo: thermalBox.trailingAnchor, constant: -Self.panelGeometry.contentInset),
                tRow.centerYAnchor.constraint(equalTo: thermalBox.centerYAnchor)
            ])
            thermalFanRow = thermalBox
            line(stack, thermalBox, height: 36)
            thermalBox.isHidden = true
            updateFanModeButtonsHighlight()
        }

        // 分区二-A：「显示」Bento 卡片 + 满槽圆润液态玻璃胶囊滑块
        let displayCard = BentoGlassCardView(cornerRadius: Self.panelGeometry.innerRadius)
        let displayInner = NSStackView()
        displayInner.orientation = .vertical
        displayInner.alignment = .leading
        displayInner.spacing = 8
        displayInner.translatesAutoresizingMaskIntoConstraints = false
        displayCard.addSubview(displayInner)
        NSLayoutConstraint.activate([
            displayInner.topAnchor.constraint(equalTo: displayCard.topAnchor, constant: 10),
            displayInner.bottomAnchor.constraint(equalTo: displayCard.bottomAnchor, constant: -11),
            displayInner.leadingAnchor.constraint(equalTo: displayCard.leadingAnchor, constant: 12),
            displayInner.trailingAnchor.constraint(equalTo: displayCard.trailingAnchor, constant: -12)
        ])

        let displayHeading = label(L("显示", "Display"), size: 11.5, bold: true)
        displayHeading.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let refreshBtn = GlassIconCircleButton(symbol: "arrow.clockwise", pointSize: 11.5, weight: .medium, target: self, action: #selector(refreshDisplays))
        refreshBtn.widthAnchor.constraint(equalToConstant: 22).isActive = true
        refreshBtn.heightAnchor.constraint(equalToConstant: 22).isActive = true
        refreshBtn.setAccessibilityTitle(L("重新读取亮度", "Refresh Brightness"))
        refreshBtn.toolTip = L("重新读取所有屏幕亮度", "Refresh brightness of all displays")

        line(displayInner, row([displayHeading, spacer(), refreshBtn], spacing: 6), height: 22)

        let brightness = NSStackView()
        brightness.orientation = .vertical
        brightness.alignment = .leading
        brightness.spacing = 8
        brightnessRows = brightness
        line(displayInner, brightness)
        let estimatedRows = min(3, max(1, lastKnownDisplayCount))
        let placeholderHeight: CGFloat = CGFloat(estimatedRows) * 42 + CGFloat(max(0, estimatedRows - 1)) * 8
        line(brightness, label(L("正在读取显示器…", "Reading displays…"), size: 11.5, secondary: true), height: placeholderHeight)

        line(stack, displayCard)

        // 分区二-B：「声音」Bento 卡片 + 满槽液态玻璃音量滑块 + 无截断无灰框原地输出切换（仅 live 挂载以保持 fixture 滑块断言一致）
        if live {
            let soundCard = BentoGlassCardView(cornerRadius: Self.panelGeometry.innerRadius)
            // 使用 detachesHiddenViews 垂直栈托管常规音量行与原地输出列表，切换返回时隐藏视图零占高、绝不撑高残留。
            let soundHost = NSStackView()
            soundHost.orientation = .vertical
            soundHost.alignment = .leading
            soundHost.spacing = 0
            soundHost.detachesHiddenViews = true
            soundHost.translatesAutoresizingMaskIntoConstraints = false
            soundCard.addSubview(soundHost)
            NSLayoutConstraint.activate([
                soundHost.topAnchor.constraint(equalTo: soundCard.topAnchor, constant: 10),
                soundHost.bottomAnchor.constraint(equalTo: soundCard.bottomAnchor, constant: -11),
                soundHost.leadingAnchor.constraint(equalTo: soundCard.leadingAnchor, constant: 12),
                soundHost.trailingAnchor.constraint(equalTo: soundCard.trailingAnchor, constant: -12)
            ])

            let sNormal = NSStackView()
            sNormal.orientation = .vertical
            sNormal.alignment = .leading
            sNormal.spacing = 8
            sNormal.translatesAutoresizingMaskIntoConstraints = false
            soundNormalStack = sNormal
            line(soundHost, sNormal)

            let soundHeading = label(L("声音", "Sound"), size: 11.5, bold: true)
            soundHeading.setContentHuggingPriority(.required, for: .horizontal)

            let devBtn = ActionButton(title: L("输出设备", "Output"), target: self, action: #selector(openAudioOutputPicker))
            devBtn.isBordered = false
            devBtn.wantsLayer = true
            devBtn.layer?.cornerRadius = 7
            devBtn.layer?.cornerCurve = .continuous
            devBtn.font = .systemFont(ofSize: 11, weight: .medium)
            devBtn.contentTintColor = .secondaryLabelColor
            devBtn.imagePosition = .imageLeading
            devBtn.imageHugsTitle = true
            devBtn.lineBreakMode = .byTruncatingTail
            devBtn.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            devBtn.heightAnchor.constraint(equalToConstant: 21).isActive = true
            devBtn.widthAnchor.constraint(lessThanOrEqualToConstant: 230).isActive = true
            devBtn.toolTip = L("点击原地切换音频输出设备", "Click to switch audio output device in place")
            audioDeviceButton = devBtn

            let chevron = NSImageView(
                image: NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: 9.5, weight: .semibold)) ?? NSImage()
            )
            chevron.contentTintColor = .tertiaryLabelColor
            let devWrap = row([devBtn, chevron], spacing: 3)
            line(sNormal, row([soundHeading, spacer(), devWrap], spacing: 8), height: 22)

            let volSlider = LiquidGlassCapsuleSlider(value: 0.5, minValue: 0, maxValue: 1, target: self, action: #selector(volumeSliderChanged(_:)))
            volSlider.leadingSymbolName = "speaker.wave.2.fill"
            volSlider.onLeadingIconClick = { [weak self] in self?.toggleVolumeMute() }
            volSlider.isContinuous = true
            volSlider.setContentHuggingPriority(.defaultLow, for: .horizontal)
            volSlider.widthAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
            volSlider.heightAnchor.constraint(equalToConstant: 25).isActive = true
            volSlider.setAccessibilityLabel(L("系统输出音量", "Output volume"))
            volSlider.toolTip = L("拖动调节音量，点击左侧喇叭图标可切换静音", "Drag to adjust volume, click speaker icon to mute")
            volumeSlider = volSlider

            let volPct = label("—", size: 11, secondary: true)
            volPct.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            volPct.alignment = .right
            volPct.widthAnchor.constraint(equalToConstant: 34).isActive = true
            volumePercentLabel = volPct

            line(sNormal, row([volSlider, volPct], spacing: 8), height: 26)

            // 声音卡内原地切换音频输出设备列表（默认隐藏，detachesHiddenViews 保证关闭后零占高）
            let sPicker = NSStackView()
            sPicker.orientation = .vertical
            sPicker.alignment = .leading
            sPicker.spacing = 6
            sPicker.translatesAutoresizingMaskIntoConstraints = false
            soundPickerStack = sPicker
            line(soundHost, sPicker)
            sPicker.isHidden = true
            line(stack, soundCard)
        }

        // 分区三：动态场景槽（仅在有媒体播放 / 30 分钟内会议 / 活跃传输 / 外置挂载卷时出现，无事件零占位）
        let media = NSStackView()
        media.orientation = .horizontal
        media.spacing = 6
        media.alignment = .centerY
        mediaRow = media
        line(stack, media)
        media.isHidden = true

        if live {
            let meetingBox = BentoGlassCardView(cornerRadius: Self.panelGeometry.innerRadius)
            let calIcon = NSImageView(
                image: NSImage(systemSymbolName: "calendar.badge.clock", accessibilityDescription: L("日程", "Calendar"))?
                    .withSymbolConfiguration(.init(pointSize: 13.5, weight: .semibold)) ?? NSImage()
            )
            calIcon.contentTintColor = .systemGreen
            calIcon.widthAnchor.constraint(equalToConstant: 18).isActive = true

            let mTitle = label("", size: 12, bold: true)
            mTitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            meetingTitleLabel = mTitle

            let mTime = label("", size: 11, secondary: true)
            meetingTimeLabel = mTime

            let mJoin = BentoStateTileButton(
                title: L("一键入会", "Join"),
                symbol: "video.fill",
                symbolSize: 10.5,
                fontSize: 10.5,
                cornerRadius: 9,
                target: self,
                action: #selector(joinUpcomingMeetingClicked)
            )
            mJoin.setActive(true, accent: .systemGreen)
            mJoin.heightAnchor.constraint(equalToConstant: 24).isActive = true
            mJoin.widthAnchor.constraint(greaterThanOrEqualToConstant: 72).isActive = true
            meetingJoinButton = mJoin

            let mRow = row([calIcon, mTitle, mTime, spacer(), mJoin], spacing: 6)
            mRow.translatesAutoresizingMaskIntoConstraints = false
            meetingBox.addSubview(mRow)
            NSLayoutConstraint.activate([
                mRow.leadingAnchor.constraint(equalTo: meetingBox.leadingAnchor, constant: Self.panelGeometry.contentInset),
                mRow.trailingAnchor.constraint(equalTo: meetingBox.trailingAnchor, constant: -Self.panelGeometry.contentInset),
                mRow.centerYAnchor.constraint(equalTo: meetingBox.centerYAnchor)
            ])
            meetingRow = meetingBox
            line(stack, meetingBox, height: 42)
            meetingBox.isHidden = true
        }

        let tCard = BentoGlassCardView(cornerRadius: Self.panelGeometry.innerRadius, interactive: true)
        tCard.onClick = { [weak self] in self?.openTransfers() }
        let transfer = ActionButton(title: L("传输", "Transfers"), target: self, action: #selector(openTransfers))
        transfer.isBordered = false
        transfer.font = .systemFont(ofSize: 12, weight: .medium)
        transfer.image = NSImage(systemSymbolName: "arrow.left.arrow.right", accessibilityDescription: L("传输", "Transfers"))?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))
        transfer.imagePosition = .imageLeading
        transfer.contentTintColor = .labelColor
        transfer.translatesAutoresizingMaskIntoConstraints = false
        tCard.addSubview(transfer)
        NSLayoutConstraint.activate([
            transfer.leadingAnchor.constraint(equalTo: tCard.leadingAnchor, constant: Self.panelGeometry.contentInset),
            transfer.trailingAnchor.constraint(lessThanOrEqualTo: tCard.trailingAnchor, constant: -Self.panelGeometry.contentInset),
            transfer.centerYAnchor.constraint(equalTo: tCard.centerYAnchor)
        ])
        transferButton = transfer
        transferCard = tCard
        line(stack, tCard, height: 36)
        tCard.isHidden = true

        if live {
            let volStack = NSStackView()
            volStack.orientation = .vertical
            volStack.alignment = .leading
            volStack.spacing = 6
            volumesStack = volStack
            line(stack, volStack)
            volStack.isHidden = true
        }

        // 分区四：底部 4 枚等宽圆角玻璃微磁贴（上方 SF Symbol、下方紧凑居中短字）
        let filesTile = BentoQuickActionTile(title: L("文件", "Files"), symbol: "folder", target: self, action: #selector(openFiles))
        let searchTile = BentoQuickActionTile(title: L("搜索", "Search"), symbol: "magnifyingglass", target: self, action: #selector(openSearch))
        let portsTile = BentoQuickActionTile(title: L("端口", "Ports"), symbol: "network", target: self, action: #selector(openPortsAndProcesses))
        let presenceTile = BentoQuickActionTile(title: L("离席锁", "Lock"), symbol: "lock.shield", target: self, action: #selector(toggleBluetoothPresenceLock))
        presenceLockTile = presenceTile
        let tiles = [filesTile, searchTile, portsTile, presenceTile]
        for tile in tiles { tile.heightAnchor.constraint(equalToConstant: 50).isActive = true }
        let tools = row(tiles, spacing: 8)
        tools.distribution = .fillEqually
        line(stack, tools, height: 50)
        if live { updatePresenceLockButton() }
    }

    // MARK: - 第一区：电源与电池守护


    // MARK: - 悬停一行状态提示（电源 / 时钟 / 声音）

    private func makePeekStrip() -> HoverStatusPeekStripView {
        let strip = HoverStatusPeekStripView(frame: .zero)
        strip.translatesAutoresizingMaskIntoConstraints = false
        return strip
    }

    private func installPeekSensor(on host: NSView, handler: @escaping (Bool) -> Void) {
        let sensor = HoverStatusPeekSensorView(frame: host.bounds)
        sensor.translatesAutoresizingMaskIntoConstraints = false
        sensor.onHover = handler
        host.addSubview(sensor)
        NSLayoutConstraint.activate([
            sensor.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            sensor.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            sensor.topAnchor.constraint(equalTo: host.topAnchor),
            sensor.bottomAnchor.constraint(equalTo: host.bottomAnchor)
        ])
    }

    private func startPeekClock() {
        clockTimer?.invalidate()
        clockTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickPeekClock() }
        }
        clockTimer?.tolerance = 5
    }

    private func tickPeekClock() {
        clockLabel?.stringValue = HoverStatusPeekFormatter.clockText(Date())
        if calendarPeekStrip?.isHidden == false { refreshCalendarPeek(force: false) }
    }

    private func hoverPeek(_ kind: HoverStatusPeekContent.Kind, _ inside: Bool) {
        guard live, panel != nil else { return }
        switch kind {
        case .battery:
            if inside {
                beginPeekTopAppSampling()
                refreshBatteryPeek()
                setPeek(batteryPeekStrip, visible: true)
            } else {
                setPeek(batteryPeekStrip, visible: false)
                endPeekTopAppSampling()
            }
        case .calendar:
            if inside {
                refreshCalendarPeek(force: true)
            } else {
                setPeek(calendarPeekStrip, visible: false)
            }
        }
    }

    private func setPeek(_ strip: HoverStatusPeekStripView?, visible: Bool) {
        guard let strip, strip.isHidden == visible else { return }
        strip.isHidden = !visible
        if visible && !FinderMotion.shouldReduceMotion {
            strip.alphaValue = 0
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.14
                context.timingFunction = FinderMotion.Timing.easeOut
                strip.animator().alphaValue = 1
            }
        } else {
            strip.alphaValue = 1
        }
        resize(animated: true)
    }

    private func refreshBatteryPeek() {
        batteryPeekStrip?.apply(HoverStatusPeekFormatter.battery(BatteryGuardService.shared.currentStatus, topApp: peekTopApp))
    }

    /// 仅在悬停电源卡期间挂接轻量遥测订阅（复用共享采样节奏），离开即退订。
    private func beginPeekTopAppSampling() {
        guard peekTopAppsToken == nil else { return }
        peekTopAppsToken = SystemMonitorService.shared.subscribe(mode: .compact) { [weak self] snapshot in
            guard let self else { return }
            let top = snapshot.topCPUProcesses.first {
                !$0.name.trimmingCharacters(in: .whitespaces).isEmpty && $0.cpuPercent.isFinite && $0.cpuPercent >= 1
            }
            self.peekTopApp = top.map { .init(name: $0.name, cpuPercent: $0.cpuPercent) }
            if self.batteryPeekStrip?.isHidden == false { self.refreshBatteryPeek() }
        }
    }

    private func endPeekTopAppSampling() {
        if let token = peekTopAppsToken { SystemMonitorService.shared.unsubscribe(token) }
        peekTopAppsToken = nil
        peekTopApp = nil
    }

    /// 复用控制中心既有的按需会议查询：仅在已授权时读取，绝不弹权限框；结果缓存 60 秒。
    private func refreshCalendarPeek(force: Bool) {
        guard HoverStatusPeekCalendarAccess.isReadable else {
            peekMeeting = nil
            setPeek(calendarPeekStrip, visible: false)
            return
        }
        let now = Date()
        if let queried = peekMeetingQueriedAt, now.timeIntervalSince(queried) < 60 {
            presentCalendarPeek(now: now)
            return
        }
        guard !peekMeetingQueryInFlight else { return }
        peekMeetingQueryInFlight = true
        let g = generation
        SpatialDockSystemActivityProvider.queryUpcomingMeetingForControlCenter(horizon: 12 * 60 * 60) { [weak self] meeting in
            guard let self else { return }
            self.peekMeetingQueryInFlight = false
            guard self.generation == g, self.panel != nil else { return }
            self.peekMeeting = meeting
            self.peekMeetingQueriedAt = Date()
            self.presentCalendarPeek(now: Date())
        }
    }

    private func presentCalendarPeek(now: Date) {
        guard let content = HoverStatusPeekFormatter.calendar(authorized: HoverStatusPeekCalendarAccess.isReadable,
                                                              meeting: peekMeeting, now: now) else {
            setPeek(calendarPeekStrip, visible: false)
            return
        }
        calendarPeekStrip?.apply(content)
        // 只有光标仍停在顶栏时才展开，避免异步结果回来时突然撑开面板。
        if let header = clockLabel?.superview, let window = header.window {
            let point = header.convert(window.mouseLocationOutsideOfEventStream, from: nil)
            if header.bounds.contains(point) { setPeek(calendarPeekStrip, visible: true) }
        }
    }

    private func stopHoverPeeks() {
        clockTimer?.invalidate(); clockTimer = nil
        endPeekTopAppSampling()
        batteryPeekStrip = nil; calendarPeekStrip = nil
        clockLabel = nil
        peekMeeting = nil; peekMeetingQueriedAt = nil; peekMeetingQueryInFlight = false
    }

    private func updateBattery() {
        let s = BatteryGuardService.shared.currentStatus
        if s.hasBattery {
            battery?.stringValue = (s.isCharging ? "⚡ " : "") + "\(s.capacity)%"
            let symbolName: String
            if s.isCharging { symbolName = "battery.100percent.bolt" }
            else if s.capacity >= 80 { symbolName = "battery.100percent" }
            else if s.capacity >= 55 { symbolName = "battery.75percent" }
            else if s.capacity >= 30 { symbolName = "battery.50percent" }
            else { symbolName = "battery.25percent" }
            batteryIconView?.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: L("电池", "Battery"))
            batteryIconView?.contentTintColor = s.isCharging ? .systemGreen : (s.capacity <= 20 ? .systemOrange : .secondaryLabelColor)

            if s.timeRemainingMinutes > 0 {
                let h = s.timeRemainingMinutes / 60
                let m = s.timeRemainingMinutes % 60
                let durationText = h > 0 ? "\(h)h \(m)m" : "\(m)m"
                batteryDetailLabel?.stringValue = s.isCharging
                    ? L("充满 \(durationText)", "\(durationText) to full")
                    : L("剩 \(durationText)", "\(durationText) left")
            } else if s.isCharged {
                batteryDetailLabel?.stringValue = s.adapterWatts > 0 ? "\(s.adapterWatts)W · " + L("已满", "Full") : L("已充满", "Full")
            } else if !s.isOnBattery {
                batteryDetailLabel?.stringValue = s.adapterWatts > 0 ? "\(s.adapterWatts)W " + L("供电", "AC") : L("交流供电", "AC Power")
            } else {
                batteryDetailLabel?.stringValue = L("电池供电", "On Battery")
            }
        } else {
            battery?.stringValue = L("交流供电", "AC Power")
            batteryDetailLabel?.stringValue = ""
            batteryIconView?.image = NSImage(systemSymbolName: "powerplug.fill", accessibilityDescription: L("电源", "Power"))
        }
        battery?.toolTip = s.chargeLimitSummary.isEmpty ? L("电池", "Battery") : s.chargeLimitSummary
        if batteryPeekStrip?.isHidden == false { refreshBatteryPeek() }

        let awakeEnabled = AppSettings.shared.batteryKeepAwakeEnabled || s.isSleepAssertionActive
        keepAwakeBadge?.isHidden = !awakeEnabled
        if let btn = keepAwakeToggleBtn {
            btn.image = NSImage(
                systemSymbolName: awakeEnabled ? "cup.and.saucer.fill" : "cup.and.saucer",
                accessibilityDescription: L("防休眠", "Keep Awake")
            )?.withSymbolConfiguration(.init(pointSize: 10.5, weight: .medium))
            btn.setActive(awakeEnabled, accent: .systemAmberOrOrange)
            btn.toolTip = awakeEnabled
                ? L("防休眠运行中（点击关闭）", "Keep-Awake active (click to disable)")
                : L("一键开启防休眠（阻止空闲自动休眠）", "Enable Keep-Awake to prevent idle sleep")
        }

        let limitPercent = s.nativeChargeLimitPercent ?? AppSettings.shared.batteryChargeLimitPercent
        let limitEnabled = AppSettings.shared.batteryChargeLimitEnabled || s.isSMCChargeInhibited || s.nativeChargeLimitPercent != nil
        if let btn = chargeLimitToggleBtn {
            btn.title = "\(limitPercent)%" + L("限充", "Cap")
            btn.setActive(limitEnabled, accent: .systemGreen)
            btn.toolTip = s.chargeLimitSummary.isEmpty
                ? L("切换电池充电上限守护", "Toggle battery charge limit guard")
                : s.chargeLimitSummary
        }
    }

    @objc private func toggleKeepAwake() {
        guard live else { return }
        AppSettings.shared.batteryKeepAwakeEnabled.toggle()
        BatteryGuardService.shared.refreshNow()
        updateBattery()
    }

    @objc private func toggleChargeLimit() {
        guard live else { return }
        AppSettings.shared.batteryChargeLimitEnabled.toggle()
        BatteryGuardService.shared.refreshNow()
        updateBattery()
    }

    // MARK: - 第一区展开：温度 + 风扇档位微控（按需读取一次 SMC，绝不升格为 .full 常驻订阅）

    @objc private func toggleThermalFanRow() {
        guard live, let box = thermalFanRow else { return }
        isThermalRowExpanded.toggle()
        box.isHidden = !isThermalRowExpanded
        thermalIconButton?.setActive(isThermalRowExpanded, accent: .systemOrange)
        updateFanModeButtonsHighlight()
        if isThermalRowExpanded {
            let g = generation
            thermalSummaryLabel?.stringValue = L("温度读取中…", "Reading…")
            SystemMonitorService.shared.readThermalSnapshotOnce { [weak self] cpuTemp, gpuTemp, rpm in
                guard let self, self.generation == g, self.isThermalRowExpanded else { return }
                var parts: [String] = []
                if let cpuTemp { parts.append("CPU \(Int(cpuTemp.rounded()))°C") }
                else if let gpuTemp { parts.append("GPU \(Int(gpuTemp.rounded()))°C") }
                if rpm > 0 { parts.append("\(rpm) RPM") }
                self.thermalSummaryLabel?.stringValue = parts.isEmpty ? L("温控就绪", "Thermal Ready") : parts.joined(separator: " · ")
            }
        }
        resize(animated: true)
    }

    @objc private func selectFanModeClicked(_ sender: NSButton) {
        guard live, let mode = FanControlMode(rawValue: sender.tag) else { return }
        SystemMonitorService.shared.setFanControlMode(mode)
        updateFanModeButtonsHighlight()
    }

    private func updateFanModeButtonsHighlight() {
        let current = SystemMonitorService.shared.currentFanControlMode
        for (mode, btn) in fanModeButtons {
            btn.setActive(mode == current)
        }
    }

    // MARK: - 第二区：CoreAudio 音量控制与原地输出设备切换

    private func refreshAudioState() {
        guard live, panel != nil else { return }
        audioGeneration += 1
        let g = generation, ag = audioGeneration
        SystemHUDMonitorService.shared.readCurrentAudioOutputState { [weak self] state in
            guard let self, self.generation == g, self.audioGeneration == ag, self.panel != nil else { return }
            self.applyAudioState(state)
        }
    }

    private func applyAudioState(_ state: SystemHUDMonitorService.AudioOutputState) {
        currentAudioState = state
        let vol = state.volume ?? 0
        let pct = Int((vol * 100).rounded())
        let isDraggingVolume = (volumeSlider?.isUserDragging == true)
        if !isDraggingVolume {
            volumeSlider?.doubleValue = Double(vol)
        }
        volumeSlider?.isEnabled = state.supportsVolumeControl
        volumeSlider?.isMutedStyle = state.isMuted
        volumePercentLabel?.stringValue = state.supportsVolumeControl ? (state.isMuted ? L("静音", "Mute") : "\(pct)%") : "—"

        let muteSymbol: String
        if state.isMuted || vol <= 0.001 { muteSymbol = "speaker.slash.fill" }
        else if vol < 0.33 { muteSymbol = "speaker.wave.1.fill" }
        else if vol < 0.67 { muteSymbol = "speaker.wave.2.fill" }
        else { muteSymbol = "speaker.wave.3.fill" }
        volumeSlider?.leadingSymbolName = muteSymbol

        if let devBtn = audioDeviceButton {
            devBtn.title = state.deviceName
            devBtn.image = NSImage(systemSymbolName: state.symbol, accessibilityDescription: state.deviceName)?
                .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
            devBtn.attributedTitle = NSAttributedString(
                string: state.deviceName,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                    .foregroundColor: NSColor.secondaryLabelColor
                ]
            )
            devBtn.toolTip = state.deviceName + "\n" + L("点击原地切换默认音频输出设备", "Click to switch default audio output device")
        }
    }

    @objc private func toggleVolumeMute() {
        guard live else { return }
        SystemHUDMonitorService.shared.toggleOutputMute { [weak self] state in
            self?.applyAudioState(state)
        }
    }

    @objc private func volumeSliderChanged(_ sender: NSSlider) {
        guard live else { return }
        let target = Float(max(0, min(1, sender.doubleValue)))
        volumeSlider?.isMutedStyle = false
        if target <= 0.001 { volumeSlider?.leadingSymbolName = "speaker.slash.fill" }
        else if target < 0.33 { volumeSlider?.leadingSymbolName = "speaker.wave.1.fill" }
        else if target < 0.67 { volumeSlider?.leadingSymbolName = "speaker.wave.2.fill" }
        else { volumeSlider?.leadingSymbolName = "speaker.wave.3.fill" }
        volumePercentLabel?.stringValue = "\(Int((target * 100).rounded()))%"

        let isDragging = (sender as? LiquidGlassCapsuleSlider)?.isUserDragging == true
        if isDragging {
            let now = CACurrentMediaTime()
            if now - lastVolumeSendAt < 0.03 {
                pendingVolumeWork?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.pendingVolumeWork = nil
                    self.lastVolumeSendAt = CACurrentMediaTime()
                    SystemHUDMonitorService.shared.setOutputVolume(target) { [weak self] state in
                        self?.applyAudioState(state)
                    }
                }
                pendingVolumeWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03, execute: work)
                return
            }
            pendingVolumeWork?.cancel(); pendingVolumeWork = nil
            lastVolumeSendAt = now
            SystemHUDMonitorService.shared.setOutputVolume(target) { [weak self] state in
                self?.applyAudioState(state)
            }
            return
        }

        pendingVolumeWork?.cancel(); pendingVolumeWork = nil
        lastVolumeSendAt = CACurrentMediaTime()
        SystemHUDMonitorService.shared.setOutputVolume(target) { [weak self] state in
            self?.applyAudioState(state)
        }
    }

    /// 在声音 Bento 卡片内部原地切换为音频输出设备列表。
    @objc private func openAudioOutputPicker() {
        guard live, !isShowingAudioPicker, let normal = soundNormalStack, let picker = soundPickerStack else { return }
        isShowingAudioPicker = true
        normal.isHidden = true
        picker.isHidden = false
        populateAudioPicker(devices: nil)
        resize(animated: true)

        let g = generation
        SystemHUDMonitorService.shared.listAudioOutputDevices { [weak self] devices in
            guard let self, self.generation == g, self.isShowingAudioPicker else { return }
            self.populateAudioPicker(devices: devices)
            self.resize(animated: true)
        }
    }

    @objc private func closeAudioOutputPicker() {
        guard isShowingAudioPicker else { return }
        isShowingAudioPicker = false
        soundPickerStack?.isHidden = true
        soundNormalStack?.isHidden = false
        resize(animated: true)
    }

    private func populateAudioPicker(devices: [SystemHUDMonitorService.AudioOutputDevice]?) {
        guard let picker = soundPickerStack else { return }
        for v in picker.arrangedSubviews { picker.removeArrangedSubview(v); v.removeFromSuperview() }

        let back = GlassIconCircleButton(symbol: "chevron.left", pointSize: 11, weight: .semibold, subtleChip: true, target: self, action: #selector(closeAudioOutputPicker))
        back.widthAnchor.constraint(equalToConstant: 22).isActive = true
        back.heightAnchor.constraint(equalToConstant: 22).isActive = true
        back.setAccessibilityTitle(L("返回", "Back"))
        let title = label(L("音频输出", "Audio Output"), size: 11.5, bold: true)
        line(picker, row([back, title, spacer()], spacing: 6), height: 22)

        guard let devices else {
            line(picker, label(L("正在读取输出设备…", "Loading output devices…"), size: 11, secondary: true), height: 22)
            return
        }
        guard !devices.isEmpty else {
            line(picker, label(L("未找到可用输出设备", "No output devices found"), size: 11, secondary: true), height: 22)
            return
        }

        let inner = NSStackView()
        inner.orientation = .vertical
        inner.alignment = .leading
        inner.spacing = 4
        inner.translatesAutoresizingMaskIntoConstraints = false
        for device in devices {
            let btn = BentoStateTileButton(
                title: " " + device.name,
                symbol: device.isDefault ? "checkmark.circle.fill" : device.symbol,
                symbolSize: 11.5,
                fontSize: 11.5,
                cornerRadius: 8,
                target: self,
                action: #selector(selectAudioOutputDevice(_:))
            )
            btn.tag = Int(device.id)
            btn.alignment = .left
            btn.setActive(device.isDefault)
            line(inner, btn, height: 26)
        }

        let visibleRows = min(4, devices.count)
        let listHeight = CGFloat(visibleRows) * 26 + CGFloat(max(0, visibleRows - 1)) * 4
        if devices.count > 4 {
            let scroll = NSScrollView()
            scroll.drawsBackground = false
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true
            scroll.documentView = inner
            NSLayoutConstraint.activate([
                inner.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
                inner.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
                inner.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor)
            ])
            line(picker, scroll, height: listHeight)
        } else {
            line(picker, inner)
        }
    }

    @objc private func selectAudioOutputDevice(_ sender: NSButton) {
        let deviceID = AudioDeviceID(sender.tag)
        SystemHUDMonitorService.shared.setDefaultOutputDevice(deviceID) { [weak self] state in
            guard let self else { return }
            self.applyAudioState(state)
            self.closeAudioOutputPicker()
        }
    }

    // MARK: - 第三区：动态场景实时槽（会议 / 传输 / 外置磁盘）

    private func refreshUpcomingMeeting() {
        guard live, panel != nil else { return }
        let g = generation
        SpatialDockSystemActivityProvider.queryUpcomingMeetingForControlCenter(horizon: 30 * 60) { [weak self] meeting in
            guard let self, self.generation == g, self.panel != nil else { return }
            self.activeMeeting = meeting
            guard let meeting, let row = self.meetingRow else {
                self.meetingRow?.isHidden = true
                self.resize(animated: true)
                return
            }
            let deltaMin = Int(ceil(meeting.start.timeIntervalSinceNow / 60))
            let timeText: String
            if deltaMin <= 0 { timeText = L("进行中", "Now") }
            else if deltaMin <= 1 { timeText = L("即将开始", "Soon") }
            else { timeText = L("\(deltaMin) 分钟后", "In \(deltaMin)m") }
            self.meetingTitleLabel?.stringValue = meeting.title
            self.meetingTimeLabel?.stringValue = "· " + timeText
            self.meetingJoinButton?.title = meeting.meetingURL != nil ? L("一键入会", "Join") : L("日历", "Calendar")
            row.isHidden = false
            self.resize(animated: true)
        }
    }

    @objc private func joinUpcomingMeetingClicked() {
        guard let meeting = activeMeeting else { return }
        // 动作前异步复核 EventKit 权限，遵循隐私铁律。
        SpatialDockSystemActivityProvider.validateCalendarReadAccess { [weak self] permitted in
            DispatchQueue.main.async {
                guard let self else { return }
                guard permitted else {
                    self.activeMeeting = nil
                    self.meetingRow?.isHidden = true
                    self.resize(animated: true)
                    return
                }
                self.close()
                if let url = meeting.meetingURL {
                    NSWorkspace.shared.open(url)
                } else if let calURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
                    NSWorkspace.shared.openApplication(at: calURL, configuration: .init()) { _, _ in }
                }
            }
        }
    }

    private func refreshRemovableVolumes() {
        guard live, panel != nil else { return }
        let g = generation
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let keys: [URLResourceKey] = [
                .volumeNameKey,
                .volumeIsEjectableKey,
                .volumeIsRemovableKey,
                .volumeIsInternalKey,
                .volumeIsRootFileSystemKey
            ]
            let mounted = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
            var list: [ControlCenterRemovableVolume] = []
            for url in mounted {
                let std = url.standardizedFileURL
                if std.path == "/" { continue }
                let vals = try? std.resourceValues(forKeys: Set(keys))
                if vals?.volumeIsRootFileSystem == true { continue }
                let ejectable = (vals?.volumeIsEjectable == true) || (vals?.volumeIsRemovable == true && vals?.volumeIsInternal != true)
                guard ejectable else { continue }
                let name = vals?.volumeName ?? std.lastPathComponent
                list.append(ControlCenterRemovableVolume(url: std, name: name))
                if list.count >= 4 { break }
            }
            DispatchQueue.main.async {
                guard let self, self.generation == g, self.panel != nil else { return }
                self.applyRemovableVolumes(list)
            }
        }
    }

    private func applyRemovableVolumes(_ volumes: [ControlCenterRemovableVolume]) {
        guard let stack = volumesStack else { return }
        removableVolumes = volumes
        volumeRowButtons.removeAll()
        for v in stack.arrangedSubviews { stack.removeArrangedSubview(v); v.removeFromSuperview() }
        guard !volumes.isEmpty else {
            stack.isHidden = true
            resize(animated: true)
            return
        }
        for vol in volumes {
            let card = BentoGlassCardView(cornerRadius: Self.panelGeometry.innerRadius)
            let openBtn = ActionButton(title: " " + vol.name, target: self, action: #selector(openRemovableVolumeClicked(_:)))
            openBtn.isBordered = false
            openBtn.alignment = .left
            openBtn.font = .systemFont(ofSize: 12, weight: .medium)
            openBtn.image = NSImage(systemSymbolName: "externaldrive.fill", accessibilityDescription: vol.name)?
                .withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
            openBtn.imagePosition = .imageLeading
            openBtn.contentTintColor = .labelColor
            openBtn.setContentHuggingPriority(.defaultLow, for: .horizontal)
            openBtn.toolTip = L("点击在 Finder X 中打开「\(vol.name)」", "Click to open \"\(vol.name)\" in Finder X")
            volumeRowButtons[ObjectIdentifier(openBtn)] = vol

            let ejectBtn = makeCompactPillButton(title: L("推出", "Eject"), symbol: "eject.fill", selector: #selector(ejectRemovableVolumeClicked(_:)))
            ejectBtn.heightAnchor.constraint(equalToConstant: 23).isActive = true
            ejectBtn.widthAnchor.constraint(greaterThanOrEqualToConstant: 58).isActive = true
            ejectBtn.toolTip = L("安全推出磁盘（若被占用将自动打开查锁面板）", "Safely eject volume (opens lock inspector if busy)")
            volumeRowButtons[ObjectIdentifier(ejectBtn)] = vol

            let r = row([openBtn, spacer(), ejectBtn], spacing: 6)
            r.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(r)
            NSLayoutConstraint.activate([
                r.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Self.panelGeometry.contentInset),
                r.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Self.panelGeometry.contentInset),
                r.centerYAnchor.constraint(equalTo: card.centerYAnchor)
            ])
            line(stack, card, height: 38)
        }
        stack.isHidden = false
        resize(animated: true)
    }

    @objc private func openRemovableVolumeClicked(_ sender: NSButton) {
        guard let vol = volumeRowButtons[ObjectIdentifier(sender)] else { return }
        close()
        AppDelegate.shared?.openDirectoryInWorkspace(vol.url)
    }

    @objc private func ejectRemovableVolumeClicked(_ sender: NSButton) {
        guard let vol = volumeRowButtons[ObjectIdentifier(sender)] else { return }
        sender.isEnabled = false
        DispatchQueue.global(qos: .userInitiated).async { [weak self, weak sender] in
            do {
                try NSWorkspace.shared.unmountAndEjectDevice(at: vol.url)
                DispatchQueue.main.async {
                    self?.refreshRemovableVolumes()
                    DynamicIslandHUD.shared.showStatus(
                        symbol: "eject.fill",
                        title: L("已安全推出", "Ejected"),
                        detail: vol.name,
                        accentColor: .systemGreen,
                        duration: 1.8
                    )
                }
            } catch {
                DispatchQueue.main.async {
                    sender?.isEnabled = true
                    // 推出受阻时自动收起控制中心并拉起文件占用查锁解锁面板。
                    self?.close()
                    FileLockInspectorWindowController.present(
                        for: .volume(url: vol.url, name: vol.name),
                        relativeTo: nil,
                        onWillEjectVolume: nil,
                        onDidEjectVolume: nil
                    )
                }
            }
        }
    }

    // MARK: - 活动、媒体与亮度区

    private func updateActivities(_ list: [SpatialDockActivitySnapshot]) {
        guard panel != nil else { return }
        if let t = list.first(where: { $0.kind == .transfer && $0.active }) {
            transferButton?.title = " " + L("传输", "Transfers") + (t.progress.map { " · \(Int(($0 * 100).rounded()))%" } ?? "")
            transferButton?.toolTip = t.detail
            transferCard?.isHidden = false
        } else {
            transferCard?.isHidden = true
        }
        resize(animated: live)
    }

    private func updateMedia(_ next: SpatialMediaTrack?) {
        guard let row = mediaRow else { return }
        track = next
        guard let next else {
            if let card = mediaCard { row.removeArrangedSubview(card); card.releaseResources() }
            mediaCard = nil
            row.isHidden = true
            resize(animated: live)
            return
        }
        if let card = mediaCard {
            card.apply(next,expanded:true,pinned:true)
            return
        }
        let card = SpatialDockMediaPill(frame:.zero,presentation:.controlCenter)
        mediaCard = card
        card.onCommand = { [weak self] expected,command in
            guard let self, self.live,let current=self.track,current.matchesTransportTrack(expected),
                  current.canPerform(command) else { return }
            SpatialDockMediaService.shared.perform(command,source:current.source,expectedBundleID:current.resolvedBundleID) { success in
                if !success { NSSound.beep() }
            }
        }
        card.onOpen = { [weak self] in
            guard let self,self.live,let id=self.track?.resolvedBundleID,
                  let url=NSWorkspace.shared.urlForApplication(withBundleIdentifier:id) else { return false }
            self.close()
            let config=NSWorkspace.OpenConfiguration(); config.activates=true
            NSWorkspace.shared.openApplication(at:url,configuration:config) { _,_ in }
            return true
        }
        row.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo:row.widthAnchor).isActive = true
        card.heightAnchor.constraint(equalToConstant:56).isActive = true
        card.apply(next,expanded:true,pinned:true)
        row.isHidden = false
        resize(animated: live)
    }

    private func refreshBrightness() {
        // A new physical snapshot invalidates pending/confirmed low-range
        // visits. Cancel queued targets so they cannot race that snapshot.
        brightnessGeneration += 1
        brightnessRefreshing = true
        deepDimmingGate.clearAll()
        brightnessLease.cancel()
        brightnessLease = DisplayBrightnessService.WriteLease()
        for work in pendingBrightnessWorks.values { work.cancel() }
        pendingBrightnessWorks.removeAll()
        lastBrightnessSendAt.removeAll()
        brightnessCommitTickets.removeAll()
        brightnessGuardUntil.removeAll()
        let g = generation, b = brightnessGeneration
        let completion: @MainActor ([DisplayBrightnessService.Display]) -> Void = { [weak self] displays in
            guard let self,self.generation == g,self.brightnessGeneration == b,let rows = self.brightnessRows else { return }
            self.brightnessRefreshing = false
            self.populateBrightness(displays, rows: rows)
        }
        if let io = brightnessFixtureIO { completion(io.read()) }
        else { DisplayBrightnessService.shared.readDisplays(completion: completion) }
    }

    private func populateBrightness(_ displays: [DisplayBrightnessService.Display], rows: NSStackView) {
        for v in rows.arrangedSubviews { rows.removeArrangedSubview(v); v.removeFromSuperview() }
        self.adjustments.removeAll()
        if live { deepDimming.reconcile(displays) }
        let inner = NSStackView()
        inner.orientation = .vertical
        inner.alignment = .leading
        inner.spacing = 8
        var seenNames: [String: Int] = [:]
        let counts = Dictionary(grouping: displays, by: \.name).mapValues(\.count)
        for d in displays {
            seenNames[d.name, default: 0] += 1
            let displayName = counts[d.name, default: 1] > 1 ? "\(d.name) #\(seenNames[d.name, default: 1])" : d.name
            let name = self.label(displayName, size: 11.5, bold: false)
            name.toolTip = displayName + "\n" + L("硬件亮度百分比与实际发光强度不同；最低背光由显示器决定。", "Hardware brightness is not measured luminance; the display determines its minimum backlight.")
            name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            if let level = d.level, d.route != nil {
                let combined = deepEnabled && DisplayDeepDimmingPolicy.supports(d)
                let alpha = combined ? deepDimming.shade(for: d) : 0
                if alpha > 0 { deepDimmingGate.restoreExistingShade(d, hardware: level, shade: alpha) }
                let shown = DisplayDeepDimmingPolicy.slider(hardware: level, shade: alpha, enabled: combined)
                let slider = LiquidGlassCapsuleSlider(
                    value: shown,
                    minValue: DisplayBrightnessService.minimumLevel(d.route),
                    maxValue: 1,
                    target: self,
                    action: #selector(self.brightnessChanged(_:))
                )
                slider.leadingSymbolName = "sun.max.fill"
                // 底层 DisplayBrightnessService 已按屏合并最新目标值（zero-queue-buildup），
                // 所有屏幕统一开启连续跟手拖动，硬件与软件深暗无缝顺滑衔接。
                slider.isContinuous = true
                slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
                slider.widthAnchor.constraint(greaterThanOrEqualToConstant: 76).isActive = true
                slider.heightAnchor.constraint(equalToConstant: 25).isActive = true
                slider.setAccessibilityLabel(displayName + " " + (combined ? L("组合亮度", "combined brightness") : L("硬件亮度", "hardware brightness")))
                slider.toolTip = brightnessDescription(hardware: level, shade: alpha, combined: combined)

                let value = self.label("\(Int((shown * 100).rounded()))%", size: 11, secondary: true)
                value.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
                value.alignment = .right
                value.widthAnchor.constraint(equalToConstant: 36).isActive = true
                self.adjustments[ObjectIdentifier(slider)] = (d, value)

                // 上行：清晰完整的屏幕名 + 右侧等宽百分比；下行：全宽 25pt 满槽圆润液态玻璃胶囊滑块。
                let block = NSStackView()
                block.orientation = .vertical
                block.alignment = .leading
                block.spacing = 4
                self.line(block, self.row([name, self.spacer(), value], spacing: 6), height: 15)
                self.line(block, slider, height: 25)
                self.line(inner, block)
            } else {
                let unavail = self.label(L("硬件调节不可用", "Hardware control unavailable"), size: 11, secondary: true)
                unavail.alignment = .right
                self.line(inner, self.row([name, self.spacer(), unavail], spacing: 6), height: 22)
            }
        }
        if displays.isEmpty { self.line(inner, self.label(L("无可用屏幕", "No displays"), size: 11.5, secondary: true), height: 22) }
        if displays.count > 4 {
            let scroll = NSScrollView()
            scroll.drawsBackground = false
            scroll.hasVerticalScroller = true
            scroll.documentView = inner
            inner.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                inner.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
                inner.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
                inner.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor)
            ])
            self.line(rows, scroll, height: 122)
        } else {
            self.line(rows, inner)
        }
        if !displays.isEmpty { lastKnownDisplayCount = displays.count }
        self.resize(animated: live)
    }

    private func brightnessDescription(hardware:Double,shade:Double,combined:Bool) -> String {
        let h="\(Int((hardware*100).rounded()))%"
        guard combined else { return L("硬件亮度","Hardware brightness")+" "+h }
        return L("硬件","Hardware")+" "+h+" · "+L("软件画面保留","Software image level")+" \(Int(((1-shade)*100).rounded()))%"
    }

    @objc private func refreshDisplays() {
        guard live else { return }
        brightnessGuardUntil.removeAll()
        refreshBrightness()
    }

    func syncDeepDimming() {
        guard live else { return }
        brightnessLease.cancel()
        brightnessLease = DisplayBrightnessService.WriteLease()
        if !deepEnabled { deepDimming.clearAll() }
        if panel != nil { refreshBrightness() }
    }

    @objc private func brightnessChanged(_ sender: NSSlider) {
        guard brightnessInteractive, !brightnessRefreshing,
              let (display, value) = adjustments[ObjectIdentifier(sender)], panel != nil else { return }
        let combined = deepEnabled && DisplayDeepDimmingPolicy.supports(display)
        guard let plan = DisplayDeepDimmingPolicy.plan(sender.doubleValue, enabled: combined) else { return }
        let sliderKey = ObjectIdentifier(sender)
        let isDragging = (sender as? LiquidGlassCapsuleSlider)?.isUserDragging == true
        let now = CACurrentMediaTime()

        // 拖动中与松手后 1.2s 保护窗口内严禁异步回调反向覆写滑块值，彻底杜绝“回退再慢慢爬动”。
        brightnessGuardUntil[display.id] = now + 1.2
        value.stringValue = "\(Int((sender.doubleValue * 100).rounded()))%"
        let lowAction = deepDimmingGate.update(display, plan: plan, final: !isDragging)
        switch lowAction {
        case .hardware:
            clearBrightnessShade(display.id)
        case .verify(let ticket):
            // Cancel a throttled nonzero target immediately on entering the
            // low segment; the one floor write/read follows all issued writes.
            pendingBrightnessWorks.removeValue(forKey: sliderKey)?.cancel()
            brightnessCommitTickets[display.id, default: 0] &+= 1
            clearBrightnessShade(display.id)
            verifyBrightnessFloor(display, sender: sender, value: value, ticket: ticket)
            return
        case .waiting:
            return
        case .apply(let hardware):
            presentVerifiedShade(display, sender: sender, value: value, hardware: hardware, shade: plan.shade, final: !isDragging)
            return
        }

        if isDragging {
            // 外接 DDC 屏采用 60ms 最新目标节流，内建原生屏 30ms 节流，兼具即时响应与零总线堆积。
            let interval: CFTimeInterval = (display.builtIn || display.route == .native) ? 0.03 : 0.06
            let last = lastBrightnessSendAt[sliderKey] ?? 0
            if now - last < interval {
                pendingBrightnessWorks[sliderKey]?.cancel()
                let work = DispatchWorkItem { [weak self, weak sender] in
                    guard let self, let sender else { return }
                    self.pendingBrightnessWorks.removeValue(forKey: sliderKey)
                    self.lastBrightnessSendAt[sliderKey] = CACurrentMediaTime()
                    self.commitBrightness(sender, isFinalCommit: false)
                }
                pendingBrightnessWorks[sliderKey] = work
                DispatchQueue.main.asyncAfter(deadline: .now() + interval, execute: work)
                return
            }
            pendingBrightnessWorks.removeValue(forKey: sliderKey)?.cancel()
            lastBrightnessSendAt[sliderKey] = now
            commitBrightness(sender, isFinalCommit: false)
            return
        }

        // 松手最终提交：取消任何未发出的中间节流任务，直接发送最终最新目标值。
        pendingBrightnessWorks.removeValue(forKey: sliderKey)?.cancel()
        lastBrightnessSendAt[sliderKey] = now
        commitBrightness(sender, isFinalCommit: true)
    }

    private func writeBrightness(_ display: DisplayBrightnessService.Display, level: Double, verify: Bool,
                                 completion: @escaping @MainActor (Double?) -> Void) {
        if let io = brightnessFixtureIO { io.write(display, level, verify, completion) }
        else { DisplayBrightnessService.shared.set(display, level: level, lease: brightnessLease, verifyReadback: verify, completion: completion) }
    }

    private func clearBrightnessShade(_ id: UInt32) {
        if let io = brightnessFixtureIO { io.clearShade(id) }
        else { deepDimming.clear(id) }
    }

    private func isBrightnessCurrent(_ display: DisplayBrightnessService.Display) -> Bool {
        brightnessFixtureIO?.isCurrent(display) ?? DisplayBrightnessService.shared.isCurrent(display)
    }

    private func presentVerifiedShade(_ display: DisplayBrightnessService.Display, sender: NSSlider, value: NSTextField,
                                      hardware: Double, shade: Double, final: Bool) {
        guard isBrightnessCurrent(display) else {
            deepDimmingGate.clear(display.id); clearBrightnessShade(display.id)
            if final { refreshBrightness() }
            return
        }
        let alpha: Double
        if let io = brightnessFixtureIO { alpha = io.applyShade(display, hardware, shade) }
        else { alpha = deepDimming.apply(display, hardware: hardware, shade: shade) }
        sender.toolTip = brightnessDescription(hardware: hardware, shade: alpha, combined: true)
        if alpha == 0 {
            deepDimmingGate.clear(display.id)
            if final {
                let shown = DisplayDeepDimmingPolicy.slider(hardware: hardware, shade: 0, enabled: true)
                sender.doubleValue = shown
                value.stringValue = "\(Int((shown * 100).rounded()))%"
            }
        }
    }

    private func verifyBrightnessFloor(_ display: DisplayBrightnessService.Display, sender: NSSlider, value: NSTextField, ticket: UInt64) {
        let g = generation, b = brightnessGeneration, lease = brightnessLease
        writeBrightness(display, level: 0, verify: true) { [weak self, weak sender, weak value] readback in
            guard let self, let sender, let value, self.generation == g,
                  self.brightnessGeneration == b, lease.valid, self.panel != nil,
                  let result = self.deepDimmingGate.finish(display, ticket: ticket, readback: readback) else { return }
            if let actual = result.hardware, result.shade > 0 {
                self.presentVerifiedShade(display, sender: sender, value: value, hardware: actual, shade: result.shade, final: result.final)
            } else {
                self.clearBrightnessShade(display.id)
                // No unconfirmed dark layer; after release correct the
                // slider with the physical value or refresh after timeout.
                if result.final {
                    self.brightnessGuardUntil.removeValue(forKey: display.id)
                    if let actual = result.hardware, self.isBrightnessCurrent(display) {
                        let shown = DisplayDeepDimmingPolicy.slider(hardware: actual, shade: 0, enabled: true)
                        sender.doubleValue = shown
                        value.stringValue = "\(Int((shown * 100).rounded()))%"
                        sender.toolTip = self.brightnessDescription(hardware: actual, shade: 0, combined: true)
                    } else { self.refreshBrightness() }
                }
            }
        }
    }

    private func commitBrightness(_ sender: NSSlider, isFinalCommit: Bool) {
        guard brightnessInteractive, !brightnessRefreshing,
              let (display, value) = adjustments[ObjectIdentifier(sender)], panel != nil else { return }
        let combined = deepEnabled && DisplayDeepDimmingPolicy.supports(display)
        let requestedSlider = sender.doubleValue
        guard let plan = DisplayDeepDimmingPolicy.plan(requestedSlider, enabled: combined), plan.shade == 0 else { return }
        let g = generation, b = brightnessGeneration
        let nextTicket = (brightnessCommitTickets[display.id] ?? 0) &+ 1
        brightnessCommitTickets[display.id] = nextTicket

        writeBrightness(display, level: plan.hardware, verify: false) { [weak self, weak sender] actual in
            guard let self, self.generation == g, self.brightnessGeneration == b, let sender else { return }
            // 丢弃过期写入回调，只处理当前屏幕最新一次提交结果。
            guard self.brightnessCommitTickets[display.id] == nextTicket else { return }
            let draggingNow = (sender as? LiquidGlassCapsuleSlider)?.isUserDragging == true
            let inGuardWindow = CACurrentMediaTime() < (self.brightnessGuardUntil[display.id] ?? 0)

            if let actual {
                let shown = DisplayDeepDimmingPolicy.slider(hardware: actual, shade: 0, enabled: combined)
                sender.toolTip = self.brightnessDescription(hardware: actual, shade: 0, combined: combined)
                // 拖动中及保护窗口内绝不反向改写用户已拖定位置，仅在窗口外才同步校准。
                if !draggingNow && !inGuardWindow {
                    sender.doubleValue = shown
                    value.stringValue = "\(Int((shown * 100).rounded()))%"
                }
            } else if isFinalCommit && !draggingNow {
                self.clearBrightnessShade(display.id)
                self.brightnessGuardUntil.removeValue(forKey: display.id)
                self.refreshBrightness()
            }
        }
    }

    // MARK: - 底部蓝牙离席锁屏开关

    private func updatePresenceLockButton() {
        guard let tile = presenceLockTile else { return }
        let enabled = AppSettings.shared.presenceEnabled
        tile.setSymbol(enabled ? "lock.shield.fill" : "lock.shield")
        tile.setActive(enabled, accent: .controlAccentColor)
        tile.toolTip = enabled
            ? L("蓝牙离席自动锁屏已开启（点击关闭）", "Bluetooth Away Lock is enabled (click to disable)")
            : L("点击开启蓝牙离席自动锁屏", "Click to enable Bluetooth Away Lock")
    }

    @objc private func toggleBluetoothPresenceLock() {
        guard live else { return }
        AppSettings.shared.presenceEnabled.toggle()
        BluetoothPresenceService.shared.syncRunningState()
        updatePresenceLockButton()
    }

    @objc private func openPortsAndProcesses() {
        close()
        AppDelegate.shared?.openSettingsMaintenance(.performance)
    }

    // MARK: - 布局、外观与退场临界阻尼动画

    private func updateRingAppearance() {
        guard let rings, let panel else { return }
        let dark = panel.effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
        let solid = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        guard ringDark != dark || ringSolid != solid else { return }
        ringDark = dark; ringSolid = solid
        rings.refreshAppearance(dark:dark,solid:solid)
    }

    private func resize(animated: Bool = false) {
        guard let p = panel, let screen = presentationScreen, let c = content else { return }
        let width = preferredPanelWidth(for: screen)
        if abs(p.frame.width - width) > 0.5 {
            p.setContentSize(NSSize(width: width, height: max(200, p.frame.height)))
        }
        // 先失效固有尺寸并强制布局，确保刚切换的展开/折叠子卡片与多屏列表在当前宽度下精确结算高度。
        c.invalidateIntrinsicContentSize()
        p.contentView?.needsLayout = true
        p.contentView?.layoutSubtreeIfNeeded()
        let contentHeight = ceil(c.fittingSize.height)
        let topInset: CGFloat = presentationNotch == nil ? Self.panelGeometry.inset : 16
        let bottomInset: CGFloat = Self.panelGeometry.inset
        let maxHeight = max(240, screen.visibleFrame.height - 24)
        let targetHeight = min(maxHeight, max(200, contentHeight + topInset + bottomInset))
        let size = CGSize(width: width, height: targetHeight)
        let frame = ControlCenterPlacement.frame(screen: screen.frame, visible: screen.visibleFrame, size: size, notch: presentationNotch, anchor: anchor)
        if p.frame != frame {
            if animated && !FinderMotion.shouldReduceMotion && p.isVisible && abs(p.frame.height - frame.height) > 1 {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.14
                    context.timingFunction = FinderMotion.Timing.easeOutExpo
                    p.animator().setFrame(frame, display: true)
                }
            } else {
                p.setFrame(frame, display: true)
                p.contentView?.layoutSubtreeIfNeeded()
            }
        }
        surface?.refreshAppearance()
        updateRingAppearance()
    }

    func close(restoreHUD: Bool = true) {
        openWork?.cancel(); openWork = nil; closeWork?.cancel(); closeWork = nil
        pendingVolumeWork?.cancel(); pendingVolumeWork = nil
        for work in pendingBrightnessWorks.values { work.cancel() }
        pendingBrightnessWorks.removeAll()
        lastBrightnessSendAt.removeAll()
        brightnessGuardUntil.removeAll()
        brightnessCommitTickets.removeAll()
        deepDimmingGate.clearAll()
        brightnessRefreshing = false

        guard let old = panel else { return }
        let oldSurface = surface
        let shouldAnimateExit = live && !FinderMotion.shouldReduceMotion && old.isVisible
        generation += 1
        isShowingAudioPicker = false
        brightnessLease.cancel()
        blockedUntilExit = hoverTarget?.2.contains(NSEvent.mouseLocation) == true

        mediaCard?.releaseResources(); mediaCard = nil
        panel = nil
        if let token = mediaToken { SpatialDockMediaService.shared.unsubscribe(token) }; mediaToken = nil
        if let token = batteryToken { NotificationCenter.default.removeObserver(token) }; batteryToken = nil
        if let token = audioStateToken { NotificationCenter.default.removeObserver(token) }; audioStateToken = nil
        if let token = settingsChangeToken { NotificationCenter.default.removeObserver(token) }; settingsChangeToken = nil
        for token in volumeMountTokens { NSWorkspace.shared.notificationCenter.removeObserver(token) }
        volumeMountTokens.removeAll()
        if observingControlCenterAudio {
            observingControlCenterAudio = false
            SystemHUDMonitorService.shared.endControlCenterAudioObservation()
        }
        provider?.onChange = nil; provider?.stop(); provider = nil

        content = nil; surface = nil; rings = nil; ringDark = nil; ringSolid = nil
        keepAwakeBadge = nil; thermalIconButton = nil; thermalFanRow = nil; thermalSummaryLabel = nil
        fanModeButtons.removeAll(); isThermalRowExpanded = false
        batteryIconView = nil; battery = nil; batteryDetailLabel = nil
        keepAwakeToggleBtn = nil; chargeLimitToggleBtn = nil
        brightnessRows = nil
        soundNormalStack = nil; soundPickerStack = nil
        volumeSlider = nil; volumePercentLabel = nil; audioDeviceButton = nil; currentAudioState = nil
        mediaRow = nil; meetingRow = nil; meetingTitleLabel = nil; meetingTimeLabel = nil; meetingJoinButton = nil; activeMeeting = nil
        transferCard = nil; transferButton = nil; volumesStack = nil; removableVolumes.removeAll(); volumeRowButtons.removeAll()
        GlassMorphMenu.dismissActive()
        menuBarExtrasScanGeneration &+= 1
        menuBarExtrasCard = nil; menuBarExtrasTitleLabel = nil; menuBarExtrasHideBadge = nil
        menuBarExtrasRefreshButton = nil; menuBarExtrasOptionsButton = nil
        menuBarExtrasStatusLabel = nil; menuBarExtrasGrantButton = nil; menuBarExtrasGridStack = nil
        presenceLockTile = nil; track = nil; adjustments.removeAll()
        brightnessFixtureIO = nil
        stopHoverPeeks()
        if live { DynamicIslandHUD.shared.setControlCenterPresented(false,restore:restoreHUD); syncPressure(); syncMonitors() }

        if shouldAnimateExit, let layer = oldSurface?.layer {
            dismissGeneration &+= 1
            let exitGen = dismissGeneration
            dismissingPanel = old
            old.ignoresMouseEvents = true
            let bounds = layer.bounds
            var toT = CATransform3DMakeTranslation(bounds.midX, bounds.midY, 0)
            toT = CATransform3DScale(toT, 0.97, 0.97, 1)
            toT = CATransform3DTranslate(toT, -bounds.midX, -bounds.midY, 0)
            let fromT = layer.presentation()?.transform ?? layer.transform
            let fromOpacity = layer.presentation()?.opacity ?? layer.opacity

            // 采用临界阻尼 retreat 弹簧收起，干脆利落且零过冲回弹。
            let scale = FinderMotion.makeSpring(
                keyPath: "transform",
                preset: .retreat,
                from: NSValue(caTransform3D: fromT),
                to: NSValue(caTransform3D: toT)
            )
            scale.duration = min(0.16, scale.settlingDuration)

            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = fromOpacity
            fade.toValue = 0.0
            fade.duration = 0.13
            fade.timingFunction = FinderMotion.Timing.exitAccelerate

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.transform = toT
            layer.opacity = 0
            CATransaction.commit()

            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak self, weak old] in
                Task { @MainActor [weak self, weak old] in
                    guard let self, self.dismissGeneration == exitGen, let old else { return }
                    if self.dismissingPanel === old { self.dismissingPanel = nil }
                    old.orderOut(nil)
                    old.close()
                }
            }
            layer.add(scale, forKey: "finderx.cc.exitScale")
            layer.add(fade, forKey: "finderx.cc.exitOpacity")
            CATransaction.commit()
        } else {
            old.orderOut(nil)
            old.close()
        }
    }

    // Isolated native layout QA: same panel and production views, synthetic
    // telemetry; no readers, listeners, hardware setters or user app actions.
    func presentFixture(screen: NSScreen, notch: IslandNotchGeometry?, appearance: NSAppearance?,
                        displays: [DisplayBrightnessService.Display], brightnessIO: BrightnessFixtureIO? = nil) -> NSPanel? {
        usage = .init(cpu: 35, memory: 62, gpu: 19, memoryPressure: .normal)
        open(screen:screen,notch:notch,anchor:nil,pinned:true,live:false)
        panel?.appearance = appearance
        brightnessFixtureIO = brightnessIO
        if let rows = brightnessRows { populateBrightness(displays, rows:rows) }
        return panel
    }
    var fixtureContent: NSView? { content }
    var fixtureBrightnessSliders: [NSSlider] {
        guard !live, let root = brightnessRows else { return [] }
        func descendants(_ view: NSView) -> [NSSlider] {
            (view as? NSSlider).map { [$0] } ?? view.subviews.flatMap(descendants)
        }
        return descendants(root)
    }
    var fixtureSurface: ReadableLiquidGlassCapsuleView? { surface }
    func fixtureMedia(_ track: SpatialMediaTrack?) { guard !live else { return }; updateMedia(track) }

    func stop() {
        DynamicIslandHUD.shared.cancelNotchPeek()
        deepDimming.clearAll()
        if let lockObserver { DistributedNotificationCenter.default().removeObserver(lockObserver);self.lockObserver=nil }
        inactive = true; close(restoreHUD:false)
        if let oldDismissing = dismissingPanel {
            dismissGeneration &+= 1
            dismissingPanel = nil
            oldDismissing.orderOut(nil)
            oldDismissing.close()
        }
        for t in observerTokens { NotificationCenter.default.removeObserver(t) }; observerTokens.removeAll()
        for t in workspaceTokens { NSWorkspace.shared.notificationCenter.removeObserver(t) }; workspaceTokens.removeAll()
        syncPressure(); syncMonitors()
    }

    @objc private func openSettings() { close(); actions?.settings() }
    // MARK: - 顶部内嵌第三方菜单栏图标托盘（Cloche 风格直出图标栏，零二次点击）

    private static let inlineMenuBarColumns = 7
    private static let inlineMenuBarTileSize: CGFloat = 34
    private static let inlineMenuBarIconSize: CGFloat = 26

    private func buildMenuBarExtrasInlineTray(in stack: NSStackView) {
        let card = BentoGlassCardView(cornerRadius: Self.panelGeometry.innerRadius)
        let inner = NSStackView()
        inner.orientation = .vertical
        inner.alignment = .leading
        inner.spacing = 8
        inner.detachesHiddenViews = true
        inner.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(inner)
        NSLayoutConstraint.activate([
            inner.topAnchor.constraint(equalTo: card.topAnchor, constant: 9),
            inner.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -10),
            inner.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            inner.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12)
        ])

        let title = NSTextField(labelWithString: L("菜单栏应用", "Menu Bar Apps"))
        title.font = .systemFont(ofSize: 11, weight: .semibold)
        title.textColor = LiquidGlassTokens.readableSecondaryText
        title.lineBreakMode = .byTruncatingTail
        title.setContentHuggingPriority(.defaultLow, for: .horizontal)
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        menuBarExtrasTitleLabel = title

        let badge = NSTextField(labelWithString: L("已收起原图标", "Hiding originals"))
        badge.font = .systemFont(ofSize: 10, weight: .medium)
        badge.textColor = LiquidGlassTokens.readableSecondaryText
        badge.isHidden = !AppSettings.shared.menuBarExtrasHideOriginalIcons
        badge.setContentHuggingPriority(.required, for: .horizontal)
        menuBarExtrasHideBadge = badge

        let refreshBtn = GlassIconCircleButton(
            symbol: "arrow.clockwise",
            pointSize: 10.5,
            weight: .medium,
            target: self,
            action: #selector(refreshMenuBarExtrasClicked)
        )
        refreshBtn.widthAnchor.constraint(equalToConstant: 20).isActive = true
        refreshBtn.heightAnchor.constraint(equalToConstant: 20).isActive = true
        refreshBtn.toolTip = L("刷新菜单栏应用", "Refresh menu bar apps")
        refreshBtn.setAccessibilityTitle(L("刷新菜单栏应用", "Refresh Menu Bar Apps"))
        menuBarExtrasRefreshButton = refreshBtn

        let optionsBtn = GlassIconCircleButton(
            symbol: "slider.horizontal.3",
            pointSize: 10.5,
            weight: .medium,
            target: self,
            action: #selector(showMenuBarExtrasOptions(_:))
        )
        optionsBtn.widthAnchor.constraint(equalToConstant: 20).isActive = true
        optionsBtn.heightAnchor.constraint(equalToConstant: 20).isActive = true
        optionsBtn.toolTip = L("菜单栏应用选项（含可选收起原图标）", "Menu Bar Apps options")
        optionsBtn.setAccessibilityTitle(L("菜单栏应用选项", "Menu Bar Apps Options"))
        menuBarExtrasOptionsButton = optionsBtn

        let header = row([title, badge, spacer(), refreshBtn, optionsBtn], spacing: 6)
        line(inner, header, height: 20)

        let status = NSTextField(wrappingLabelWithString: "")
        status.font = .systemFont(ofSize: 10.5, weight: .regular)
        status.textColor = LiquidGlassTokens.readableSecondaryText
        status.isHidden = true
        menuBarExtrasStatusLabel = status
        line(inner, status)

        let grant = NSButton(
            title: L("打开辅助功能设置", "Open Accessibility Settings"),
            target: self,
            action: #selector(openMenuBarExtrasAccessibilitySettings)
        )
        grant.bezelStyle = .rounded
        grant.controlSize = .small
        grant.isHidden = true
        menuBarExtrasGrantButton = grant
        inner.addArrangedSubview(grant)

        let grid = NSStackView()
        grid.orientation = .vertical
        grid.alignment = .leading
        grid.spacing = 6
        grid.detachesHiddenViews = true
        grid.isHidden = true
        menuBarExtrasGridStack = grid
        line(inner, grid)

        menuBarExtrasCard = card
        line(stack, card)

        // 先展示上次缓存的图标，再在后台无阻塞刷新，避免打开控制中心时闪动。
        if MenuBarExtrasDiscovery.isAccessibilityTrusted(), !menuBarExtrasItems.isEmpty {
            rebuildInlineMenuBarGrid(items: menuBarExtrasItems)
        }
    }

    private func updateMenuBarExtrasHideBadge() {
        menuBarExtrasHideBadge?.isHidden = !AppSettings.shared.menuBarExtrasHideOriginalIcons
    }

    private func setMenuBarExtrasHoverTitle(_ descriptor: MenuBarExtraDescriptor?) {
        guard let title = menuBarExtrasTitleLabel else { return }
        if let descriptor {
            title.stringValue = descriptor.appName
            title.textColor = .labelColor
        } else {
            title.stringValue = L("菜单栏应用", "Menu Bar Apps")
            title.textColor = LiquidGlassTokens.readableSecondaryText
        }
    }

    @objc private func refreshMenuBarExtrasClicked() {
        refreshMenuBarExtrasInline()
    }

    @objc private func openMenuBarExtrasAccessibilitySettings() {
        _ = PermissionManager.requestAccessibilityPrompt()
        PermissionManager.openSettings(for: .accessibility)
    }

    @objc private func showMenuBarExtrasOptions(_ sender: NSButton) {
        let menu = NSMenu()
        let hideItem = NSMenuItem(
            title: L("收起原菜单栏图标（高级）", "Hide Original Menu Bar Icons (Advanced)"),
            action: #selector(toggleMenuBarExtrasHideSwitch),
            keyEquivalent: ""
        )
        hideItem.target = self
        hideItem.state = AppSettings.shared.menuBarExtrasHideOriginalIcons ? .on : .off
        menu.addItem(hideItem)

        let refreshItem = NSMenuItem(
            title: L("刷新菜单栏应用", "Refresh Menu Bar Apps"),
            action: #selector(refreshMenuBarExtrasClicked),
            keyEquivalent: ""
        )
        refreshItem.target = self
        menu.addItem(refreshItem)

        let point = NSPoint(x: 0, y: sender.bounds.height + 4)
        menu.popUp(positioning: nil, at: point, in: sender)
    }

    @objc private func toggleMenuBarExtrasHideSwitch() {
        if AppSettings.shared.menuBarExtrasHideOriginalIcons {
            _ = MenuBarExtrasHideController.shared.restoreAll()
            AppSettings.shared.menuBarExtrasHideOriginalIcons = false
            updateMenuBarExtrasHideBadge()
            showMenuBarExtrasFeedback(L("已恢复原菜单栏图标。", "Original menu bar icons restored."))
            return
        }

        // Non-modal confirmation. alert.runModal() is app-modal and freezes Spatial Dock.
        MenuBarExtrasHideConfirmation.confirmEnable(host: panel) { [weak self] accepted in
            guard accepted else { return }
            self?.enableMenuBarExtrasHidingAfterConfirmation()
        }
    }

    private func enableMenuBarExtrasHidingAfterConfirmation() {
        let turnOn: @MainActor () -> Void = { [weak self] in
            let ids = self?.menuBarExtrasItems.map(\.bundleID) ?? []
            let ok = MenuBarExtrasHideController.shared.enableHiding(bundleIDs: ids)
            if ok {
                AppSettings.shared.menuBarExtrasHideOriginalIcons = true
                self?.updateMenuBarExtrasHideBadge()
                self?.showMenuBarExtrasFeedback(L("已收起可写入的第三方菜单栏图标。", "Hid third-party menu bar icons that macOS allowed."))
            } else {
                AppSettings.shared.menuBarExtrasHideOriginalIcons = false
                self?.updateMenuBarExtrasHideBadge()
                self?.showMenuBarExtrasFeedback(
                    MenuBarExtrasHideController.shared.lastErrorMessage
                        ?? L("未能开启收起，已保持关闭。", "Couldn’t enable hiding. Switch left off.")
                )
            }
        }

        if MenuBarExtrasHideController.shared.hasFolderAccess {
            turnOn()
        } else {
            MenuBarExtrasHideController.shared.requestFolderAccess { [weak self] allowed in
                if allowed {
                    turnOn()
                } else {
                    AppSettings.shared.menuBarExtrasHideOriginalIcons = false
                    self?.updateMenuBarExtrasHideBadge()
                    self?.showMenuBarExtrasFeedback(
                        MenuBarExtrasHideController.shared.lastErrorMessage
                            ?? L("未获得文件夹权限，已保持开关关闭。", "Folder access denied. Switch left off.")
                    )
                }
            }
        }
    }

    private func showMenuBarExtrasFeedback(_ message: String) {
        guard let status = menuBarExtrasStatusLabel else { return }
        status.stringValue = message
        status.isHidden = message.isEmpty
        resize(animated: true)
    }

    private func refreshMenuBarExtrasInline() {
        guard live, menuBarExtrasCard != nil else { return }
        menuBarExtrasScanGeneration &+= 1
        let gen = menuBarExtrasScanGeneration
        let trusted = MenuBarExtrasDiscovery.isAccessibilityTrusted()
        menuBarExtrasGrantButton?.isHidden = trusted
        if !trusted {
            menuBarExtrasStatusLabel?.stringValue = L(
                "需要辅助功能权限才能读取其他应用的菜单栏图标。",
                "Accessibility permission is required to read other apps’ menu bar icons."
            )
            menuBarExtrasStatusLabel?.isHidden = false
            rebuildInlineMenuBarGrid(items: [])
            resize(animated: true)
            return
        }

        if menuBarExtrasItems.isEmpty {
            menuBarExtrasStatusLabel?.stringValue = L("正在扫描…", "Scanning…")
            menuBarExtrasStatusLabel?.isHidden = false
        }
        menuBarExtrasRefreshButton?.isEnabled = false
        MenuBarExtrasDiscovery.scan { [weak self] found in
            DispatchQueue.main.async {
                guard let self, self.menuBarExtrasScanGeneration == gen, self.panel != nil else { return }
                self.menuBarExtrasRefreshButton?.isEnabled = true
                let doc = MenuBarExtrasHideController.shared.readDocument()
                let filtered = found.filter { !MenuBarExtrasHideController.shared.isUserHidden($0.bundleID, in: doc) }
                self.menuBarExtrasItems = filtered
                if AppSettings.shared.menuBarExtrasHideOriginalIcons {
                    _ = MenuBarExtrasHideController.shared.syncHidden(bundleIDs: filtered.map(\.bundleID))
                }
                self.rebuildInlineMenuBarGrid(items: filtered)
                if filtered.isEmpty {
                    self.menuBarExtrasStatusLabel?.stringValue = L("当前没有发现第三方菜单栏图标。", "No third-party menu bar icons found.")
                    self.menuBarExtrasStatusLabel?.isHidden = false
                } else {
                    self.menuBarExtrasStatusLabel?.stringValue = ""
                    self.menuBarExtrasStatusLabel?.isHidden = true
                }
                self.resize(animated: true)
            }
        }
    }

    private func rebuildInlineMenuBarGrid(items: [MenuBarExtraDescriptor]) {
        guard let grid = menuBarExtrasGridStack else { return }
        grid.arrangedSubviews.forEach {
            grid.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        grid.isHidden = items.isEmpty
        guard !items.isEmpty else { return }

        var currentRow: NSStackView?
        for (index, item) in items.enumerated() {
            if index % Self.inlineMenuBarColumns == 0 {
                let rowStack = NSStackView()
                rowStack.orientation = .horizontal
                rowStack.alignment = .centerY
                rowStack.spacing = 8
                rowStack.translatesAutoresizingMaskIntoConstraints = false
                grid.addArrangedSubview(rowStack)
                currentRow = rowStack
            }
            let button = InlineMenuBarExtraButton(
                descriptor: item,
                icon: menuBarExtraIcon(for: item),
                tileSize: Self.inlineMenuBarTileSize,
                iconSize: Self.inlineMenuBarIconSize,
                target: self,
                action: #selector(inlineMenuBarExtraClicked(_:)),
                onHoverChanged: { [weak self] hovered in
                    self?.setMenuBarExtrasHoverTitle(hovered)
                }
            )
            currentRow?.addArrangedSubview(button)
        }
    }

    private func menuBarExtraIcon(for item: MenuBarExtraDescriptor) -> NSImage {
        if let cached = menuBarExtrasIconCache[item.bundleID] { return cached }
        let app = NSRunningApplication(processIdentifier: item.pid)
        let image = app?.icon ?? NSWorkspace.shared.icon(forFile: app?.bundleURL?.path ?? "")
        image.size = NSSize(width: Self.inlineMenuBarIconSize, height: Self.inlineMenuBarIconSize)
        menuBarExtrasIconCache[item.bundleID] = image
        return image
    }

    @objc private func inlineMenuBarExtraClicked(_ sender: InlineMenuBarExtraButton) {
        let descriptor = sender.descriptor
        MenuBarExtrasDiscovery.loadMenu(for: descriptor) { [weak self, weak sender] lines in
            DispatchQueue.main.async {
                guard let self, let sender, self.panel != nil else { return }
                let kind = MenuBarExtrasActivationPolicy.decide(menuLines: lines ?? [])
                switch kind {
                case .presentMenu:
                    guard let lines, !lines.isEmpty else {
                        self.performInlineMenuBarPress(descriptor)
                        return
                    }
                    let menuItems = MenuBarExtrasPanelController.glassMenuItems(
                        from: lines,
                        descriptor: descriptor,
                        onSuccess: { [weak self] in
                            self?.close()
                        },
                        onFailure: { [weak self] in
                            self?.showMenuBarExtrasFeedback(L(
                                "未能执行该菜单项，可直接点击菜单栏原图标。",
                                "Couldn’t perform that item. Use the original menu bar icon."
                            ))
                        }
                    )
                    GlassMorphMenu.present(items: menuItems, from: sender)
                case .pressIcon:
                    self.performInlineMenuBarPress(descriptor)
                }
            }
        }
    }

    private func performInlineMenuBarPress(_ descriptor: MenuBarExtraDescriptor) {
        let hide = MenuBarExtrasHideController.shared
        let owner = hide.readDocument()?.owner(of: descriptor.bundleID) ?? descriptor.bundleID
        let needsLend = hide.isEnabled && hide.ledger.contains(owner)
        if needsLend {
            guard !menuBarExtrasLending else { return }
            menuBarExtrasLending = true
            _ = hide.lend(descriptor.bundleID, visible: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                MenuBarExtrasDiscovery.pressIcon(for: descriptor) { ok in
                    DispatchQueue.main.async {
                        _ = hide.lend(descriptor.bundleID, visible: false)
                        guard let self else { return }
                        self.menuBarExtrasLending = false
                        if ok {
                            self.close()
                        } else {
                            self.showMenuBarExtrasFeedback(L(
                                "未能打开该图标，可稍后重试。",
                                "Couldn’t open that icon. Try again shortly."
                            ))
                        }
                    }
                }
            }
            return
        }
        MenuBarExtrasDiscovery.pressIcon(for: descriptor) { [weak self] ok in
            DispatchQueue.main.async {
                guard let self else { return }
                if ok {
                    self.close()
                } else {
                    self.showMenuBarExtrasFeedback(L(
                        "未能打开该图标，可直接点击菜单栏原图标。",
                        "Couldn’t open that icon. Use the original menu bar icon."
                    ))
                }
            }
        }
    }

    @objc private func openFiles() { close(); actions?.main() }
    @objc private func openSearch() { close(); actions?.search() }
    @objc private func openTransfers() { let p = provider; close(); p?.open(.transfer) }
    @objc private func moreActions(_ sender: NSButton) {
        guard let window = sender.window, let menu = actions?.menu() else { return }
        let location = window.convertToScreen(sender.convert(sender.bounds,to:nil)).origin
        close()
        menu.popUp(positioning:nil,at:location,in:nil)
    }
}

@MainActor
private final class InlineMenuBarExtraButton: NSButton {
    let descriptor: MenuBarExtraDescriptor
    private let iconView = NSImageView()
    private let onHoverChanged: (MenuBarExtraDescriptor?) -> Void
    private var trackingAreaRef: NSTrackingArea?
    private var hovered = false

    init(
        descriptor: MenuBarExtraDescriptor,
        icon: NSImage,
        tileSize: CGFloat,
        iconSize: CGFloat,
        target: AnyObject?,
        action: Selector,
        onHoverChanged: @escaping (MenuBarExtraDescriptor?) -> Void
    ) {
        self.descriptor = descriptor
        self.onHoverChanged = onHoverChanged
        super.init(frame: .zero)
        title = ""
        isBordered = false
        bezelStyle = .inline
        focusRingType = .none
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.masksToBounds = true
        self.target = target
        self.action = action
        toolTip = [descriptor.appName, descriptor.displaySubtitle].compactMap { $0 }.joined(separator: " · ")
        setAccessibilityTitle(descriptor.appName)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: tileSize).isActive = true
        heightAnchor.constraint(equalToConstant: tileSize).isActive = true

        iconView.image = icon
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)
        NSLayoutConstraint.activate([
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: iconSize),
            iconView.heightAnchor.constraint(equalToConstant: iconSize)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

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
        hovered = true
        onHoverChanged(descriptor)
        updateVisualState()
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        onHoverChanged(nil)
        updateVisualState()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateVisualState()
    }

    private func updateVisualState() {
        let bgColor: CGColor = hovered
            ? NSColor.labelColor.withAlphaComponent(0.11).cgColor
            : NSColor.clear.cgColor
        if FinderMotion.shouldReduceMotion {
            layer?.backgroundColor = bgColor
            iconView.layer?.transform = CATransform3DIdentity
            return
        }
        iconView.wantsLayer = true
        let targetScale: CGFloat = hovered ? 1.07 : 1.0
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = hovered ? 0.12 : 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            self.layer?.backgroundColor = bgColor
            if let iconLayer = self.iconView.layer {
                let b = iconLayer.bounds
                var t = CATransform3DMakeTranslation(b.midX, b.midY, 0)
                t = CATransform3DScale(t, targetScale, targetScale, 1)
                t = CATransform3DTranslate(t, -b.midX, -b.midY, 0)
                iconLayer.transform = t
            }
        }
    }
}

private extension NSColor {
    static var systemAmberOrOrange: NSColor { .systemOrange }
}

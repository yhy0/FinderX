import AppKit
import QuartzCore

/// MorphGlass-inspired floating Liquid Glass bridge divider rendered in the seam
/// between two adjacent desktop tiled windows. Non-activating and focus-safe.
@MainActor
final class LinkedWindowDividerPanel: NSPanel {
    enum Orientation: Equatable {
        case verticalSeam    // left / right split; drags horizontally
        case horizontalSeam  // top / bottom split; drags vertically
    }

    enum VisualState: Equatable {
        case resting
        case hover
        case dragging(minSizeClamped: Bool)
    }

    struct Presentation: Equatable {
        let orientation: Orientation
        let midpoint: CGPoint
        let gap: CGFloat
        let spanLength: CGFloat
    }

    var onDragBegan: ((CGPoint) -> Void)?
    var onDragMoved: ((CGPoint, NSEvent.ModifierFlags) -> Void)?
    var onDragEnded: ((CGPoint, NSEvent.ModifierFlags) -> Void)?
    var onDoubleClick: (() -> Void)?
    /// Stable seam identity assigned by the divider pool.
    var seamKey: String = ""

    private let bridgeView = LinkedWindowDividerBridgeView()
    private var currentPresentation: Presentation?
    private var state: VisualState = .resting
    private var collapseWorkItem: DispatchWorkItem?
    private var isDragging = false

    private static let panelPrimaryExtent: CGFloat = 156
    private static let panelCrossExtent: CGFloat = 216
    private static let proximityRadius: CGFloat = 48
    private static let leaveCollapseDelay: TimeInterval = 0.20

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: Self.panelCrossExtent, height: Self.panelPrimaryExtent),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        level = .floating
        collectionBehavior = [.stationary, .ignoresCycle, .fullScreenNone]
        ignoresMouseEvents = false
        acceptsMouseMovedEvents = true
        keepActiveGlassAppearance()

        bridgeView.translatesAutoresizingMaskIntoConstraints = true
        bridgeView.autoresizingMask = [.width, .height]
        bridgeView.onDragBegan = { [weak self] point in
            guard let self else { return }
            self.collapseWorkItem?.cancel()
            self.isDragging = true
            self.setState(.dragging(minSizeClamped: false), animated: true)
            self.onDragBegan?(point)
        }
        bridgeView.onDragMoved = { [weak self] point, flags in
            self?.onDragMoved?(point, flags)
        }
        bridgeView.onDragEnded = { [weak self] point, flags in
            guard let self else { return }
            self.isDragging = false
            self.onDragEnded?(point, flags)
            self.setState(.hover, animated: true)
            self.scheduleHoverCollapse()
        }
        bridgeView.onDoubleClick = { [weak self] in
            self?.onDoubleClick?()
        }
        bridgeView.onPointerHover = { [weak self] inside in
            guard let self, !self.isDragging else { return }
            if inside {
                self.collapseWorkItem?.cancel()
                self.setState(.hover, animated: true)
            } else {
                self.scheduleHoverCollapse()
            }
        }
        contentView = bridgeView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    var presentation: Presentation? { currentPresentation }

    func show(presentation: Presentation) {
        currentPresentation = presentation
        let size: CGSize = presentation.orientation == .verticalSeam
            ? CGSize(width: Self.panelCrossExtent, height: Self.panelPrimaryExtent)
            : CGSize(width: Self.panelPrimaryExtent, height: Self.panelCrossExtent)
        let origin = CGPoint(
            x: (presentation.midpoint.x - size.width * 0.5).rounded(),
            y: (presentation.midpoint.y - size.height * 0.5).rounded()
        )
        let targetFrame = NSRect(origin: origin, size: size)
        if frame != targetFrame {
            setFrame(targetFrame, display: true, animate: false)
        }
        bridgeView.frame = NSRect(origin: .zero, size: size)
        bridgeView.configure(presentation: presentation, state: state, animated: false)
        if !isVisible {
            alphaValue = 1
            orderFrontRegardless()
        }
    }

    func updateMidpoint(_ midpoint: CGPoint, gap: CGFloat? = nil, spanLength: CGFloat? = nil) {
        guard let prev = currentPresentation else { return }
        let updated = Presentation(
            orientation: prev.orientation,
            midpoint: midpoint,
            gap: gap ?? prev.gap,
            spanLength: spanLength ?? prev.spanLength
        )
        currentPresentation = updated
        let origin = CGPoint(
            x: (midpoint.x - frame.width * 0.5).rounded(),
            y: (midpoint.y - frame.height * 0.5).rounded()
        )
        if frame.origin != origin {
            setFrameOrigin(origin)
        }
        if updated.gap != prev.gap || updated.spanLength != prev.spanLength {
            bridgeView.configure(presentation: updated, state: state, animated: false)
        }
    }

    func setDragFeedback(lowPercent: Int, highPercent: Int, minSizeClamped: Bool) {
        setState(.dragging(minSizeClamped: minSizeClamped), animated: true)
        bridgeView.updateRatioBadge(lowPercent: lowPercent, highPercent: highPercent, minSizeClamped: minSizeClamped)
    }

    func endExternalDragFeedback() {
        isDragging = false
        bridgeView.hideRatioBadge(animated: true)
        setState(.resting, animated: true)
    }

    func updateProximity(mouseLocation: CGPoint) {
        guard isVisible, let presentation = currentPresentation, !isDragging else { return }
        let dx = abs(mouseLocation.x - presentation.midpoint.x)
        let dy = abs(mouseLocation.y - presentation.midpoint.y)
        let crossDistance = presentation.orientation == .verticalSeam ? dx : dy
        let alongDistance = presentation.orientation == .verticalSeam ? dy : dx
        let halfSpan = max(44, min(presentation.spanLength * 0.5, 140))
        let nearSeam = crossDistance <= Self.proximityRadius && alongDistance <= halfSpan
        if nearSeam {
            collapseWorkItem?.cancel()
            setState(.hover, animated: true)
            let local = convertPoint(fromScreen: mouseLocation)
            bridgeView.updatePointerHighlight(localPoint: local)
        } else if state == .hover {
            scheduleHoverCollapse()
        }
    }

    /// Temporarily fades a sibling bridge while another seam is being dragged.
    func setSiblingFaded(_ faded: Bool) {
        ignoresMouseEvents = faded
        let target: CGFloat = faded ? 0 : 1
        guard abs(alphaValue - target) > 0.01 else { return }
        let duration: TimeInterval = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.14
        if duration > 0 {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = duration
                animator().alphaValue = target
            }
        } else {
            alphaValue = target
        }
    }

    func collapseHover() {
        collapseWorkItem?.cancel()
        guard !isDragging, state == .hover else { return }
        setState(.resting, animated: true)
    }

    /// Distance used to pick the single nearest bridge for proximity expansion.
    func proximityDistance(to mouseLocation: CGPoint) -> CGFloat? {
        guard isVisible, !ignoresMouseEvents, let presentation = currentPresentation else { return nil }
        let dx = abs(mouseLocation.x - presentation.midpoint.x)
        let dy = abs(mouseLocation.y - presentation.midpoint.y)
        let crossDistance = presentation.orientation == .verticalSeam ? dx : dy
        let alongDistance = presentation.orientation == .verticalSeam ? dy : dx
        let halfSpan = max(44, min(presentation.spanLength * 0.5, 140))
        guard crossDistance <= Self.proximityRadius, alongDistance <= halfSpan else { return nil }
        return hypot(crossDistance, alongDistance * 0.35)
    }

    func hideDivider() {
        collapseWorkItem?.cancel()
        isDragging = false
        state = .resting
        bridgeView.hideRatioBadge(animated: false)
        currentPresentation = nil
        if isVisible {
            orderOut(nil)
        }
    }

    private func setState(_ next: VisualState, animated: Bool) {
        guard state != next else { return }
        state = next
        if let presentation = currentPresentation {
            bridgeView.configure(presentation: presentation, state: next, animated: animated)
        }
    }

    private func scheduleHoverCollapse() {
        collapseWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, !self.isDragging else { return }
            self.setState(.resting, animated: true)
        }
        collapseWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.leaveCollapseDelay, execute: item)
    }
}

// MARK: - MorphGlass Bridge Content View

@MainActor
private final class LinkedWindowDividerBridgeView: NSView {
    var onDragBegan: ((CGPoint) -> Void)?
    var onDragMoved: ((CGPoint, NSEvent.ModifierFlags) -> Void)?
    var onDragEnded: ((CGPoint, NSEvent.ModifierFlags) -> Void)?
    var onDoubleClick: (() -> Void)?
    var onPointerHover: ((Bool) -> Void)?

    private let pointerGlowLayer = CAGradientLayer()
    private let restingSheenLayer = CALayer()

    private let capsuleView = FloatingGlassPillView(cornerRadius: 6, enablesRimGlint: true)
    private let reduceTransparencyLayer = CALayer()
    private let contrastBorderLayer = CALayer()
    private let gripDotsLayer = CAShapeLayer()

    private let ratioPillView = FloatingGlassPillView(cornerRadius: 11, enablesRimGlint: true)
    private let ratioLabel = NSTextField(labelWithString: "")

    private var presentation = LinkedWindowDividerPanel.Presentation(
        orientation: .verticalSeam,
        midpoint: .zero,
        gap: 12,
        spanLength: 600
    )
    private var visualState: LinkedWindowDividerPanel.VisualState = .resting
    private var trackingAreaRef: NSTrackingArea?
    private var isPointerDown = false
    private var didMoveDuringPress = false
    private var downScreenPoint: CGPoint = .zero
    private var accessibilityObserver: NSObjectProtocol?

    private static let hotzonePadding: CGFloat = 24

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        setupLayersAndSubviews()
        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshAppearance()
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let accessibilityObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(accessibilityObserver)
        }
    }

    private func setupLayersAndSubviews() {
        pointerGlowLayer.type = .radial
        pointerGlowLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        pointerGlowLayer.endPoint = CGPoint(x: 1, y: 1)
        pointerGlowLayer.opacity = 0

        restingSheenLayer.cornerCurve = .continuous
        restingSheenLayer.cornerRadius = 1.5
        layer?.addSublayer(restingSheenLayer)

        capsuleView.alphaValue = 0
        addSubview(capsuleView)
        capsuleView.wantsLayer = true

        reduceTransparencyLayer.isHidden = true
        capsuleView.contentContainer.wantsLayer = true
        capsuleView.contentContainer.layer?.masksToBounds = true
        // Pointer-following highlight stays clipped inside the glass capsule.
        capsuleView.contentContainer.layer?.addSublayer(pointerGlowLayer)
        capsuleView.contentContainer.layer?.addSublayer(reduceTransparencyLayer)

        contrastBorderLayer.isHidden = true
        contrastBorderLayer.backgroundColor = NSColor.clear.cgColor
        contrastBorderLayer.borderWidth = 1
        capsuleView.layer?.addSublayer(contrastBorderLayer)

        capsuleView.contentContainer.layer?.addSublayer(gripDotsLayer)

        ratioPillView.alphaValue = 0
        ratioPillView.isHidden = true
        addSubview(ratioPillView)

        ratioLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        ratioLabel.alignment = .center
        ratioLabel.lineBreakMode = .byClipping
        ratioLabel.drawsBackground = false
        ratioLabel.isBezeled = false
        ratioLabel.isEditable = false
        ratioLabel.isSelectable = false
        ratioLabel.translatesAutoresizingMaskIntoConstraints = false
        ratioPillView.contentContainer.addSubview(ratioLabel)
        NSLayoutConstraint.activate([
            ratioLabel.leadingAnchor.constraint(equalTo: ratioPillView.contentContainer.leadingAnchor, constant: 9),
            ratioLabel.trailingAnchor.constraint(equalTo: ratioPillView.contentContainer.trailingAnchor, constant: -9),
            ratioLabel.centerYAnchor.constraint(equalTo: ratioPillView.contentContainer.centerYAnchor)
        ])

        refreshAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let activeRect = currentBridgeFrame().insetBy(dx: -Self.hotzonePadding, dy: -Self.hotzonePadding)
        return activeRect.contains(point) ? self : nil
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        let cursor: NSCursor = presentation.orientation == .verticalSeam ? .resizeLeftRight : .resizeUpDown
        addCursorRect(currentBridgeFrame().insetBy(dx: -Self.hotzonePadding, dy: -Self.hotzonePadding), cursor: cursor)
    }

    func configure(
        presentation: LinkedWindowDividerPanel.Presentation,
        state: LinkedWindowDividerPanel.VisualState,
        animated: Bool
    ) {
        self.presentation = presentation
        self.visualState = state
        let duration: TimeInterval = (animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) ? 0.17 : 0
        let capsuleRect = currentCapsuleFrame()
        let cornerRadius = min(capsuleRect.width, capsuleRect.height) * 0.5

        let isResting = (state == .resting)
        let clampedState: Bool
        if case .dragging(let c) = state { clampedState = c } else { clampedState = false }
        let targetCapsuleAlpha: CGFloat = isResting ? 0.0 : (clampedState ? 0.62 : 1.0)
        let sheenRect = currentRestingSheenFrame()

        let applyLayout = {
            self.restingSheenLayer.frame = sheenRect
            self.restingSheenLayer.cornerRadius = min(sheenRect.width, sheenRect.height) * 0.5
            self.restingSheenLayer.opacity = isResting ? 1.0 : 0.0
            self.capsuleView.frame = capsuleRect
            self.capsuleView.setCornerRadius(cornerRadius)
            self.capsuleView.alphaValue = targetCapsuleAlpha
            self.reduceTransparencyLayer.frame = self.capsuleView.contentContainer.bounds
            self.reduceTransparencyLayer.cornerRadius = cornerRadius
            self.reduceTransparencyLayer.cornerCurve = .continuous
            self.contrastBorderLayer.frame = self.capsuleView.bounds
            self.contrastBorderLayer.cornerRadius = cornerRadius
            self.contrastBorderLayer.cornerCurve = .continuous
            self.gripDotsLayer.opacity = isResting ? 0.0 : 1.0
            self.layoutGripDots(in: capsuleRect)
            self.layoutRatioBadge(capsuleRect: capsuleRect)
        }

        if duration > 0 {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = duration
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                ctx.allowsImplicitAnimation = true
                applyLayout()
            }
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            applyLayout()
            CATransaction.commit()
        }

        let isDraggingState: Bool
        if case .dragging = state {
            isDraggingState = true
        } else {
            isDraggingState = false
        }
        capsuleView.setSoftAccentTint(isDraggingState, color: .controlAccentColor, animated: duration > 0)
        refreshAppearance()
        window?.invalidateCursorRects(for: self)
    }

    func updatePointerHighlight(localPoint: CGPoint) {
        guard visualState != .resting else {
            pointerGlowLayer.opacity = 0
            return
        }
        let glowSize: CGFloat = 56
        let capsulePoint = capsuleView.contentContainer.convert(localPoint, from: self)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pointerGlowLayer.frame = CGRect(
            x: capsulePoint.x - glowSize * 0.5,
            y: capsulePoint.y - glowSize * 0.5,
            width: glowSize,
            height: glowSize
        )
        pointerGlowLayer.opacity = 0.45
        CATransaction.commit()
    }

    func updateRatioBadge(lowPercent: Int, highPercent: Int, minSizeClamped: Bool) {
        let clampedSuffix = minSizeClamped ? " · \(L("最小", "Min"))" : ""
        ratioLabel.stringValue = "\(lowPercent)% · \(highPercent)%\(clampedSuffix)"
        ratioLabel.textColor = minSizeClamped ? .secondaryLabelColor : .labelColor
        layoutRatioBadge(capsuleRect: currentCapsuleFrame())

        if ratioPillView.isHidden || ratioPillView.alphaValue < 0.99 {
            ratioPillView.isHidden = false
            let duration: TimeInterval = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.14
            if duration > 0 {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = duration
                    ratioPillView.animator().alphaValue = 1
                }
            } else {
                ratioPillView.alphaValue = 1
            }
        }
    }

    func hideRatioBadge(animated: Bool) {
        let duration: TimeInterval = (animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) ? 0.14 : 0
        if duration > 0 {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = duration
                ratioPillView.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if self.ratioPillView.alphaValue <= 0.02 {
                        self.ratioPillView.isHidden = true
                    }
                }
            })
        } else {
            ratioPillView.alphaValue = 0
            ratioPillView.isHidden = true
        }
    }

    // MARK: - Geometry Helpers

    private func currentRestingSheenFrame() -> CGRect {
        let maxLength = max(28, min(presentation.spanLength - 24, 40))
        let thickness: CGFloat = 3.0
        let length: CGFloat = min(36, maxLength)
        let size = presentation.orientation == .verticalSeam
            ? CGSize(width: thickness, height: length)
            : CGSize(width: length, height: thickness)
        return CGRect(
            x: (bounds.midX - size.width * 0.5).rounded(),
            y: (bounds.midY - size.height * 0.5).rounded(),
            width: size.width,
            height: size.height
        )
    }

    private func currentCapsuleFrame() -> CGRect {
        let maxLength = max(48, min(presentation.spanLength - 16, 108))
        let thickness: CGFloat
        let length: CGFloat
        switch visualState {
        case .resting:
            thickness = 8
            length = min(42, maxLength)
        case .hover:
            thickness = 12
            length = min(84, maxLength)
        case .dragging:
            thickness = 13
            length = min(92, maxLength)
        }
        let size = presentation.orientation == .verticalSeam
            ? CGSize(width: thickness, height: length)
            : CGSize(width: length, height: thickness)
        return CGRect(
            x: (bounds.midX - size.width * 0.5).rounded(),
            y: (bounds.midY - size.height * 0.5).rounded(),
            width: size.width,
            height: size.height
        )
    }

    /// Hit / hover geometry keeps a comfortable target even while the resting
    /// visual is an ultra-light hairline glass sheen.
    private func currentBridgeFrame() -> CGRect {
        let cap = currentCapsuleFrame()
        if visualState == .resting {
            let size = presentation.orientation == .verticalSeam
                ? CGSize(width: 12, height: 56)
                : CGSize(width: 56, height: 12)
            return CGRect(
                x: (bounds.midX - size.width * 0.5).rounded(),
                y: (bounds.midY - size.height * 0.5).rounded(),
                width: size.width,
                height: size.height
            )
        }
        return cap
    }

    private func layoutGripDots(in capsuleRect: CGRect) {
        let path = CGMutablePath()
        let dotDiameter: CGFloat = 2.0
        let colSpacing: CGFloat = 3.6
        let rowSpacing: CGFloat = 4.6
        let cols = presentation.orientation == .verticalSeam ? 2 : 4
        let rows = presentation.orientation == .verticalSeam ? 4 : 2
        let totalW = CGFloat(cols - 1) * colSpacing + dotDiameter
        let totalH = CGFloat(rows - 1) * rowSpacing + dotDiameter
        let startX = (capsuleRect.width - totalW) * 0.5
        let startY = (capsuleRect.height - totalH) * 0.5
        for c in 0..<cols {
            for r in 0..<rows {
                let x = startX + CGFloat(c) * colSpacing
                let y = startY + CGFloat(r) * rowSpacing
                path.addEllipse(in: CGRect(x: x, y: y, width: dotDiameter, height: dotDiameter))
            }
        }
        gripDotsLayer.frame = CGRect(origin: .zero, size: capsuleRect.size)
        gripDotsLayer.path = path
    }

    private func layoutRatioBadge(capsuleRect: CGRect) {
        let fitting = ratioLabel.fittingSize
        let badgeW = max(72, ceil(fitting.width) + 20)
        let badgeH: CGFloat = 24
        let origin: CGPoint
        if presentation.orientation == .verticalSeam {
            let preferredX = capsuleRect.maxX + 12
            let x = (preferredX + badgeW <= bounds.maxX - 4) ? preferredX : max(4, capsuleRect.minX - badgeW - 12)
            origin = CGPoint(x: x.rounded(), y: (capsuleRect.midY - badgeH * 0.5).rounded())
        } else {
            let preferredY = capsuleRect.maxY + 12
            let y = (preferredY + badgeH <= bounds.maxY - 4) ? preferredY : max(4, capsuleRect.minY - badgeH - 12)
            origin = CGPoint(x: (capsuleRect.midX - badgeW * 0.5).rounded(), y: y.rounded())
        }
        ratioPillView.frame = CGRect(origin: origin, size: CGSize(width: badgeW, height: badgeH))
    }

    private func refreshAppearance() {
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let increaseContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance

            reduceTransparencyLayer.isHidden = !reduceTransparency
            if reduceTransparency {
                reduceTransparencyLayer.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.95).cgColor
            }

            contrastBorderLayer.isHidden = !increaseContrast
            if increaseContrast {
                contrastBorderLayer.borderColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.65 : 0.45).cgColor
            }

            let isDrag: Bool
            if case .dragging = visualState { isDrag = true } else { isDrag = false }
            let isHover = visualState == .hover

            let sheenColor: NSColor
            if increaseContrast {
                sheenColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.50 : 0.40)
            } else {
                sheenColor = isDark
                    ? NSColor.white.withAlphaComponent(0.22)
                    : NSColor.black.withAlphaComponent(0.14)
            }
            restingSheenLayer.backgroundColor = sheenColor.cgColor

            let dotAlpha: CGFloat = isDrag ? 0.90 : (isHover ? 0.68 : 0.0)
            let dotColor = isDrag ? NSColor.controlAccentColor : NSColor.labelColor
            gripDotsLayer.fillColor = dotColor.withAlphaComponent(dotAlpha).cgColor

            pointerGlowLayer.colors = [
                (isDrag ? NSColor.controlAccentColor : NSColor.white).withAlphaComponent(isDark ? 0.32 : 0.45).cgColor,
                NSColor.clear.cgColor
            ]
            if visualState == .resting {
                pointerGlowLayer.opacity = 0
            }
        }
    }

    // MARK: - Pointer Events

    override func mouseEntered(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        if currentBridgeFrame().insetBy(dx: -Self.hotzonePadding, dy: -Self.hotzonePadding).contains(local) {
            onPointerHover?(true)
            updatePointerHighlight(localPoint: local)
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        let inside = currentBridgeFrame().insetBy(dx: -Self.hotzonePadding, dy: -Self.hotzonePadding).contains(local)
        onPointerHover?(inside)
        if inside {
            updatePointerHighlight(localPoint: local)
        }
    }

    override func mouseExited(with event: NSEvent) {
        if !isPointerDown {
            onPointerHover?(false)
        }
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            isPointerDown = false
            didMoveDuringPress = false
            onDoubleClick?()
            return
        }
        isPointerDown = true
        didMoveDuringPress = false
        downScreenPoint = NSEvent.mouseLocation
        let cursor: NSCursor = presentation.orientation == .verticalSeam ? .resizeLeftRight : .resizeUpDown
        cursor.push()
        onDragBegan?(downScreenPoint)
    }

    override func mouseDragged(with event: NSEvent) {
        guard isPointerDown else { return }
        let point = NSEvent.mouseLocation
        didMoveDuringPress = didMoveDuringPress || hypot(point.x - downScreenPoint.x, point.y - downScreenPoint.y) > 1
        onDragMoved?(point, event.modifierFlags)
    }

    override func mouseUp(with event: NSEvent) {
        guard isPointerDown else { return }
        isPointerDown = false
        NSCursor.pop()
        onDragEnded?(NSEvent.mouseLocation, event.modifierFlags)
    }
}

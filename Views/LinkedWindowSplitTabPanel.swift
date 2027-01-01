import AppKit
import QuartzCore

/// Interactive floating top-center tab perched over a split shell's folder tongue.
/// At rest it blends seamlessly into the glass tongue; clicking expands it into a compact
/// Liquid Glass layout switcher bar without activating Finder X.
@MainActor
final class LinkedWindowSplitTabPanel: NSPanel {
    var groupKey: String = ""
    var onSelectPreset: ((LinkedWindowSplitLayoutPreset) -> Void)?
    var onExpandedChanged: ((Bool) -> Void)?
    var onGroupDragBegan: ((CGPoint) -> Void)?
    var onGroupDragChanged: ((CGPoint) -> Void)?
    var onGroupDragEnded: ((CGPoint) -> Void)?

    private(set) var isExpanded = false
    private let tabView = LinkedWindowSplitTabView()
    private var currentTabAnchor = LinkedWindowSplitShellShape.TopTabAnchor(midX: 0, topY: 0, earHeight: 0, spanWidth: 0)
    private var currentWorkArea: CGRect = .zero
    private var currentPresets: [LinkedWindowSplitLayoutPreset] = []
    private var activePreset: LinkedWindowSplitLayoutPreset?

    static let collapsedSize = CGSize(width: 64, height: 12)
    private static let expandedHeight: CGFloat = 34
    private static let panelPadding: CGFloat = 14

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 96, height: 48),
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
        ignoresMouseEvents = false
        acceptsMouseMovedEvents = true
        level = .floating
        collectionBehavior = [.stationary, .ignoresCycle, .fullScreenNone]
        animationBehavior = .none
        isExcludedFromWindowsMenu = true
        keepActiveGlassAppearance()

        tabView.autoresizingMask = [.width, .height]
        tabView.onToggleExpand = { [weak self] in
            guard let self else { return }
            self.setExpanded(!self.isExpanded, animated: true)
        }
        tabView.onSelectPreset = { [weak self] preset in
            guard let self else { return }
            self.setExpanded(false, animated: true)
            self.onSelectPreset?(preset)
        }
        tabView.onGroupDragBegan = { [weak self] start in
            self?.onGroupDragBegan?(start)
        }
        tabView.onGroupDragChanged = { [weak self] point in
            self?.onGroupDragChanged?(point)
        }
        tabView.onGroupDragEnded = { [weak self] point in
            self?.onGroupDragEnded?(point)
        }
        contentView = tabView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Pure geometry helper: computes the panel frame centered directly on the shell's glass ear
    /// (single source of truth via `TopTabAnchor`). When collapsed, the pill center is locked
    /// to `tabAnchor.earCenterY` so it NEVER detaches downward into window content.
    static func anchorFrame(
        for union: CGRect,
        workArea: CGRect,
        contentSize: CGSize
    ) -> CGRect {
        let baseY = union.maxY + LinkedWindowSplitShellMetrics.inset
        let avail = (workArea.maxY - 1) - baseY
        let earH = avail >= 7 ? min(LinkedWindowSplitShellMetrics.tabHeight, avail) : 0
        let anchor = LinkedWindowSplitShellShape.TopTabAnchor(
            midX: union.midX,
            topY: baseY,
            earHeight: earH,
            spanWidth: union.width
        )
        let expanded = contentSize.height > collapsedSize.height + 2
        return anchorFrame(for: anchor, workArea: workArea, contentSize: contentSize, expanded: expanded)
    }

    static func anchorFrame(
        tabMidX: CGFloat,
        tabTopY: CGFloat,
        workArea: CGRect,
        contentSize: CGSize
    ) -> CGRect {
        let avail = (workArea.maxY - 1) - tabTopY
        let earH = avail >= 7 ? min(LinkedWindowSplitShellMetrics.tabHeight, avail) : 0
        let anchor = LinkedWindowSplitShellShape.TopTabAnchor(
            midX: tabMidX,
            topY: tabTopY,
            earHeight: earH,
            spanWidth: contentSize.width
        )
        let expanded = contentSize.height > collapsedSize.height + 2
        return anchorFrame(for: anchor, workArea: workArea, contentSize: contentSize, expanded: expanded)
    }

    static func anchorFrame(
        for tabAnchor: LinkedWindowSplitShellShape.TopTabAnchor,
        workArea: CGRect,
        contentSize: CGSize,
        expanded: Bool
    ) -> CGRect {
        let totalW = contentSize.width + panelPadding * 2
        let totalH = contentSize.height + panelPadding * 2

        let contentOriginY: CGFloat
        if expanded {
            let desiredTop = tabAnchor.earTopY + 2
            let clampedTop = min(workArea.maxY - 4, desiredTop)
            contentOriginY = (clampedTop - contentSize.height).rounded()
        } else {
            // Lock collapsed pill dead-center vertically inside the glass ear.
            contentOriginY = (tabAnchor.earCenterY - contentSize.height * 0.5).rounded()
        }

        let minContentX = workArea.minX + 8
        let maxContentX = max(minContentX, workArea.maxX - 8 - contentSize.width)
        let desiredContentX = (tabAnchor.midX - contentSize.width * 0.5).rounded()
        let clampedContentX = min(maxContentX, max(minContentX, desiredContentX))

        return CGRect(
            x: clampedContentX - panelPadding,
            y: contentOriginY - panelPadding,
            width: totalW,
            height: totalH
        )
    }

    func show(
        tabAnchor: LinkedWindowSplitShellShape.TopTabAnchor,
        workArea: CGRect,
        windowCount: Int,
        activePreset: LinkedWindowSplitLayoutPreset?
    ) {
        let presets = LinkedWindowSplitLayoutPreset.presets(forWindowCount: windowCount)
        guard !presets.isEmpty else {
            hideTab()
            return
        }
        currentTabAnchor = tabAnchor
        currentWorkArea = workArea
        currentPresets = presets
        self.activePreset = activePreset

        if !tabAnchor.isVisible && !isExpanded {
            if isVisible { orderOut(nil) }
            return
        }

        let contentSize = currentContentSize()
        let targetFrame = Self.anchorFrame(
            for: currentTabAnchor,
            workArea: workArea,
            contentSize: contentSize,
            expanded: isExpanded
        )
        if !Self.framesNear(frame, targetFrame) {
            setFrame(targetFrame, display: true, animate: false)
        }
        tabView.configure(
            presets: presets,
            activePreset: activePreset,
            expanded: isExpanded,
            contentSize: contentSize,
            animated: false
        )
        if !isVisible {
            alphaValue = 1
            orderFrontRegardless()
        }
    }

    /// Lightweight anchor update during 60Hz live shell tracking (or smooth slide on preset switch).
    func updateAnchor(
        tabAnchor: LinkedWindowSplitShellShape.TopTabAnchor,
        workArea: CGRect,
        animated: Bool = false
    ) {
        guard !currentPresets.isEmpty else { return }
        currentTabAnchor = tabAnchor
        currentWorkArea = workArea

        if !tabAnchor.isVisible && !isExpanded {
            if isVisible { orderOut(nil) }
            return
        }

        let contentSize = currentContentSize()
        let targetFrame = Self.anchorFrame(
            for: currentTabAnchor,
            workArea: workArea,
            contentSize: contentSize,
            expanded: isExpanded
        )
        if !isVisible {
            setFrame(targetFrame, display: true, animate: false)
            alphaValue = 1
            orderFrontRegardless()
            return
        }
        guard !Self.framesNear(frame, targetFrame) else { return }
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.20
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                self.animator().setFrame(targetFrame, display: true)
            }
        } else {
            setFrame(targetFrame, display: false, animate: false)
        }
    }

    func setExpanded(_ expanded: Bool, animated: Bool) {
        guard isExpanded != expanded else { return }
        isExpanded = expanded
        let contentSize = currentContentSize()
        let targetFrame = Self.anchorFrame(
            for: currentTabAnchor,
            workArea: currentWorkArea,
            contentSize: contentSize,
            expanded: expanded
        )
        let shouldAnimate = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        if shouldAnimate {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = expanded ? 0.21 : 0.16
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                self.animator().setFrame(targetFrame, display: true)
            }
        } else {
            setFrame(targetFrame, display: true, animate: false)
        }
        tabView.configure(
            presets: currentPresets,
            activePreset: activePreset,
            expanded: expanded,
            contentSize: contentSize,
            animated: shouldAnimate
        )
        onExpandedChanged?(expanded)
    }

    func hideTab() {
        if isExpanded {
            isExpanded = false
            onExpandedChanged?(false)
        }
        if isVisible {
            orderOut(nil)
        }
    }

    func containsScreenPoint(_ point: CGPoint) -> Bool {
        guard isVisible, frame.contains(point) else { return false }
        let local = convertPoint(fromScreen: point)
        return tabView.hitTest(local) != nil
    }

    private func currentContentSize() -> CGSize {
        guard isExpanded else { return Self.collapsedSize }
        let barW = LinkedWindowSplitTabView.expandedWidth(for: currentPresets)
        return CGSize(width: barW, height: Self.expandedHeight)
    }

    private static func framesNear(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 0.25 &&
        abs(a.minY - b.minY) < 0.25 &&
        abs(a.width - b.width) < 0.25 &&
        abs(a.height - b.height) < 0.25
    }
}

/// Pure math for click-vs-drag detection and safe group translation bounds on the top glass tab.
enum LinkedWindowSplitTabDragMath {
    static let dragThreshold: CGFloat = 3.5

    static func isDrag(start: CGPoint, current: CGPoint) -> Bool {
        hypot(current.x - start.x, current.y - start.y) >= dragThreshold
    }

    /// Clamps a group translation delta so the top glass ear never disappears under the menu bar
    /// and the group remains comfortably reachable on screen.
    static func clampedTranslation(
        rawDelta: CGPoint,
        groupFrames: [CGWindowID: CGRect],
        workArea: CGRect
    ) -> CGPoint {
        var union = CGRect.null
        for frame in groupFrames.values {
            union = union.union(frame)
        }
        guard !union.isNull, !workArea.isEmpty else {
            return CGPoint(x: rawDelta.x.rounded(), y: rawDelta.y.rounded())
        }

        let topClearance = LinkedWindowSplitShellMetrics.inset + LinkedWindowSplitShellMetrics.tabHeight + 2
        let maxTopY = workArea.maxY - topClearance
        let maxDeltaY = maxTopY - union.maxY
        let minVisibleTopY = workArea.minY + 64
        let minDeltaY = minVisibleTopY - union.maxY

        let minVisibleX: CGFloat = 96
        let minDeltaX = (workArea.minX + minVisibleX) - union.maxX
        let maxDeltaX = (workArea.maxX - minVisibleX) - union.minX

        let clampedX = min(maxDeltaX, max(minDeltaX, rawDelta.x)).rounded()
        let clampedY: CGFloat
        if minDeltaY <= maxDeltaY {
            clampedY = min(maxDeltaY, max(minDeltaY, rawDelta.y)).rounded()
        } else {
            clampedY = min(maxDeltaY, rawDelta.y).rounded()
        }
        return CGPoint(x: clampedX, y: clampedY)
    }

    static func translatedFrames(
        _ frames: [CGWindowID: CGRect],
        by delta: CGPoint
    ) -> [CGWindowID: CGRect] {
        let dx = delta.x.rounded()
        let dy = delta.y.rounded()
        var out: [CGWindowID: CGRect] = [:]
        out.reserveCapacity(frames.count)
        for (id, frame) in frames {
            out[id] = frame.offsetBy(dx: dx, dy: dy)
        }
        return out
    }

    /// Computes tight screen-space hit strips covering ONLY the exposed top Liquid Glass rim
    /// of a split window group ([w.maxY + resizeClearance, min(workArea.maxY, w.maxY + inset)]).
    /// Leaves the bottom resizeClearance (~2pt) clear for macOS's native top-edge resize cursor,
    /// excludes top edges occluded by another window above them (e.g. bottom row in a vertical split),
    /// and merges horizontally adjacent bridge gaps so dragging across the glass rim feels continuous.
    static func exposedTopRimRects(
        for frames: [CGRect],
        workArea: CGRect,
        inset: CGFloat = LinkedWindowSplitShellMetrics.inset,
        resizeClearance: CGFloat = 2,
        maxBridgeGap: CGFloat = 44
    ) -> [CGRect] {
        guard !frames.isEmpty, !workArea.isEmpty else { return [] }

        var rawStrips: [CGRect] = []
        for (idx, w) in frames.enumerated() {
            let rimMinY = (w.maxY + resizeClearance).rounded()
            let rimMaxY = min(workArea.maxY, (w.maxY + inset).rounded())
            guard rimMaxY - rimMinY >= 3 else { continue }

            // Subtract horizontal spans occluded by any other window sitting directly above this window.
            var intervals: [(CGFloat, CGFloat)] = [(w.minX.rounded(), w.maxX.rounded())]
            for (otherIdx, other) in frames.enumerated() where otherIdx != idx {
                guard other.minY >= w.maxY - 2, other.minY <= w.maxY + maxBridgeGap + 4 else { continue }
                let oMin = other.minX - 2
                let oMax = other.maxX + 2
                var next: [(CGFloat, CGFloat)] = []
                for (a, b) in intervals {
                    if oMax <= a || oMin >= b {
                        next.append((a, b))
                    } else {
                        if a < oMin { next.append((a, oMin)) }
                        if oMax < b { next.append((oMax, b)) }
                    }
                }
                intervals = next
            }

            for (a, b) in intervals {
                let minX = max(workArea.minX, a)
                let maxX = min(workArea.maxX, b)
                if maxX - minX >= 24 {
                    rawStrips.append(CGRect(x: minX, y: rimMinY, width: maxX - minX, height: rimMaxY - rimMinY))
                }
            }
        }

        guard rawStrips.count > 1 else { return rawStrips }
        let sorted = rawStrips.sorted { a, b in
            if abs(a.minY - b.minY) > 1.5 { return a.minY > b.minY }
            return a.minX < b.minX
        }
        var merged: [CGRect] = []
        for strip in sorted {
            if let last = merged.last,
               abs(last.minY - strip.minY) <= 1.5,
               abs(last.maxY - strip.maxY) <= 1.5,
               strip.minX <= last.maxX + maxBridgeGap {
                let unionMinX = min(last.minX, strip.minX)
                let unionMaxX = max(last.maxX, strip.maxX)
                let unionMinY = min(last.minY, strip.minY)
                let unionMaxY = max(last.maxY, strip.maxY)
                merged[merged.count - 1] = CGRect(
                    x: unionMinX,
                    y: unionMinY,
                    width: unionMaxX - unionMinX,
                    height: unionMaxY - unionMinY
                )
            } else {
                merged.append(strip)
            }
        }
        return merged
    }
}

@MainActor
private final class LinkedWindowSplitTabView: NSView {
    var onToggleExpand: (() -> Void)?
    var onSelectPreset: ((LinkedWindowSplitLayoutPreset) -> Void)?
    var onGroupDragBegan: ((CGPoint) -> Void)?
    var onGroupDragChanged: ((CGPoint) -> Void)?
    var onGroupDragEnded: ((CGPoint) -> Void)?

    private var mouseDownScreenPoint: CGPoint?
    private var isDraggingGroup = false

    private let expandedPill = FloatingGlassPillView(cornerRadius: 15, enablesRimGlint: true)
    private let hoverPill = FloatingGlassPillView(cornerRadius: 5, enablesRimGlint: true)
    private let restingHandleLayer = CALayer()
    private let stackView = NSStackView()
    private var presetButtons: [LinkedWindowSplitPresetButton] = []

    private var presets: [LinkedWindowSplitLayoutPreset] = []
    private var activePreset: LinkedWindowSplitLayoutPreset?
    private var isExpanded = false
    private var isHovered = false
    private var contentSize = CGSize(width: 64, height: 12)
    private var trackingAreaRef: NSTrackingArea?

    static func expandedWidth(for presets: [LinkedWindowSplitLayoutPreset]) -> CGFloat {
        let perButton: CGFloat = presets.count >= 3 ? 78 : 74
        return max(156, CGFloat(presets.count) * perButton + CGFloat(max(0, presets.count - 1)) * 4 + 14)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false

        hoverPill.alphaValue = 0
        addSubview(hoverPill)

        restingHandleLayer.cornerCurve = .continuous
        restingHandleLayer.cornerRadius = 1.5
        layer?.addSublayer(restingHandleLayer)

        expandedPill.alphaValue = 0
        expandedPill.isHidden = true
        addSubview(expandedPill)

        stackView.orientation = .horizontal
        stackView.alignment = .centerY
        stackView.distribution = .fillEqually
        stackView.spacing = 4
        stackView.translatesAutoresizingMaskIntoConstraints = true
        expandedPill.contentContainer.addSubview(stackView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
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

    override func layout() {
        super.layout()
        layoutChrome()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let rect = contentRect().insetBy(dx: isExpanded ? -4 : -8, dy: isExpanded ? -4 : -6)
        guard rect.contains(point) else { return nil }
        if isExpanded {
            for btn in presetButtons {
                let p = btn.convert(point, from: self)
                if btn.bounds.contains(p) {
                    return btn
                }
            }
        }
        return self
    }

    func configure(
        presets: [LinkedWindowSplitLayoutPreset],
        activePreset: LinkedWindowSplitLayoutPreset?,
        expanded: Bool,
        contentSize: CGSize,
        animated: Bool
    ) {
        let presetsChanged = self.presets != presets
        self.presets = presets
        self.activePreset = activePreset
        self.isExpanded = expanded
        self.contentSize = contentSize

        if presetsChanged {
            rebuildButtons()
        }
        for btn in presetButtons {
            btn.isSelectedPreset = (btn.preset == activePreset)
        }

        if expanded {
            expandedPill.isHidden = false
        }

        let apply = {
            self.layoutChrome()
            self.expandedPill.alphaValue = expanded ? 1 : 0
            self.hoverPill.alphaValue = (!expanded && self.isHovered) ? 0.92 : 0
            self.restingHandleLayer.opacity = expanded ? 0 : 1
        }

        if animated {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = expanded ? 0.20 : 0.15
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                ctx.allowsImplicitAnimation = true
                apply()
            }, completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, !self.isExpanded else { return }
                    self.expandedPill.isHidden = true
                }
            })
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            apply()
            CATransaction.commit()
            expandedPill.isHidden = !expanded
        }
        refreshAppearance()
    }

    private func rebuildButtons() {
        for btn in presetButtons {
            stackView.removeArrangedSubview(btn)
            btn.removeFromSuperview()
        }
        presetButtons.removeAll()
        for preset in presets {
            let btn = LinkedWindowSplitPresetButton(preset: preset)
            btn.onClick = { [weak self] chosen in
                self?.onSelectPreset?(chosen)
            }
            presetButtons.append(btn)
            stackView.addArrangedSubview(btn)
        }
    }

    private func contentRect() -> CGRect {
        CGRect(
            x: ((bounds.width - contentSize.width) * 0.5).rounded(),
            y: ((bounds.height - contentSize.height) * 0.5).rounded(),
            width: contentSize.width,
            height: contentSize.height
        )
    }

    private func layoutChrome() {
        let rect = contentRect()
        expandedPill.frame = rect
        stackView.frame = expandedPill.contentContainer.bounds.insetBy(dx: 6, dy: 4)

        let hoverRect = CGRect(
            x: (bounds.midX - 26).rounded(),
            y: (bounds.midY - 5).rounded(),
            width: 52,
            height: 10
        )
        hoverPill.frame = hoverRect

        let handleW: CGFloat = isHovered ? 24 : 20
        let handleH: CGFloat = 2.5
        restingHandleLayer.cornerRadius = handleH * 0.5
        restingHandleLayer.frame = CGRect(
            x: (bounds.midX - handleW * 0.5).rounded(),
            y: ((bounds.midY - handleH * 0.5) * 2).rounded() * 0.5,
            width: handleW,
            height: handleH
        )
    }

    private func refreshAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance
            let alpha: CGFloat = isHovered ? (isDark ? 0.80 : 0.65) : (isDark ? 0.34 : 0.24)
            let base = isDark ? NSColor.white : NSColor.black
            restingHandleLayer.backgroundColor = base.withAlphaComponent(alpha).cgColor
        }
    }

    override func mouseEntered(with event: NSEvent) {
        updateHover(true)
        if !isExpanded && !isDraggingGroup {
            NSCursor.openHand.set()
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        let inside = contentRect().insetBy(dx: -8, dy: -6).contains(local)
        updateHover(inside)
        if !isExpanded && !isDraggingGroup {
            if inside {
                NSCursor.openHand.set()
            } else {
                NSCursor.arrow.set()
            }
        }
    }

    override func mouseExited(with event: NSEvent) {
        updateHover(false)
        if !isDraggingGroup {
            NSCursor.arrow.set()
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard !isExpanded else { return }
        mouseDownScreenPoint = NSEvent.mouseLocation
        isDraggingGroup = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !isExpanded, let start = mouseDownScreenPoint else { return }
        let current = NSEvent.mouseLocation
        if !isDraggingGroup && LinkedWindowSplitTabDragMath.isDrag(start: start, current: current) {
            isDraggingGroup = true
            NSCursor.closedHand.push()
            onGroupDragBegan?(start)
        }
        if isDraggingGroup {
            onGroupDragChanged?(current)
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard mouseDownScreenPoint != nil else { return }
        mouseDownScreenPoint = nil
        if isDraggingGroup {
            isDraggingGroup = false
            NSCursor.pop()
            onGroupDragEnded?(NSEvent.mouseLocation)
        } else {
            onToggleExpand?()
        }
    }

    private func updateHover(_ hovered: Bool) {
        guard isHovered != hovered else { return }
        isHovered = hovered
        guard !isExpanded else { return }
        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if animate {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                self.hoverPill.animator().alphaValue = hovered ? 0.92 : 0
                self.layoutChrome()
            }
        } else {
            hoverPill.alphaValue = hovered ? 0.92 : 0
            layoutChrome()
        }
        refreshAppearance()
    }
}

/// Compact Liquid Glass preset button with crisp custom vector mini-window glyph.
@MainActor
private final class LinkedWindowSplitPresetButton: NSView {
    let preset: LinkedWindowSplitLayoutPreset
    var onClick: ((LinkedWindowSplitLayoutPreset) -> Void)?
    var isSelectedPreset: Bool = false {
        didSet { refreshStyle() }
    }

    private let glyphView: PresetGlyphView
    private let titleLabel: NSTextField
    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?

    init(preset: LinkedWindowSplitLayoutPreset) {
        self.preset = preset
        self.glyphView = PresetGlyphView(preset: preset)
        self.titleLabel = NSTextField(labelWithString: preset.title)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous

        titleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        titleLabel.alignment = .left
        titleLabel.lineBreakMode = .byTruncatingTail
        addSubview(glyphView)
        addSubview(titleLabel)
        refreshStyle()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func layout() {
        super.layout()
        let glyphSize = CGSize(width: 15, height: 11)
        let labelFit = titleLabel.fittingSize
        let spacing: CGFloat = 5
        let totalW = glyphSize.width + spacing + labelFit.width
        let startX = max(6, ((bounds.width - totalW) * 0.5).rounded())
        glyphView.frame = CGRect(
            x: startX,
            y: ((bounds.height - glyphSize.height) * 0.5).rounded(),
            width: glyphSize.width,
            height: glyphSize.height
        )
        titleLabel.frame = CGRect(
            x: glyphView.frame.maxX + spacing,
            y: ((bounds.height - labelFit.height) * 0.5).rounded(),
            width: max(0, bounds.width - glyphView.frame.maxX - spacing - 4),
            height: labelFit.height
        )
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshStyle()
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        refreshStyle()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        refreshStyle()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        FinderHaptics.alignment()
        onClick?(preset)
    }

    private func refreshStyle() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance
            if isHovered {
                layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.16 : 0.10).cgColor
            } else if isSelectedPreset {
                layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.24 : 0.16).cgColor
            } else {
                layer?.backgroundColor = NSColor.clear.cgColor
            }
            let tint: NSColor = isSelectedPreset ? .controlAccentColor : .labelColor
            titleLabel.textColor = tint.withAlphaComponent(isHovered || isSelectedPreset ? 0.96 : 0.84)
            glyphView.tintColor = tint.withAlphaComponent(isHovered || isSelectedPreset ? 0.94 : 0.78)
        }
    }
}

@MainActor
private final class PresetGlyphView: NSView {
    private let preset: LinkedWindowSplitLayoutPreset
    var tintColor: NSColor = .labelColor {
        didSet { needsDisplay = true }
    }

    init(preset: LinkedWindowSplitLayoutPreset) {
        self.preset = preset
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let b = bounds.insetBy(dx: 0.5, dy: 0.5)
        let g: CGFloat = 1.6
        let rects: [CGRect]
        switch preset {
        case .columns2:
            let w = (b.width - g) / 2
            rects = [
                CGRect(x: b.minX, y: b.minY, width: w, height: b.height),
                CGRect(x: b.minX + w + g, y: b.minY, width: w, height: b.height)
            ]
        case .rows2:
            let h = (b.height - g) / 2
            rects = [
                CGRect(x: b.minX, y: b.minY + h + g, width: b.width, height: h),
                CGRect(x: b.minX, y: b.minY, width: b.width, height: h)
            ]
        case .columns3:
            let w = (b.width - g * 2) / 3
            rects = [
                CGRect(x: b.minX, y: b.minY, width: w, height: b.height),
                CGRect(x: b.minX + w + g, y: b.minY, width: w, height: b.height),
                CGRect(x: b.minX + (w + g) * 2, y: b.minY, width: w, height: b.height)
            ]
        case .mainAndStack3:
            let w = (b.width - g) / 2
            let h = (b.height - g) / 2
            rects = [
                CGRect(x: b.minX, y: b.minY, width: w, height: b.height),
                CGRect(x: b.minX + w + g, y: b.minY + h + g, width: w, height: h),
                CGRect(x: b.minX + w + g, y: b.minY, width: w, height: h)
            ]
        case .bento3:
            let w = (b.width - g) / 2
            let h = (b.height - g) / 2
            rects = [
                CGRect(x: b.minX, y: b.minY + h + g, width: b.width, height: h),
                CGRect(x: b.minX, y: b.minY, width: w, height: h),
                CGRect(x: b.minX + w + g, y: b.minY, width: w, height: h)
            ]
        case .grid2x2:
            let w = (b.width - g) / 2
            let h = (b.height - g) / 2
            rects = [
                CGRect(x: b.minX, y: b.minY + h + g, width: w, height: h),
                CGRect(x: b.minX + w + g, y: b.minY + h + g, width: w, height: h),
                CGRect(x: b.minX, y: b.minY, width: w, height: h),
                CGRect(x: b.minX + w + g, y: b.minY, width: w, height: h)
            ]
        case .columns4:
            let w = (b.width - g * 3) / 4
            rects = (0..<4).map { i in
                CGRect(x: b.minX + CGFloat(i) * (w + g), y: b.minY, width: w, height: b.height)
            }
        }
        ctx.setFillColor(tintColor.withAlphaComponent(0.24).cgColor)
        ctx.setStrokeColor(tintColor.cgColor)
        ctx.setLineWidth(1.0)
        for r in rects {
            let p = CGPath(roundedRect: r, cornerWidth: 1.8, cornerHeight: 1.8, transform: nil)
            ctx.addPath(p)
            ctx.fillPath()
            ctx.addPath(p)
            ctx.strokePath()
        }
    }
}

// MARK: - Exposed Top Liquid Glass Rim Drag Strip

/// Transparent, tightly bounded non-activating panel covering ONLY the exposed top Liquid Glass rim
/// segments ([window.maxY + 2, window.maxY + 8]). Lets users drag the entire split window group
/// directly from the exposed glass rim without interfering with desktop clicks or macOS's native
/// top-edge vertical resize cursor.
@MainActor
final class LinkedWindowSplitRimDragPanel: NSPanel {
    var groupKey: String = ""
    var onGroupDragBegan: ((CGPoint) -> Void)?
    var onGroupDragChanged: ((CGPoint) -> Void)?
    var onGroupDragEnded: ((CGPoint) -> Void)?

    private let rimView = LinkedWindowSplitRimDragView()
    private var currentScreenStrips: [CGRect] = []

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: 8),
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
        ignoresMouseEvents = false
        acceptsMouseMovedEvents = true
        level = .floating
        collectionBehavior = [.stationary, .ignoresCycle, .fullScreenNone]
        animationBehavior = .none
        isExcludedFromWindowsMenu = true

        rimView.autoresizingMask = [.width, .height]
        rimView.onGroupDragBegan = { [weak self] start in
            self?.onGroupDragBegan?(start)
        }
        rimView.onGroupDragChanged = { [weak self] point in
            self?.onGroupDragChanged?(point)
        }
        rimView.onGroupDragEnded = { [weak self] point in
            self?.onGroupDragEnded?(point)
        }
        contentView = rimView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func update(frames: [CGRect], workArea: CGRect, animated: Bool = false) {
        let strips = LinkedWindowSplitTabDragMath.exposedTopRimRects(for: frames, workArea: workArea)
        guard !strips.isEmpty else {
            hideRim()
            return
        }
        var union = CGRect.null
        for s in strips { union = union.union(s) }
        guard !union.isNull, union.width >= 24, union.height >= 3 else {
            hideRim()
            return
        }

        let targetFrame = union.integral
        let localStrips = strips.map { s in
            CGRect(
                x: s.minX - targetFrame.minX,
                y: s.minY - targetFrame.minY,
                width: s.width,
                height: s.height
            )
        }
        currentScreenStrips = strips
        rimView.updateStrips(localStrips)

        if !isVisible {
            setFrame(targetFrame, display: false, animate: false)
            orderFrontRegardless()
            return
        }
        guard !Self.framesNear(frame, targetFrame) else { return }
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                self.animator().setFrame(targetFrame, display: false)
            }
        } else {
            setFrame(targetFrame, display: false, animate: false)
        }
    }

    func hideRim() {
        currentScreenStrips = []
        rimView.updateStrips([])
        if isVisible {
            orderOut(nil)
        }
    }

    func containsScreenPoint(_ point: CGPoint) -> Bool {
        guard isVisible, frame.contains(point) else { return false }
        return currentScreenStrips.contains(where: { $0.contains(point) })
    }

    private static func framesNear(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 0.25 &&
        abs(a.minY - b.minY) < 0.25 &&
        abs(a.width - b.width) < 0.25 &&
        abs(a.height - b.height) < 0.25
    }
}

@MainActor
private final class LinkedWindowSplitRimDragView: NSView {
    var onGroupDragBegan: ((CGPoint) -> Void)?
    var onGroupDragChanged: ((CGPoint) -> Void)?
    var onGroupDragEnded: ((CGPoint) -> Void)?

    private var localStrips: [CGRect] = []
    private var trackingRefs: [NSTrackingArea] = []
    private var mouseDownScreenPoint: CGPoint?
    private var isDraggingGroup = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateStrips(_ strips: [CGRect]) {
        guard localStrips != strips else { return }
        localStrips = strips
        rebuildTrackingAreas()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        rebuildTrackingAreas()
    }

    private func rebuildTrackingAreas() {
        for area in trackingRefs {
            removeTrackingArea(area)
        }
        trackingRefs.removeAll()
        for rect in localStrips where !rect.isEmpty {
            let area = NSTrackingArea(
                rect: rect,
                options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingRefs.append(area)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard localStrips.contains(where: { $0.contains(point) }) else { return nil }
        return self
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseEntered(with event: NSEvent) {
        if !isDraggingGroup {
            NSCursor.openHand.set()
        }
    }

    override func mouseMoved(with event: NSEvent) {
        guard !isDraggingGroup else { return }
        let local = convert(event.locationInWindow, from: nil)
        if localStrips.contains(where: { $0.contains(local) }) {
            NSCursor.openHand.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    override func mouseExited(with event: NSEvent) {
        if !isDraggingGroup {
            NSCursor.arrow.set()
        }
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownScreenPoint = NSEvent.mouseLocation
        isDraggingGroup = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownScreenPoint else { return }
        let current = NSEvent.mouseLocation
        if !isDraggingGroup && LinkedWindowSplitTabDragMath.isDrag(start: start, current: current) {
            isDraggingGroup = true
            NSCursor.closedHand.push()
            onGroupDragBegan?(start)
        }
        if isDraggingGroup {
            onGroupDragChanged?(current)
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard mouseDownScreenPoint != nil else { return }
        mouseDownScreenPoint = nil
        if isDraggingGroup {
            isDraggingGroup = false
            NSCursor.pop()
            onGroupDragEnded?(NSEvent.mouseLocation)
        }
        // Clicking without dragging on the glass rim intentionally does NOT toggle the layout bar.
    }
}

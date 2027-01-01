import AppKit
import QuartzCore

/// Visual shell that wraps one desktop window-split group in a single Liquid Glass tray,
/// hugging each window's true contour (including L-shaped / uneven splits with concave fillets)
/// and growing a small folder tab out of the top-most horizontal edge.
///
/// The panel is sized once to the active display so 60Hz drag updates only mutate GPU
/// `CAShapeLayer.path` with zero WindowServer resize IPC and zero bitmap mask regeneration.
@MainActor
final class LinkedWindowSplitShellPanel: NSPanel {
    struct Group: Equatable {
        let key: String
        let windowIDs: [CGWindowID]
        let union: CGRect
        let frames: [CGRect]

        init(key: String, windowIDs: [CGWindowID], union: CGRect, frames: [CGRect] = []) {
            self.key = key
            self.windowIDs = windowIDs
            self.union = union
            self.frames = frames.isEmpty ? [union] : frames
        }
    }

    private let shellView = LinkedWindowSplitShellView()
    private var isFadingOut = false
    private var lastPinnedWindowNumber: Int?
    private var lastRenderedFrames: [CGRect] = []
    private var currentDisplayFrame: CGRect = .zero

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 220),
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
        ignoresMouseEvents = true
        level = .normal
        collectionBehavior = [.stationary, .ignoresCycle, .fullScreenNone]
        animationBehavior = .none
        isExcludedFromWindowsMenu = true
        contentView = shellView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    @discardableResult
    func show(
        group: Group,
        behindWindowNumber backmostWindowNumber: Int?,
        displayFrame: CGRect? = nil,
        workArea: CGRect? = nil
    ) -> LinkedWindowSplitShellShape.TopTabAnchor {
        isFadingOut = false
        let targetPanelFrame = Self.resolvedPanelFrame(displayFrame: displayFrame, fallbackUnion: group.union)
        ensurePanelFrame(targetPanelFrame)

        let rects = group.frames.isEmpty ? [group.union] : group.frames
        lastRenderedFrames = rects
        let maxTopY = workArea.map { $0.maxY - 1 }
        let anchor = shellView.updateContour(
            windowRects: rects,
            panelOrigin: frame.origin,
            maxTopY: maxTopY,
            animated: false
        )

        if !isVisible || alphaValue < 0.99 {
            alphaValue = 1
            orderFrontRegardless()
            pinBehind(backmostWindowNumber)
        } else if lastPinnedWindowNumber != backmostWindowNumber {
            pinBehind(backmostWindowNumber)
        }
        return anchor
    }

    /// Zero-lag GPU update for 60Hz live tracking during window drags / linked seam drags / group drags,
    /// and GPU-animated CoreAnimation transition for layout preset switches.
    /// Returns the computed top-tab anchor so callers never compute the contour twice.
    @discardableResult
    func updateLive(
        frames: [CGRect],
        behindWindowNumber backmostWindowNumber: Int?,
        displayFrame: CGRect? = nil,
        workArea: CGRect? = nil,
        animated: Bool = false
    ) -> LinkedWindowSplitShellShape.TopTabAnchor? {
        guard !frames.isEmpty else { return nil }
        isFadingOut = false

        var union = CGRect.null
        for f in frames { union = union.union(f) }
        guard !union.isNull else { return nil }

        let targetPanelFrame = Self.resolvedPanelFrame(displayFrame: displayFrame, fallbackUnion: union)
        let frameChanged = ensurePanelFrame(targetPanelFrame)
        let contourChanged = frameChanged || !Self.frameListsNear(lastRenderedFrames, frames)
        let maxTopY = workArea.map { $0.maxY - 1 }
        let anchor: LinkedWindowSplitShellShape.TopTabAnchor
        if contourChanged {
            lastRenderedFrames = frames
            anchor = shellView.updateContour(
                windowRects: frames,
                panelOrigin: frame.origin,
                maxTopY: maxTopY,
                animated: animated
            )
        } else {
            anchor = shellView.lastTopTabAnchor
        }

        if !isVisible {
            alphaValue = 1
            orderFrontRegardless()
            pinBehind(backmostWindowNumber)
        } else {
            if alphaValue < 0.99 {
                alphaValue = 1
            }
            if lastPinnedWindowNumber != backmostWindowNumber {
                pinBehind(backmostWindowNumber)
            }
        }
        return anchor
    }

    /// Switches between fast hardware-accelerated shadow path during active drag/resize
    /// and exact silhouette shadow once settled.
    func setLiveInteracting(_ interacting: Bool) {
        shellView.setLiveInteracting(interacting)
    }

    func fadeOutAndHide() {
        guard isVisible, !isFadingOut else { return }
        lastPinnedWindowNumber = nil
        lastRenderedFrames = []
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            orderOut(nil)
            return
        }
        isFadingOut = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.15
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            self.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.isFadingOut else { return }
                self.isFadingOut = false
                self.orderOut(nil)
                self.alphaValue = 1
            }
        })
    }

    func hideShell() {
        isFadingOut = false
        lastPinnedWindowNumber = nil
        lastRenderedFrames = []
        if isVisible {
            orderOut(nil)
        }
        alphaValue = 1
    }

    @discardableResult
    private func ensurePanelFrame(_ targetFrame: CGRect) -> Bool {
        guard !Self.framesNear(currentDisplayFrame, targetFrame) || !Self.framesNear(frame, targetFrame) else {
            return false
        }
        currentDisplayFrame = targetFrame
        setFrame(targetFrame, display: false, animate: false)
        shellView.frame = NSRect(origin: .zero, size: targetFrame.size)
        return true
    }

    private func pinBehind(_ backmostWindowNumber: Int?) {
        lastPinnedWindowNumber = backmostWindowNumber
        orderBack(nil)
        if let backmostWindowNumber, backmostWindowNumber > 0, backmostWindowNumber != windowNumber {
            order(.below, relativeTo: backmostWindowNumber)
        }
    }

    private static func resolvedPanelFrame(displayFrame: CGRect?, fallbackUnion: CGRect) -> CGRect {
        if let displayFrame, displayFrame.width > 100, displayFrame.height > 100 {
            return displayFrame
        }
        return LinkedWindowSplitShellMetrics.panelFrame(around: fallbackUnion)
    }

    private static func framesNear(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 0.5 &&
        abs(a.minY - b.minY) < 0.5 &&
        abs(a.width - b.width) < 0.5 &&
        abs(a.height - b.height) < 0.5
    }

    private static func frameListsNear(_ a: [CGRect], _ b: [CGRect]) -> Bool {
        guard a.count == b.count else { return false }
        for (ra, rb) in zip(a, b) {
            if !framesNear(ra, rb) { return false }
        }
        return true
    }
}

enum LinkedWindowSplitShellMetrics {
    /// Narrow glass rim outside the grouped windows.
    static let inset: CGFloat = 8
    /// Space reserved around the silhouette so the soft shadow is not clipped.
    static let shadowPadding: CGFloat = 26
    static let tabHeight: CGFloat = 12
    static let tabWidth: CGFloat = 58
    static let tabShoulder: CGFloat = 20
    /// Typical macOS window corner radius. Outer radius is concentric: inner + inset.
    static let windowCornerRadius: CGFloat = 16
    static var outerCornerRadius: CGFloat { windowCornerRadius + inset }
    /// Smooth concave inner fillet radius where uneven windows meet in an L-shape.
    static let innerFilletRadius: CGFloat = 12
    /// Default breathing margin around preset layouts so the Liquid Glass outer rim + soft shadow stay visible.
    static let presetSideMargin: CGFloat = 16
    /// Top margin below the menu bar so the outer rim (8pt) + top glass ear (12pt) + breathing room (8pt) never clip.
    static let presetTopMargin: CGFloat = 28
    /// Default inter-window Liquid Glass seam gap for layout presets.
    static let defaultPresetGap: CGFloat = 12

    /// Safe floating tray canvas inside `workArea` for layout presets (`左右`, `上下`, `2×2`, etc.).
    static func presetCanvas(in workArea: CGRect) -> CGRect {
        let side = min(presetSideMargin, max(0, (workArea.width - 320) * 0.25))
        let bottom = min(presetSideMargin, max(0, (workArea.height - 260) * 0.2))
        let top = min(presetTopMargin, max(bottom, (workArea.height - 260) * 0.25))
        return CGRect(
            x: (workArea.minX + side).rounded(),
            y: (workArea.minY + bottom).rounded(),
            width: max(160, (workArea.width - side * 2).rounded()),
            height: max(160, (workArea.height - bottom - top).rounded())
        )
    }

    static func panelFrame(around union: CGRect) -> CGRect {
        let body = union.insetBy(dx: -inset, dy: -inset)
        return CGRect(
            x: body.minX - shadowPadding,
            y: body.minY - shadowPadding,
            width: body.width + shadowPadding * 2,
            height: body.height + shadowPadding * 2 + tabHeight
        )
    }

    static func bodyRect(inPanelSize size: CGSize) -> CGRect {
        CGRect(
            x: shadowPadding,
            y: shadowPadding,
            width: max(0, size.width - shadowPadding * 2),
            height: max(0, size.height - shadowPadding * 2 - tabHeight)
        )
    }
}

enum LinkedWindowSplitShellGrouping {
    struct Seam: Equatable {
        let display: UInt32
        let tiles: [CGWindowID: CGRect]
    }

    enum LiveEvaluation: Equatable {
        case attached(union: CGRect)
        case detached
    }

    /// Connects seams that share a window, so a 3-window or 2×2 split becomes one shell.
    static func groups(from seams: [Seam]) -> [LinkedWindowSplitShellPanel.Group] {
        var parent: [CGWindowID: CGWindowID] = [:]
        var frames: [CGWindowID: CGRect] = [:]
        var displayOf: [CGWindowID: UInt32] = [:]

        func root(_ id: CGWindowID) -> CGWindowID {
            var current = id
            while let next = parent[current], next != current {
                current = next
            }
            return current
        }

        func union(_ a: CGWindowID, _ b: CGWindowID) {
            let ra = root(a)
            let rb = root(b)
            if ra != rb { parent[rb] = ra }
        }

        for seam in seams {
            let ids = Array(seam.tiles.keys)
            guard ids.count >= 2 else { continue }
            for (id, frame) in seam.tiles {
                if parent[id] == nil { parent[id] = id }
                frames[id] = frame
                displayOf[id] = seam.display
            }
            let first = ids[0]
            for id in ids.dropFirst() {
                union(first, id)
            }
        }

        var buckets: [CGWindowID: [CGWindowID]] = [:]
        for id in parent.keys {
            buckets[root(id), default: []].append(id)
        }

        return buckets.values.compactMap { ids in
            let unique = Array(Set(ids)).sorted()
            guard unique.count >= 2 else { return nil }
            var unionRect = CGRect.null
            var orderedFrames: [CGRect] = []
            for id in unique {
                if let frame = frames[id] {
                    unionRect = unionRect.union(frame)
                    orderedFrames.append(frame)
                }
            }
            guard !unionRect.isNull, unionRect.width > 80, unionRect.height > 80 else { return nil }
            let display = displayOf[unique[0]] ?? 0
            let key = "\(display):" + unique.map(String.init).joined(separator: ",")
            return LinkedWindowSplitShellPanel.Group(
                key: key,
                windowIDs: unique,
                union: unionRect,
                frames: orderedFrames
            )
        }
        .sorted { $0.key < $1.key }
    }

    /// Lightweight live adjacency check used during 60Hz window drag tracking.
    /// Returns `.attached(union:)` while all windows remain a connected adjacent cluster
    /// within `maxGap`, or `.detached` once a window is pulled away so the shell fades out cleanly.
    static func liveEvaluation(
        frames: [CGWindowID: CGRect],
        maxGap: CGFloat = 44
    ) -> LiveEvaluation {
        let ids = Array(frames.keys)
        guard ids.count >= 2 else { return .detached }

        for i in 0..<ids.count {
            guard let a = frames[ids[i]], a.width >= 80, a.height >= 80 else { return .detached }
            for j in (i + 1)..<ids.count {
                guard let b = frames[ids[j]] else { return .detached }
                let inter = a.intersection(b)
                if !inter.isNull && inter.width > 12 && inter.height > 12 {
                    return .detached
                }
            }
        }

        var adj: [CGWindowID: [CGWindowID]] = [:]
        for i in 0..<ids.count {
            let idA = ids[i]
            guard let a = frames[idA] else { continue }
            for j in (i + 1)..<ids.count {
                let idB = ids[j]
                guard let b = frames[idB] else { continue }
                if areLiveAdjacent(a, b, maxGap: maxGap) {
                    adj[idA, default: []].append(idB)
                    adj[idB, default: []].append(idA)
                }
            }
        }

        var visited: Set<CGWindowID> = [ids[0]]
        var stack: [CGWindowID] = [ids[0]]
        while let cur = stack.popLast() {
            for next in adj[cur, default: []] where !visited.contains(next) {
                visited.insert(next)
                stack.append(next)
            }
        }
        guard visited.count == ids.count else { return .detached }

        var unionRect = CGRect.null
        for f in frames.values { unionRect = unionRect.union(f) }
        guard !unionRect.isNull else { return .detached }
        return .attached(union: unionRect)
    }

    private static func areLiveAdjacent(_ a: CGRect, _ b: CGRect, maxGap: CGFloat) -> Bool {
        let minOverlap: CGFloat = 48
        let vOverlap = min(a.maxY, b.maxY) - max(a.minY, b.minY)
        if vOverlap >= minOverlap {
            let hGap = max(b.minX - a.maxX, a.minX - b.maxX)
            if hGap >= -4 && hGap <= maxGap { return true }
        }
        let hOverlap = min(a.maxX, b.maxX) - max(a.minX, b.minX)
        if hOverlap >= minOverlap {
            let vGap = max(b.minY - a.maxY, a.minY - b.maxY)
            if vGap >= -4 && vGap <= maxGap { return true }
        }
        return false
    }
}

/// Interactive top-tab layout presets tailored to the number of windows in a split group.
enum LinkedWindowSplitLayoutPreset: String, Equatable, Hashable, CaseIterable {
    case columns2
    case rows2
    case columns3
    case mainAndStack3
    case bento3
    case grid2x2
    case columns4

    var title: String {
        switch self {
        case .columns2: return "左右"
        case .rows2: return "上下"
        case .columns3: return "三列"
        case .mainAndStack3: return "主+叠"
        case .bento3: return "便当"
        case .grid2x2: return "2×2"
        case .columns4: return "四列"
        }
    }

    static func presets(forWindowCount count: Int) -> [LinkedWindowSplitLayoutPreset] {
        switch count {
        case 2: return [.columns2, .rows2]
        case 3: return [.columns3, .mainAndStack3, .bento3]
        case 4: return [.grid2x2, .columns4]
        default: return []
        }
    }

    /// Infers which preset best matches the current window arrangement (for active highlight).
    static func inferredPreset(for frames: [CGWindowID: CGRect]) -> LinkedWindowSplitLayoutPreset? {
        inferredPreset(for: Array(frames.values))
    }

    static func inferredPreset(for frames: [CGRect]) -> LinkedWindowSplitLayoutPreset? {
        switch frames.count {
        case 2:
            let dx = abs(frames[0].midX - frames[1].midX)
            let dy = abs(frames[0].midY - frames[1].midY)
            return dx >= dy ? .columns2 : .rows2
        case 3:
            let maxH = frames.map(\.height).max() ?? 0
            let minH = frames.map(\.height).min() ?? 0
            let maxW = frames.map(\.width).max() ?? 0
            let minW = frames.map(\.width).min() ?? 0
            if maxW > minW * 1.35 && maxH < minH * 1.4 { return .bento3 }
            let sortedX = frames.sorted { $0.midX < $1.midX }
            let distinctCols = abs(sortedX[1].midX - sortedX[0].midX) > 80 &&
                abs(sortedX[2].midX - sortedX[1].midX) > 80 &&
                minH >= maxH * 0.7
            if distinctCols { return .columns3 }
            return .mainAndStack3
        case 4:
            let sortedX = frames.sorted { $0.midX < $1.midX }
            let allSeparateCols = zip(sortedX, sortedX.dropFirst()).allSatisfy { abs($1.midX - $0.midX) > 70 }
            return allSeparateCols ? .columns4 : .grid2x2
        default:
            return nil
        }
    }

    /// Computes non-overlapping target frames for the group's windows in AppKit screen coordinates.
    func targetFrames(
        for windowIDs: [CGWindowID],
        currentFrames: [CGWindowID: CGRect],
        workArea: CGRect,
        gap: CGFloat = 12,
        minimums: [CGWindowID: CGSize] = [:]
    ) -> [CGWindowID: CGRect] {
        guard windowIDs.count >= 2, workArea.width > 160, workArea.height > 160 else { return [:] }
        let orderedIDs = windowIDs.sorted { lhs, rhs in
            let fl = currentFrames[lhs] ?? .zero
            let fr = currentFrames[rhs] ?? .zero
            if abs(fl.minX - fr.minX) > 24 { return fl.minX < fr.minX }
            if abs(fl.maxY - fr.maxY) > 24 { return fl.maxY > fr.maxY }
            return lhs < rhs
        }

        var currentUnion = CGRect.null
        for id in orderedIDs {
            if let f = currentFrames[id] { currentUnion = currentUnion.union(f) }
        }
        guard !currentUnion.isNull else { return [:] }

        let effectiveGap = max(10, min(20, gap))
        let container = Self.targetContainer(
            for: self,
            currentUnion: currentUnion,
            workArea: workArea,
            gap: effectiveGap,
            orderedIDs: orderedIDs,
            minimums: minimums
        )

        switch self {
        case .columns2:
            guard orderedIDs.count >= 2 else { return [:] }
            let w0 = ((container.width - effectiveGap) * 0.5).rounded()
            let w1 = container.width - effectiveGap - w0
            return [
                orderedIDs[0]: CGRect(x: container.minX, y: container.minY, width: w0, height: container.height),
                orderedIDs[1]: CGRect(x: container.minX + w0 + effectiveGap, y: container.minY, width: w1, height: container.height),
            ]

        case .rows2:
            guard orderedIDs.count >= 2 else { return [:] }
            let hTop = ((container.height - effectiveGap) * 0.5).rounded()
            let hBot = container.height - effectiveGap - hTop
            return [
                orderedIDs[0]: CGRect(x: container.minX, y: container.minY + hBot + effectiveGap, width: container.width, height: hTop),
                orderedIDs[1]: CGRect(x: container.minX, y: container.minY, width: container.width, height: hBot),
            ]

        case .columns3:
            guard orderedIDs.count >= 3 else { return [:] }
            let colW = ((container.width - effectiveGap * 2) / 3).rounded()
            let lastW = container.width - effectiveGap * 2 - colW * 2
            return [
                orderedIDs[0]: CGRect(x: container.minX, y: container.minY, width: colW, height: container.height),
                orderedIDs[1]: CGRect(x: container.minX + colW + effectiveGap, y: container.minY, width: colW, height: container.height),
                orderedIDs[2]: CGRect(x: container.minX + (colW + effectiveGap) * 2, y: container.minY, width: lastW, height: container.height),
            ]

        case .mainAndStack3:
            guard orderedIDs.count >= 3 else { return [:] }
            let mainW = ((container.width - effectiveGap) * 0.54).rounded()
            let sideW = container.width - effectiveGap - mainW
            let sideX = container.minX + mainW + effectiveGap
            let topH = ((container.height - effectiveGap) * 0.5).rounded()
            let botH = container.height - effectiveGap - topH
            return [
                orderedIDs[0]: CGRect(x: container.minX, y: container.minY, width: mainW, height: container.height),
                orderedIDs[1]: CGRect(x: sideX, y: container.minY + botH + effectiveGap, width: sideW, height: topH),
                orderedIDs[2]: CGRect(x: sideX, y: container.minY, width: sideW, height: botH),
            ]

        case .bento3:
            guard orderedIDs.count >= 3 else { return [:] }
            let topH = ((container.height - effectiveGap) * 0.52).rounded()
            let botH = container.height - effectiveGap - topH
            let leftW = ((container.width - effectiveGap) * 0.5).rounded()
            let rightW = container.width - effectiveGap - leftW
            return [
                orderedIDs[0]: CGRect(x: container.minX, y: container.minY + botH + effectiveGap, width: container.width, height: topH),
                orderedIDs[1]: CGRect(x: container.minX, y: container.minY, width: leftW, height: botH),
                orderedIDs[2]: CGRect(x: container.minX + leftW + effectiveGap, y: container.minY, width: rightW, height: botH),
            ]

        case .grid2x2:
            guard orderedIDs.count >= 4 else { return [:] }
            let leftW = ((container.width - effectiveGap) * 0.5).rounded()
            let rightW = container.width - effectiveGap - leftW
            let topH = ((container.height - effectiveGap) * 0.5).rounded()
            let botH = container.height - effectiveGap - topH
            let topY = container.minY + botH + effectiveGap
            let rightX = container.minX + leftW + effectiveGap
            return [
                orderedIDs[0]: CGRect(x: container.minX, y: topY, width: leftW, height: topH),
                orderedIDs[1]: CGRect(x: rightX, y: topY, width: rightW, height: topH),
                orderedIDs[2]: CGRect(x: container.minX, y: container.minY, width: leftW, height: botH),
                orderedIDs[3]: CGRect(x: rightX, y: container.minY, width: rightW, height: botH),
            ]

        case .columns4:
            guard orderedIDs.count >= 4 else { return [:] }
            let colW = ((container.width - effectiveGap * 3) / 4).rounded()
            let lastW = container.width - effectiveGap * 3 - colW * 3
            return [
                orderedIDs[0]: CGRect(x: container.minX, y: container.minY, width: colW, height: container.height),
                orderedIDs[1]: CGRect(x: container.minX + colW + effectiveGap, y: container.minY, width: colW, height: container.height),
                orderedIDs[2]: CGRect(x: container.minX + (colW + effectiveGap) * 2, y: container.minY, width: colW, height: container.height),
                orderedIDs[3]: CGRect(x: container.minX + (colW + effectiveGap) * 3, y: container.minY, width: lastW, height: container.height),
            ]
        }
    }

    private static func targetContainer(
        for preset: LinkedWindowSplitLayoutPreset,
        currentUnion: CGRect,
        workArea: CGRect,
        gap: CGFloat,
        orderedIDs: [CGWindowID],
        minimums: [CGWindowID: CGSize]
    ) -> CGRect {
        let canvas = LinkedWindowSplitShellMetrics.presetCanvas(in: workArea)
        let edgeSnapTolerance: CGFloat = 36
        let fillsWorkArea =
            abs(currentUnion.minX - workArea.minX) <= edgeSnapTolerance &&
            abs(currentUnion.maxX - workArea.maxX) <= edgeSnapTolerance &&
            abs(currentUnion.minY - workArea.minY) <= edgeSnapTolerance &&
            abs(currentUnion.maxY - workArea.maxY) <= edgeSnapTolerance
        let fillsCanvas =
            abs(currentUnion.minX - canvas.minX) <= edgeSnapTolerance &&
            abs(currentUnion.maxX - canvas.maxX) <= edgeSnapTolerance &&
            abs(currentUnion.minY - canvas.minY) <= edgeSnapTolerance &&
            abs(currentUnion.maxY - canvas.maxY) <= edgeSnapTolerance
        if fillsWorkArea || fillsCanvas {
            return canvas
        }

        let minWOf: (CGWindowID) -> CGFloat = { id in max(320, minimums[id]?.width ?? 320) }
        let minHOf: (CGWindowID) -> CGFloat = { id in max(240, minimums[id]?.height ?? 240) }

        let requiredW: CGFloat
        let requiredH: CGFloat
        switch preset {
        case .columns2:
            requiredW = orderedIDs.prefix(2).reduce(0) { $0 + minWOf($1) } + gap
            requiredH = orderedIDs.prefix(2).map(minHOf).max() ?? 320
        case .rows2:
            requiredW = orderedIDs.prefix(2).map(minWOf).max() ?? 420
            requiredH = orderedIDs.prefix(2).reduce(0) { $0 + minHOf($1) } + gap
        case .columns3:
            requiredW = orderedIDs.prefix(3).reduce(0) { $0 + minWOf($1) } + gap * 2
            requiredH = orderedIDs.prefix(3).map(minHOf).max() ?? 320
        case .mainAndStack3, .bento3, .grid2x2:
            let maxW = orderedIDs.map(minWOf).max() ?? 360
            let maxH = orderedIDs.map(minHOf).max() ?? 260
            requiredW = maxW * 2 + gap
            requiredH = maxH * 2 + gap
        case .columns4:
            requiredW = orderedIDs.prefix(4).reduce(0) { $0 + minWOf($1) } + gap * 3
            requiredH = orderedIDs.prefix(4).map(minHOf).max() ?? 320
        }

        let currentWidths = orderedIDs.compactMap { id -> CGFloat? in
            let m = minimums[id]?.width ?? 0
            return m > 120 ? m : nil
        }
        let estimatedMinW = max(currentWidths.max() ?? 0, min(currentUnion.width, 800))
        let comfortW: CGFloat
        switch preset {
        case .columns2, .mainAndStack3, .bento3, .grid2x2:
            comfortW = estimatedMinW * 2 + gap
        case .columns3:
            comfortW = min(canvas.width, max(requiredW, canvas.width * 0.92))
        case .columns4:
            comfortW = canvas.width
        case .rows2:
            comfortW = requiredW
        }

        let targetW = min(canvas.width, max(currentUnion.width, max(requiredW, comfortW)))
        let targetH = min(canvas.height, max(currentUnion.height, requiredH))
        let preferredX = (currentUnion.midX - targetW * 0.5).rounded()
        let preferredY = (currentUnion.midY - targetH * 0.5).rounded()
        let clampedX = min(canvas.maxX - targetW, max(canvas.minX, preferredX))
        let clampedY = min(canvas.maxY - targetH, max(canvas.minY, preferredY))
        return CGRect(x: clampedX, y: clampedY, width: targetW, height: targetH)
    }
}

enum LinkedWindowSplitShellShape {
    struct TopTabAnchor: Equatable {
        let midX: CGFloat
        /// Screen-space Y of the top edge of the glass body (base of the folder ear).
        let topY: CGFloat
        /// Actual rendered ear height (0 when retracted due to menu-bar clearance).
        let earHeight: CGFloat
        let spanWidth: CGFloat

        var earTopY: CGFloat { topY + earHeight }
        var earCenterY: CGFloat { topY + earHeight * 0.5 }
        /// True when the glass ear is visibly protruded and the interactive handle should sit centered in it.
        var isVisible: Bool { earHeight >= 7 }

        init(
            midX: CGFloat,
            topY: CGFloat,
            earHeight: CGFloat = LinkedWindowSplitShellMetrics.tabHeight,
            spanWidth: CGFloat
        ) {
            self.midX = midX
            self.topY = topY
            self.earHeight = earHeight
            self.spanWidth = spanWidth
        }
    }

    struct ContourResult {
        let path: CGPath
        let vertexCount: Int
        let topTabAnchor: TopTabAnchor
        let boundingBox: CGRect
    }

    /// Computes the exact per-window glass contour silhouette (with outer squircle corners,
    /// concave inner fillets where uneven windows meet, and a folder tab on the top-most span).
    /// Pass `maxTopY` (typically `workArea.maxY - 1`) so the glass ear and interactive tab handle
    /// share one single source of truth for menu-bar clearance and retract in lockstep.
    static func contour(
        windowRects: [CGRect],
        inOrigin origin: CGPoint = .zero,
        inset: CGFloat = LinkedWindowSplitShellMetrics.inset,
        outerRadius: CGFloat = LinkedWindowSplitShellMetrics.outerCornerRadius,
        innerRadius: CGFloat = LinkedWindowSplitShellMetrics.innerFilletRadius,
        tabHeight: CGFloat = LinkedWindowSplitShellMetrics.tabHeight,
        tabWidth: CGFloat = LinkedWindowSplitShellMetrics.tabWidth,
        shoulder: CGFloat = LinkedWindowSplitShellMetrics.tabShoulder,
        maxBridgeGap: CGFloat = 44,
        maxTopY: CGFloat? = nil
    ) -> ContourResult {
        let localRects = windowRects
            .filter { $0.width > 10 && $0.height > 10 }
            .map { $0.offsetBy(dx: -origin.x, dy: -origin.y) }

        guard !localRects.isEmpty else {
            return ContourResult(
                path: CGMutablePath(),
                vertexCount: 0,
                topTabAnchor: TopTabAnchor(midX: 0, topY: 0, earHeight: 0, spanWidth: 0),
                boundingBox: .zero
            )
        }

        // Build padded window rects + narrow glass bridges across seams so the union is connected.
        var pieces: [CGRect] = localRects.map { $0.insetBy(dx: -inset, dy: -inset) }
        for i in 0..<localRects.count {
            let a = localRects[i]
            for j in (i + 1)..<localRects.count {
                let b = localRects[j]
                let vMin = max(a.minY, b.minY)
                let vMax = min(a.maxY, b.maxY)
                if vMax - vMin >= 24 {
                    let hGap = max(b.minX - a.maxX, a.minX - b.maxX)
                    if hGap >= -4 && hGap <= maxBridgeGap {
                        let leftX = min(a.maxX, b.maxX) - inset
                        let rightX = max(a.minX, b.minX) + inset
                        pieces.append(CGRect(
                            x: leftX,
                            y: vMin - inset,
                            width: max(2, rightX - leftX),
                            height: (vMax - vMin) + inset * 2
                        ))
                    }
                }
                let hMin = max(a.minX, b.minX)
                let hMax = min(a.maxX, b.maxX)
                if hMax - hMin >= 24 {
                    let vGap = max(b.minY - a.maxY, a.minY - b.maxY)
                    if vGap >= -4 && vGap <= maxBridgeGap {
                        let botY = min(a.maxY, b.maxY) - inset
                        let topY = max(a.minY, b.minY) + inset
                        pieces.append(CGRect(
                            x: hMin - inset,
                            y: botY,
                            width: (hMax - hMin) + inset * 2,
                            height: max(2, topY - botY)
                        ))
                    }
                }
            }
        }

        let vertices = orthogonalOuterBoundary(of: pieces)
        guard vertices.count >= 4 else {
            var union = CGRect.null
            for p in pieces { union = union.union(p) }
            let worldTopY = union.maxY + origin.y
            let effTabH: CGFloat
            if let maxTopY {
                let avail = maxTopY - worldTopY
                effTabH = avail >= 7 ? min(tabHeight, avail) : 0
            } else {
                effTabH = tabHeight
            }
            let fallbackPath = path(body: union, radius: outerRadius, tabHeight: effTabH, tabWidth: tabWidth, shoulder: shoulder)
            return ContourResult(
                path: fallbackPath,
                vertexCount: 4,
                topTabAnchor: TopTabAnchor(midX: union.midX + origin.x, topY: worldTopY, earHeight: effTabH, spanWidth: union.width),
                boundingBox: union
            )
        }

        // Find the top-most horizontal edge (in CCW order, top edges move right -> left).
        let n = vertices.count
        var bestTopEdgeIndex = -1
        var bestTopY = -CGFloat.greatestFiniteMagnitude
        var bestTopLen: CGFloat = -1
        for i in 0..<n {
            let a = vertices[i]
            let b = vertices[(i + 1) % n]
            if abs(a.y - b.y) < 0.5 && a.x > b.x {
                let len = a.x - b.x
                if a.y > bestTopY + 0.5 || (abs(a.y - bestTopY) <= 0.5 && len > bestTopLen) {
                    bestTopY = a.y
                    bestTopLen = len
                    bestTopEdgeIndex = i
                }
            }
        }

        // Precompute per-vertex corner radii (convex = outerRadius, concave = innerRadius),
        // clamped so adjacent corners on the same edge never overlap.
        var radii = [CGFloat](repeating: 0, count: n)
        var isConvex = [Bool](repeating: true, count: n)
        for i in 0..<n {
            let prev = vertices[(i + n - 1) % n]
            let cur = vertices[i]
            let next = vertices[(i + 1) % n]
            let vIn = CGVector(dx: cur.x - prev.x, dy: cur.y - prev.y)
            let vOut = CGVector(dx: next.x - cur.x, dy: next.y - cur.y)
            let lenIn = hypot(vIn.dx, vIn.dy)
            let lenOut = hypot(vOut.dx, vOut.dy)
            guard lenIn > 0.1, lenOut > 0.1 else { continue }
            let uIn = CGVector(dx: vIn.dx / lenIn, dy: vIn.dy / lenIn)
            let uOut = CGVector(dx: vOut.dx / lenOut, dy: vOut.dy / lenOut)
            let cross = uIn.dx * uOut.dy - uIn.dy * uOut.dx
            let convex = cross > 0
            isConvex[i] = convex
            let desired = convex ? outerRadius : innerRadius
            radii[i] = min(desired, min(lenIn, lenOut) * 0.46)
        }

        // Build smooth CGPath around the CCW polygon.
        let cgPath = CGMutablePath()
        var topAnchor = TopTabAnchor(midX: 0, topY: 0, earHeight: 0, spanWidth: 0)

        for i in 0..<n {
            let prev = vertices[(i + n - 1) % n]
            let cur = vertices[i]
            let next = vertices[(i + 1) % n]
            let vIn = CGVector(dx: cur.x - prev.x, dy: cur.y - prev.y)
            let vOut = CGVector(dx: next.x - cur.x, dy: next.y - cur.y)
            let lenIn = max(0.001, hypot(vIn.dx, vIn.dy))
            let lenOut = max(0.001, hypot(vOut.dx, vOut.dy))
            let uIn = CGVector(dx: vIn.dx / lenIn, dy: vIn.dy / lenIn)
            let uOut = CGVector(dx: vOut.dx / lenOut, dy: vOut.dy / lenOut)

            let r = radii[i]
            let pStart = CGPoint(x: cur.x - uIn.dx * r, y: cur.y - uIn.dy * r)
            let pEnd = CGPoint(x: cur.x + uOut.dx * r, y: cur.y + uOut.dy * r)

            if i == 0 {
                cgPath.move(to: pStart)
            } else {
                cgPath.addLine(to: pStart)
            }

            if r > 0.25 {
                let k: CGFloat = isConvex[i] ? (0.55228475 * 1.08) : 0.55228475
                let c1 = CGPoint(x: pStart.x + uIn.dx * (r * k), y: pStart.y + uIn.dy * (r * k))
                let c2 = CGPoint(x: pEnd.x - uOut.dx * (r * k), y: pEnd.y - uOut.dy * (r * k))
                cgPath.addCurve(to: pEnd, control1: c1, control2: c2)
            } else {
                cgPath.addLine(to: cur)
            }

            // Insert the MorphGlass top-center folder tongue on the top-most horizontal edge (right -> left).
            if i == bestTopEdgeIndex {
                let edgeRight = cur.x - r
                let edgeLeft = next.x + radii[(i + 1) % n]
                let edgeSpan = cur.x - next.x
                let cx = (cur.x + next.x) * 0.5
                let half = min(tabWidth, max(36, edgeSpan * 0.22)) * 0.5
                let shoulderW = min(shoulder, max(12, edgeSpan * 0.08))
                let topY = cur.y
                let worldTopY = topY + origin.y
                let hasHorizontalRoom = edgeRight - edgeLeft >= (half + shoulderW) * 2 + 4
                let effectiveTabHeight: CGFloat
                if !hasHorizontalRoom {
                    effectiveTabHeight = 0
                } else if let maxTopY {
                    let available = maxTopY - worldTopY
                    effectiveTabHeight = available >= 7 ? min(tabHeight, available) : 0
                } else {
                    effectiveTabHeight = tabHeight
                }
                let tabTop = topY + effectiveTabHeight
                topAnchor = TopTabAnchor(
                    midX: cx + origin.x,
                    topY: worldTopY,
                    earHeight: effectiveTabHeight,
                    spanWidth: edgeSpan
                )

                if effectiveTabHeight >= 7 {
                    let rightShoulderBase = cx + half + shoulderW
                    let rightPlateau = cx + half
                    let leftPlateau = cx - half
                    let leftShoulderBase = cx - half - shoulderW

                    cgPath.addLine(to: CGPoint(x: rightShoulderBase, y: topY))
                    cgPath.addCurve(
                        to: CGPoint(x: rightPlateau, y: tabTop),
                        control1: CGPoint(x: rightShoulderBase - shoulderW * 0.55, y: topY),
                        control2: CGPoint(x: rightPlateau + shoulderW * 0.55, y: tabTop)
                    )
                    cgPath.addLine(to: CGPoint(x: leftPlateau, y: tabTop))
                    cgPath.addCurve(
                        to: CGPoint(x: leftShoulderBase, y: topY),
                        control1: CGPoint(x: leftPlateau - shoulderW * 0.55, y: tabTop),
                        control2: CGPoint(x: leftShoulderBase + shoulderW * 0.55, y: topY)
                    )
                }
            }
        }
        cgPath.closeSubpath()

        var bbox = CGRect.null
        for p in pieces { bbox = bbox.union(p) }
        return ContourResult(
            path: cgPath,
            vertexCount: n,
            topTabAnchor: topAnchor,
            boundingBox: bbox
        )
    }

    /// Convenience helper returning the screen-space top-tab anchor for a set of window rects.
    static func topTabAnchor(for windowRects: [CGRect], maxTopY: CGFloat? = nil) -> TopTabAnchor {
        contour(windowRects: windowRects, inOrigin: .zero, maxTopY: maxTopY).topTabAnchor
    }

    /// Coordinate-compressed orthogonal grid union returning the CCW outer boundary vertices.
    static func orthogonalOuterBoundary(of rects: [CGRect], snapTolerance: CGFloat = 2.0) -> [CGPoint] {
        guard !rects.isEmpty else { return [] }

        func uniqueSnapped(_ raw: [CGFloat]) -> [CGFloat] {
            let sorted = raw.sorted()
            var out: [CGFloat] = []
            for v in sorted {
                if let last = out.last, abs(v - last) <= snapTolerance {
                    continue
                }
                out.append(v)
            }
            return out
        }

        let xs = uniqueSnapped(rects.flatMap { [$0.minX, $0.maxX] })
        let ys = uniqueSnapped(rects.flatMap { [$0.minY, $0.maxY] })
        let nx = xs.count - 1
        let ny = ys.count - 1
        guard nx > 0, ny > 0 else { return [] }

        var filled = Array(repeating: Array(repeating: false, count: ny), count: nx)
        for ix in 0..<nx {
            let cx = (xs[ix] + xs[ix + 1]) * 0.5
            for iy in 0..<ny {
                let cy = (ys[iy] + ys[iy + 1]) * 0.5
                for r in rects {
                    if cx >= r.minX - snapTolerance && cx <= r.maxX + snapTolerance &&
                       cy >= r.minY - snapTolerance && cy <= r.maxY + snapTolerance {
                        filled[ix][iy] = true
                        break
                    }
                }
            }
        }

        struct GridPt: Hashable { let x: Int; let y: Int }
        var outgoing: [GridPt: [GridPt]] = [:]

        func addEdge(_ a: GridPt, _ b: GridPt) {
            outgoing[a, default: []].append(b)
        }

        // Emit CCW boundary edges around filled cells (AppKit y-up).
        for ix in 0..<nx {
            for iy in 0..<ny where filled[ix][iy] {
                if iy == 0 || !filled[ix][iy - 1] {
                    addEdge(GridPt(x: ix, y: iy), GridPt(x: ix + 1, y: iy)) // bottom: right
                }
                if ix == nx - 1 || !filled[ix + 1][iy] {
                    addEdge(GridPt(x: ix + 1, y: iy), GridPt(x: ix + 1, y: iy + 1)) // right: up
                }
                if iy == ny - 1 || !filled[ix][iy + 1] {
                    addEdge(GridPt(x: ix + 1, y: iy + 1), GridPt(x: ix, y: iy + 1)) // top: left
                }
                if ix == 0 || !filled[ix - 1][iy] {
                    addEdge(GridPt(x: ix, y: iy + 1), GridPt(x: ix, y: iy)) // left: down
                }
            }
        }

        guard !outgoing.isEmpty else { return [] }

        // Trace loops and keep the outer boundary (largest signed area).
        struct DirectedEdge: Hashable { let a: GridPt; let b: GridPt }
        var usedEdges: Set<DirectedEdge> = []
        var bestLoop: [GridPt] = []
        var bestArea: CGFloat = -1

        for (start, targets) in outgoing {
            for firstNext in targets {
                let firstEdge = DirectedEdge(a: start, b: firstNext)
                if usedEdges.contains(firstEdge) { continue }
                var loop: [GridPt] = [start]
                var cur = firstNext
                var prevDir = (firstNext.x - start.x, firstNext.y - start.y)
                usedEdges.insert(firstEdge)

                var guardSteps = 0
                while cur != start && guardSteps < 2000 {
                    guardSteps += 1
                    loop.append(cur)
                    guard let candidates = outgoing[cur]?.filter({ !usedEdges.contains(DirectedEdge(a: cur, b: $0)) }),
                          !candidates.isEmpty else { break }
                    // Prefer turning right (staying on outer contour at pinch vertices) if ambiguous.
                    let chosen: GridPt
                    if candidates.count == 1 {
                        chosen = candidates[0]
                    } else {
                        chosen = candidates.max { a, b in
                            let da = (a.x - cur.x, a.y - cur.y)
                            let db = (b.x - cur.x, b.y - cur.y)
                            let crossA = prevDir.0 * da.1 - prevDir.1 * da.0
                            let crossB = prevDir.0 * db.1 - prevDir.1 * db.0
                            return crossA > crossB
                        } ?? candidates[0]
                    }
                    usedEdges.insert(DirectedEdge(a: cur, b: chosen))
                    prevDir = (chosen.x - cur.x, chosen.y - cur.y)
                    cur = chosen
                }

                guard cur == start, loop.count >= 4 else { continue }
                var area2: CGFloat = 0
                for i in 0..<loop.count {
                    let p0 = loop[i]
                    let p1 = loop[(i + 1) % loop.count]
                    area2 += xs[p0.x] * ys[p1.y] - xs[p1.x] * ys[p0.y]
                }
                if area2 > bestArea {
                    bestArea = area2
                    bestLoop = loop
                }
            }
        }

        guard bestLoop.count >= 4 else { return [] }
        let rawPoints = bestLoop.map { CGPoint(x: xs[$0.x], y: ys[$0.y]) }

        // Merge collinear consecutive edges.
        var simplified: [CGPoint] = []
        let m = rawPoints.count
        for i in 0..<m {
            let prev = rawPoints[(i + m - 1) % m]
            let cur = rawPoints[i]
            let next = rawPoints[(i + 1) % m]
            let collinearX = abs(prev.x - cur.x) < 0.1 && abs(cur.x - next.x) < 0.1
            let collinearY = abs(prev.y - cur.y) < 0.1 && abs(cur.y - next.y) < 0.1
            if !collinearX && !collinearY {
                simplified.append(cur)
            }
        }
        return simplified
    }

    /// Rectangular convenience path (preserved for unit tests and single-rect fallback).
    static func path(
        body: CGRect,
        radius: CGFloat = LinkedWindowSplitShellMetrics.outerCornerRadius,
        tabHeight: CGFloat = LinkedWindowSplitShellMetrics.tabHeight,
        tabWidth: CGFloat = LinkedWindowSplitShellMetrics.tabWidth,
        shoulder: CGFloat = LinkedWindowSplitShellMetrics.tabShoulder
    ) -> CGPath {
        let path = CGMutablePath()
        guard body.width > 4, body.height > 4 else { return path }
        let r = min(radius, min(body.width, body.height) / 2)
        let left = body.minX
        let right = body.maxX
        let bottom = body.minY
        let top = body.maxY
        let cx = body.midX
        let half = min(tabWidth, max(36, body.width * 0.22)) / 2
        let shoulderWidth = min(shoulder, max(12, body.width * 0.08))
        let tabTop = top + tabHeight

        path.move(to: CGPoint(x: left, y: bottom + r))
        path.addLine(to: CGPoint(x: left, y: top - r))
        appendContinuousCorner(path, center: CGPoint(x: left + r, y: top - r), radius: r, from: .pi, to: .pi / 2)

        let shoulderStart = cx - half - shoulderWidth
        let leftPlateau = cx - half
        let rightPlateau = cx + half
        let shoulderEnd = cx + half + shoulderWidth

        if shoulderStart > left + r + 2 && shoulderEnd < right - r - 2 {
            path.addLine(to: CGPoint(x: shoulderStart, y: top))
            path.addCurve(
                to: CGPoint(x: leftPlateau, y: tabTop),
                control1: CGPoint(x: shoulderStart + shoulderWidth * 0.55, y: top),
                control2: CGPoint(x: leftPlateau - shoulderWidth * 0.55, y: tabTop)
            )
            path.addLine(to: CGPoint(x: rightPlateau, y: tabTop))
            path.addCurve(
                to: CGPoint(x: shoulderEnd, y: top),
                control1: CGPoint(x: rightPlateau + shoulderWidth * 0.55, y: tabTop),
                control2: CGPoint(x: shoulderEnd - shoulderWidth * 0.55, y: top)
            )
        }

        path.addLine(to: CGPoint(x: right - r, y: top))
        appendContinuousCorner(path, center: CGPoint(x: right - r, y: top - r), radius: r, from: .pi / 2, to: 0)
        path.addLine(to: CGPoint(x: right, y: bottom + r))
        appendContinuousCorner(path, center: CGPoint(x: right - r, y: bottom + r), radius: r, from: 0, to: -.pi / 2)
        path.addLine(to: CGPoint(x: left + r, y: bottom))
        appendContinuousCorner(path, center: CGPoint(x: left + r, y: bottom + r), radius: r, from: -.pi / 2, to: -.pi)
        path.closeSubpath()
        return path
    }

    private static func appendContinuousCorner(
        _ path: CGMutablePath,
        center: CGPoint,
        radius: CGFloat,
        from startAngle: CGFloat,
        to endAngle: CGFloat
    ) {
        let delta = endAngle - startAngle
        let k = (4.0 / 3.0) * tan(delta / 4.0) * 1.08
        let p0 = CGPoint(x: center.x + cos(startAngle) * radius, y: center.y + sin(startAngle) * radius)
        let p3 = CGPoint(x: center.x + cos(endAngle) * radius, y: center.y + sin(endAngle) * radius)
        let c1 = CGPoint(x: p0.x - sin(startAngle) * radius * k, y: p0.y + cos(startAngle) * radius * k)
        let c2 = CGPoint(x: p3.x + sin(endAngle) * radius * k, y: p3.y - cos(endAngle) * radius * k)
        path.addCurve(to: p3, control1: c1, control2: c2)
    }
}

@MainActor
private final class LinkedWindowSplitShellView: NSView {
    private let glassHost = NSView()
    private var effectView: NSView?
    private let maskLayer = CAShapeLayer()
    private let shadowLayer = CAShapeLayer()
    private let highlightLayer = CAShapeLayer()
    private let lowerEdgeLayer = CAShapeLayer()
    private let topClipLayer = CAShapeLayer()
    private let bottomClipLayer = CAShapeLayer()
    private var accessibilityObserver: NSObjectProtocol?

    private var lastVertexCount: Int = 0
    private var lastPath: CGPath?
    private var lastBbox: CGRect = .zero
    private var isLiveInteracting = false
    private(set) var lastTopTabAnchor = LinkedWindowSplitShellShape.TopTabAnchor(midX: 0, topY: 0, earHeight: 0, spanWidth: 0)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false

        shadowLayer.fillColor = NSColor.clear.cgColor
        shadowLayer.shadowColor = NSColor.black.cgColor
        shadowLayer.shadowRadius = 18
        shadowLayer.shadowOffset = CGSize(width: 0, height: -5)
        layer?.addSublayer(shadowLayer)

        glassHost.wantsLayer = true
        glassHost.autoresizingMask = []
        addSubview(glassHost)

        installEffect()

        maskLayer.fillColor = NSColor.black.cgColor
        glassHost.layer?.mask = maskLayer

        highlightLayer.fillColor = nil
        highlightLayer.lineWidth = 1.0
        highlightLayer.mask = topClipLayer
        layer?.addSublayer(highlightLayer)

        lowerEdgeLayer.fillColor = nil
        lowerEdgeLayer.lineWidth = 1.0
        lowerEdgeLayer.mask = bottomClipLayer
        layer?.addSublayer(lowerEdgeLayer)

        refreshAppearanceColors()

        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshAppearanceColors()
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

    override func layout() {
        super.layout()
        if glassHost.frame.isEmpty {
            glassHost.frame = bounds
            effectView?.frame = glassHost.bounds
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        maskLayer.frame = glassHost.bounds
        shadowLayer.frame = bounds
        highlightLayer.frame = bounds
        lowerEdgeLayer.frame = bounds
        CATransaction.commit()
    }

    func setLiveInteracting(_ interacting: Bool) {
        guard isLiveInteracting != interacting else { return }
        isLiveInteracting = interacting
        guard let lastPath, !lastBbox.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if interacting {
            shadowLayer.shadowPath = CGPath(
                roundedRect: lastBbox,
                cornerWidth: LinkedWindowSplitShellMetrics.outerCornerRadius,
                cornerHeight: LinkedWindowSplitShellMetrics.outerCornerRadius,
                transform: nil
            )
        } else {
            shadowLayer.shadowPath = lastPath
        }
        CATransaction.commit()
    }

    /// Keeps `glassHost` (and its `NSGlassEffectView` / `NSVisualEffectView` backdrop blur)
    /// tightly bounded around the active window group with generous headroom, so WindowServer
    /// never blurs the entire 6K display AND never resizes `effectView` on every drag frame.
    private func ensureGlassHostCovers(_ requiredRect: CGRect) {
        let clampedRequired = requiredRect.intersection(bounds)
        guard !clampedRequired.isEmpty else { return }
        let current = glassHost.frame
        let needsResize = current.isEmpty ||
            !current.contains(clampedRequired) ||
            (!isLiveInteracting && (current.width > clampedRequired.width + 240 || current.height > clampedRequired.height + 240))
        guard needsResize else { return }

        let pad: CGFloat = isLiveInteracting ? 140 : 48
        let target = clampedRequired.insetBy(dx: -pad, dy: -pad).intersection(bounds).integral
        guard !target.isEmpty else { return }
        glassHost.frame = target
        effectView?.frame = glassHost.bounds
        maskLayer.frame = glassHost.bounds
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearanceColors()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// GPU-only path update: zero NSWindow resize, bounded backdrop blur, and hardware shadow fast-path during drag.
    @discardableResult
    func updateContour(
        windowRects: [CGRect],
        panelOrigin: CGPoint,
        maxTopY: CGFloat? = nil,
        animated: Bool
    ) -> LinkedWindowSplitShellShape.TopTabAnchor {
        let result = LinkedWindowSplitShellShape.contour(
            windowRects: windowRects,
            inOrigin: panelOrigin,
            maxTopY: maxTopY
        )
        let newPath = result.path
        let bbox = result.boundingBox
        let requiredGlassRect = CGRect(
            x: bbox.minX - 2,
            y: bbox.minY - 2,
            width: bbox.width + 4,
            height: bbox.height + result.topTabAnchor.earHeight + 6
        )

        let prevHostOrigin = glassHost.frame.origin
        ensureGlassHostCovers(requiredGlassRect)
        let hostOrigin = glassHost.frame.origin

        var maskTransform = CGAffineTransform(translationX: -hostOrigin.x, y: -hostOrigin.y)
        let newMaskPath = newPath.copy(using: &maskTransform) ?? newPath

        let topRect = CGRect(x: 0, y: bbox.midY, width: bounds.width, height: max(0, bounds.height - bbox.midY + 2))
        let botRect = CGRect(x: 0, y: 0, width: bounds.width, height: max(0, bbox.midY))

        let hostOriginStable = abs(prevHostOrigin.x - hostOrigin.x) < 0.5 && abs(prevHostOrigin.y - hostOrigin.y) < 0.5
        let canMorphPath = animated &&
            hostOriginStable &&
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion &&
            lastPath != nil &&
            lastVertexCount == result.vertexCount

        if canMorphPath, let oldPath = lastPath {
            let duration: CFTimeInterval = 0.20
            let timing = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            let animateLayerPath: (CAShapeLayer, String, CGPath, CGPath) -> Void = { layer, keyPath, fromP, toP in
                let anim = CABasicAnimation(keyPath: keyPath)
                anim.fromValue = fromP
                anim.toValue = toP
                anim.duration = duration
                anim.timingFunction = timing
                layer.add(anim, forKey: keyPath)
            }
            let oldMaskPath = oldPath.copy(using: &maskTransform) ?? oldPath
            animateLayerPath(maskLayer, "path", oldMaskPath, newMaskPath)
            animateLayerPath(shadowLayer, "path", oldPath, newPath)
            animateLayerPath(shadowLayer, "shadowPath", oldPath, newPath)
            animateLayerPath(highlightLayer, "path", oldPath, newPath)
            animateLayerPath(lowerEdgeLayer, "path", oldPath, newPath)
        }

        let effectiveShadowPath: CGPath
        if isLiveInteracting && !bbox.isEmpty {
            effectiveShadowPath = CGPath(
                roundedRect: bbox,
                cornerWidth: LinkedWindowSplitShellMetrics.outerCornerRadius,
                cornerHeight: LinkedWindowSplitShellMetrics.outerCornerRadius,
                transform: nil
            )
        } else {
            effectiveShadowPath = newPath
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        maskLayer.path = newMaskPath

        shadowLayer.path = newPath
        shadowLayer.shadowPath = effectiveShadowPath

        highlightLayer.path = newPath
        lowerEdgeLayer.path = newPath

        topClipLayer.path = CGPath(rect: topRect, transform: nil)
        bottomClipLayer.path = CGPath(rect: botRect, transform: nil)
        CATransaction.commit()

        lastPath = newPath
        lastBbox = bbox
        lastVertexCount = result.vertexCount
        lastTopTabAnchor = result.topTabAnchor
        return result.topTabAnchor
    }

    private func refreshAppearanceColors() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance
            let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            let increaseContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast

            if reduceTransparency {
                glassHost.layer?.backgroundColor = (isDark
                    ? NSColor(srgbRed: 0.16, green: 0.17, blue: 0.20, alpha: 0.96)
                    : NSColor(srgbRed: 0.96, green: 0.97, blue: 0.98, alpha: 0.96)).cgColor
            } else {
                glassHost.layer?.backgroundColor = NSColor.clear.cgColor
            }

            highlightLayer.strokeColor = NSColor.white.withAlphaComponent(isDark ? 0.62 : 0.82).cgColor
            lowerEdgeLayer.strokeColor = NSColor.black.withAlphaComponent(isDark ? 0.38 : 0.20).cgColor
            if increaseContrast {
                highlightLayer.strokeColor = NSColor.white.withAlphaComponent(0.9).cgColor
                lowerEdgeLayer.strokeColor = NSColor.labelColor.withAlphaComponent(0.55).cgColor
            }
            shadowLayer.shadowOpacity = isDark ? 0.36 : 0.16
            shadowLayer.fillColor = NSColor.black.withAlphaComponent(0.01).cgColor
        }
        CATransaction.commit()
    }

    private func installEffect() {
        if #available(macOS 26, *),
           let glassClass = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            let glass = glassClass.init(frame: glassHost.bounds)
            if glass.responds(to: NSSelectorFromString("setCornerRadius:")) {
                glass.setValue(NSNumber(value: 0), forKey: "cornerRadius")
            }
            if glass.responds(to: NSSelectorFromString("setStyle:")) {
                glass.setValue(NSNumber(value: 0), forKey: "style")
            }
            glass.autoresizingMask = [.width, .height]
            glassHost.addSubview(glass)
            effectView = glass
        } else {
            let visual = NSVisualEffectView(frame: glassHost.bounds)
            visual.material = .hudWindow
            visual.blendingMode = .behindWindow
            visual.state = .active
            visual.autoresizingMask = [.width, .height]
            glassHost.addSubview(visual)
            effectView = visual
        }
    }
}

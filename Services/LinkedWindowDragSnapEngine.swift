import AppKit
import CoreGraphics
import Foundation

/// Pure geometry and anti-jitter state machine for:
/// 1. Magnetic proximity auto-join when two floating windows are dragged close together.
/// 2. Dropping a 3rd or 4th floating window into an existing Liquid Glass split group
///    using 3-level priority drop zones (outer 24pt edge bands -> 12pt seam bands -> tile interior 40% swap / 4-way split).
///
/// All coordinates are in AppKit screen space (origin at bottom-left, Y increases upward).
enum LinkedWindowDragSnapEngine {
    struct Config: Equatable {
        var minDragDistance: CGFloat = 4
        var sizeChangeTolerance: CGFloat = 2
        var originChangeMinDelta: CGFloat = 2

        // Case A: Two floating windows magnetic proximity
        var proximityMinGap: CGFloat = -8
        var proximityMaxGap: CGFloat = 24
        var proximityExitGap: CGFloat = 40
        var proximityMinOverlapRatio: CGFloat = 0.50
        var proximityMinOverlapPoints: CGFloat = 80
        var proximityExitOverlapRatio: CGFloat = 0.40
        var proximityMaxIntersectionRatio: CGFloat = 0.15

        // Anti-mis-trigger velocity & dwell gating
        var maxArmPointerSpeed: CGFloat = 600
        var proximityDwellSeconds: TimeInterval = 0.17
        var groupDwellSeconds: TimeInterval = 0.15

        // Case B: Drop into existing split group
        var groupOuterBandWidth: CGFloat = 24
        var groupSeamBandWidth: CGFloat = 12
        var tileCenterSwapRatio: CGFloat = 0.40
        var sectorSwitchMargin: CGFloat = 4
        var maxGroupWindows: Int = 4

        var seamGap: CGFloat = LinkedWindowSplitShellMetrics.defaultPresetGap
        var minimumTileSize: CGSize = CGSize(width: 220, height: 160)

        static let `default` = Config()
    }

    struct CandidateWindow: Equatable {
        let id: CGWindowID
        let pid: pid_t
        let frame: CGRect
        let minimum: CGSize
        let zOrder: Int

        init(
            id: CGWindowID,
            pid: pid_t = 0,
            frame: CGRect,
            minimum: CGSize = CGSize(width: 220, height: 160),
            zOrder: Int = 0
        ) {
            self.id = id
            self.pid = pid
            self.frame = frame
            self.minimum = minimum
            self.zOrder = zOrder
        }
    }

    struct ExistingGroup: Equatable {
        let key: String
        let display: CGDirectDisplayID
        let workArea: CGRect
        let windowIDs: [CGWindowID]
        let frames: [CGWindowID: CGRect]
        let pids: [CGWindowID: pid_t]
        let gap: CGFloat

        var union: CGRect {
            var acc = CGRect.null
            for id in windowIDs {
                if let frame = frames[id] {
                    acc = acc.isNull ? frame : acc.union(frame)
                }
            }
            return acc
        }
    }

    enum Direction: String, Equatable, Hashable {
        case left
        case right
        case top
        case bottom
    }

    enum ZoneIdentity: Equatable, Hashable {
        case proximity(targetID: CGWindowID, direction: Direction)
        case groupOuterEdge(groupKey: String, direction: Direction)
        case groupSeam(groupKey: String, axis: LinkedWindowTiling.Axis, beforeID: CGWindowID, afterID: CGWindowID)
        case groupTileSwap(groupKey: String, targetID: CGWindowID)
        case groupTileSplit(groupKey: String, targetID: CGWindowID, direction: Direction)
    }

    enum ActionKind: Equatable {
        case joinHorizontal
        case joinVertical
        case addToGroup
        case swapInGroup

        var badgeTitle: String {
            switch self {
            case .joinHorizontal: return "左右分屏"
            case .joinVertical: return "上下分屏"
            case .addToGroup: return "加入分屏"
            case .swapInGroup: return "交换位置"
            }
        }
    }

    struct SnapPlan: Equatable {
        let zone: ZoneIdentity
        let actionKind: ActionKind
        let draggedWindowID: CGWindowID
        let targetFrames: [CGWindowID: CGRect]
        let displayWorkArea: CGRect
        let groupKey: String?
        let resultingPreset: LinkedWindowSplitLayoutPreset?
    }

    enum DragClassification: Equatable {
        case idle
        case moving
        case resizing
    }

    enum UpdateResult: Equatable {
        case inactive
        case pending(ZoneIdentity)
        case armed(SnapPlan)
    }

    // MARK: - Drag Classification

    static func classifyDrag(
        startPointer: CGPoint,
        currentPointer: CGPoint,
        initialWindowFrame: CGRect,
        currentWindowFrame: CGRect,
        config: Config = .default
    ) -> DragClassification {
        let dw = abs(currentWindowFrame.width - initialWindowFrame.width)
        let dh = abs(currentWindowFrame.height - initialWindowFrame.height)
        if dw > config.sizeChangeTolerance || dh > config.sizeChangeTolerance {
            return .resizing
        }
        let pointerDist = hypot(currentPointer.x - startPointer.x, currentPointer.y - startPointer.y)
        guard pointerDist >= config.minDragDistance else { return .idle }
        let originDist = hypot(
            currentWindowFrame.minX - initialWindowFrame.minX,
            currentWindowFrame.minY - initialWindowFrame.minY
        )
        guard originDist >= config.originChangeMinDelta else { return .idle }
        return .moving
    }

    // MARK: - Stateful Session (Velocity + Dwell + Hysteresis)

    struct Session {
        let draggedID: CGWindowID
        let startPointer: CGPoint
        let initialWindowFrame: CGRect
        let draggedMinimum: CGSize

        private var lastPointer: CGPoint
        private var lastTimestamp: TimeInterval
        private(set) var smoothedSpeed: CGFloat = 0
        private(set) var pendingZone: ZoneIdentity?
        private var pendingSince: TimeInterval = 0
        private(set) var armedPlan: SnapPlan?
        private(set) var isRejectedAsResize = false

        init(
            draggedID: CGWindowID,
            startPointer: CGPoint,
            initialWindowFrame: CGRect,
            draggedMinimum: CGSize = CGSize(width: 220, height: 160),
            startTimestamp: TimeInterval
        ) {
            self.draggedID = draggedID
            self.startPointer = startPointer
            self.initialWindowFrame = initialWindowFrame
            self.draggedMinimum = draggedMinimum
            self.lastPointer = startPointer
            self.lastTimestamp = startTimestamp
        }

        mutating func update(
            pointer: CGPoint,
            draggedFrame: CGRect,
            timestamp: TimeInterval,
            candidates: [CandidateWindow],
            existingGroups: [ExistingGroup],
            workArea: CGRect,
            config: Config = .default
        ) -> UpdateResult {
            let dt = max(0.001, timestamp - lastTimestamp)
            let moved = hypot(pointer.x - lastPointer.x, pointer.y - lastPointer.y)
            let instantSpeed = moved / CGFloat(dt)
            if dt > 0.16 {
                smoothedSpeed = instantSpeed
            } else {
                smoothedSpeed = smoothedSpeed * 0.55 + instantSpeed * 0.45
            }
            lastPointer = pointer
            lastTimestamp = timestamp

            if isRejectedAsResize {
                return .inactive
            }

            let kind = LinkedWindowDragSnapEngine.classifyDrag(
                startPointer: startPointer,
                currentPointer: pointer,
                initialWindowFrame: initialWindowFrame,
                currentWindowFrame: draggedFrame,
                config: config
            )
            switch kind {
            case .resizing:
                isRejectedAsResize = true
                armedPlan = nil
                pendingZone = nil
                return .inactive
            case .idle:
                return .inactive
            case .moving:
                break
            }

            // 1. Evaluate Case B (existing split groups) first when pointer is over/near a group.
            let groupPlan = LinkedWindowDragSnapEngine.evaluateExistingGroups(
                draggedID: draggedID,
                initialDraggedFrame: initialWindowFrame,
                pointer: pointer,
                existingGroups: existingGroups,
                currentlyArmedZone: armedPlan?.zone,
                config: config
            )

            // 2. If no group zone matched, evaluate Case A (magnetic proximity between two floating windows).
            let candidatePlan: SnapPlan?
            if let groupPlan {
                candidatePlan = groupPlan
            } else {
                let groupedIDs = Set(existingGroups.flatMap(\.windowIDs))
                let floatingCandidates = candidates.filter { $0.id != draggedID && !groupedIDs.contains($0.id) }
                candidatePlan = LinkedWindowDragSnapEngine.evaluateProximity(
                    draggedID: draggedID,
                    draggedFrame: draggedFrame,
                    draggedMinimum: draggedMinimum,
                    candidates: floatingCandidates,
                    allWindows: candidates,
                    workArea: workArea,
                    currentlyArmedZone: armedPlan?.zone,
                    config: config
                )
            }

            guard let plan = candidatePlan else {
                armedPlan = nil
                pendingZone = nil
                return .inactive
            }

            // Already armed on this exact zone -> keep armed smoothly without re-dwelling.
            if let existing = armedPlan, existing.zone == plan.zone {
                armedPlan = plan
                pendingZone = nil
                return .armed(plan)
            }

            // Entering a new zone or switching zones requires pointer slowdown + dwell.
            if smoothedSpeed > config.maxArmPointerSpeed {
                pendingZone = nil
                // If we moved fast out of an armed zone, disarm cleanly.
                armedPlan = nil
                return .inactive
            }

            let requiredDwell = plan.groupKey != nil ? config.groupDwellSeconds : config.proximityDwellSeconds
            if pendingZone != plan.zone {
                pendingZone = plan.zone
                pendingSince = timestamp
                if let existing = armedPlan {
                    return .armed(existing)
                }
                return .pending(plan.zone)
            }

            if (timestamp - pendingSince) >= requiredDwell {
                armedPlan = plan
                pendingZone = nil
                return .armed(plan)
            }

            if let existing = armedPlan {
                return .armed(existing)
            }
            return .pending(plan.zone)
        }
    }

    // MARK: - Case A: Two Floating Windows Magnetic Proximity

    static func evaluateProximity(
        draggedID: CGWindowID,
        draggedFrame: CGRect,
        draggedMinimum: CGSize = CGSize(width: 220, height: 160),
        candidates: [CandidateWindow],
        allWindows: [CandidateWindow] = [],
        workArea: CGRect,
        currentlyArmedZone: ZoneIdentity? = nil,
        config: Config = .default
    ) -> SnapPlan? {
        let occluders = allWindows.isEmpty ? candidates : allWindows

        // First check hysteresis retention for an already-armed proximity target.
        if case let .proximity(armedTargetID, armedDirection) = currentlyArmedZone,
           let target = candidates.first(where: { $0.id == armedTargetID }),
           !isHeavilyOccluded(target, by: occluders, excluding: draggedID),
           proximityMatches(
               draggedFrame: draggedFrame,
               targetFrame: target.frame,
               direction: armedDirection,
               isRetention: true,
               config: config
           ) != nil {
            return makeProximityPlan(
                draggedID: draggedID,
                draggedFrame: draggedFrame,
                draggedMinimum: draggedMinimum,
                target: target,
                direction: armedDirection,
                workArea: workArea,
                config: config
            )
        }

        struct ScoredMatch {
            let target: CandidateWindow
            let direction: Direction
            let absGap: CGFloat
            let overlapRatio: CGFloat
        }

        var best: ScoredMatch?
        let directions: [Direction] = [.left, .right, .top, .bottom]

        for candidate in candidates where candidate.id != draggedID {
            guard !isHeavilyOccluded(candidate, by: occluders, excluding: draggedID) else { continue }
            for direction in directions {
                guard let score = proximityMatches(
                    draggedFrame: draggedFrame,
                    targetFrame: candidate.frame,
                    direction: direction,
                    isRetention: false,
                    config: config
                ) else { continue }

                let match = ScoredMatch(
                    target: candidate,
                    direction: direction,
                    absGap: abs(score.gap),
                    overlapRatio: score.overlapRatio
                )
                if let current = best {
                    if match.absGap < current.absGap - 1
                        || (abs(match.absGap - current.absGap) <= 1 && match.overlapRatio > current.overlapRatio + 0.02)
                        || (abs(match.absGap - current.absGap) <= 1 && abs(match.overlapRatio - current.overlapRatio) <= 0.02 && match.target.zOrder < current.target.zOrder) {
                        best = match
                    }
                } else {
                    best = match
                }
            }
        }

        guard let chosen = best else { return nil }
        return makeProximityPlan(
            draggedID: draggedID,
            draggedFrame: draggedFrame,
            draggedMinimum: draggedMinimum,
            target: chosen.target,
            direction: chosen.direction,
            workArea: workArea,
            config: config
        )
    }

    private static func isHeavilyOccluded(
        _ candidate: CandidateWindow,
        by windows: [CandidateWindow],
        excluding draggedID: CGWindowID
    ) -> Bool {
        let area = candidate.frame.width * candidate.frame.height
        guard area > 0 else { return true }
        for other in windows where other.id != candidate.id && other.id != draggedID && other.zOrder < candidate.zOrder {
            let inter = candidate.frame.intersection(other.frame)
            if !inter.isNull && (inter.width * inter.height) / area >= 0.85 {
                return true
            }
        }
        return false
    }

    private static func proximityMatches(
        draggedFrame: CGRect,
        targetFrame: CGRect,
        direction: Direction,
        isRetention: Bool,
        config: Config
    ) -> (gap: CGFloat, overlapRatio: CGFloat)? {
        let minArea = min(draggedFrame.width * draggedFrame.height, targetFrame.width * targetFrame.height)
        guard minArea > 0 else { return nil }

        let inter = draggedFrame.intersection(targetFrame)
        let interRatio: CGFloat = inter.isNull ? 0 : (inter.width * inter.height) / minArea
        let maxInter = isRetention ? (config.proximityMaxIntersectionRatio + 0.08) : config.proximityMaxIntersectionRatio
        guard interRatio < maxInter else { return nil }

        let gap: CGFloat
        let overlap: CGFloat
        let minSpan: CGFloat

        switch direction {
        case .left:
            // Dragged window is to the left of target.
            gap = targetFrame.minX - draggedFrame.maxX
            overlap = min(draggedFrame.maxY, targetFrame.maxY) - max(draggedFrame.minY, targetFrame.minY)
            minSpan = min(draggedFrame.height, targetFrame.height)
        case .right:
            // Dragged window is to the right of target.
            gap = draggedFrame.minX - targetFrame.maxX
            overlap = min(draggedFrame.maxY, targetFrame.maxY) - max(draggedFrame.minY, targetFrame.minY)
            minSpan = min(draggedFrame.height, targetFrame.height)
        case .top:
            // AppKit Y increases upward: dragged window is above target.
            gap = draggedFrame.minY - targetFrame.maxY
            overlap = min(draggedFrame.maxX, targetFrame.maxX) - max(draggedFrame.minX, targetFrame.minX)
            minSpan = min(draggedFrame.width, targetFrame.width)
        case .bottom:
            // AppKit Y increases upward: dragged window is below target.
            gap = targetFrame.minY - draggedFrame.maxY
            overlap = min(draggedFrame.maxX, targetFrame.maxX) - max(draggedFrame.minX, targetFrame.minX)
            minSpan = min(draggedFrame.width, targetFrame.width)
        }

        let minGap = isRetention ? (config.proximityMinGap - 6) : config.proximityMinGap
        let maxGap = isRetention ? config.proximityExitGap : config.proximityMaxGap
        guard gap >= minGap && gap <= maxGap else { return nil }

        let minOverlapPts = isRetention ? (config.proximityMinOverlapPoints * 0.75) : config.proximityMinOverlapPoints
        let minOverlapRatio = isRetention ? config.proximityExitOverlapRatio : config.proximityMinOverlapRatio
        let overlapRatio = overlap / max(1, minSpan)
        guard overlap >= minOverlapPts && overlapRatio >= minOverlapRatio else { return nil }

        return (gap, overlapRatio)
    }

    private static func makeProximityPlan(
        draggedID: CGWindowID,
        draggedFrame: CGRect,
        draggedMinimum: CGSize,
        target: CandidateWindow,
        direction: Direction,
        workArea: CGRect,
        config: Config
    ) -> SnapPlan {
        let canvas = LinkedWindowSplitShellMetrics.presetCanvas(in: workArea)
        let rawUnion = draggedFrame.union(target.frame)
        let gap = config.seamGap

        switch direction {
        case .left, .right:
            let leftID = direction == .left ? draggedID : target.id
            let rightID = direction == .left ? target.id : draggedID
            let leftFrame = direction == .left ? draggedFrame : target.frame
            let rightFrame = direction == .left ? target.frame : draggedFrame
            let leftMinW = max(config.minimumTileSize.width, direction == .left ? draggedMinimum.width : target.minimum.width)
            let rightMinW = max(config.minimumTileSize.width, direction == .left ? target.minimum.width : draggedMinimum.width)
            let minHeight = max(config.minimumTileSize.height, max(draggedMinimum.height, target.minimum.height))

            let container = clampFloatingContainer(
                rawUnion,
                into: canvas,
                minWidth: leftMinW + rightMinW + gap,
                minHeight: minHeight
            )
            let usableW = max(2, container.width - gap)
            let rawRatio = leftFrame.width / max(1, leftFrame.width + rightFrame.width)
            let clampedRatio = min(0.70, max(0.30, rawRatio))
            var leftW = (usableW * clampedRatio).rounded()
            leftW = max(min(leftMinW, usableW * 0.5), min(usableW - min(rightMinW, usableW * 0.5), leftW))

            let fLeft = CGRect(x: container.minX.rounded(), y: container.minY.rounded(), width: leftW.rounded(), height: container.height.rounded())
            let fRight = CGRect(x: (fLeft.maxX + gap).rounded(), y: container.minY.rounded(), width: max(1, container.maxX.rounded() - (fLeft.maxX + gap).rounded()), height: container.height.rounded())

            return SnapPlan(
                zone: .proximity(targetID: target.id, direction: direction),
                actionKind: .joinHorizontal,
                draggedWindowID: draggedID,
                targetFrames: [leftID: fLeft, rightID: fRight],
                displayWorkArea: workArea,
                groupKey: nil,
                resultingPreset: .columns2
            )

        case .top, .bottom:
            let topID = direction == .top ? draggedID : target.id
            let bottomID = direction == .top ? target.id : draggedID
            let topFrame = direction == .top ? draggedFrame : target.frame
            let bottomFrame = direction == .top ? target.frame : draggedFrame
            let topMinH = max(config.minimumTileSize.height, direction == .top ? draggedMinimum.height : target.minimum.height)
            let bottomMinH = max(config.minimumTileSize.height, direction == .top ? target.minimum.height : draggedMinimum.height)
            let minWidth = max(config.minimumTileSize.width, max(draggedMinimum.width, target.minimum.width))

            let container = clampFloatingContainer(
                rawUnion,
                into: canvas,
                minWidth: minWidth,
                minHeight: topMinH + bottomMinH + gap
            )
            let usableH = max(2, container.height - gap)
            let rawRatio = bottomFrame.height / max(1, topFrame.height + bottomFrame.height)
            let clampedRatio = min(0.70, max(0.30, rawRatio))
            var bottomH = (usableH * clampedRatio).rounded()
            bottomH = max(min(bottomMinH, usableH * 0.5), min(usableH - min(topMinH, usableH * 0.5), bottomH))

            let fBottom = CGRect(x: container.minX.rounded(), y: container.minY.rounded(), width: container.width.rounded(), height: bottomH.rounded())
            let fTopY = (fBottom.maxY + gap).rounded()
            let fTop = CGRect(x: container.minX.rounded(), y: fTopY, width: container.width.rounded(), height: max(1, container.maxY.rounded() - fTopY))

            return SnapPlan(
                zone: .proximity(targetID: target.id, direction: direction),
                actionKind: .joinVertical,
                draggedWindowID: draggedID,
                targetFrames: [topID: fTop, bottomID: fBottom],
                displayWorkArea: workArea,
                groupKey: nil,
                resultingPreset: .rows2
            )
        }
    }

    /// Keeps the floating union container at its natural floating dimensions while clamping
    /// cleanly into the Liquid Glass safe canvas so it never forcibly maximizes to full screen.
    static func clampFloatingContainer(
        _ rawUnion: CGRect,
        into canvas: CGRect,
        minWidth: CGFloat,
        minHeight: CGFloat
    ) -> CGRect {
        let width = min(canvas.width, max(min(minWidth, canvas.width), rawUnion.width))
        let height = min(canvas.height, max(min(minHeight, canvas.height), rawUnion.height))
        let maxX = max(canvas.minX, canvas.maxX - width)
        let maxY = max(canvas.minY, canvas.maxY - height)
        let x = min(maxX, max(canvas.minX, rawUnion.minX))
        let y = min(maxY, max(canvas.minY, rawUnion.minY))
        return CGRect(x: x.rounded(), y: y.rounded(), width: width.rounded(), height: height.rounded())
    }

    // MARK: - Case B: Drop Into Existing Split Group (3-Level Priority)

    static func evaluateExistingGroups(
        draggedID: CGWindowID,
        initialDraggedFrame: CGRect,
        pointer: CGPoint,
        existingGroups: [ExistingGroup],
        currentlyArmedZone: ZoneIdentity? = nil,
        config: Config = .default
    ) -> SnapPlan? {
        let outerHalf = config.groupOuterBandWidth * 0.5
        let eligible = existingGroups.filter { !$0.windowIDs.contains(draggedID) && !$0.windowIDs.isEmpty }

        for group in eligible {
            let union = group.union
            guard !union.isNull else { continue }
            let hitBounds = union.insetBy(dx: -outerHalf, dy: -outerHalf)
            guard hitBounds.contains(pointer) else { continue }

            let isFull = group.windowIDs.count >= config.maxGroupWindows

            // Priority 1: Group outer 24pt edge bands (12pt outside to 12pt inside the group's union).
            if !isFull, let edgeDir = hitOuterEdgeBand(pointer: pointer, union: union, bandWidth: config.groupOuterBandWidth) {
                if let plan = makeGroupOuterEdgePlan(
                    draggedID: draggedID,
                    direction: edgeDir,
                    group: group,
                    config: config
                ) {
                    return plan
                }
            }

            // Priority 2: Seam insertion 12pt bands between adjacent tiles.
            if !isFull, let seamHit = hitSeamBand(pointer: pointer, group: group, bandWidth: config.groupSeamBandWidth) {
                if let plan = makeGroupSeamInsertPlan(
                    draggedID: draggedID,
                    axis: seamHit.axis,
                    beforeID: seamHit.beforeID,
                    afterID: seamHit.afterID,
                    group: group,
                    config: config
                ) {
                    return plan
                }
            }

            // Priority 3: Tile interior (Center 40% x 40% Swap, or outer 4 directional sectors Split).
            if let (tileID, tileFrame) = tileContaining(pointer: pointer, in: group) {
                let halfW = max(1, tileFrame.width * 0.5)
                let halfH = max(1, tileFrame.height * 0.5)
                let nx = (pointer.x - tileFrame.midX) / halfW
                let ny = (pointer.y - tileFrame.midY) / halfH

                // Center 40% x 40% -> Swap (allowed even when group is full at 4 windows!).
                let swapHalf = config.tileCenterSwapRatio
                let isStickySwap: Bool = {
                    if case let .groupTileSwap(k, tid) = currentlyArmedZone, k == group.key, tid == tileID {
                        return abs(nx) <= swapHalf + 0.05 && abs(ny) <= swapHalf + 0.05
                    }
                    return false
                }()
                if (abs(nx) <= swapHalf && abs(ny) <= swapHalf) || isStickySwap {
                    return makeGroupTileSwapPlan(
                        draggedID: draggedID,
                        initialDraggedFrame: initialDraggedFrame,
                        targetID: tileID,
                        targetFrame: tileFrame,
                        group: group
                    )
                }

                // Group full (4 windows): cleanly reject tile split.
                if isFull {
                    return nil
                }

                // Outer 4 directional sectors with small directional margin stickiness.
                let direction = tileSectorDirection(
                    nx: nx,
                    ny: ny,
                    tileFrame: tileFrame,
                    currentlyArmedZone: currentlyArmedZone,
                    groupKey: group.key,
                    tileID: tileID,
                    margin: config.sectorSwitchMargin
                )
                return makeGroupTileSplitPlan(
                    draggedID: draggedID,
                    targetID: tileID,
                    targetFrame: tileFrame,
                    direction: direction,
                    group: group,
                    config: config
                )
            }
        }
        return nil
    }

    private static func hitOuterEdgeBand(pointer: CGPoint, union: CGRect, bandWidth: CGFloat) -> Direction? {
        let half = bandWidth * 0.5
        let dLeft = abs(pointer.x - union.minX)
        let dRight = abs(pointer.x - union.maxX)
        let dBottom = abs(pointer.y - union.minY)
        let dTop = abs(pointer.y - union.maxY)

        var candidates: [(Direction, CGFloat)] = []
        if dLeft <= half && pointer.y >= union.minY - half && pointer.y <= union.maxY + half {
            candidates.append((.left, dLeft))
        }
        if dRight <= half && pointer.y >= union.minY - half && pointer.y <= union.maxY + half {
            candidates.append((.right, dRight))
        }
        if dTop <= half && pointer.x >= union.minX - half && pointer.x <= union.maxX + half {
            candidates.append((.top, dTop))
        }
        if dBottom <= half && pointer.x >= union.minX - half && pointer.x <= union.maxX + half {
            candidates.append((.bottom, dBottom))
        }
        return candidates.min(by: { $0.1 < $1.1 })?.0
    }

    private struct SeamHit {
        let axis: LinkedWindowTiling.Axis
        let beforeID: CGWindowID
        let afterID: CGWindowID
        let distance: CGFloat
    }

    private static func hitSeamBand(pointer: CGPoint, group: ExistingGroup, bandWidth: CGFloat) -> SeamHit? {
        let half = bandWidth * 0.5
        let ids = group.windowIDs
        var best: SeamHit?

        for i in 0..<ids.count {
            guard let a = group.frames[ids[i]] else { continue }
            for j in (i + 1)..<ids.count {
                guard let b = group.frames[ids[j]] else { continue }

                // Check horizontal neighbors (vertical seam between left & right).
                let leftID: CGWindowID
                let rightID: CGWindowID
                let leftRect: CGRect
                let rightRect: CGRect
                if a.midX <= b.midX {
                    leftID = ids[i]; rightID = ids[j]; leftRect = a; rightRect = b
                } else {
                    leftID = ids[j]; rightID = ids[i]; leftRect = b; rightRect = a
                }
                let hGap = rightRect.minX - leftRect.maxX
                let vOverlapMin = max(leftRect.minY, rightRect.minY)
                let vOverlapMax = min(leftRect.maxY, rightRect.maxY)
                if hGap >= -4 && hGap <= 48 && (vOverlapMax - vOverlapMin) >= 60 {
                    let seamX = (leftRect.maxX + rightRect.minX) * 0.5
                    let dist = abs(pointer.x - seamX)
                    if dist <= half && pointer.y >= vOverlapMin && pointer.y <= vOverlapMax {
                        let hit = SeamHit(axis: .horizontal, beforeID: leftID, afterID: rightID, distance: dist)
                        if best == nil || hit.distance < best!.distance { best = hit }
                    }
                }

                // Check vertical neighbors (horizontal seam between bottom & top).
                let bottomID: CGWindowID
                let topID: CGWindowID
                let bottomRect: CGRect
                let topRect: CGRect
                if a.midY <= b.midY {
                    bottomID = ids[i]; topID = ids[j]; bottomRect = a; topRect = b
                } else {
                    bottomID = ids[j]; topID = ids[i]; bottomRect = b; topRect = a
                }
                let vGap = topRect.minY - bottomRect.maxY
                let hOverlapMin = max(bottomRect.minX, topRect.minX)
                let hOverlapMax = min(bottomRect.maxX, topRect.maxX)
                if vGap >= -4 && vGap <= 48 && (hOverlapMax - hOverlapMin) >= 60 {
                    let seamY = (bottomRect.maxY + topRect.minY) * 0.5
                    let dist = abs(pointer.y - seamY)
                    if dist <= half && pointer.x >= hOverlapMin && pointer.x <= hOverlapMax {
                        let hit = SeamHit(axis: .vertical, beforeID: bottomID, afterID: topID, distance: dist)
                        if best == nil || hit.distance < best!.distance { best = hit }
                    }
                }
            }
        }
        return best
    }

    private static func tileContaining(pointer: CGPoint, in group: ExistingGroup) -> (CGWindowID, CGRect)? {
        for id in group.windowIDs {
            if let frame = group.frames[id], frame.contains(pointer) {
                return (id, frame)
            }
        }
        return nil
    }

    private static func tileSectorDirection(
        nx: CGFloat,
        ny: CGFloat,
        tileFrame: CGRect,
        currentlyArmedZone: ZoneIdentity?,
        groupKey: String,
        tileID: CGWindowID,
        margin: CGFloat
    ) -> Direction {
        let marginX = margin / max(1, tileFrame.width * 0.5)
        let marginY = margin / max(1, tileFrame.height * 0.5)

        if case let .groupTileSplit(armedKey, armedTile, armedDir) = currentlyArmedZone,
           armedKey == groupKey, armedTile == tileID {
            switch armedDir {
            case .left where nx < 0 && abs(nx) + marginX >= abs(ny): return .left
            case .right where nx >= 0 && abs(nx) + marginX >= abs(ny): return .right
            case .top where ny >= 0 && abs(ny) + marginY >= abs(nx): return .top
            case .bottom where ny < 0 && abs(ny) + marginY >= abs(nx): return .bottom
            default: break
            }
        }

        if abs(nx) >= abs(ny) {
            return nx < 0 ? .left : .right
        } else {
            return ny >= 0 ? .top : .bottom
        }
    }

    // MARK: - Case B Layout Builders

    private static func groupContainer(for group: ExistingGroup, config: Config) -> CGRect {
        let canvas = LinkedWindowSplitShellMetrics.presetCanvas(in: group.workArea)
        return clampFloatingContainer(
            group.union,
            into: canvas,
            minWidth: config.minimumTileSize.width * 2 + group.gap,
            minHeight: config.minimumTileSize.height * 2 + group.gap
        )
    }

    private static func makeGroupOuterEdgePlan(
        draggedID: CGWindowID,
        direction: Direction,
        group: ExistingGroup,
        config: Config
    ) -> SnapPlan? {
        let container = groupContainer(for: group, config: config)
        let gap = group.gap
        let sortedByX = group.windowIDs.sorted {
            (group.frames[$0]?.midX ?? 0) < (group.frames[$1]?.midX ?? 0)
        }

        switch direction {
        case .left, .right:
            let ordered = direction == .left ? ([draggedID] + sortedByX) : (sortedByX + [draggedID])
            let frames = equalColumns(ordered, in: container, gap: gap)
            let preset: LinkedWindowSplitLayoutPreset = ordered.count == 3 ? .columns3 : .columns4
            return SnapPlan(
                zone: .groupOuterEdge(groupKey: group.key, direction: direction),
                actionKind: .addToGroup,
                draggedWindowID: draggedID,
                targetFrames: frames,
                displayWorkArea: group.workArea,
                groupKey: group.key,
                resultingPreset: preset
            )

        case .top, .bottom:
            if sortedByX.count == 2 {
                // 3 windows -> .bento3 (wide banner on the dropped side, 2 tiles on the opposite side).
                let usableH = max(2, container.height - gap)
                let bannerH = (usableH * 0.45).rounded()
                let pairH = usableH - bannerH
                let pairW = ((container.width - gap) * 0.5).rounded()
                let rightW = container.width - gap - pairW

                var frames: [CGWindowID: CGRect] = [:]
                if direction == .top {
                    let pairY = container.minY.rounded()
                    let bannerY = (pairY + pairH + gap).rounded()
                    frames[sortedByX[0]] = CGRect(x: container.minX.rounded(), y: pairY, width: pairW, height: pairH)
                    frames[sortedByX[1]] = CGRect(x: (container.minX + pairW + gap).rounded(), y: pairY, width: rightW, height: pairH)
                    frames[draggedID] = CGRect(x: container.minX.rounded(), y: bannerY, width: container.width.rounded(), height: max(1, container.maxY.rounded() - bannerY))
                } else {
                    let bannerY = container.minY.rounded()
                    let pairY = (bannerY + bannerH + gap).rounded()
                    let actualPairH = max(1, container.maxY.rounded() - pairY)
                    frames[draggedID] = CGRect(x: container.minX.rounded(), y: bannerY, width: container.width.rounded(), height: bannerH)
                    frames[sortedByX[0]] = CGRect(x: container.minX.rounded(), y: pairY, width: pairW, height: actualPairH)
                    frames[sortedByX[1]] = CGRect(x: (container.minX + pairW + gap).rounded(), y: pairY, width: rightW, height: actualPairH)
                }
                return SnapPlan(
                    zone: .groupOuterEdge(groupKey: group.key, direction: direction),
                    actionKind: .addToGroup,
                    draggedWindowID: draggedID,
                    targetFrames: frames,
                    displayWorkArea: group.workArea,
                    groupKey: group.key,
                    resultingPreset: .bento3
                )
            } else {
                // 3 -> 4 windows: .grid2x2 with dragged in the dropped row.
                let ordered = direction == .top
                    ? [draggedID, sortedByX[0], sortedByX[1], sortedByX[2]]
                    : [sortedByX[0], sortedByX[1], sortedByX[2], draggedID]
                let frames = grid2x2(topLeft: ordered[0], topRight: ordered[1], bottomLeft: ordered[2], bottomRight: ordered[3], in: container, gap: gap)
                return SnapPlan(
                    zone: .groupOuterEdge(groupKey: group.key, direction: direction),
                    actionKind: .addToGroup,
                    draggedWindowID: draggedID,
                    targetFrames: frames,
                    displayWorkArea: group.workArea,
                    groupKey: group.key,
                    resultingPreset: .grid2x2
                )
            }
        }
    }

    private static func makeGroupSeamInsertPlan(
        draggedID: CGWindowID,
        axis: LinkedWindowTiling.Axis,
        beforeID: CGWindowID,
        afterID: CGWindowID,
        group: ExistingGroup,
        config: Config
    ) -> SnapPlan? {
        let container = groupContainer(for: group, config: config)
        let gap = group.gap
        let zone = ZoneIdentity.groupSeam(groupKey: group.key, axis: axis, beforeID: beforeID, afterID: afterID)

        switch axis {
        case .horizontal:
            let sortedByX = group.windowIDs.sorted {
                (group.frames[$0]?.midX ?? 0) < (group.frames[$1]?.midX ?? 0)
            }
            var ordered: [CGWindowID] = []
            var inserted = false
            for id in sortedByX {
                ordered.append(id)
                if id == beforeID && !inserted {
                    ordered.append(draggedID)
                    inserted = true
                }
            }
            if !inserted { ordered.append(draggedID) }
            let frames = equalColumns(ordered, in: container, gap: gap)
            let preset: LinkedWindowSplitLayoutPreset = ordered.count == 3 ? .columns3 : .columns4
            return SnapPlan(
                zone: zone,
                actionKind: .addToGroup,
                draggedWindowID: draggedID,
                targetFrames: frames,
                displayWorkArea: group.workArea,
                groupKey: group.key,
                resultingPreset: preset
            )

        case .vertical:
            if group.windowIDs.count == 2 {
                // 3 stacked rows: bottom -> dragged -> top.
                let ordered = [beforeID, draggedID, afterID]
                let frames = equalRows(bottomToTop: ordered, in: container, gap: gap)
                return SnapPlan(
                    zone: zone,
                    actionKind: .addToGroup,
                    draggedWindowID: draggedID,
                    targetFrames: frames,
                    displayWorkArea: group.workArea,
                    groupKey: group.key,
                    resultingPreset: .bento3
                )
            } else {
                let others = group.windowIDs.filter { $0 != beforeID && $0 != afterID }
                let firstOther = others.first ?? beforeID
                let frames = grid2x2(topLeft: firstOther, topRight: afterID, bottomLeft: draggedID, bottomRight: beforeID, in: container, gap: gap)
                return SnapPlan(
                    zone: zone,
                    actionKind: .addToGroup,
                    draggedWindowID: draggedID,
                    targetFrames: frames,
                    displayWorkArea: group.workArea,
                    groupKey: group.key,
                    resultingPreset: .grid2x2
                )
            }
        }
    }

    private static func makeGroupTileSwapPlan(
        draggedID: CGWindowID,
        initialDraggedFrame: CGRect,
        targetID: CGWindowID,
        targetFrame: CGRect,
        group: ExistingGroup
    ) -> SnapPlan {
        let canvas = LinkedWindowSplitShellMetrics.presetCanvas(in: group.workArea)
        let swappedOut = clampFloatingContainer(
            initialDraggedFrame,
            into: canvas,
            minWidth: min(initialDraggedFrame.width, canvas.width),
            minHeight: min(initialDraggedFrame.height, canvas.height)
        )
        var frames = group.frames
        frames.removeValue(forKey: targetID)
        frames[draggedID] = targetFrame
        frames[targetID] = swappedOut
        return SnapPlan(
            zone: .groupTileSwap(groupKey: group.key, targetID: targetID),
            actionKind: .swapInGroup,
            draggedWindowID: draggedID,
            targetFrames: frames,
            displayWorkArea: group.workArea,
            groupKey: group.key,
            resultingPreset: LinkedWindowSplitLayoutPreset.inferredPreset(for: group.frames)
        )
    }

    private static func makeGroupTileSplitPlan(
        draggedID: CGWindowID,
        targetID: CGWindowID,
        targetFrame: CGRect,
        direction: Direction,
        group: ExistingGroup,
        config: Config
    ) -> SnapPlan {
        let gap = group.gap
        let zone = ZoneIdentity.groupTileSplit(groupKey: group.key, targetID: targetID, direction: direction)

        // If splitting the hovered tile directly keeps both halves comfortably above minimum size,
        // preserve all sibling tiles' exact frames for maximum spatial predictability!
        switch direction {
        case .left, .right:
            let halfW = ((targetFrame.width - gap) * 0.5).rounded()
            if halfW >= config.minimumTileSize.width {
                let leftW = halfW
                let rightW = targetFrame.width - gap - leftW
                let leftRect = CGRect(x: targetFrame.minX.rounded(), y: targetFrame.minY.rounded(), width: leftW, height: targetFrame.height.rounded())
                let rightRect = CGRect(x: (leftRect.maxX + gap).rounded(), y: targetFrame.minY.rounded(), width: rightW, height: targetFrame.height.rounded())
                var frames = group.frames
                frames[draggedID] = direction == .left ? leftRect : rightRect
                frames[targetID] = direction == .left ? rightRect : leftRect
                let preset = LinkedWindowSplitLayoutPreset.inferredPreset(for: frames)
                return SnapPlan(
                    zone: zone,
                    actionKind: .addToGroup,
                    draggedWindowID: draggedID,
                    targetFrames: frames,
                    displayWorkArea: group.workArea,
                    groupKey: group.key,
                    resultingPreset: preset
                )
            }
            // Otherwise reflow into equal columns preserving relative order.
            let container = groupContainer(for: group, config: config)
            let sortedByX = group.windowIDs.sorted {
                (group.frames[$0]?.midX ?? 0) < (group.frames[$1]?.midX ?? 0)
            }
            var ordered: [CGWindowID] = []
            for id in sortedByX {
                if id == targetID && direction == .left { ordered.append(draggedID) }
                ordered.append(id)
                if id == targetID && direction == .right { ordered.append(draggedID) }
            }
            let frames = equalColumns(ordered, in: container, gap: gap)
            return SnapPlan(
                zone: zone,
                actionKind: .addToGroup,
                draggedWindowID: draggedID,
                targetFrames: frames,
                displayWorkArea: group.workArea,
                groupKey: group.key,
                resultingPreset: ordered.count == 3 ? .columns3 : .columns4
            )

        case .top, .bottom:
            let halfH = ((targetFrame.height - gap) * 0.5).rounded()
            if halfH >= config.minimumTileSize.height {
                let bottomH = halfH
                let topH = targetFrame.height - gap - bottomH
                let bottomRect = CGRect(x: targetFrame.minX.rounded(), y: targetFrame.minY.rounded(), width: targetFrame.width.rounded(), height: bottomH)
                let topRect = CGRect(x: targetFrame.minX.rounded(), y: (bottomRect.maxY + gap).rounded(), width: targetFrame.width.rounded(), height: topH)
                var frames = group.frames
                frames[draggedID] = direction == .top ? topRect : bottomRect
                frames[targetID] = direction == .top ? bottomRect : topRect
                let preset = LinkedWindowSplitLayoutPreset.inferredPreset(for: frames)
                return SnapPlan(
                    zone: zone,
                    actionKind: .addToGroup,
                    draggedWindowID: draggedID,
                    targetFrames: frames,
                    displayWorkArea: group.workArea,
                    groupKey: group.key,
                    resultingPreset: preset
                )
            }
            // Otherwise reflow into .mainAndStack3 or .grid2x2 inside groupContainer.
            let container = groupContainer(for: group, config: config)
            let others = group.windowIDs.filter { $0 != targetID }
            if others.count == 1 {
                let otherID = others[0]
                let otherFrame = group.frames[otherID] ?? container
                let mainOnLeft = otherFrame.midX <= targetFrame.midX
                let mainW = ((container.width - gap) * 0.55).rounded()
                let stackW = container.width - gap - mainW
                let stackBottomH = ((container.height - gap) * 0.5).rounded()
                let stackTopH = container.height - gap - stackBottomH
                let mainX = mainOnLeft ? container.minX.rounded() : (container.minX + stackW + gap).rounded()
                let stackX = mainOnLeft ? (container.minX + mainW + gap).rounded() : container.minX.rounded()

                var frames: [CGWindowID: CGRect] = [:]
                frames[otherID] = CGRect(x: mainX, y: container.minY.rounded(), width: mainW, height: container.height.rounded())
                let bottomRect = CGRect(x: stackX, y: container.minY.rounded(), width: stackW, height: stackBottomH)
                let topRect = CGRect(x: stackX, y: (bottomRect.maxY + gap).rounded(), width: stackW, height: stackTopH)
                frames[draggedID] = direction == .top ? topRect : bottomRect
                frames[targetID] = direction == .top ? bottomRect : topRect
                return SnapPlan(
                    zone: zone,
                    actionKind: .addToGroup,
                    draggedWindowID: draggedID,
                    targetFrames: frames,
                    displayWorkArea: group.workArea,
                    groupKey: group.key,
                    resultingPreset: .mainAndStack3
                )
            } else {
                let sortedOthers = others.sorted { (group.frames[$0]?.midY ?? 0) > (group.frames[$1]?.midY ?? 0) }
                let topTarget = direction == .top ? draggedID : targetID
                let bottomTarget = direction == .top ? targetID : draggedID
                let frames = grid2x2(
                    topLeft: sortedOthers[0],
                    topRight: topTarget,
                    bottomLeft: sortedOthers.count > 1 ? sortedOthers[1] : sortedOthers[0],
                    bottomRight: bottomTarget,
                    in: container,
                    gap: gap
                )
                return SnapPlan(
                    zone: zone,
                    actionKind: .addToGroup,
                    draggedWindowID: draggedID,
                    targetFrames: frames,
                    displayWorkArea: group.workArea,
                    groupKey: group.key,
                    resultingPreset: .grid2x2
                )
            }
        }
    }

    // MARK: - Equal Grid Helpers

    private static func equalColumns(_ ids: [CGWindowID], in container: CGRect, gap: CGFloat) -> [CGWindowID: CGRect] {
        guard !ids.isEmpty else { return [:] }
        let count = CGFloat(ids.count)
        let totalGaps = gap * CGFloat(max(0, ids.count - 1))
        let colW = ((container.width - totalGaps) / count).rounded()
        var result: [CGWindowID: CGRect] = [:]
        var x = container.minX.rounded()
        for (idx, id) in ids.enumerated() {
            let isLast = idx == ids.count - 1
            let w = isLast ? max(1, container.maxX.rounded() - x) : colW
            result[id] = CGRect(x: x, y: container.minY.rounded(), width: w, height: container.height.rounded())
            x = (x + w + gap).rounded()
        }
        return result
    }

    private static func equalRows(bottomToTop ids: [CGWindowID], in container: CGRect, gap: CGFloat) -> [CGWindowID: CGRect] {
        guard !ids.isEmpty else { return [:] }
        let count = CGFloat(ids.count)
        let totalGaps = gap * CGFloat(max(0, ids.count - 1))
        let rowH = ((container.height - totalGaps) / count).rounded()
        var result: [CGWindowID: CGRect] = [:]
        var y = container.minY.rounded()
        for (idx, id) in ids.enumerated() {
            let isLast = idx == ids.count - 1
            let h = isLast ? max(1, container.maxY.rounded() - y) : rowH
            result[id] = CGRect(x: container.minX.rounded(), y: y, width: container.width.rounded(), height: h)
            y = (y + h + gap).rounded()
        }
        return result
    }

    private static func grid2x2(
        topLeft: CGWindowID,
        topRight: CGWindowID,
        bottomLeft: CGWindowID,
        bottomRight: CGWindowID,
        in container: CGRect,
        gap: CGFloat
    ) -> [CGWindowID: CGRect] {
        let leftW = ((container.width - gap) * 0.5).rounded()
        let rightW = max(1, container.width.rounded() - gap - leftW)
        let bottomH = ((container.height - gap) * 0.5).rounded()
        let topH = max(1, container.height.rounded() - gap - bottomH)
        let x0 = container.minX.rounded()
        let x1 = (x0 + leftW + gap).rounded()
        let y0 = container.minY.rounded()
        let y1 = (y0 + bottomH + gap).rounded()
        return [
            bottomLeft: CGRect(x: x0, y: y0, width: leftW, height: bottomH),
            bottomRight: CGRect(x: x1, y: y0, width: rightW, height: bottomH),
            topLeft: CGRect(x: x0, y: y1, width: leftW, height: topH),
            topRight: CGRect(x: x1, y: y1, width: rightW, height: topH),
        ]
    }
}

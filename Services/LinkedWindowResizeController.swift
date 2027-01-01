import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Geometry-only policy for linked desktop window tiling using a center + gap model.
/// Supports zero-gap touching seams, 12 pt breathing gaps, wider manual gaps (up to 80 pt),
/// half-adjoining-two-quarters seams, 50/50 magnetic snap, double-click equalize,
/// shrink-before-expand write ordering, and occlusion-aware auto-detection.
enum LinkedWindowTiling {
    static let defaultSplitGap: CGFloat = 12
    static let maxAutoDetectGap: CGFloat = 80
    static let snapThreshold: CGFloat = 8
    static let snapReleaseThreshold: CGFloat = 12

    enum Axis: Equatable { case horizontal, vertical } // coordinate being changed (x/y)
    enum Side: Equatable { case low, high }

    struct Tile: Equatable {
        let id: CGWindowID
        let frame: CGRect
        let minimum: CGSize
    }

    struct DetectedWindow: Equatable, Sendable {
        let id: CGWindowID
        let pid: pid_t
        let frame: CGRect
        let minimum: CGSize
        let zOrder: Int // 0 = frontmost
        let isResizable: Bool
    }

    struct SnapState: Equatable {
        var snapped: Bool = false
    }

    struct Session: Equatable {
        let activeID: CGWindowID
        let axis: Axis
        let seam: CGFloat // center of the gap
        let gap: CGFloat
        let tiles: [Tile]
        let sides: [CGWindowID: Side]
        let minimumDivider: CGFloat
        let maximumDivider: CGFloat

        init(
            activeID: CGWindowID,
            axis: Axis,
            seam: CGFloat,
            gap: CGFloat = 0,
            tiles: [Tile],
            sides: [CGWindowID: Side],
            minimumDivider: CGFloat,
            maximumDivider: CGFloat
        ) {
            self.activeID = activeID
            self.axis = axis
            self.seam = seam
            self.gap = max(0, gap)
            self.tiles = tiles
            self.sides = sides
            self.minimumDivider = minimumDivider
            self.maximumDivider = maximumDivider
        }

        var halfGapLow: CGFloat { floor(gap / 2.0) }
        var halfGapHigh: CGFloat { gap - halfGapLow }

        var outerBounds: (low: CGFloat, high: CGFloat) {
            var lowEdge = CGFloat.greatestFiniteMagnitude
            var highEdge = -CGFloat.greatestFiniteMagnitude
            for tile in tiles {
                if axis == .horizontal {
                    lowEdge = min(lowEdge, tile.frame.minX)
                    highEdge = max(highEdge, tile.frame.maxX)
                } else {
                    lowEdge = min(lowEdge, tile.frame.minY)
                    highEdge = max(highEdge, tile.frame.maxY)
                }
            }
            return (lowEdge, highEdge)
        }

        var spanBounds: (min: CGFloat, max: CGFloat) {
            var lo = CGFloat.greatestFiniteMagnitude
            var hi = -CGFloat.greatestFiniteMagnitude
            for tile in tiles {
                if axis == .horizontal {
                    lo = min(lo, tile.frame.minY)
                    hi = max(hi, tile.frame.maxY)
                } else {
                    lo = min(lo, tile.frame.minX)
                    hi = max(hi, tile.frame.maxX)
                }
            }
            return (lo, hi)
        }

        var equalCenter: CGFloat {
            let bounds = outerBounds
            return ((bounds.low + bounds.high) * 0.5).rounded()
        }

        func midpoint(at center: CGFloat) -> CGPoint {
            let span = spanBounds
            let midSpan = (span.min + span.max) * 0.5
            return axis == .horizontal
                ? CGPoint(x: center, y: midSpan)
                : CGPoint(x: midSpan, y: center)
        }

        func frames(at divider: CGFloat) -> [CGWindowID: CGRect] {
            let value = min(maximumDivider, max(minimumDivider, divider))
            let lowEnd = value - halfGapLow
            let highStart = value + halfGapHigh
            return Dictionary(uniqueKeysWithValues: tiles.map { tile in
                var frame = tile.frame
                let low = sides[tile.id] == .low
                if axis == .horizontal {
                    if low { frame.size.width = max(1, lowEnd - frame.minX) }
                    else { frame = CGRect(x: highStart, y: frame.minY, width: max(1, frame.maxX - highStart), height: frame.height) }
                } else {
                    if low { frame.size.height = max(1, lowEnd - frame.minY) }
                    else { frame = CGRect(x: frame.minX, y: highStart, width: frame.width, height: max(1, frame.maxY - highStart)) }
                }
                return (tile.id, frame)
            })
        }

        func ratios(at divider: CGFloat) -> (low: Int, high: Int) {
            let clamped = min(maximumDivider, max(minimumDivider, divider))
            let bounds = outerBounds
            let usable = max(1, (bounds.high - bounds.low) - gap)
            let lowSize = max(0, (clamped - halfGapLow) - bounds.low)
            let pct = Int(((lowSize / usable) * 100).rounded())
            let lowPct = min(99, max(1, pct))
            return (lowPct, 100 - lowPct)
        }

        func isClamped(rawCenter: CGFloat) -> Bool {
            rawCenter < minimumDivider - 0.5 || rawCenter > maximumDivider + 0.5
        }

        func equalize(targetGap: CGFloat = LinkedWindowTiling.defaultSplitGap) -> (center: CGFloat, gap: CGFloat, frames: [CGWindowID: CGRect]) {
            let bounds = outerBounds
            let totalSpan = max(1, bounds.high - bounds.low)
            var minLow: CGFloat = 0
            var minHigh: CGFloat = 0
            for tile in tiles {
                let req = axis == .horizontal ? tile.minimum.width : tile.minimum.height
                let cur = axis == .horizontal ? tile.frame.width : tile.frame.height
                let bounded = min(cur, max(1, req))
                if sides[tile.id] == .low { minLow = max(minLow, bounded) }
                else { minHigh = max(minHigh, bounded) }
            }
            let maxFittingGap = max(0, totalSpan - minLow - minHigh)
            let effectiveGap = min(max(0, targetGap), maxFittingGap).rounded()
            let halfLow = floor(effectiveGap / 2.0)
            let halfHigh = effectiveGap - halfLow

            var lower = -CGFloat.greatestFiniteMagnitude
            var upper = CGFloat.greatestFiniteMagnitude
            for tile in tiles {
                let req = axis == .horizontal ? tile.minimum.width : tile.minimum.height
                let low = axis == .horizontal ? tile.frame.minX : tile.frame.minY
                let high = axis == .horizontal ? tile.frame.maxX : tile.frame.maxY
                let bounded = min(high - low, max(1, req))
                if sides[tile.id] == .low { lower = max(lower, low + bounded + halfLow) }
                else { upper = min(upper, high - bounded - halfHigh) }
            }
            let rawEqual = ((bounds.low + bounds.high) * 0.5).rounded()
            let center = lower <= upper ? min(upper, max(lower, rawEqual)) : rawEqual
            let lowEnd = center - halfLow
            let highStart = center + halfHigh
            let result = Dictionary(uniqueKeysWithValues: tiles.map { tile in
                var frame = tile.frame
                let low = sides[tile.id] == .low
                if axis == .horizontal {
                    if low { frame.size.width = max(1, lowEnd - frame.minX) }
                    else { frame = CGRect(x: highStart, y: frame.minY, width: max(1, frame.maxX - highStart), height: frame.height) }
                } else {
                    if low { frame.size.height = max(1, lowEnd - frame.minY) }
                    else { frame = CGRect(x: frame.minX, y: highStart, width: frame.width, height: max(1, frame.maxY - highStart)) }
                }
                return (tile.id, frame)
            })
            return (center, effectiveGap, result)
        }

        /// Orders tile IDs so shrinking windows are updated before expanding windows,
        /// minimizing transient overlap during live drags.
        func orderedForWrite(targetFrames: [CGWindowID: CGRect], currentFrames: [CGWindowID: CGRect]) -> [CGWindowID] {
            tiles.map(\.id).sorted { a, b in
                let curA = currentFrames[a] ?? .zero
                let curB = currentFrames[b] ?? .zero
                let tgtA = targetFrames[a] ?? curA
                let tgtB = targetFrames[b] ?? curB
                let deltaA = axis == .horizontal ? (tgtA.width - curA.width) : (tgtA.height - curA.height)
                let deltaB = axis == .horizontal ? (tgtB.width - curB.width) : (tgtB.height - curB.height)
                if (deltaA < 0) != (deltaB < 0) { return deltaA < 0 }
                return a < b
            }
        }

        /// Dynamically tightens minimumDivider / maximumDivider when an external app
        /// refuses to shrink below an undisclosed minimum size.
        func clampedSession(blockingTileID: CGWindowID, actualFrame: CGRect) -> Session? {
            guard let side = sides[blockingTileID] else { return nil }
            let newMin: CGFloat
            let newMax: CGFloat
            if side == .low {
                let actualLowEnd = axis == .horizontal ? actualFrame.maxX : actualFrame.maxY
                newMin = max(minimumDivider, actualLowEnd + halfGapLow)
                newMax = maximumDivider
            } else {
                let actualHighStart = axis == .horizontal ? actualFrame.minX : actualFrame.minY
                newMin = minimumDivider
                newMax = min(maximumDivider, actualHighStart - halfGapHigh)
            }
            guard newMin <= newMax else { return nil }
            return Session(
                activeID: activeID,
                axis: axis,
                seam: seam,
                gap: gap,
                tiles: tiles,
                sides: sides,
                minimumDivider: newMin,
                maximumDivider: newMax
            )
        }

        func plan(observed: CGRect) -> (divider: CGFloat, frames: [CGWindowID: CGRect])? {
            guard let original = tiles.first(where: { $0.id == activeID }), let side = sides[activeID],
                  observed.width > 0, observed.height > 0 else { return nil }
            let old = original.frame
            let near: (CGFloat, CGFloat) -> Bool = { abs($0 - $1) <= 3 }
            // Reject moving, diagonal/corner resize, or change of an outer edge.
            let requestedCenter: CGFloat
            if axis == .horizontal {
                guard near(observed.minY, old.minY), near(observed.maxY, old.maxY),
                      near(side == .low ? observed.minX : observed.maxX, side == .low ? old.minX : old.maxX) else { return nil }
                requestedCenter = side == .low ? (observed.maxX + halfGapLow) : (observed.minX - halfGapHigh)
            } else {
                guard near(observed.minX, old.minX), near(observed.maxX, old.maxX),
                      near(side == .low ? observed.minY : observed.maxY, side == .low ? old.minY : old.maxY) else { return nil }
                requestedCenter = side == .low ? (observed.maxY + halfGapLow) : (observed.minY - halfGapHigh)
            }
            guard requestedCenter.isFinite else { return nil }
            let divider = min(maximumDivider, max(minimumDivider, requestedCenter.rounded()))
            return (divider, frames(at: divider))
        }
    }

    struct SeamCandidate: Equatable {
        let axis: Axis
        let center: CGFloat
        let gap: CGFloat
        let spanMin: CGFloat
        let spanMax: CGFloat
        let lowIDs: [CGWindowID]
        let highIDs: [CGWindowID]
        let tiles: [Tile]
        let sides: [CGWindowID: Side]
        let minimumDivider: CGFloat
        let maximumDivider: CGFloat
        let frontmostZOrder: Int

        var spanLength: CGFloat { max(0, spanMax - spanMin) }

        var midpoint: CGPoint {
            let midSpan = (spanMin + spanMax) * 0.5
            return axis == .horizontal
                ? CGPoint(x: center, y: midSpan)
                : CGPoint(x: midSpan, y: center)
        }

        var orientation: LinkedWindowDividerPanel.Orientation {
            axis == .horizontal ? .verticalSeam : .horizontalSeam
        }

        var session: Session {
            Session(
                activeID: lowIDs.first ?? tiles.first?.id ?? 0,
                axis: axis,
                seam: center,
                gap: gap,
                tiles: tiles,
                sides: sides,
                minimumDivider: minimumDivider,
                maximumDivider: maximumDivider
            )
        }
    }

    static func clampedSplitGap(forSpan span: CGFloat, desired: CGFloat = defaultSplitGap, minimumTileSize: CGFloat = 160) -> CGFloat {
        let available = max(0, span - minimumTileSize * 2)
        return min(max(0, desired), available).rounded()
    }

    @MainActor
    static func nativeMinimumSize(for window: NSWindow) -> CGSize {
        let contentMin = window.frameRect(forContentRect: CGRect(origin: .zero, size: window.contentMinSize)).size
        return CGSize(
            width: max(window.minSize.width, contentMin.width, 120),
            height: max(window.minSize.height, contentMin.height, 80)
        )
    }

    static func applySnap(
        rawCenter: CGFloat,
        equalCenter: CGFloat,
        state: inout SnapState,
        optionPressed: Bool,
        snapThreshold: CGFloat = LinkedWindowTiling.snapThreshold,
        releaseThreshold: CGFloat = LinkedWindowTiling.snapReleaseThreshold
    ) -> (center: CGFloat, didEnterSnap: Bool) {
        if optionPressed {
            state.snapped = false
            return (rawCenter, false)
        }
        let dist = abs(rawCenter - equalCenter)
        if state.snapped {
            if dist > releaseThreshold {
                state.snapped = false
                return (rawCenter, false)
            }
            return (equalCenter, false)
        } else {
            if dist <= snapThreshold {
                state.snapped = true
                return (equalCenter, true)
            }
            return (rawCenter, false)
        }
    }

    static func near(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 3) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance &&
        abs(a.maxX - b.maxX) <= tolerance && abs(a.maxY - b.maxY) <= tolerance
    }

    static func begin(
        activeID: CGWindowID,
        point: CGPoint,
        tiles: [Tile],
        edgeTolerance: CGFloat = 7,
        maxGap: CGFloat = maxAutoDetectGap
    ) -> Session? {
        guard let active = tiles.first(where: { $0.id == activeID }) else { return nil }
        let f = active.frame
        let edges: [(Axis, Side, CGFloat, CGFloat)] = [
            (.horizontal, .high, f.minX, abs(point.x - f.minX)),
            (.horizontal, .low, f.maxX, abs(point.x - f.maxX)),
            (.vertical, .high, f.minY, abs(point.y - f.minY)),
            (.vertical, .low, f.maxY, abs(point.y - f.maxY))
        ]
        let nearby = edges.filter { axis, _, _, distance in
            let p = axis == .horizontal ? point.y : point.x
            let minVal = axis == .horizontal ? f.minY : f.minX
            let maxVal = axis == .horizontal ? f.maxY : f.maxX
            return distance <= edgeTolerance && p >= minVal && p <= maxVal
        }
        guard nearby.count == 1, let (axis, activeSide, activeEdge, _) = nearby.first else { return nil }

        func overlap(_ a: Tile, _ b: Tile) -> Bool {
            let minA = axis == .horizontal ? a.frame.minY : a.frame.minX
            let maxA = axis == .horizontal ? a.frame.maxY : a.frame.maxX
            let minB = axis == .horizontal ? b.frame.minY : b.frame.minX
            let maxB = axis == .horizontal ? b.frame.maxY : b.frame.maxX
            return min(maxA, maxB) - max(minA, minB) > 3
        }

        // Find the closest opposite-side neighbor within [-3, maxGap] to determine gap & center.
        var bestGap: CGFloat?
        var oppositeEdge: CGFloat?
        for tile in tiles where tile.id != activeID && overlap(active, tile) {
            let rawGap: CGFloat
            let opp: CGFloat
            if activeSide == .low {
                opp = axis == .horizontal ? tile.frame.minX : tile.frame.minY
                rawGap = opp - activeEdge
            } else {
                opp = axis == .horizontal ? tile.frame.maxX : tile.frame.maxY
                rawGap = activeEdge - opp
            }
            guard rawGap >= -3 && rawGap <= maxGap else { continue }
            let clampedGap = max(0, rawGap)
            if bestGap == nil || clampedGap < bestGap! {
                bestGap = clampedGap
                oppositeEdge = opp
            }
        }
        guard let gap = bestGap, let oppEdge = oppositeEdge else { return nil }
        let lowLine = activeSide == .low ? activeEdge : oppEdge
        let highLine = activeSide == .low ? oppEdge : activeEdge
        let center = (lowLine + highLine) * 0.5
        let halfLow = floor(gap / 2.0)
        let halfHigh = gap - halfLow

        func classify(_ tile: Tile) -> Side? {
            let low = axis == .horizontal ? tile.frame.maxX : tile.frame.maxY
            let high = axis == .horizontal ? tile.frame.minX : tile.frame.minY
            if abs(low - lowLine) <= 3 { return .low }
            if abs(high - highLine) <= 3 { return .high }
            return nil
        }

        let possible = tiles.compactMap { tile in classify(tile).map { (tile, $0) } }
        guard classify(active) == activeSide else { return nil }

        // Bipartite seam connectivity includes a half against two quarters
        // but not a separate row touching only at a corner.
        var linked = Set([activeID]), changed = true
        while changed {
            changed = false
            for (tile, side) in possible where !linked.contains(tile.id) {
                if possible.contains(where: { linked.contains($0.0.id) && $0.1 != side && overlap(tile, $0.0) }) {
                    linked.insert(tile.id); changed = true
                }
            }
        }
        guard linked.count >= 2 else { return nil }
        let members = possible.filter { linked.contains($0.0.id) }
        let sides = Dictionary(uniqueKeysWithValues: members.map { ($0.0.id, $0.1) })
        var lower = -CGFloat.greatestFiniteMagnitude
        var upper = CGFloat.greatestFiniteMagnitude
        for (tile, side) in members {
            let minimum = axis == .horizontal ? tile.minimum.width : tile.minimum.height
            let low = axis == .horizontal ? tile.frame.minX : tile.frame.minY
            let high = axis == .horizontal ? tile.frame.maxX : tile.frame.maxY
            // Existing smaller-than-reported frames aren't expanded by a
            // zero-length drag; otherwise enforce the known app minimum.
            let bounded = min(high - low, max(1, minimum))
            if side == .low { lower = max(lower, low + bounded + halfLow) }
            else { upper = min(upper, high - bounded - halfHigh) }
        }
        guard lower <= center + 3, upper >= center - 3, lower <= upper else { return nil }
        return Session(
            activeID: activeID,
            axis: axis,
            seam: center,
            gap: gap,
            tiles: members.map(\.0),
            sides: sides,
            minimumDivider: lower,
            maximumDivider: upper
        )
    }

    /// Detects adjacent non-occluded tiled window seams on a single display & Space.
    static func detectSeams(
        windows: [DetectedWindow],
        maxGap: CGFloat = maxAutoDetectGap,
        minOverlapRatio: CGFloat = 0.5
    ) -> [SeamCandidate] {
        let resizable = windows.filter {
            $0.isResizable && $0.frame.width >= 120 && $0.frame.height >= 80
        }
        guard resizable.count >= 2 else { return [] }
        let byID = Dictionary(uniqueKeysWithValues: resizable.map { ($0.id, $0) })

        var seenKeys = Set<String>()
        var candidates: [SeamCandidate] = []

        func evaluatePair(_ a: DetectedWindow, _ b: DetectedWindow, axis: Axis) {
            let lowWin: DetectedWindow
            let highWin: DetectedWindow
            let rawGap: CGFloat
            if axis == .horizontal {
                if a.frame.midX <= b.frame.midX {
                    lowWin = a; highWin = b
                } else {
                    lowWin = b; highWin = a
                }
                rawGap = highWin.frame.minX - lowWin.frame.maxX
            } else {
                if a.frame.midY <= b.frame.midY {
                    lowWin = a; highWin = b
                } else {
                    lowWin = b; highWin = a
                }
                rawGap = highWin.frame.minY - lowWin.frame.maxY
            }
            guard rawGap >= -3 && rawGap <= maxGap else { return }
            let gap = max(0, rawGap).rounded()

            // Reject significant area overlap.
            let inter = lowWin.frame.intersection(highWin.frame)
            if !inter.isNull && inter.width > 3 && inter.height > 3 { return }

            let spanMin: CGFloat
            let spanMax: CGFloat
            let shorter: CGFloat
            if axis == .horizontal {
                spanMin = max(lowWin.frame.minY, highWin.frame.minY)
                spanMax = min(lowWin.frame.maxY, highWin.frame.maxY)
                shorter = min(lowWin.frame.height, highWin.frame.height)
            } else {
                spanMin = max(lowWin.frame.minX, highWin.frame.minX)
                spanMax = min(lowWin.frame.maxX, highWin.frame.maxX)
                shorter = min(lowWin.frame.width, highWin.frame.width)
            }
            let overlapLen = spanMax - spanMin
            guard overlapLen >= max(80, shorter * minOverlapRatio) else { return }

            let lowLine = axis == .horizontal ? lowWin.frame.maxX : lowWin.frame.maxY
            let highLine = axis == .horizontal ? highWin.frame.minX : highWin.frame.minY
            let center = ((lowLine + highLine) * 0.5).rounded()

            // Expand bipartite seam to include half adjoining two quarters.
            let tiles = resizable.map { Tile(id: $0.id, frame: $0.frame, minimum: $0.minimum) }
            let probePoint = axis == .horizontal
                ? CGPoint(x: lowLine, y: (spanMin + spanMax) * 0.5)
                : CGPoint(x: (spanMin + spanMax) * 0.5, y: lowLine)
            guard let session = begin(activeID: lowWin.id, point: probePoint, tiles: tiles, edgeTolerance: 7, maxGap: maxGap) else { return }
            let lowIDs = session.tiles.filter { session.sides[$0.id] == .low }.map(\.id).sorted()
            let highIDs = session.tiles.filter { session.sides[$0.id] == .high }.map(\.id).sorted()
            guard !lowIDs.isEmpty && !highIDs.isEmpty else { return }

            let key = "\(axis == .horizontal ? "H" : "V"):\(lowIDs.map(String.init).joined(separator: ","))|\(highIDs.map(String.init).joined(separator: ","))"
            guard seenKeys.insert(key).inserted else { return }

            let groupIDs = Set(session.tiles.map(\.id))
            let groupZOrders = groupIDs.compactMap { byID[$0]?.zOrder }
            guard let minZ = groupZOrders.min(), let maxZ = groupZOrders.max() else { return }

            // Compute combined overlap span of the seam.
            var lowMin = CGFloat.greatestFiniteMagnitude, lowMax = -CGFloat.greatestFiniteMagnitude
            var highMin = CGFloat.greatestFiniteMagnitude, highMax = -CGFloat.greatestFiniteMagnitude
            for t in session.tiles {
                let sMin = axis == .horizontal ? t.frame.minY : t.frame.minX
                let sMax = axis == .horizontal ? t.frame.maxY : t.frame.maxX
                if session.sides[t.id] == .low { lowMin = min(lowMin, sMin); lowMax = max(lowMax, sMax) }
                else { highMin = min(highMin, sMin); highMax = max(highMax, sMax) }
            }
            let combinedMin = max(lowMin, highMin)
            let combinedMax = min(lowMax, highMax)
            guard combinedMax - combinedMin >= 80 else { return }

            // Occlusion check: hide if any third-party window sits above any group member
            // and covers the seam midpoint or >35% of the seam strip.
            let mid = (combinedMin + combinedMax) * 0.5
            let stripThickness = max(16, gap + 8)
            let midpointRect: CGRect
            let stripRect: CGRect
            if axis == .horizontal {
                midpointRect = CGRect(x: center - 12, y: mid - 28, width: 24, height: 56)
                stripRect = CGRect(x: center - stripThickness * 0.5, y: combinedMin, width: stripThickness, height: combinedMax - combinedMin)
            } else {
                midpointRect = CGRect(x: mid - 28, y: center - 12, width: 56, height: 24)
                stripRect = CGRect(x: combinedMin, y: center - stripThickness * 0.5, width: combinedMax - combinedMin, height: stripThickness)
            }
            let stripArea = max(1, stripRect.width * stripRect.height)
            for other in windows where !groupIDs.contains(other.id) && other.zOrder < maxZ {
                if other.frame.intersects(midpointRect) { return }
                let cov = other.frame.intersection(stripRect)
                if !cov.isNull && (cov.width * cov.height) / stripArea > 0.35 { return }
            }

            candidates.append(SeamCandidate(
                axis: axis,
                center: session.seam.rounded(),
                gap: session.gap,
                spanMin: combinedMin,
                spanMax: combinedMax,
                lowIDs: lowIDs,
                highIDs: highIDs,
                tiles: session.tiles,
                sides: session.sides,
                minimumDivider: session.minimumDivider,
                maximumDivider: session.maximumDivider,
                frontmostZOrder: minZ
            ))
        }

        for i in 0..<resizable.count {
            for j in (i + 1)..<resizable.count {
                evaluatePair(resizable[i], resizable[j], axis: .horizontal)
                evaluatePair(resizable[i], resizable[j], axis: .vertical)
            }
        }

        let sorted = candidates.sorted { a, b in
            if a.frontmostZOrder != b.frontmostZOrder { return a.frontmostZOrder < b.frontmostZOrder }
            if a.spanLength != b.spanLength { return a.spanLength > b.spanLength }
            return a.gap < b.gap
        }
        return mergeCollinearSeams(sorted)
    }

    static let maxSeamsPerDisplay = 4
    static let crossClearance: CGFloat = 64
    static let crossOffset: CGFloat = 78

    static func seamIdentity(_ seam: SeamCandidate) -> String {
        let axis = seam.axis == .horizontal ? "H" : "V"
        return "\(axis):\(seam.lowIDs.map(String.init).joined(separator: ","))|\(seam.highIDs.map(String.init).joined(separator: ","))"
    }

    /// Merges collinear seam fragments separated only by a perpendicular gap,
    /// so a 2×2 grid exposes one full vertical seam (left pair vs right pair)
    /// and one full horizontal seam (top pair vs bottom pair).
    static func mergeCollinearSeams(_ seams: [SeamCandidate], maxGap: CGFloat = maxAutoDetectGap) -> [SeamCandidate] {
        var groups: [[SeamCandidate]] = []
        for seam in seams {
            if let idx = groups.firstIndex(where: { group in
                group.contains { canMergeCollinear($0, seam, maxGap: maxGap) }
            }) {
                groups[idx].append(seam)
            } else {
                groups.append([seam])
            }
        }
        return groups.map { group in
            group.count == 1 ? group[0] : mergedSeam(group)
        }.sorted { a, b in
            if a.frontmostZOrder != b.frontmostZOrder { return a.frontmostZOrder < b.frontmostZOrder }
            if a.spanLength != b.spanLength { return a.spanLength > b.spanLength }
            return a.gap < b.gap
        }
    }

    private static func canMergeCollinear(_ a: SeamCandidate, _ b: SeamCandidate, maxGap: CGFloat) -> Bool {
        guard a.axis == b.axis, abs(a.center - b.center) <= 3 else { return false }
        let separation = max(a.spanMin, b.spanMin) - min(a.spanMax, b.spanMax)
        return separation <= maxGap
    }

    private static func mergedSeam(_ group: [SeamCandidate]) -> SeamCandidate {
        let axis = group[0].axis
        var tilesByID: [CGWindowID: Tile] = [:]
        var sides: [CGWindowID: Side] = [:]
        for seam in group {
            for tile in seam.tiles { tilesByID[tile.id] = tile }
            for (id, side) in seam.sides { sides[id] = side }
        }
        let tiles = tilesByID.values.sorted { $0.id < $1.id }
        let gap = (group.map(\.gap).reduce(0, +) / CGFloat(group.count)).rounded()
        let halfLow = floor(gap / 2.0)
        let halfHigh = gap - halfLow
        let center = (group.map(\.center).reduce(0, +) / CGFloat(group.count)).rounded()
        var lower = -CGFloat.greatestFiniteMagnitude
        var upper = CGFloat.greatestFiniteMagnitude
        for tile in tiles {
            guard let side = sides[tile.id] else { continue }
            let minimum = axis == .horizontal ? tile.minimum.width : tile.minimum.height
            let low = axis == .horizontal ? tile.frame.minX : tile.frame.minY
            let high = axis == .horizontal ? tile.frame.maxX : tile.frame.maxY
            let bounded = min(high - low, max(1, minimum))
            if side == .low { lower = max(lower, low + bounded + halfLow) }
            else { upper = min(upper, high - bounded - halfHigh) }
        }
        if lower > upper { lower = center; upper = center }
        return SeamCandidate(
            axis: axis,
            center: center,
            gap: gap,
            spanMin: group.map(\.spanMin).min() ?? 0,
            spanMax: group.map(\.spanMax).max() ?? 0,
            lowIDs: tiles.filter { sides[$0.id] == .low }.map(\.id).sorted(),
            highIDs: tiles.filter { sides[$0.id] == .high }.map(\.id).sorted(),
            tiles: tiles,
            sides: sides,
            minimumDivider: lower,
            maximumDivider: upper,
            frontmostZOrder: group.map(\.frontmostZOrder).min() ?? 0
        )
    }

    /// Places each bridge on its seam, offsetting along the span when a vertical
    /// seam and a horizontal seam cross near both midpoints so the capsules never overlap.
    static func bridgeAnchors(for seams: [SeamCandidate]) -> [String: CGPoint] {
        var anchors: [String: CGPoint] = [:]
        for seam in seams {
            anchors[seamIdentity(seam)] = seam.midpoint
        }
        for i in seams.indices {
            for j in seams.indices where j > i {
                let a = seams[i], b = seams[j]
                guard a.axis != b.axis else { continue }
                let vertical = a.axis == .horizontal ? a : b
                let horizontal = a.axis == .horizontal ? b : a
                let intersection = CGPoint(x: vertical.center, y: horizontal.center)
                let verticalOnSpan = intersection.y >= vertical.spanMin - 3 && intersection.y <= vertical.spanMax + 3
                let horizontalOnSpan = intersection.x >= horizontal.spanMin - 3 && intersection.x <= horizontal.spanMax + 3
                guard verticalOnSpan, horizontalOnSpan else { continue }
                let vKey = seamIdentity(vertical)
                let hKey = seamIdentity(horizontal)
                guard var vPoint = anchors[vKey], var hPoint = anchors[hKey] else { continue }
                let vDist = hypot(vPoint.x - intersection.x, vPoint.y - intersection.y)
                let hDist = hypot(hPoint.x - intersection.x, hPoint.y - intersection.y)
                guard vDist <= crossClearance || hDist <= crossClearance else { continue }
                if vDist <= crossClearance {
                    vPoint.y = offsetAlongSpan(current: vPoint.y, intersection: intersection.y, spanMin: vertical.spanMin, spanMax: vertical.spanMax)
                }
                if hDist <= crossClearance {
                    hPoint.x = offsetAlongSpan(current: hPoint.x, intersection: intersection.x, spanMin: horizontal.spanMin, spanMax: horizontal.spanMax)
                }
                anchors[vKey] = vPoint
                anchors[hKey] = hPoint
            }
        }
        return anchors
    }

    private static func offsetAlongSpan(current: CGFloat, intersection: CGFloat, spanMin: CGFloat, spanMax: CGFloat) -> CGFloat {
        let roomPos = spanMax - intersection
        let roomNeg = intersection - spanMin
        var direction: CGFloat = current >= intersection ? 1 : -1
        if abs(current - intersection) < 1 {
            direction = roomPos >= roomNeg ? 1 : -1
        }
        var target = intersection + direction * crossOffset
        let lo = spanMin + 36
        let hi = spanMax - 36
        if lo <= hi { target = min(hi, max(lo, target)) }
        if abs(target - intersection) < 40 {
            let other = intersection - direction * crossOffset
            if lo <= hi {
                let clamped = min(hi, max(lo, other))
                if abs(clamped - intersection) > abs(target - intersection) { target = clamped }
            }
        }
        return target.rounded()
    }


    // MARK: - Stage Manager (台前调度) & System Chrome Filtering

    /// Snapshot of one CGWindowList row used to decide whether a surface may
    /// participate in linked window-divider detection.
    struct SurfaceDescriptor: Equatable, Sendable {
        let id: CGWindowID
        let ownerName: String
        let bundleIdentifier: String?
        let windowName: String
        let layer: Int
        /// Quartz (top-left origin) bounds, exactly as reported by CGWindowList.
        let quartzFrame: CGRect
        let sharingState: Int
        let isOnscreen: Bool
    }

    static let stageManagerGestureOverlayName = "Gesture Blocking Overlay"

    static func stageManagerEnabled() -> Bool {
        (CFPreferencesCopyAppValue("GloballyEnabled" as CFString,
                                   "com.apple.WindowManager" as CFString) as? NSNumber)?.boolValue == true
    }

    private static let systemChromeBundleIDs: Set<String> = [
        "com.apple.windowmanager",
        "com.apple.dock",
        "com.apple.controlcenter",
        "com.apple.notificationcenterui",
        "com.apple.systemuiserver"
    ]

    private static let systemChromeOwnerNames: Set<String> = [
        "windowmanager", "dock", "程序坞",
        "control center", "控制中心",
        "notification center", "通知中心",
        "window server", "systemuiserver"
    ]

    /// WindowManager / Dock / Control Center / Notification Center and other
    /// system chrome never participate as tiles or occluders.
    static func isSystemChromeSurface(ownerName: String, bundleIdentifier: String?) -> Bool {
        if let bundle = bundleIdentifier?.lowercased(), systemChromeBundleIDs.contains(bundle) { return true }
        let name = ownerName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return systemChromeOwnerNames.contains(name)
    }

    static func isWindowManagerSurface(ownerName: String, bundleIdentifier: String?) -> Bool {
        if bundleIdentifier?.lowercased() == "com.apple.windowmanager" { return true }
        return ownerName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "windowmanager"
    }

    /// Stage Manager strip thumbnails are small scaled proxies (observed
    /// ~115–134 × 133–159 pt). Real tiled windows are far larger.
    static func isStageManagerThumbnailSized(_ frame: CGRect) -> Bool {
        guard frame.width.isFinite, frame.height.isFinite else { return false }
        return frame.width >= 40 && frame.height >= 40 && frame.width <= 280 && frame.height <= 320
    }

    private static func framesCoincide(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 3) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance &&
            abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
    }

    /// On this Mac every on-screen Stage Manager strip thumbnail (owned by the
    /// real app, layer 0) is covered by a WindowManager "Gesture Blocking
    /// Overlay" (layer 0, sharing state 0) with identical bounds. Off-screen
    /// overlays can be full-size and are ignored.
    static func stageManagerStripOverlayFrames(
        surfaces: [SurfaceDescriptor],
        stageManagerEnabled: Bool
    ) -> [CGRect] {
        guard stageManagerEnabled else { return [] }
        return surfaces.compactMap { surface in
            guard surface.isOnscreen, surface.layer == 0,
                  isWindowManagerSurface(ownerName: surface.ownerName, bundleIdentifier: surface.bundleIdentifier),
                  surface.sharingState == 0 || surface.windowName == stageManagerGestureOverlayName,
                  isStageManagerThumbnailSized(surface.quartzFrame) else { return nil }
            return surface.quartzFrame
        }
    }

    /// True when the surface must not participate in divider detection:
    /// non-zero layers, system chrome (including WindowManager strip proxies
    /// and app-icon windows), and app-owned Stage Manager strip thumbnails
    /// whose bounds coincide with an on-screen WindowManager gesture overlay.
    static func isExcludedFromDividerDetection(
        _ surface: SurfaceDescriptor,
        stageManagerOverlayFrames: [CGRect],
        stageManagerEnabled: Bool
    ) -> Bool {
        if surface.layer != 0 { return true }
        if isSystemChromeSurface(ownerName: surface.ownerName, bundleIdentifier: surface.bundleIdentifier) { return true }
        guard stageManagerEnabled, !stageManagerOverlayFrames.isEmpty,
              isStageManagerThumbnailSized(surface.quartzFrame) else { return false }
        return stageManagerOverlayFrames.contains { framesCoincide($0, surface.quartzFrame) }
    }
}

/// Exact snap identity. Foreign handles are accessed only on the serial AX
/// queue. Native windows are re-resolved by windowNumber on the main actor.
final class LinkedNativeTileIdentity: @unchecked Sendable {
    weak var window: NSWindow?
    init(_ window: NSWindow) { self.window = window }
}

struct LinkedTileRecord: @unchecked Sendable {
    let id: CGWindowID
    let pid: pid_t
    let identity: SpatialDockProcessIdentity
    let display: CGDirectDisplayID
    let space: UInt64
    let workArea: CGRect
    let minimum: CGSize
    let handle: AXUIElement?
    let nativeIdentity: LinkedNativeTileIdentity?
    var frame: CGRect

    var tile: LinkedWindowTiling.Tile { .init(id: id, frame: frame, minimum: minimum) }

    static func make(
        id: CGWindowID,
        app: NSRunningApplication,
        display: CGDirectDisplayID,
        displays: [SpatialDockDisplay],
        workArea: CGRect,
        frame: CGRect,
        minimum: CGSize,
        handle: AXUIElement?,
        nativeIdentity: LinkedNativeTileIdentity? = nil
    ) -> Self? {
        guard id != 0, let identity = SpatialDockProcessIdentity.read(app),
              let scope = SpatialDockSpaceScope.topology(displays: displays)?.first(where: { $0.display == display }),
              scope.isOrdinary, SpatialDockSpaceScope.spaces(for: [id]) == [scope.currentID],
              SpatialDockSpaceScope.workspaceWindowOrder(spaceID: scope.currentID)?.contains(id) == true,
              Self.visibleWindow(id: id, pid: app.processIdentifier) else { return nil }
        return Self(
            id: id,
            pid: app.processIdentifier,
            identity: identity,
            display: display,
            space: scope.currentID,
            workArea: workArea,
            minimum: minimum,
            handle: handle,
            nativeIdentity: nativeIdentity,
            frame: frame
        )
    }

    static func visibleWindow(id: CGWindowID, pid: pid_t) -> Bool {
        guard let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]] else { return false }
        return rows.contains { row in
            guard row[kCGWindowNumber as String] as? CGWindowID == id,
                  row[kCGWindowOwnerPID as String] as? pid_t == pid,
                  row[kCGWindowLayer as String] as? Int == 0,
                  row[kCGWindowIsOnscreen as String] as? Bool == true,
                  (row[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let dict = row[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: dict as CFDictionary) else { return false }
            return frame.width >= 64 && frame.height >= 48
        }
    }
}

private final class LinkedResizeEpoch: @unchecked Sendable {
    private let lock = NSLock()
    private var value: UInt64 = 0
    func advance() -> UInt64 { lock.lock(); defer { lock.unlock() }; value &+= 1; return value }
    func matches(_ token: UInt64) -> Bool { lock.lock(); defer { lock.unlock() }; return value == token }
}

/// Manages MorphGlass Liquid Glass bridge divider & bidirectional linked resizing
/// for both FinderX-snapped windows and auto-detected adjacent tiled windows.
/// Strictly preserves self-process AX safety: FinderX's own windows ALWAYS use
/// @MainActor native NSWindow.setFrame, never background AX.
@MainActor
final class LinkedWindowResizeController {
    private struct Drag {
        let token: UInt64
        var geometry: LinkedWindowTiling.Session
        let records: [CGWindowID: LinkedTileRecord]
        let displays: [SpatialDockDisplay]
        let primaryTop: CGFloat
        var expected: [CGWindowID: CGRect]
        var lastDivider: CGFloat
        var blockedDivider: CGFloat?
        let startPoint: CGPoint
        var latestPoint: CGPoint
        var didDrag = false
    }

    private struct BridgeDrag {
        let token: UInt64
        var session: LinkedWindowTiling.Session
        var records: [CGWindowID: LinkedTileRecord]
        let displays: [SpatialDockDisplay]
        let primaryTop: CGFloat
        var currentFrames: [CGWindowID: CGRect]
        let startPoint: CGPoint
        let startCenter: CGFloat
        var targetCenter: CGFloat
        var snapState = LinkedWindowTiling.SnapState()
        var isClamped = false
        var handlesReady = false
    }

    private struct DetectedSeamContext {
        let key: String
        let display: CGDirectDisplayID
        let space: UInt64
        let workArea: CGRect
        let displays: [SpatialDockDisplay]
        let primaryTop: CGFloat
        let candidate: LinkedWindowTiling.SeamCandidate
        let pids: [CGWindowID: pid_t]
        /// Offset of the bridge anchor along the seam span, away from a 2×2 crossing.
        let anchorOffset: CGFloat

        func bridgeMidpoint(at center: CGFloat) -> CGPoint {
            var point = candidate.session.midpoint(at: center)
            if candidate.axis == .horizontal { point.y += anchorOffset }
            else { point.x += anchorOffset }
            return point
        }
    }

    private var records: [CGWindowID: LinkedTileRecord] = [:]
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var notificationObservers: [NSObjectProtocol] = []

    private struct GroupDrag {
        let groupKey: String
        let token: UInt64
        let startPoint: CGPoint
        let initialFrames: [CGWindowID: CGRect]
        var currentFrames: [CGWindowID: CGRect]
        var records: [CGWindowID: LinkedTileRecord]
        let workArea: CGRect
        let displays: [SpatialDockDisplay]
        let primaryTop: CGFloat
        var latestDelta: CGPoint = .zero
        var handlesReady = false
        let initialSeamMidpoints: [String: CGPoint]
    }

    private var drag: Drag?
    private var bridgeDrag: BridgeDrag?
    private var isBridgeDragging = false
    private var groupDrag: GroupDrag?
    private var isGroupDragging = false
    private var pending = false, pendingFinal = false, updating = false, scheduled = false
    private var bridgePending = false, bridgePendingFinal = false, bridgeUpdating = false
    private var groupDragPending = false, groupDragPendingFinal = false, groupDragUpdating = false
    private var lastGroupDragEndedAt: TimeInterval = 0
    private var lastGroupDragReconcileKey: String?
    private var lastUpdate: TimeInterval = 0
    private var lastProximityCheck: TimeInterval = 0
    private let trackingQueue = DispatchQueue(label: "com.finderx.linked-shell-tracking", qos: .userInteractive)
    private var trackingQueryInFlight = false

    private struct ActiveShellGroup {
        let key: String
        let display: CGDirectDisplayID
        let displayFrame: CGRect
        let space: UInt64
        let workArea: CGRect
        let displays: [SpatialDockDisplay]
        let primaryTop: CGFloat
        let windowIDs: [CGWindowID]
        let pids: [CGWindowID: pid_t]
        var backmostWindowNumber: Int?
        var frames: [CGWindowID: CGRect]
        let gap: CGFloat
    }

    private var activeSeams: [String: DetectedSeamContext] = [:]
    private var dividerPanels: [String: LinkedWindowDividerPanel] = [:]
    private var shellPanels: [String: LinkedWindowSplitShellPanel] = [:]
    private var tabPanels: [String: LinkedWindowSplitTabPanel] = [:]
    private var rimDragPanels: [String: LinkedWindowSplitRimDragPanel] = [:]
    private var activeShellGroups: [String: ActiveShellGroup] = [:]
    private var liveTrackingTimer: DispatchSourceTimer?
    private var liveTrackingSettleWorkItem: DispatchWorkItem?
    private var liveTrackingActive = false
    private var tabLocalKeyMonitor: Any?
    private var tabGlobalKeyMonitor: Any?
    private var layoutPresetTask: Task<Void, Never>?
    private var draggingSeamKey: String?
    private var detectWorkItem: DispatchWorkItem?
    private var equalizeTask: Task<Void, Never>?

    private struct DragSnapRuntime {
        let token: UInt64
        var session: LinkedWindowDragSnapEngine.Session
        let display: CGDirectDisplayID
        let displayFrame: CGRect
        let workArea: CGRect
        let displays: [SpatialDockDisplay]
        let primaryTop: CGFloat
        let space: UInt64
        let candidates: [LinkedWindowDragSnapEngine.CandidateWindow]
        let existingGroups: [LinkedWindowDragSnapEngine.ExistingGroup]
        let pids: [CGWindowID: pid_t]
        var latestDraggedFrame: CGRect
    }

    private var dragSnapPreviewPanel: LinkedWindowDragSnapPreviewPanel?
    private var dragSnapRuntime: DragSnapRuntime?
    private var dragSnapTimer: DispatchSourceTimer?
    private var dragSnapQueryInFlight = false
    private var dragSnapProbeInFlight = false
    private var dragSnapCommitTask: Task<Void, Never>?

    private var activePanel: LinkedWindowDividerPanel? {
        guard let key = draggingSeamKey else { return nil }
        return dividerPanels[key]
    }

    private func panel(for key: String) -> LinkedWindowDividerPanel {
        if let existing = dividerPanels[key] { return existing }
        let panel = LinkedWindowDividerPanel()
        panel.seamKey = key
        panel.onDragBegan = { [weak self, weak panel] point in
            guard let key = panel?.seamKey else { return }
            self?.beginBridgeDrag(key: key, at: point)
        }
        panel.onDragMoved = { [weak self] point, flags in self?.moveBridgeDrag(to: point, modifiers: flags) }
        panel.onDragEnded = { [weak self] point, flags in self?.endBridgeDrag(at: point, modifiers: flags) }
        panel.onDoubleClick = { [weak self, weak panel] in
            guard let key = panel?.seamKey else { return }
            self?.performBridgeDoubleClick(key: key)
        }
        dividerPanels[key] = panel
        return panel
    }

    private func hideAllDividers() {
        stopDragSnap(fadeOutPreview: false)
        for panel in dividerPanels.values {
            panel.setSiblingFaded(false)
            panel.hideDivider()
        }
        dividerPanels.removeAll()
        hideAllShells()
        activeSeams.removeAll()
        draggingSeamKey = nil
    }

    private func dividerWindowNumbers() -> Set<Int> {
        Set(dividerPanels.values.map(\.windowNumber))
    }

    private func dividerWindowIDs() -> Set<CGWindowID> {
        Set(dividerPanels.values.compactMap { SpatialDockPolicy.windowID(for: $0.windowNumber) })
    }

    private func shellWindowIDs() -> Set<CGWindowID> {
        Set(shellPanels.values.compactMap { SpatialDockPolicy.windowID(for: $0.windowNumber) })
    }

    private func tabWindowIDs() -> Set<CGWindowID> {
        var ids = Set(tabPanels.values.compactMap { SpatialDockPolicy.windowID(for: $0.windowNumber) })
        ids.formUnion(rimDragPanels.values.compactMap { SpatialDockPolicy.windowID(for: $0.windowNumber) })
        return ids
    }

    private func tabWindowNumbers() -> Set<Int> {
        var nums = Set(tabPanels.values.map(\.windowNumber).filter { $0 > 0 })
        nums.formUnion(rimDragPanels.values.map(\.windowNumber).filter { $0 > 0 })
        return nums
    }

    private func previewWindowIDs() -> Set<CGWindowID> {
        guard let panel = dragSnapPreviewPanel,
              let wid = SpatialDockPolicy.windowID(for: panel.windowNumber) else { return [] }
        return [wid]
    }

    private func hideAllShells() {
        stopLiveShellTracking()
        removeTabKeyMonitors()
        for panel in shellPanels.values {
            panel.hideShell()
        }
        shellPanels.removeAll()
        for tab in tabPanels.values {
            tab.hideTab()
        }
        tabPanels.removeAll()
        for rim in rimDragPanels.values {
            rim.hideRim()
        }
        rimDragPanels.removeAll()
        activeShellGroups.removeAll()
    }

    private func collapseAllExpandedTabs() {
        for tab in tabPanels.values where tab.isExpanded {
            tab.setExpanded(false, animated: true)
        }
        removeTabKeyMonitors()
    }

    private func updateTabKeyMonitors() {
        let anyExpanded = tabPanels.values.contains(where: \.isExpanded)
        if anyExpanded {
            installTabKeyMonitorsIfNeeded()
        } else {
            removeTabKeyMonitors()
        }
    }

    private func installTabKeyMonitorsIfNeeded() {
        if tabLocalKeyMonitor == nil {
            tabLocalKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                if event.keyCode == 53 { // Escape
                    Task { @MainActor [weak self] in self?.collapseAllExpandedTabs() }
                    return nil
                }
                return event
            }
        }
        if tabGlobalKeyMonitor == nil {
            tabGlobalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                if event.keyCode == 53 { // Escape
                    Task { @MainActor [weak self] in self?.collapseAllExpandedTabs() }
                }
            }
        }
    }

    private func removeTabKeyMonitors() {
        if let m = tabLocalKeyMonitor { NSEvent.removeMonitor(m); tabLocalKeyMonitor = nil }
        if let m = tabGlobalKeyMonitor { NSEvent.removeMonitor(m); tabGlobalKeyMonitor = nil }
    }

    /// Places one glass tray behind each connected split group and anchors its interactive top tab.
    /// Stage Manager thumbnails never reach this list: they are already excluded from seam detection.
    private func syncSplitShells(from seams: [String: DetectedSeamContext]) {
        let inputs = seams.values.map { ctx in
            LinkedWindowSplitShellGrouping.Seam(
                display: ctx.display,
                tiles: Dictionary(uniqueKeysWithValues: ctx.candidate.tiles.map { ($0.id, $0.frame) })
            )
        }
        let groups = LinkedWindowSplitShellGrouping.groups(from: inputs)
        let nextKeys = Set(groups.map(\.key))
        for key in Set(shellPanels.keys).subtracting(nextKeys) {
            shellPanels[key]?.hideShell()
            shellPanels.removeValue(forKey: key)
        }
        for key in Set(tabPanels.keys).subtracting(nextKeys) {
            tabPanels[key]?.hideTab()
            tabPanels.removeValue(forKey: key)
        }
        for key in Set(rimDragPanels.keys).subtracting(nextKeys) {
            rimDragPanels[key]?.hideRim()
            rimDragPanels.removeValue(forKey: key)
        }
        activeShellGroups = activeShellGroups.filter { nextKeys.contains($0.key) }
        guard !groups.isEmpty else {
            stopLiveShellTracking()
            updateTabKeyMonitors()
            return
        }

        let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        for group in groups {
            let ids = Set(group.windowIDs)
            var backmost: Int?
            for row in rows {
                guard let id = row[kCGWindowNumber as String] as? CGWindowID, ids.contains(id) else { continue }
                backmost = Int(id)
            }

            let matchingSeams = seams.values.filter { ctx in
                ctx.candidate.tiles.contains(where: { ids.contains($0.id) })
            }
            guard let ref = matchingSeams.first else { continue }
            var groupFrames: [CGWindowID: CGRect] = [:]
            var groupPids: [CGWindowID: pid_t] = [:]
            for ctx in matchingSeams {
                for tile in ctx.candidate.tiles where ids.contains(tile.id) {
                    groupFrames[tile.id] = tile.frame
                    if let pid = ctx.pids[tile.id] {
                        groupPids[tile.id] = pid
                    }
                }
            }
            let preferredGap = max(10, min(14, ref.candidate.gap >= 8 ? ref.candidate.gap : LinkedWindowSplitShellMetrics.defaultPresetGap))
            let displayFrame = NSScreen.screens.first(where: {
                ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == ref.display
            })?.frame ?? ref.workArea

            let previousGroupFrames = activeShellGroups[group.key]?.frames
            activeShellGroups[group.key] = ActiveShellGroup(
                key: group.key,
                display: ref.display,
                displayFrame: displayFrame,
                space: ref.space,
                workArea: ref.workArea,
                displays: ref.displays,
                primaryTop: ref.primaryTop,
                windowIDs: group.windowIDs,
                pids: groupPids,
                backmostWindowNumber: backmost,
                frames: groupFrames,
                gap: preferredGap
            )

            let orderedFrames = group.windowIDs.compactMap { groupFrames[$0] }
            let existingPanel = shellPanels[group.key]
            let isPostGroupDragReconcile: Bool
            if group.key == lastGroupDragReconcileKey,
               ProcessInfo.processInfo.systemUptime - lastGroupDragEndedAt < 1.0,
               let existingPanel, existingPanel.isVisible {
                lastGroupDragReconcileKey = nil
                isPostGroupDragReconcile = previousGroupFrames.map { !Self.frameMapsNear($0, groupFrames) } ?? false
            } else {
                isPostGroupDragReconcile = false
            }

            let panel = existingPanel ?? LinkedWindowSplitShellPanel()
            shellPanels[group.key] = panel
            let tabAnchor: LinkedWindowSplitShellShape.TopTabAnchor
            if isPostGroupDragReconcile,
               let smoothAnchor = panel.updateLive(
                   frames: orderedFrames,
                   behindWindowNumber: backmost,
                   displayFrame: displayFrame,
                   workArea: ref.workArea,
                   animated: true
               ) {
                tabAnchor = smoothAnchor
            } else {
                tabAnchor = panel.show(
                    group: group,
                    behindWindowNumber: backmost,
                    displayFrame: displayFrame,
                    workArea: ref.workArea
                )
            }

            let rim = rimDragPanels[group.key] ?? makeRimDragPanel(for: group.key)
            rimDragPanels[group.key] = rim
            rim.update(frames: orderedFrames, workArea: ref.workArea, animated: isPostGroupDragReconcile)

            let tab = tabPanels[group.key] ?? makeTabPanel(for: group.key)
            tabPanels[group.key] = tab
            if isPostGroupDragReconcile && tab.isVisible {
                tab.updateAnchor(tabAnchor: tabAnchor, workArea: ref.workArea, animated: true)
            } else {
                tab.show(
                    tabAnchor: tabAnchor,
                    workArea: ref.workArea,
                    windowCount: group.windowIDs.count,
                    activePreset: LinkedWindowSplitLayoutPreset.inferredPreset(for: orderedFrames)
                )
            }
            // Ensure center tab stays ordered above the rim drag strip so ear clicks always win.
            if tab.isVisible && rim.isVisible {
                tab.order(.above, relativeTo: rim.windowNumber)
            }
        }
        updateTabKeyMonitors()
    }

    private func makeTabPanel(for groupKey: String) -> LinkedWindowSplitTabPanel {
        let tab = LinkedWindowSplitTabPanel()
        tab.groupKey = groupKey
        tab.onExpandedChanged = { [weak self] _ in
            self?.updateTabKeyMonitors()
        }
        tab.onSelectPreset = { [weak self] preset in
            self?.applyLayoutPreset(preset, forGroupKey: groupKey)
        }
        tab.onGroupDragBegan = { [weak self] start in
            self?.beginGroupDrag(groupKey: groupKey, at: start)
        }
        tab.onGroupDragChanged = { [weak self] point in
            self?.moveGroupDrag(to: point)
        }
        tab.onGroupDragEnded = { [weak self] point in
            self?.endGroupDrag(at: point)
        }
        return tab
    }

    private func makeRimDragPanel(for groupKey: String) -> LinkedWindowSplitRimDragPanel {
        let rim = LinkedWindowSplitRimDragPanel()
        rim.groupKey = groupKey
        rim.onGroupDragBegan = { [weak self] start in
            self?.beginGroupDrag(groupKey: groupKey, at: start)
        }
        rim.onGroupDragChanged = { [weak self] point in
            self?.moveGroupDrag(to: point)
        }
        rim.onGroupDragEnded = { [weak self] point in
            self?.endGroupDrag(at: point)
        }
        return rim
    }

    // MARK: - 60Hz Live Shell Tracking

    private func startLiveShellTracking() {
        guard !activeShellGroups.isEmpty else { return }
        liveTrackingSettleWorkItem?.cancel()
        liveTrackingSettleWorkItem = nil
        liveTrackingActive = true
        for panel in shellPanels.values {
            panel.setLiveInteracting(true)
        }
        guard liveTrackingTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: .milliseconds(16), leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                self?.tickLiveShellTracking()
            }
        }
        liveTrackingTimer = timer
        timer.resume()
    }

    private func scheduleStopLiveShellTracking(after delay: TimeInterval = 0.22) {
        liveTrackingSettleWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.stopLiveShellTracking()
        }
        liveTrackingSettleWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func stopLiveShellTracking() {
        liveTrackingActive = false
        liveTrackingSettleWorkItem?.cancel()
        liveTrackingSettleWorkItem = nil
        liveTrackingTimer?.cancel()
        liveTrackingTimer = nil
        for panel in shellPanels.values {
            panel.setLiveInteracting(false)
        }
    }

    private func tickLiveShellTracking() {
        guard !activeShellGroups.isEmpty else {
            stopLiveShellTracking()
            return
        }
        guard !isGroupDragging, !isBridgeDragging, !trackingQueryInFlight else { return }
        let allIDs = Array(Set(activeShellGroups.values.flatMap(\.windowIDs)))
        guard !allIDs.isEmpty else { return }

        // Run WindowServer CGWindowList IPC off the main thread (at most 1 in-flight query).
        trackingQueryInFlight = true
        trackingQueue.async { [weak self] in
            var rawIDs = allIDs.map { UnsafeRawPointer(bitPattern: UInt($0)) }
            let array = CFArrayCreate(kCFAllocatorDefault, &rawIDs, rawIDs.count, nil)
            var quartzByID: [CGWindowID: CGRect] = [:]
            if let array,
               let rows = CGWindowListCreateDescriptionFromArray(array) as? [[String: Any]] {
                for row in rows {
                    guard let id = row[kCGWindowNumber as String] as? CGWindowID,
                          let dict = row[kCGWindowBounds as String] as? [String: Any],
                          let rect = CGRect(dictionaryRepresentation: dict as CFDictionary),
                          (row[kCGWindowAlpha as String] as? Double ?? 1) > 0.01 else { continue }
                    quartzByID[id] = rect
                }
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.trackingQueryInFlight = false
                guard self.liveTrackingActive, !self.isGroupDragging, !self.isBridgeDragging else { return }
                self.applyLiveTrackedQuartzFrames(quartzByID)
            }
        }
    }

    private func applyLiveTrackedQuartzFrames(_ quartzByID: [CGWindowID: CGRect]) {
        for (key, var group) in activeShellGroups {
            var liveFrames: [CGWindowID: CGRect] = [:]
            var allPresent = true
            for id in group.windowIDs {
                guard let q = quartzByID[id] else { allPresent = false; break }
                liveFrames[id] = CGRect(x: q.minX, y: group.primaryTop - q.maxY, width: q.width, height: q.height)
            }
            guard allPresent else {
                shellPanels[key]?.fadeOutAndHide()
                tabPanels[key]?.hideTab()
                rimDragPanels[key]?.hideRim()
                continue
            }
            if Self.frameMapsNear(liveFrames, group.frames) {
                continue
            }
            switch LinkedWindowSplitShellGrouping.liveEvaluation(frames: liveFrames) {
            case .attached:
                group.frames = liveFrames
                activeShellGroups[key] = group
                let orderedFrames = group.windowIDs.compactMap { liveFrames[$0] }
                if let tabAnchor = shellPanels[key]?.updateLive(
                    frames: orderedFrames,
                    behindWindowNumber: group.backmostWindowNumber,
                    displayFrame: group.displayFrame,
                    workArea: group.workArea,
                    animated: false
                ) {
                    rimDragPanels[key]?.update(
                        frames: orderedFrames,
                        workArea: group.workArea,
                        animated: false
                    )
                    tabPanels[key]?.updateAnchor(
                        tabAnchor: tabAnchor,
                        workArea: group.workArea,
                        animated: false
                    )
                }
            case .detached:
                shellPanels[key]?.fadeOutAndHide()
                tabPanels[key]?.hideTab()
                rimDragPanels[key]?.hideRim()
            }
        }
    }

    private static func frameMapsNear(_ a: [CGWindowID: CGRect], _ b: [CGWindowID: CGRect]) -> Bool {
        guard a.count == b.count else { return false }
        for (id, ra) in a {
            guard let rb = b[id],
                  abs(ra.minX - rb.minX) < 0.5,
                  abs(ra.minY - rb.minY) < 0.5,
                  abs(ra.width - rb.width) < 0.5,
                  abs(ra.height - rb.height) < 0.5 else { return false }
        }
        return true
    }

    /// Immediately updates any active shell & top tab whose windows appear in `updatedFrames`
    /// (called during linked seam drags, equalize animations, and preset transitions).
    private func updateActiveShellsLive(updatedFrames: [CGWindowID: CGRect], animated: Bool = false) {
        guard !updatedFrames.isEmpty, !activeShellGroups.isEmpty else { return }
        for (key, var group) in activeShellGroups {
            var changed = false
            for (id, frame) in updatedFrames where group.frames[id] != nil {
                group.frames[id] = frame
                changed = true
            }
            guard changed else { continue }
            activeShellGroups[key] = group
            let orderedFrames = group.windowIDs.compactMap { group.frames[$0] }
            guard !orderedFrames.isEmpty else { continue }
            if let tabAnchor = shellPanels[key]?.updateLive(
                frames: orderedFrames,
                behindWindowNumber: group.backmostWindowNumber,
                displayFrame: group.displayFrame,
                workArea: group.workArea,
                animated: animated
            ) {
                rimDragPanels[key]?.update(
                    frames: orderedFrames,
                    workArea: group.workArea,
                    animated: animated
                )
                tabPanels[key]?.updateAnchor(
                    tabAnchor: tabAnchor,
                    workArea: group.workArea,
                    animated: animated
                )
            }
        }
    }

    // MARK: - Interactive Top Tab Layout Switcher

    private func applyLayoutPreset(_ preset: LinkedWindowSplitLayoutPreset, forGroupKey groupKey: String) {
        guard let group = activeShellGroups[groupKey], !isBridgeDragging else { return }
        equalizeTask?.cancel()
        equalizeTask = nil
        layoutPresetTask?.cancel()
        collapseAllExpandedTabs()
        stopLiveShellTracking()

        let token = epoch.advance()
        isBridgeDragging = true
        let ownPID = getpid()

        var preResolved: [CGWindowID: LinkedTileRecord] = [:]
        for id in group.windowIDs {
            if let existing = records[id], existing.space == group.space, existing.display == group.display {
                var updated = existing
                if let f = group.frames[id] { updated.frame = f }
                preResolved[id] = updated
            } else if group.pids[id] == ownPID,
                      let ownWin = NSApp.windows.first(where: { !($0 is NSPanel) && SpatialDockPolicy.windowID(for: $0.windowNumber) == id }),
                      let rec = LinkedTileRecord.make(
                          id: id, app: NSRunningApplication.current,
                          display: group.display, displays: group.displays,
                          workArea: group.workArea, frame: group.frames[id] ?? ownWin.frame,
                          minimum: LinkedWindowTiling.nativeMinimumSize(for: ownWin),
                          handle: nil, nativeIdentity: LinkedNativeTileIdentity(ownWin)
                      ) {
                preResolved[id] = rec
            }
        }

        layoutPresetTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.isBridgeDragging = false
                self.layoutPresetTask = nil
                self.scheduleDetection(delay: 0.08)
            }

            var resolved = preResolved
            let missing = group.windowIDs.filter { resolved[$0] == nil }
            if !missing.isEmpty {
                let extra: [CGWindowID: (AXUIElement, CGSize)] = await withCheckedContinuation { cont in
                    self.queue.async {
                        var map: [CGWindowID: (AXUIElement, CGSize)] = [:]
                        for id in missing {
                            guard self.epoch.matches(token), let pid = group.pids[id], pid != getpid() else { continue }
                            if let handle = Self.findAXWindow(id: id, pid: pid) {
                                map[id] = (handle, Self.axMinimum(handle))
                            }
                        }
                        cont.resume(returning: map)
                    }
                }
                guard self.epoch.matches(token) else { return }
                for (id, (handle, minSize)) in extra {
                    guard let pid = group.pids[id],
                          let app = NSRunningApplication(processIdentifier: pid),
                          let frame = group.frames[id],
                          let rec = LinkedTileRecord.make(
                              id: id, app: app, display: group.display, displays: group.displays,
                              workArea: group.workArea, frame: frame, minimum: minSize, handle: handle
                          ) else { continue }
                    resolved[id] = rec
                    self.records[id] = rec
                }
            }

            let minimums = Dictionary(uniqueKeysWithValues: resolved.map { ($0.key, $0.value.minimum) })
            let startFrames = group.frames
            let finalTargets = preset.targetFrames(
                for: group.windowIDs,
                currentFrames: startFrames,
                workArea: group.workArea,
                gap: group.gap,
                minimums: minimums
            )
            guard !finalTargets.isEmpty else { return }

            // Kick off a silky 200ms GPU CoreAnimation morph on the glass shell & top tab immediately,
            // while writing every external window's final target frame ONCE concurrently in parallel.
            self.updateActiveShellsLive(updatedFrames: finalTargets, animated: true)

            var landedFrames = finalTargets
            let gate = self.epoch
            let displays = group.displays
            let primaryTop = group.primaryTop
            let ownPID = getpid()

            // Native own-process windows animate directly on MainActor.
            for id in group.windowIDs {
                guard let rec = resolved[id], let target = finalTargets[id],
                      rec.handle == nil || rec.pid == ownPID else { continue }
                if Self.validScope(rec, displays: displays), let window = self.native(rec) {
                    window.setFrame(target, display: true, animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
                    landedFrames[id] = window.frame
                }
            }

            // External windows commit concurrently in parallel (one single AX write per window).
            let externalPairs: [(CGWindowID, LinkedTileRecord, CGRect)] = group.windowIDs.compactMap { id in
                guard let rec = resolved[id], let target = finalTargets[id],
                      rec.handle != nil, rec.pid != ownPID else { return nil }
                return (id, rec, target)
            }

            if !externalPairs.isEmpty {
                let results: [(CGWindowID, CGRect?)] = await withTaskGroup(of: (CGWindowID, CGRect?).self) { taskGroup in
                    for (id, rec, target) in externalPairs {
                        taskGroup.addTask {
                            let actual = await Self.writeExternalLayoutFrameConcurrently(
                                rec,
                                target: target,
                                token: token,
                                gate: gate,
                                displays: displays,
                                primaryTop: primaryTop
                            )
                            return (id, actual)
                        }
                    }
                    var collected: [(CGWindowID, CGRect?)] = []
                    for await pair in taskGroup {
                        collected.append(pair)
                    }
                    return collected
                }
                guard self.epoch.matches(token) else { return }
                for (id, actual) in results {
                    if let actual {
                        landedFrames[id] = actual
                    }
                }
            }

            for (id, frame) in landedFrames {
                self.records[id]?.frame = frame
            }
            if !Self.frameMapsNear(landedFrames, finalTargets) {
                self.updateActiveShellsLive(updatedFrames: landedFrames, animated: true)
            }
        }
    }

    private nonisolated static func writeExternalLayoutFrameConcurrently(
        _ record: LinkedTileRecord,
        target: CGRect,
        token: UInt64,
        gate: LinkedResizeEpoch,
        displays: [SpatialDockDisplay],
        primaryTop: CGFloat
    ) async -> CGRect? {
        guard gate.matches(token) else { return nil }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInteractive).async {
                guard gate.matches(token), Self.validScope(record, displays: displays),
                      let handle = record.handle, Self.validAX(handle, record: record) else {
                    continuation.resume(returning: nil); return
                }
                var point = CGPoint(x: round(target.origin.x), y: round(primaryTop - target.maxY))
                var size = CGSize(width: round(target.width), height: round(target.height))
                guard let posVal = AXValueCreate(.cgPoint, &point),
                      let sizeVal = AXValueCreate(.cgSize, &size) else {
                    continuation.resume(returning: nil); return
                }
                AXUIElementSetMessagingTimeout(handle, 0.12)
                _ = AXUIElementSetAttributeValue(handle, kAXPositionAttribute as CFString, posVal)
                _ = AXUIElementSetAttributeValue(handle, kAXSizeAttribute as CFString, sizeVal)
                let after = Self.axFrame(handle, top: primaryTop)
                // Only send a second position correction if size clamping shifted the origin.
                if let after, abs(after.minX - target.minX) > 2 || abs(after.maxY - target.maxY) > 2 {
                    _ = AXUIElementSetAttributeValue(handle, kAXPositionAttribute as CFString, posVal)
                    continuation.resume(returning: Self.axFrame(handle, top: primaryTop))
                } else {
                    continuation.resume(returning: after)
                }
            }
        }
    }

    // MARK: - Top Tab Group Drag (Move Entire Linked Window Group Together)

    private func beginGroupDrag(groupKey: String, at startPoint: CGPoint) {
        guard let group = activeShellGroups[groupKey], !isBridgeDragging, !isGroupDragging else { return }
        stopDragSnap(fadeOutPreview: false)
        dragSnapCommitTask?.cancel()
        dragSnapCommitTask = nil
        lastGroupDragReconcileKey = nil
        equalizeTask?.cancel()
        equalizeTask = nil
        layoutPresetTask?.cancel()
        layoutPresetTask = nil
        detectWorkItem?.cancel()
        detectWorkItem = nil
        stopLiveShellTracking()
        collapseAllExpandedTabs()

        let token = epoch.advance()
        isGroupDragging = true
        groupDragPending = false
        groupDragPendingFinal = false
        groupDragUpdating = false

        let ownPID = getpid()
        var preResolved: [CGWindowID: LinkedTileRecord] = [:]
        for id in group.windowIDs {
            if let existing = records[id], existing.space == group.space, existing.display == group.display {
                var updated = existing
                if let f = group.frames[id] { updated.frame = f }
                preResolved[id] = updated
            } else if group.pids[id] == ownPID,
                      let ownWin = NSApp.windows.first(where: { !($0 is NSPanel) && SpatialDockPolicy.windowID(for: $0.windowNumber) == id }),
                      let rec = LinkedTileRecord.make(
                          id: id, app: NSRunningApplication.current,
                          display: group.display, displays: group.displays,
                          workArea: group.workArea, frame: group.frames[id] ?? ownWin.frame,
                          minimum: LinkedWindowTiling.nativeMinimumSize(for: ownWin),
                          handle: nil, nativeIdentity: LinkedNativeTileIdentity(ownWin)
                      ) {
                preResolved[id] = rec
            }
        }

        let groupIDSet = Set(group.windowIDs)
        var initialMids: [String: CGPoint] = [:]
        for (seamKey, ctx) in activeSeams {
            if ctx.candidate.tiles.contains(where: { groupIDSet.contains($0.id) }) {
                initialMids[seamKey] = ctx.bridgeMidpoint(at: ctx.candidate.session.seam)
            }
        }

        let missing = group.windowIDs.filter { preResolved[$0] == nil }
        groupDrag = GroupDrag(
            groupKey: groupKey,
            token: token,
            startPoint: startPoint,
            initialFrames: group.frames,
            currentFrames: group.frames,
            records: preResolved,
            workArea: group.workArea,
            displays: group.displays,
            primaryTop: group.primaryTop,
            latestDelta: .zero,
            handlesReady: missing.isEmpty,
            initialSeamMidpoints: initialMids
        )

        shellPanels[groupKey]?.setLiveInteracting(true)

        if !missing.isEmpty {
            let pids = group.pids
            let display = group.display
            let displays = group.displays
            let workArea = group.workArea
            let initialFrames = group.frames
            let gate = self.epoch
            queue.async { [weak self] in
                var resolvedHandles: [CGWindowID: (AXUIElement, CGSize)] = [:]
                for id in missing {
                    guard gate.matches(token), let pid = pids[id], pid != getpid() else { continue }
                    if let handle = Self.findAXWindow(id: id, pid: pid) {
                        resolvedHandles[id] = (handle, Self.axMinimum(handle))
                    }
                }
                Task { @MainActor [weak self] in
                    guard let self, var gDrag = self.groupDrag, gDrag.token == token else { return }
                    for (id, (handle, minSize)) in resolvedHandles {
                        guard let pid = pids[id],
                              let app = NSRunningApplication(processIdentifier: pid),
                              let frame = initialFrames[id],
                              let rec = LinkedTileRecord.make(
                                  id: id, app: app, display: display, displays: displays,
                                  workArea: workArea, frame: frame, minimum: minSize, handle: handle
                              ) else { continue }
                        gDrag.records[id] = rec
                        self.records[id] = rec
                    }
                    gDrag.handlesReady = true
                    self.groupDrag = gDrag
                    if self.groupDragPending {
                        self.launchGroupDragWrite()
                    }
                }
            }
        }
    }

    private func moveGroupDrag(to point: CGPoint) {
        guard var gDrag = groupDrag else { return }
        let rawDelta = CGPoint(x: point.x - gDrag.startPoint.x, y: point.y - gDrag.startPoint.y)
        let delta = LinkedWindowSplitTabDragMath.clampedTranslation(
            rawDelta: rawDelta,
            groupFrames: gDrag.initialFrames,
            workArea: gDrag.workArea
        )
        gDrag.latestDelta = delta
        let translated = LinkedWindowSplitTabDragMath.translatedFrames(gDrag.initialFrames, by: delta)
        gDrag.currentFrames = translated
        groupDrag = gDrag

        // Zero-lag visual update on MainActor: shell, top tab, and all dividers move immediately.
        updateActiveShellsLive(updatedFrames: translated, animated: false)
        for (seamKey, initialMid) in gDrag.initialSeamMidpoints {
            let shiftedMid = CGPoint(x: initialMid.x + delta.x, y: initialMid.y + delta.y)
            dividerPanels[seamKey]?.updateMidpoint(shiftedMid)
        }

        requestGroupDragWrite(final: false)
    }

    private func endGroupDrag(at point: CGPoint) {
        moveGroupDrag(to: point)
        requestGroupDragWrite(final: true)
    }

    private func requestGroupDragWrite(final: Bool) {
        guard let gDrag = groupDrag else { return }
        groupDragPending = true
        groupDragPendingFinal = groupDragPendingFinal || final
        guard gDrag.handlesReady, !groupDragUpdating else { return }
        launchGroupDragWrite()
    }

    private func launchGroupDragWrite() {
        guard !groupDragUpdating, groupDragPending, groupDrag != nil else { return }
        let isFinal = groupDragPendingFinal
        groupDragPending = false
        groupDragPendingFinal = false
        groupDragUpdating = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performGroupDragWrite(final: isFinal)
            self.groupDragUpdating = false
            if self.groupDragPending {
                self.launchGroupDragWrite()
            } else if isFinal {
                self.finishGroupDrag()
            }
        }
    }

    private func performGroupDragWrite(final: Bool) async {
        guard let gDrag = groupDrag else { return }
        let token = gDrag.token
        let targets = LinkedWindowSplitTabDragMath.translatedFrames(gDrag.initialFrames, by: gDrag.latestDelta)
        let ownPID = getpid()
        let gate = self.epoch
        let primaryTop = gDrag.primaryTop

        // Own-process windows translate natively on MainActor without touching size.
        for (id, target) in targets {
            guard let rec = gDrag.records[id], rec.handle == nil || rec.pid == ownPID else { continue }
            if let window = native(rec) {
                window.setFrameOrigin(target.origin)
            }
        }

        // External windows translate in parallel with kAXPositionAttribute ONLY (never touch kAXSizeAttribute).
        let externalPairs: [(CGWindowID, LinkedTileRecord, CGRect)] = targets.compactMap { id, target in
            guard let rec = gDrag.records[id], rec.handle != nil, rec.pid != ownPID else { return nil }
            return (id, rec, target)
        }
        if !externalPairs.isEmpty {
            await withTaskGroup(of: Void.self) { taskGroup in
                for (_, rec, target) in externalPairs {
                    taskGroup.addTask {
                        await Self.writeExternalPositionOnly(
                            rec,
                            target: target,
                            token: token,
                            gate: gate,
                            primaryTop: primaryTop,
                            final: final
                        )
                    }
                }
            }
        }
    }

    private nonisolated static func writeExternalPositionOnly(
        _ record: LinkedTileRecord,
        target: CGRect,
        token: UInt64,
        gate: LinkedResizeEpoch,
        primaryTop: CGFloat,
        final: Bool
    ) async {
        guard gate.matches(token), record.handle != nil else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .userInteractive).async {
                guard gate.matches(token), let handle = record.handle else { continuation.resume(); return }
                var point = CGPoint(x: round(target.origin.x), y: round(primaryTop - target.maxY))
                if let posVal = AXValueCreate(.cgPoint, &point) {
                    AXUIElementSetMessagingTimeout(handle, final ? 0.25 : 0.08)
                    _ = AXUIElementSetAttributeValue(handle, kAXPositionAttribute as CFString, posVal)
                }
                continuation.resume()
            }
        }
    }

    private func finishGroupDrag() {
        stopDragSnap(fadeOutPreview: false)
        if let gDrag = groupDrag {
            let finalFrames = LinkedWindowSplitTabDragMath.translatedFrames(gDrag.initialFrames, by: gDrag.latestDelta)
            for (id, frame) in finalFrames {
                records[id]?.frame = frame
            }
            activeShellGroups[gDrag.groupKey]?.frames = finalFrames
            shellPanels[gDrag.groupKey]?.setLiveInteracting(false)
            lastGroupDragEndedAt = ProcessInfo.processInfo.systemUptime
            lastGroupDragReconcileKey = gDrag.groupKey
        }
        groupDrag = nil
        isGroupDragging = false
        groupDragPending = false
        groupDragPendingFinal = false
        groupDragUpdating = false
        // Wait briefly for target apps and WindowServer to commit the final AX position before reconciling.
        scheduleDetection(delay: 0.22)
    }

    private func cancelGroupDrag() {
        if let gDrag = groupDrag {
            shellPanels[gDrag.groupKey]?.setLiveInteracting(false)
        }
        groupDrag = nil
        isGroupDragging = false
        groupDragPending = false
        groupDragPendingFinal = false
        groupDragUpdating = false
    }

    private func fadeSiblingBridges(except key: String?) {
        for (seamKey, panel) in dividerPanels where seamKey != key {
            panel.setSiblingFaded(true)
        }
    }

    private func restoreSiblingBridges() {
        for panel in dividerPanels.values {
            panel.setSiblingFaded(false)
        }
    }

    private func seamKey(matching geometry: LinkedWindowTiling.Session) -> String? {
        let ids = Set(geometry.tiles.map(\.id))
        return activeSeams.first(where: { _, ctx in
            ctx.candidate.axis == geometry.axis && Set(ctx.candidate.tiles.map(\.id)) == ids
        })?.key
    }

    private let queue = DispatchQueue(label: "com.local.FinderX.linkedResize.ax", qos: .userInitiated)
    private let epoch = LinkedResizeEpoch()

    func syncEnabledState() {
        let enabled = AppSettings.shared.windowManagementEnabled
        let dividerOn = enabled && AppSettings.shared.linkedWindowDividerEnabled
        if !enabled {
            stop()
            return
        }
        installIfNeeded()
        if dividerOn {
            scheduleDetection(delay: 0.15)
        } else {
            cancelBridgeDrag()
            hideAllDividers()
        }
    }

    func cancelGesture() {
        _ = epoch.advance()
        drag = nil
        pending = false
        pendingFinal = false
        stopDragSnap(fadeOutPreview: false)
        cancelBridgeDrag()
        cancelGroupDrag()
    }

    private func cancelBridgeDrag() {
        equalizeTask?.cancel()
        equalizeTask = nil
        layoutPresetTask?.cancel()
        layoutPresetTask = nil
        bridgeDrag = nil
        isBridgeDragging = false
        bridgePending = false
        bridgePendingFinal = false
        draggingSeamKey = nil
        restoreSiblingBridges()
    }

    #if DEBUG
    /// Test the same epoch gate checked before asynchronous AX operations.
    func enqueueCancellationFixture() -> UInt64 {
        pending = true
        pendingFinal = true
        return epoch.advance()
    }
    func cancellationFixtureIsInvalidated(_ token: UInt64) -> Bool {
        !epoch.matches(token) && !pending && !pendingFinal && drag == nil
    }
    #endif

    func stop() {
        cancelGesture()
        detectWorkItem?.cancel()
        detectWorkItem = nil
        records.removeAll()
        hideAllDividers()
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor); self.globalMonitor = nil }
        if let localMonitor { NSEvent.removeMonitor(localMonitor); self.localMonitor = nil }
        for obs in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(obs) }
        workspaceObservers.removeAll()
        for obs in notificationObservers { NotificationCenter.default.removeObserver(obs) }
        notificationObservers.removeAll()
    }

    func record(_ record: LinkedTileRecord) {
        guard AppSettings.shared.windowManagementEnabled else { return }
        cancelGesture()
        // An explicitly snapped replacement owns its slot; never resize
        // former managed windows hidden underneath it.
        records = records.filter { id, other in
            id != record.id && (other.space != record.space || other.display != record.display ||
                SpatialDockPolicy.area(other.frame.intersection(record.frame)) < 16)
        }
        records[record.id] = record
        if records.count > 16 {
            records.removeValue(forKey: records.keys.first(where: { $0 != record.id })!)
        }
        installIfNeeded()
        if AppSettings.shared.linkedWindowDividerEnabled {
            scheduleDetection(delay: 0.12)
        }
    }

    func forget(_ id: CGWindowID) {
        cancelGesture()
        records.removeValue(forKey: id)
        if AppSettings.shared.linkedWindowDividerEnabled {
            scheduleDetection(delay: 0.12)
        }
    }

    // MARK: - Monitors & Observers

    private func installIfNeeded() {
        if globalMonitor == nil && localMonitor == nil {
            let types: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .mouseMoved]
            globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: types) { [weak self] event in
                let kind = event.type
                let point = NSEvent.mouseLocation
                Task { @MainActor [weak self] in self?.observe(kind, point: point, eventWindowNumber: nil) }
            }
            localMonitor = NSEvent.addLocalMonitorForEvents(matching: types) { [weak self] event in
                self?.observe(event.type, point: NSEvent.mouseLocation, eventWindowNumber: event.windowNumber)
                return event
            }
        }
        guard workspaceObservers.isEmpty && notificationObservers.isEmpty else { return }

        let wsCenter = NSWorkspace.shared.notificationCenter
        let wsNames: [Notification.Name] = [
            NSWorkspace.activeSpaceDidChangeNotification,
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didDeactivateApplicationNotification,
            NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification
        ]
        for name in wsNames {
            let obs = wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let isSpaceChange = note.name == NSWorkspace.activeSpaceDidChangeNotification
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if isSpaceChange {
                        self.cancelGesture()
                        self.hideAllDividers()
                    }
                    self.scheduleDetection(delay: isSpaceChange ? 0.18 : 0.12)
                }
            }
            workspaceObservers.append(obs)
        }

        let center = NotificationCenter.default
        let appNames: [Notification.Name] = [
            NSApplication.didChangeScreenParametersNotification,
            NSWindow.didResizeNotification,
            NSWindow.didMoveNotification,
            NSWindow.willCloseNotification,
            NSWindow.didMiniaturizeNotification,
            SpatialDockWorkArea.didChangeNotification
        ]
        for name in appNames {
            let obs = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                if let win = note.object as? NSWindow, win is NSPanel { return }
                let isWorkArea = note.name == SpatialDockWorkArea.didChangeNotification
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if isWorkArea {
                        self.syncRecordsWithWorkArea()
                    }
                    if !self.isBridgeDragging && !self.isGroupDragging && self.drag == nil {
                        self.scheduleDetection(delay: 0.15)
                    }
                }
            }
            notificationObservers.append(obs)
        }
    }

    private func syncRecordsWithWorkArea() {
        let screens = NSScreen.screens
        for (id, rec) in records {
            if let screen = screens.first(where: { SpatialDockController.displayID($0) == rec.display }) {
                let updatedWorkArea = SpatialDockWorkArea.shared.visibleFrame(for: screen)
                if !LinkedWindowTiling.near(updatedWorkArea, rec.workArea) {
                    records[id] = LinkedTileRecord(
                        id: rec.id, pid: rec.pid, identity: rec.identity,
                        display: rec.display, space: rec.space, workArea: updatedWorkArea,
                        minimum: rec.minimum, handle: rec.handle,
                        nativeIdentity: rec.nativeIdentity, frame: rec.frame
                    )
                }
            }
        }
    }

    // MARK: - Auto-Detection of Adjacent Tiled Windows

    private func scheduleDetection(delay: TimeInterval) {
        detectWorkItem?.cancel()
        guard AppSettings.shared.windowManagementEnabled,
              AppSettings.shared.linkedWindowDividerEnabled else {
            hideAllDividers()
            return
        }
        let item = DispatchWorkItem { [weak self] in
            self?.refreshDetectedSeam()
        }
        detectWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func refreshDetectedSeam() {
        guard AppSettings.shared.windowManagementEnabled,
              AppSettings.shared.linkedWindowDividerEnabled,
              !isBridgeDragging, !isGroupDragging, drag == nil else { return }

        let screens = NSScreen.screens
        guard let top = screens.first(where: { $0.frame.origin == .zero })?.frame.maxY ?? screens.first?.frame.maxY else {
            hideAllDividers()
            return
        }
        let displays = screens.compactMap { screen in
            SpatialDockController.displayID(screen).map { SpatialDockDisplay(id: $0, bounds: CGDisplayBounds($0)) }
        }
        guard let topologies = SpatialDockSpaceScope.topology(displays: displays) else {
            hideAllDividers()
            return
        }
        guard let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            hideAllDividers()
            return
        }

        let ownPID = getpid()
        let dividerWinIDs = dividerWindowIDs()
        let shellWinIDs = shellWindowIDs()
        let tabWinIDs = tabWindowIDs()
        let previewWinIDs = previewWindowIDs()
        var ownWindowsByID: [CGWindowID: NSWindow] = [:]
        for w in NSApp.windows where !(w is NSPanel) && w.isVisible && !w.isMiniaturized && !w.styleMask.contains(.fullScreen) {
            if let wid = SpatialDockPolicy.windowID(for: w.windowNumber) {
                ownWindowsByID[wid] = w
            }
        }

        var windowsByDisplay: [CGDirectDisplayID: [LinkedWindowTiling.DetectedWindow]] = [:]
        var pidsByID: [CGWindowID: pid_t] = [:]
        var zOrder = 0

        // Stage Manager (台前调度) strip thumbnails and system chrome must never
        // become tiles or occluders for the linked divider.
        let stageManagerEnabled = LinkedWindowTiling.stageManagerEnabled()
        var bundleByPID: [pid_t: String?] = [:]
        func bundleIdentifier(for pid: pid_t) -> String? {
            if let cached = bundleByPID[pid] { return cached }
            let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
            bundleByPID[pid] = .some(bundle)
            return bundle
        }
        func descriptor(for row: [String: Any]) -> LinkedWindowTiling.SurfaceDescriptor? {
            guard let id = row[kCGWindowNumber as String] as? CGWindowID,
                  let pid = row[kCGWindowOwnerPID as String] as? pid_t,
                  let dict = row[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: dict as CFDictionary) else { return nil }
            return LinkedWindowTiling.SurfaceDescriptor(
                id: id,
                ownerName: row[kCGWindowOwnerName as String] as? String ?? "",
                bundleIdentifier: bundleIdentifier(for: pid),
                windowName: row[kCGWindowName as String] as? String ?? "",
                layer: row[kCGWindowLayer as String] as? Int ?? 0,
                quartzFrame: frame,
                sharingState: row[kCGWindowSharingState as String] as? Int ?? 1,
                isOnscreen: (row[kCGWindowIsOnscreen as String] as? Bool) ?? true
            )
        }
        let stageManagerOverlays = LinkedWindowTiling.stageManagerStripOverlayFrames(
            surfaces: rows.compactMap(descriptor(for:)),
            stageManagerEnabled: stageManagerEnabled
        )

        for row in rows {
            if let surface = descriptor(for: row),
               LinkedWindowTiling.isExcludedFromDividerDetection(
                   surface,
                   stageManagerOverlayFrames: stageManagerOverlays,
                   stageManagerEnabled: stageManagerEnabled
               ) {
                continue
            }
            guard row[kCGWindowLayer as String] as? Int == 0,
                  (row[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let id = row[kCGWindowNumber as String] as? CGWindowID,
                  let pid = row[kCGWindowOwnerPID as String] as? pid_t,
                  !dividerWinIDs.contains(id),
                  !shellWinIDs.contains(id),
                  !tabWinIDs.contains(id),
                  !previewWinIDs.contains(id),
                  let dict = row[kCGWindowBounds as String] as? [String: Any],
                  let quartzRect = CGRect(dictionaryRepresentation: dict as CFDictionary),
                  quartzRect.width >= 64, quartzRect.height >= 48 else { continue }

            let cocoaRect = CGRect(x: quartzRect.minX, y: top - quartzRect.maxY, width: quartzRect.width, height: quartzRect.height)
            guard let displayID = SpatialDockPolicy.owner(of: quartzRect, displays: displays) else { continue }

            let isResizable: Bool
            let minSize: CGSize
            if pid == ownPID {
                if let ownWin = ownWindowsByID[id] {
                    isResizable = ownWin.styleMask.contains(.resizable)
                    minSize = LinkedWindowTiling.nativeMinimumSize(for: ownWin)
                } else {
                    // Own NSPanel or hidden utility window: still counts as occluder if layer 0, not resizable tile.
                    isResizable = false
                    minSize = CGSize(width: 120, height: 80)
                }
            } else {
                isResizable = true
                minSize = records[id]?.minimum ?? CGSize(width: 120, height: 80)
            }

            pidsByID[id] = pid
            windowsByDisplay[displayID, default: []].append(
                LinkedWindowTiling.DetectedWindow(
                    id: id, pid: pid, frame: cocoaRect, minimum: minSize, zOrder: zOrder, isResizable: isResizable
                )
            )
            zOrder += 1
        }

        // Update cached record frames gently where they still exist on screen.
        for (_, list) in windowsByDisplay {
            for w in list where records[w.id] != nil && records[w.id]?.pid == w.pid {
                records[w.id]?.frame = w.frame
            }
        }

        var nextSeams: [String: DetectedSeamContext] = [:]
        for scope in topologies where scope.isOrdinary {
            guard let screen = screens.first(where: { SpatialDockController.displayID($0) == scope.display }),
                  let spaceOrder = SpatialDockSpaceScope.workspaceWindowOrder(spaceID: scope.currentID),
                  let displayWindows = windowsByDisplay[scope.display] else { continue }
            let spaceSet = Set(spaceOrder)
            let onSpace = displayWindows.filter { spaceSet.contains($0.id) }
            let seams = Array(LinkedWindowTiling.detectSeams(windows: onSpace).prefix(LinkedWindowTiling.maxSeamsPerDisplay))
            let anchors = LinkedWindowTiling.bridgeAnchors(for: seams)
            for seam in seams {
                let identity = LinkedWindowTiling.seamIdentity(seam)
                let key = "\(scope.display):\(identity)"
                let anchor = anchors[identity] ?? seam.midpoint
                let geometric = seam.midpoint
                let offset = seam.axis == .horizontal ? (anchor.y - geometric.y) : (anchor.x - geometric.x)
                nextSeams[key] = DetectedSeamContext(
                    key: key,
                    display: scope.display,
                    space: scope.currentID,
                    workArea: SpatialDockWorkArea.shared.visibleFrame(for: screen),
                    displays: displays,
                    primaryTop: top,
                    candidate: seam,
                    pids: pidsByID,
                    anchorOffset: offset
                )
            }
        }

        let stale = Set(dividerPanels.keys).subtracting(nextSeams.keys)
        for key in stale {
            dividerPanels[key]?.hideDivider()
            dividerPanels.removeValue(forKey: key)
        }
        activeSeams = nextSeams
        syncSplitShells(from: nextSeams)
        for (key, ctx) in nextSeams {
            let panel = panel(for: key)
            panel.setSiblingFaded(false)
            let presentation = LinkedWindowDividerPanel.Presentation(
                orientation: ctx.candidate.orientation,
                midpoint: ctx.bridgeMidpoint(at: ctx.candidate.center),
                gap: ctx.candidate.gap,
                spanLength: ctx.candidate.spanLength
            )
            panel.show(presentation: presentation)
        }
    }

    // MARK: - Bridge Drag & Double-Click Equalize

    private func beginBridgeDrag(key: String, at point: CGPoint) {
        guard let ctx = activeSeams[key] else { return }
        stopDragSnap(fadeOutPreview: false)
        draggingSeamKey = key
        for panel in shellPanels.values {
            panel.setLiveInteracting(true)
        }
        fadeSiblingBridges(except: key)
        equalizeTask?.cancel()
        equalizeTask = nil
        drag = nil
        isBridgeDragging = true

        let token = epoch.advance()
        let session = ctx.candidate.session
        let currentFrames = Dictionary(uniqueKeysWithValues: session.tiles.map { ($0.id, $0.frame) })
        let preResolved = resolveNativeAndCachedRecords(ctx: ctx)

        bridgeDrag = BridgeDrag(
            token: token,
            session: session,
            records: preResolved,
            displays: ctx.displays,
            primaryTop: ctx.primaryTop,
            currentFrames: currentFrames,
            startPoint: point,
            startCenter: session.seam,
            targetCenter: session.seam,
            handlesReady: preResolved.count == session.tiles.count
        )

        let ratios = session.ratios(at: session.seam)
        activePanel?.setDragFeedback(lowPercent: ratios.low, highPercent: ratios.high, minSizeClamped: false)

        if preResolved.count < session.tiles.count {
            let missing = session.tiles.filter { preResolved[$0.id] == nil }
            let pids = ctx.pids
            let gate = epoch
            queue.async { [weak self] in
                guard gate.matches(token) else { return }
                var resolved: [CGWindowID: (AXUIElement, CGSize)] = [:]
                for tile in missing {
                    guard gate.matches(token), let pid = pids[tile.id], pid != getpid() else { continue }
                    if let handle = Self.findAXWindow(id: tile.id, pid: pid) {
                        resolved[tile.id] = (handle, Self.axMinimum(handle))
                    }
                }
                Task { @MainActor [weak self] in
                    guard let self, gate.matches(token), var bDrag = self.bridgeDrag, bDrag.token == token else { return }
                    for (id, (handle, minSize)) in resolved {
                        guard let pid = pids[id],
                              let app = NSRunningApplication(processIdentifier: pid),
                              let frame = bDrag.currentFrames[id],
                              let rec = LinkedTileRecord.make(
                                  id: id, app: app, display: ctx.display, displays: ctx.displays,
                                  workArea: ctx.workArea, frame: frame, minimum: minSize, handle: handle
                              ) else { continue }
                        bDrag.records[id] = rec
                        self.records[id] = rec
                    }
                    bDrag.handlesReady = true
                    self.bridgeDrag = bDrag
                    self.requestBridgeWrite(final: self.bridgePendingFinal)
                }
            }
        }
    }

    private func moveBridgeDrag(to point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        guard var bDrag = bridgeDrag else { return }
        let delta = bDrag.session.axis == .horizontal
            ? (point.x - bDrag.startPoint.x)
            : (point.y - bDrag.startPoint.y)
        let rawCenter = (bDrag.startCenter + delta).rounded()
        let snap = LinkedWindowTiling.applySnap(
            rawCenter: rawCenter,
            equalCenter: bDrag.session.equalCenter,
            state: &bDrag.snapState,
            optionPressed: modifiers.contains(.option)
        )
        if snap.didEnterSnap {
            FinderHaptics.alignment()
        }
        let clampedCenter = min(bDrag.session.maximumDivider, max(bDrag.session.minimumDivider, snap.center))
        let isClamped = bDrag.session.isClamped(rawCenter: snap.center)
        bDrag.targetCenter = clampedCenter
        bDrag.isClamped = isClamped
        bridgeDrag = bDrag

        // Zero-lag bridge movement: move panel immediately without waiting for AX.
        let newMid: CGPoint
        if let key = draggingSeamKey, let ctx = activeSeams[key] {
            newMid = ctx.bridgeMidpoint(at: clampedCenter)
        } else {
            newMid = bDrag.session.midpoint(at: clampedCenter)
        }
        activePanel?.updateMidpoint(newMid)
        let ratios = bDrag.session.ratios(at: clampedCenter)
        activePanel?.setDragFeedback(lowPercent: ratios.low, highPercent: ratios.high, minSizeClamped: isClamped)
        let predictedFrames = bDrag.session.frames(at: clampedCenter)
        updateActiveShellsLive(updatedFrames: predictedFrames, animated: false)

        requestBridgeWrite(final: false)
    }

    private func endBridgeDrag(at point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        moveBridgeDrag(to: point, modifiers: modifiers)
        requestBridgeWrite(final: true)
    }

    private func requestBridgeWrite(final: Bool) {
        guard let bDrag = bridgeDrag else { return }
        bridgePending = true
        bridgePendingFinal = bridgePendingFinal || final
        guard bDrag.handlesReady, !bridgeUpdating else { return }
        launchBridgeWrite()
    }

    private func launchBridgeWrite() {
        guard !bridgeUpdating, bridgePending, bridgeDrag != nil else { return }
        let isFinal = bridgePendingFinal
        bridgePending = false
        bridgePendingFinal = false
        bridgeUpdating = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performBridgeWrite(final: isFinal)
            self.bridgeUpdating = false
            if self.bridgePending {
                self.launchBridgeWrite()
            } else if isFinal {
                self.finishBridgeDrag()
            }
        }
    }

    private func performBridgeWrite(final: Bool) async {
        guard var bDrag = bridgeDrag else { return }
        let token = bDrag.token
        let center = bDrag.targetCenter
        let targetFrames = bDrag.session.frames(at: center)
        let orderedIDs = bDrag.session.orderedForWrite(targetFrames: targetFrames, currentFrames: bDrag.currentFrames)
        let ownPID = getpid()
        let gate = self.epoch
        let primaryTop = bDrag.primaryTop
        let axis = bDrag.session.axis

        var anyClamped = bDrag.isClamped

        // 1. Native own-process windows update immediately on MainActor.
        var externalJobs: [(CGWindowID, LinkedTileRecord, CGRect, CGRect, Bool)] = []
        for id in orderedIDs {
            guard epoch.matches(token),
                  let rec = bDrag.records[id],
                  let target = targetFrames[id],
                  let cur = bDrag.currentFrames[id] else { continue }
            if !final && LinkedWindowTiling.near(target, cur, tolerance: 0.7) { continue }
            let isShrinking = axis == .horizontal ? (target.width < cur.width - 0.5) : (target.height < cur.height - 0.5)
            if rec.handle == nil || rec.pid == ownPID {
                if let window = native(rec) {
                    window.setFrame(target, display: true, animate: false)
                    bDrag.currentFrames[id] = window.frame
                }
            } else {
                externalJobs.append((id, rec, target, cur, isShrinking))
            }
        }

        // 2. External windows commit in PARALLEL with minimal AX IPC (1-3 calls instead of 8-9 serial calls).
        if !externalJobs.isEmpty {
            let results: [(CGWindowID, CGRect, CGRect?)] = await withTaskGroup(of: (CGWindowID, CGRect, CGRect?).self) { taskGroup in
                for (id, rec, target, cur, isShrinking) in externalJobs {
                    taskGroup.addTask {
                        let actual = await Self.writeBridgeWindowFast(
                            rec,
                            target: target,
                            previous: cur,
                            isShrinking: isShrinking,
                            final: final,
                            token: token,
                            gate: gate,
                            primaryTop: primaryTop
                        )
                        return (id, target, actual)
                    }
                }
                var out: [(CGWindowID, CGRect, CGRect?)] = []
                for await r in taskGroup { out.append(r) }
                return out
            }
            guard epoch.matches(token) else { return }
            for (id, target, actual) in results {
                guard let actual else { continue }
                bDrag.currentFrames[id] = actual
                let shrunkAxisTarget = axis == .horizontal ? target.width : target.height
                let shrunkAxisActual = axis == .horizontal ? actual.width : actual.height
                if shrunkAxisActual > shrunkAxisTarget + 3,
                   let tightened = bDrag.session.clampedSession(blockingTileID: id, actualFrame: actual) {
                    bDrag.session = tightened
                    bDrag.targetCenter = min(tightened.maximumDivider, max(tightened.minimumDivider, bDrag.targetCenter))
                    anyClamped = true
                }
            }
        }

        if var latest = bridgeDrag, latest.token == token {
            latest.currentFrames = bDrag.currentFrames
            latest.session = bDrag.session
            latest.isClamped = anyClamped
            bridgeDrag = latest
            if anyClamped || final {
                updateActiveShellsLive(updatedFrames: bDrag.currentFrames)
            }
            if anyClamped {
                let ratios = latest.session.ratios(at: latest.targetCenter)
                let mid: CGPoint
                if let key = draggingSeamKey, let ctx = activeSeams[key] {
                    mid = ctx.bridgeMidpoint(at: latest.targetCenter)
                } else {
                    mid = latest.session.midpoint(at: latest.targetCenter)
                }
                activePanel?.updateMidpoint(mid)
                activePanel?.setDragFeedback(lowPercent: ratios.low, highPercent: ratios.high, minSizeClamped: true)
            }
        }
    }

    /// Minimal-IPC parallel AX writer for live divider drag:
    /// shrinks size before moving, or moves origin before growing, and avoids redundant
    /// validAX + before-read + double-position round trips during 60Hz motion.
    private nonisolated static func writeBridgeWindowFast(
        _ record: LinkedTileRecord,
        target: CGRect,
        previous: CGRect,
        isShrinking: Bool,
        final: Bool,
        token: UInt64,
        gate: LinkedResizeEpoch,
        primaryTop: CGFloat
    ) async -> CGRect? {
        guard gate.matches(token), record.handle != nil else { return nil }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInteractive).async {
                guard gate.matches(token), let handle = record.handle else {
                    continuation.resume(returning: nil); return
                }
                var point = CGPoint(x: round(target.origin.x), y: round(primaryTop - target.maxY))
                var size = CGSize(width: round(target.width), height: round(target.height))
                guard let posVal = AXValueCreate(.cgPoint, &point),
                      let sizeVal = AXValueCreate(.cgSize, &size) else {
                    continuation.resume(returning: nil); return
                }

                let prevQX = round(previous.origin.x)
                let prevQY = round(primaryTop - previous.maxY)
                let originChanged = final || abs(point.x - prevQX) > 0.5 || abs(point.y - prevQY) > 0.5
                let sizeChanged = final || abs(size.width - round(previous.width)) > 0.5 || abs(size.height - round(previous.height)) > 0.5

                AXUIElementSetMessagingTimeout(handle, final ? 0.12 : 0.08)
                if isShrinking {
                    if sizeChanged {
                        _ = AXUIElementSetAttributeValue(handle, kAXSizeAttribute as CFString, sizeVal)
                    }
                    if originChanged {
                        _ = AXUIElementSetAttributeValue(handle, kAXPositionAttribute as CFString, posVal)
                    }
                } else {
                    if originChanged {
                        _ = AXUIElementSetAttributeValue(handle, kAXPositionAttribute as CFString, posVal)
                    }
                    if sizeChanged {
                        _ = AXUIElementSetAttributeValue(handle, kAXSizeAttribute as CFString, sizeVal)
                    }
                }

                if final {
                    // One exact readback on release to reconcile any app-enforced minimum size.
                    let after = Self.axFrame(handle, top: primaryTop)
                    if let after, abs(after.minX - target.minX) > 2 || abs(after.maxY - target.maxY) > 2 {
                        _ = AXUIElementSetAttributeValue(handle, kAXPositionAttribute as CFString, posVal)
                        continuation.resume(returning: Self.axFrame(handle, top: primaryTop) ?? after)
                    } else {
                        continuation.resume(returning: after ?? target)
                    }
                } else if isShrinking {
                    // Only read kAXSizeAttribute (1 IPC call) when shrinking so dynamic min-size clamping stays responsive.
                    var rawSize: CFTypeRef?
                    var actualSize = CGSize(width: target.width, height: target.height)
                    if AXUIElementCopyAttributeValue(handle, kAXSizeAttribute as CFString, &rawSize) == .success,
                       let val = rawSize, CFGetTypeID(val) == AXValueGetTypeID() {
                        _ = AXValueGetValue(val as! AXValue, .cgSize, &actualSize)
                    }
                    continuation.resume(returning: CGRect(origin: target.origin, size: actualSize))
                } else {
                    continuation.resume(returning: target)
                }
            }
        }
    }

    private func finishBridgeDrag() {
        if let bDrag = bridgeDrag {
            for (id, frame) in bDrag.currentFrames {
                records[id]?.frame = frame
            }
        }
        for panel in shellPanels.values {
            panel.setLiveInteracting(false)
        }
        bridgeDrag = nil
        isBridgeDragging = false
        activePanel?.endExternalDragFeedback()
        draggingSeamKey = nil
        restoreSiblingBridges()
        scheduleDetection(delay: 0.12)
    }

    private func performBridgeDoubleClick(key: String) {
        guard let ctx = activeSeams[key], !isBridgeDragging else { return }
        draggingSeamKey = key
        fadeSiblingBridges(except: key)
        equalizeTask?.cancel()
        let token = epoch.advance()
        let session = ctx.candidate.session
        let equalized = session.equalize(targetGap: LinkedWindowTiling.defaultSplitGap)
        let startFrames = Dictionary(uniqueKeysWithValues: session.tiles.map { ($0.id, $0.frame) })
        let startCenter = session.seam
        let preResolved = resolveNativeAndCachedRecords(ctx: ctx)

        isBridgeDragging = true
        FinderHaptics.alignment()

        equalizeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.isBridgeDragging = false
                self.activePanel?.endExternalDragFeedback()
                self.draggingSeamKey = nil
                self.restoreSiblingBridges()
                self.scheduleDetection(delay: 0.12)
            }
            var resolvedRecords = preResolved
            if resolvedRecords.count < session.tiles.count {
                let missing = session.tiles.filter { resolvedRecords[$0.id] == nil }
                let extra: [CGWindowID: (AXUIElement, CGSize)] = await withCheckedContinuation { cont in
                    self.queue.async {
                        var map: [CGWindowID: (AXUIElement, CGSize)] = [:]
                        for tile in missing {
                            guard self.epoch.matches(token), let pid = ctx.pids[tile.id], pid != getpid() else { continue }
                            if let h = Self.findAXWindow(id: tile.id, pid: pid) {
                                map[tile.id] = (h, Self.axMinimum(h))
                            }
                        }
                        cont.resume(returning: map)
                    }
                }
                guard self.epoch.matches(token) else { return }
                for (id, (handle, minSize)) in extra {
                    guard let pid = ctx.pids[id],
                          let app = NSRunningApplication(processIdentifier: pid),
                          let frame = startFrames[id],
                          let rec = LinkedTileRecord.make(
                              id: id, app: app, display: ctx.display, displays: ctx.displays,
                              workArea: ctx.workArea, frame: frame, minimum: minSize, handle: handle
                          ) else { continue }
                    resolvedRecords[id] = rec
                    self.records[id] = rec
                }
            }

            let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            let steps = reduceMotion ? 1 : 6
            let stepDurationNs: UInt64 = reduceMotion ? 0 : 36_000_000 // ~216 ms total
            var currentFrames = startFrames

            let dummyDrag = Drag(
                token: token,
                geometry: session,
                records: resolvedRecords,
                displays: ctx.displays,
                primaryTop: ctx.primaryTop,
                expected: startFrames,
                lastDivider: startCenter,
                startPoint: .zero,
                latestPoint: .zero
            )

            for step in 1...steps {
                guard self.epoch.matches(token) else { return }
                let t = CGFloat(step) / CGFloat(steps)
                let eased = 1 - pow(1 - t, 3)
                let stepCenter = (startCenter + (equalized.center - startCenter) * eased).rounded()
                self.activePanel?.updateMidpoint(ctx.bridgeMidpoint(at: stepCenter), gap: equalized.gap)

                let stepTargets: [CGWindowID: CGRect] = Dictionary(uniqueKeysWithValues: session.tiles.map { tile in
                    let a = startFrames[tile.id] ?? tile.frame
                    let b = equalized.frames[tile.id] ?? tile.frame
                    let f = CGRect(
                        x: (a.minX + (b.minX - a.minX) * eased).rounded(),
                        y: (a.minY + (b.minY - a.minY) * eased).rounded(),
                        width: (a.width + (b.width - a.width) * eased).rounded(),
                        height: (a.height + (b.height - a.height) * eased).rounded()
                    )
                    return (tile.id, f)
                })

                let ordered = session.orderedForWrite(targetFrames: stepTargets, currentFrames: currentFrames)
                for id in ordered {
                    guard self.epoch.matches(token),
                          let rec = resolvedRecords[id],
                          let target = stepTargets[id],
                          let cur = currentFrames[id] else { continue }
                    if let actual = await self.write(rec, target: target, expected: cur, state: dummyDrag) {
                        currentFrames[id] = actual
                    }
                }
                self.updateActiveShellsLive(updatedFrames: currentFrames)
                if step < steps && stepDurationNs > 0 {
                    try? await Task.sleep(nanoseconds: stepDurationNs)
                }
            }
            for (id, frame) in currentFrames {
                self.records[id]?.frame = frame
            }
        }
    }

    private func resolveNativeAndCachedRecords(ctx: DetectedSeamContext) -> [CGWindowID: LinkedTileRecord] {
        let ownPID = getpid()
        var resolved: [CGWindowID: LinkedTileRecord] = [:]
        for tile in ctx.candidate.tiles {
            if let existing = records[tile.id], existing.space == ctx.space, existing.display == ctx.display {
                var updated = existing
                updated.frame = tile.frame
                resolved[tile.id] = updated
                continue
            }
            guard let pid = ctx.pids[tile.id] else { continue }
            if pid == ownPID {
                if let win = NSApp.windows.first(where: {
                    !($0 is NSPanel) && SpatialDockPolicy.windowID(for: $0.windowNumber) == tile.id
                }), let rec = LinkedTileRecord.make(
                    id: tile.id, app: NSRunningApplication.current,
                    display: ctx.display, displays: ctx.displays,
                    workArea: ctx.workArea, frame: win.frame,
                    minimum: LinkedWindowTiling.nativeMinimumSize(for: win),
                    handle: nil, nativeIdentity: LinkedNativeTileIdentity(win)
                ) {
                    resolved[tile.id] = rec
                    records[tile.id] = rec
                }
            }
        }
        return resolved
    }


    private func updateBridgeProximity(mouseLocation: CGPoint) {
        var bestKey: String?
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for (key, panel) in dividerPanels {
            guard let distance = panel.proximityDistance(to: mouseLocation) else { continue }
            if distance < bestDistance {
                bestDistance = distance
                bestKey = key
            }
        }
        for (key, panel) in dividerPanels {
            if key == bestKey {
                panel.updateProximity(mouseLocation: mouseLocation)
            } else {
                panel.collapseHover()
            }
        }
    }

    // MARK: - Passive Native Edge Drag Observer

    private func observe(_ type: NSEvent.EventType, point: CGPoint, eventWindowNumber: Int?) {
        if type == .mouseMoved {
            guard !dividerPanels.isEmpty, !isBridgeDragging, !isGroupDragging else { return }
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastProximityCheck >= 1.0 / 30.0 {
                lastProximityCheck = now
                updateBridgeProximity(mouseLocation: point)
            }
            return
        }

        // Ignore events originating from any LinkedWindowDividerPanel or LinkedWindowSplitTabPanel.
        if isBridgeDragging || isGroupDragging { return }
        if let winNum = eventWindowNumber,
           dividerWindowNumbers().contains(winNum) || tabWindowNumbers().contains(winNum) { return }
        if type == .leftMouseDown {
            let hitTab = tabPanels.values.contains(where: { $0.containsScreenPoint(point) })
                || rimDragPanels.values.contains(where: { $0.containsScreenPoint(point) })
            if hitTab { return }
            if tabPanels.values.contains(where: \.isExpanded) {
                collapseAllExpandedTabs()
            }
            if dividerPanels.values.contains(where: { panel in
                guard panel.isVisible, panel.frame.contains(point) else { return false }
                let local = panel.convertPoint(fromScreen: point)
                return panel.contentView?.hitTest(local) != nil
            }) { return }
        }

        switch type {
        case .leftMouseDown:
            stopDragSnap(fadeOutPreview: false)
            if !activeShellGroups.isEmpty {
                startLiveShellTracking()
            }
            if records.count >= 2 {
                beginNativeEdgeDrag(point)
            }
            if drag == nil,
               AppSettings.shared.windowManagementEnabled,
               AppSettings.shared.linkedWindowDividerEnabled {
                prepareDragSnapProbe(at: point)
            }
        case .leftMouseDragged:
            if !activeShellGroups.isEmpty && !liveTrackingActive {
                startLiveShellTracking()
            }
            if var state = drag {
                if dragSnapRuntime != nil { stopDragSnap(fadeOutPreview: false) }
                state.latestPoint = point
                state.didDrag = state.didDrag || hypot(point.x - state.startPoint.x, point.y - state.startPoint.y) > 2
                drag = state
                if state.didDrag { request(final: false) }
            } else if dragSnapRuntime != nil {
                handleDragSnapPointerMove(to: point)
            }
        case .leftMouseUp:
            if liveTrackingActive {
                scheduleStopLiveShellTracking(after: 0.22)
            }
            if var state = drag, state.didDrag {
                stopDragSnap(fadeOutPreview: false)
                state.latestPoint = point
                drag = state
                request(final: true)
            } else if let runtime = dragSnapRuntime {
                let armed = runtime.session.armedPlan
                stopDragSnap(fadeOutPreview: true)
                if let armed {
                    commitDragSnapPlan(armed, runtime: runtime)
                } else if AppSettings.shared.linkedWindowDividerEnabled {
                    scheduleDetection(delay: 0.16)
                }
            } else {
                if drag != nil { cancelGesture() }
                if AppSettings.shared.linkedWindowDividerEnabled {
                    scheduleDetection(delay: 0.16)
                }
            }
        default:
            break
        }
    }

    // MARK: - Magnetic Drag-to-Split & Drop-Into-Group

    private func prepareDragSnapProbe(at startPoint: CGPoint) {
        guard !dragSnapProbeInFlight, !isBridgeDragging, !isGroupDragging, drag == nil else { return }

        let screens = NSScreen.screens
        guard let top = screens.first(where: { $0.frame.origin == .zero })?.frame.maxY ?? screens.first?.frame.maxY else { return }
        let displays = screens.compactMap { screen in
            SpatialDockController.displayID(screen).map { SpatialDockDisplay(id: $0, bounds: CGDisplayBounds($0)) }
        }
        guard !displays.isEmpty else { return }

        var displayFrames: [CGDirectDisplayID: CGRect] = [:]
        var workAreas: [CGDirectDisplayID: CGRect] = [:]
        for screen in screens {
            if let did = SpatialDockController.displayID(screen) {
                displayFrames[did] = screen.frame
                workAreas[did] = SpatialDockWorkArea.shared.visibleFrame(for: screen)
            }
        }

        let excludedIDs = dividerWindowIDs()
            .union(shellWindowIDs())
            .union(tabWindowIDs())
            .union(previewWindowIDs())
        let activeGroupMemberIDs = Set(activeShellGroups.values.flatMap(\.windowIDs))
        let groupsSnapshot: [LinkedWindowDragSnapEngine.ExistingGroup] = activeShellGroups.values.map { g in
            LinkedWindowDragSnapEngine.ExistingGroup(
                key: g.key,
                display: g.display,
                workArea: g.workArea,
                windowIDs: g.windowIDs,
                frames: g.frames,
                pids: g.pids,
                gap: g.gap
            )
        }

        let ownPID = getpid()
        var ownResizableByID: [CGWindowID: (Bool, CGSize)] = [:]
        for w in NSApp.windows where !(w is NSPanel) && w.isVisible && !w.isMiniaturized && !w.styleMask.contains(.fullScreen) {
            if let wid = SpatialDockPolicy.windowID(for: w.windowNumber) {
                ownResizableByID[wid] = (w.styleMask.contains(.resizable), LinkedWindowTiling.nativeMinimumSize(for: w))
            }
        }
        let cachedMinimums = Dictionary(uniqueKeysWithValues: records.map { ($0.key, $0.value.minimum) })
        let stageManagerEnabled = LinkedWindowTiling.stageManagerEnabled()
        let startTimestamp = ProcessInfo.processInfo.systemUptime
        let token = epoch.advance()

        dragSnapProbeInFlight = true
        trackingQueue.async { [weak self] in
            guard let topologies = SpatialDockSpaceScope.topology(displays: displays),
                  let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
                Task { @MainActor [weak self] in self?.dragSnapProbeInFlight = false }
                return
            }

            var bundleByPID: [pid_t: String?] = [:]
            func bundleIdentifier(for pid: pid_t) -> String? {
                if let cached = bundleByPID[pid] { return cached }
                let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
                bundleByPID[pid] = .some(bundle)
                return bundle
            }
            func descriptor(for row: [String: Any]) -> LinkedWindowTiling.SurfaceDescriptor? {
                guard let id = row[kCGWindowNumber as String] as? CGWindowID,
                      let pid = row[kCGWindowOwnerPID as String] as? pid_t,
                      let dict = row[kCGWindowBounds as String] as? [String: Any],
                      let frame = CGRect(dictionaryRepresentation: dict as CFDictionary) else { return nil }
                return LinkedWindowTiling.SurfaceDescriptor(
                    id: id,
                    ownerName: row[kCGWindowOwnerName as String] as? String ?? "",
                    bundleIdentifier: bundleIdentifier(for: pid),
                    windowName: row[kCGWindowName as String] as? String ?? "",
                    layer: row[kCGWindowLayer as String] as? Int ?? 0,
                    quartzFrame: frame,
                    sharingState: row[kCGWindowSharingState as String] as? Int ?? 1,
                    isOnscreen: (row[kCGWindowIsOnscreen as String] as? Bool) ?? true
                )
            }
            let stageManagerOverlays = LinkedWindowTiling.stageManagerStripOverlayFrames(
                surfaces: rows.compactMap(descriptor(for:)),
                stageManagerEnabled: stageManagerEnabled
            )

            struct ScannedWindow {
                let id: CGWindowID
                let pid: pid_t
                let display: CGDirectDisplayID
                let frame: CGRect
                let minimum: CGSize
                let zOrder: Int
                let isResizable: Bool
            }

            var scanned: [ScannedWindow] = []
            var pidsByID: [CGWindowID: pid_t] = [:]
            var zOrder = 0

            for row in rows {
                if let surface = descriptor(for: row),
                   LinkedWindowTiling.isExcludedFromDividerDetection(
                       surface,
                       stageManagerOverlayFrames: stageManagerOverlays,
                       stageManagerEnabled: stageManagerEnabled
                   ) {
                    continue
                }
                guard row[kCGWindowLayer as String] as? Int == 0,
                      (row[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                      let id = row[kCGWindowNumber as String] as? CGWindowID,
                      let pid = row[kCGWindowOwnerPID as String] as? pid_t,
                      !excludedIDs.contains(id),
                      let dict = row[kCGWindowBounds as String] as? [String: Any],
                      let quartzRect = CGRect(dictionaryRepresentation: dict as CFDictionary),
                      quartzRect.width >= 120, quartzRect.height >= 80,
                      let displayID = SpatialDockPolicy.owner(of: quartzRect, displays: displays) else { continue }

                let cocoaRect = CGRect(x: quartzRect.minX, y: top - quartzRect.maxY, width: quartzRect.width, height: quartzRect.height)
                let isResizable: Bool
                let minSize: CGSize
                if pid == ownPID {
                    if let info = ownResizableByID[id] {
                        isResizable = info.0
                        minSize = info.1
                    } else {
                        isResizable = false
                        minSize = CGSize(width: 220, height: 160)
                    }
                } else {
                    isResizable = true
                    minSize = cachedMinimums[id] ?? CGSize(width: 220, height: 160)
                }

                pidsByID[id] = pid
                scanned.append(ScannedWindow(
                    id: id, pid: pid, display: displayID, frame: cocoaRect,
                    minimum: minSize, zOrder: zOrder, isResizable: isResizable
                ))
                zOrder += 1
            }

            // Identify the frontmost resizable floating window under startPoint.
            guard let hit = scanned.first(where: { $0.frame.contains(startPoint) }),
                  hit.isResizable,
                  !activeGroupMemberIDs.contains(hit.id),
                  let scope = topologies.first(where: { $0.display == hit.display && $0.isOrdinary }),
                  let spaceOrder = SpatialDockSpaceScope.workspaceWindowOrder(spaceID: scope.currentID),
                  let displayFrame = displayFrames[hit.display],
                  let workArea = workAreas[hit.display] else {
                Task { @MainActor [weak self] in self?.dragSnapProbeInFlight = false }
                return
            }

            let spaceSet = Set(spaceOrder)
            guard spaceSet.contains(hit.id) else {
                Task { @MainActor [weak self] in self?.dragSnapProbeInFlight = false }
                return
            }

            let onSpaceCandidates: [LinkedWindowDragSnapEngine.CandidateWindow] = scanned
                .filter { $0.display == hit.display && spaceSet.contains($0.id) && $0.isResizable }
                .map {
                    LinkedWindowDragSnapEngine.CandidateWindow(
                        id: $0.id, pid: $0.pid, frame: $0.frame, minimum: $0.minimum, zOrder: $0.zOrder
                    )
                }
            let displayGroups = groupsSnapshot.filter { $0.display == hit.display }
            guard onSpaceCandidates.count >= 2 || !displayGroups.isEmpty else {
                Task { @MainActor [weak self] in self?.dragSnapProbeInFlight = false }
                return
            }

            let session = LinkedWindowDragSnapEngine.Session(
                draggedID: hit.id,
                startPointer: startPoint,
                initialWindowFrame: hit.frame,
                draggedMinimum: hit.minimum,
                startTimestamp: startTimestamp
            )
            let runtime = DragSnapRuntime(
                token: token,
                session: session,
                display: hit.display,
                displayFrame: displayFrame,
                workArea: workArea,
                displays: displays,
                primaryTop: top,
                space: scope.currentID,
                candidates: onSpaceCandidates,
                existingGroups: displayGroups,
                pids: pidsByID,
                latestDraggedFrame: hit.frame
            )

            Task { @MainActor [weak self] in
                guard let self else { return }
                self.dragSnapProbeInFlight = false
                // Abort if left mouse button was already released, or another gesture took over.
                guard self.epoch.matches(token),
                      (NSEvent.pressedMouseButtons & 1) != 0,
                      !self.isBridgeDragging, !self.isGroupDragging, self.drag == nil else { return }
                self.dragSnapRuntime = runtime
                self.startDragSnapTimer()
            }
        }
    }

    private func startDragSnapTimer() {
        dragSnapTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .milliseconds(33), repeating: .milliseconds(33), leeway: .milliseconds(4))
        timer.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                self?.tickDragSnapTracking()
            }
        }
        dragSnapTimer = timer
        timer.resume()
    }

    private func tickDragSnapTracking() {
        guard let runtime = dragSnapRuntime else {
            stopDragSnap(fadeOutPreview: true)
            return
        }
        // Safety guard: if mouse-up was somehow missed, clean up immediately.
        if (NSEvent.pressedMouseButtons & 1) == 0 {
            stopDragSnap(fadeOutPreview: true)
            return
        }
        guard !dragSnapQueryInFlight else { return }

        let draggedID = runtime.session.draggedID
        let primaryTop = runtime.primaryTop
        let token = runtime.token
        dragSnapQueryInFlight = true
        trackingQueue.async { [weak self] in
            var rawID = UnsafeRawPointer(bitPattern: UInt(draggedID))
            let array = CFArrayCreate(kCFAllocatorDefault, &rawID, 1, nil)
            var cocoaRect: CGRect?
            if let array,
               let rows = CGWindowListCreateDescriptionFromArray(array) as? [[String: Any]],
               let row = rows.first,
               let dict = row[kCGWindowBounds as String] as? [String: Any],
               let q = CGRect(dictionaryRepresentation: dict as CFDictionary),
               (row[kCGWindowAlpha as String] as? Double ?? 1) > 0.01 {
                cocoaRect = CGRect(x: q.minX, y: primaryTop - q.maxY, width: q.width, height: q.height)
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.dragSnapQueryInFlight = false
                guard var current = self.dragSnapRuntime, current.token == token else { return }
                if let cocoaRect {
                    current.latestDraggedFrame = cocoaRect
                    self.dragSnapRuntime = current
                }
                self.evaluateDragSnapTick(pointer: NSEvent.mouseLocation, draggedFrame: current.latestDraggedFrame)
            }
        }
    }

    private func handleDragSnapPointerMove(to point: CGPoint) {
        guard let runtime = dragSnapRuntime else { return }
        evaluateDragSnapTick(pointer: point, draggedFrame: runtime.latestDraggedFrame)
    }

    private func evaluateDragSnapTick(pointer: CGPoint, draggedFrame: CGRect) {
        guard var runtime = dragSnapRuntime else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let result = runtime.session.update(
            pointer: pointer,
            draggedFrame: draggedFrame,
            timestamp: now,
            candidates: runtime.candidates,
            existingGroups: runtime.existingGroups,
            workArea: runtime.workArea
        )
        dragSnapRuntime = runtime

        if runtime.session.isRejectedAsResize {
            stopDragSnap(fadeOutPreview: true)
            return
        }

        switch result {
        case .armed(let plan):
            let panel = dragSnapPreviewPanel ?? {
                let p = LinkedWindowDragSnapPreviewPanel()
                dragSnapPreviewPanel = p
                return p
            }()
            panel.showPreview(plan: plan, on: runtime.displayFrame)
        case .pending:
            break
        case .inactive:
            dragSnapPreviewPanel?.fadeOutAndHide()
        }
    }

    private func stopDragSnap(fadeOutPreview: Bool) {
        dragSnapTimer?.cancel()
        dragSnapTimer = nil
        dragSnapRuntime = nil
        dragSnapQueryInFlight = false
        if fadeOutPreview {
            dragSnapPreviewPanel?.fadeOutAndHide()
        } else {
            dragSnapPreviewPanel?.hideImmediately()
        }
    }

    private func commitDragSnapPlan(_ plan: LinkedWindowDragSnapEngine.SnapPlan, runtime: DragSnapRuntime) {
        dragSnapCommitTask?.cancel()
        equalizeTask?.cancel()
        equalizeTask = nil
        layoutPresetTask?.cancel()
        layoutPresetTask = nil
        collapseAllExpandedTabs()
        stopLiveShellTracking()

        let token = epoch.advance()
        isBridgeDragging = true
        let ownPID = getpid()
        let windowIDs = Array(plan.targetFrames.keys)

        // Merge PIDs from runtime scan and any target group.
        var pids = runtime.pids
        if let gKey = plan.groupKey, let group = activeShellGroups[gKey] {
            for (wid, pid) in group.pids { pids[wid] = pid }
        }

        var preResolved: [CGWindowID: LinkedTileRecord] = [:]
        for id in windowIDs {
            let currentFrame = runtime.candidates.first(where: { $0.id == id })?.frame
                ?? (plan.groupKey.flatMap { activeShellGroups[$0]?.frames[id] })
                ?? plan.targetFrames[id]
                ?? .zero
            if let existing = records[id], existing.space == runtime.space, existing.display == runtime.display {
                var updated = existing
                updated.frame = currentFrame
                preResolved[id] = updated
            } else if pids[id] == ownPID,
                      let ownWin = NSApp.windows.first(where: { !($0 is NSPanel) && SpatialDockPolicy.windowID(for: $0.windowNumber) == id }),
                      let rec = LinkedTileRecord.make(
                          id: id, app: NSRunningApplication.current,
                          display: runtime.display, displays: runtime.displays,
                          workArea: runtime.workArea, frame: ownWin.frame,
                          minimum: LinkedWindowTiling.nativeMinimumSize(for: ownWin),
                          handle: nil, nativeIdentity: LinkedNativeTileIdentity(ownWin)
                      ) {
                preResolved[id] = rec
            }
        }

        dragSnapCommitTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.isBridgeDragging = false
                self.dragSnapCommitTask = nil
                self.scheduleDetection(delay: 0.08)
            }

            var resolved = preResolved
            let missing = windowIDs.filter { resolved[$0] == nil }
            if !missing.isEmpty {
                let extra: [CGWindowID: (AXUIElement, CGSize)] = await withCheckedContinuation { cont in
                    self.queue.async {
                        var map: [CGWindowID: (AXUIElement, CGSize)] = [:]
                        for id in missing {
                            guard self.epoch.matches(token), let pid = pids[id], pid != ownPID else { continue }
                            if let handle = Self.findAXWindow(id: id, pid: pid) {
                                map[id] = (handle, Self.axMinimum(handle))
                            }
                        }
                        cont.resume(returning: map)
                    }
                }
                guard self.epoch.matches(token) else { return }
                for (id, (handle, minSize)) in extra {
                    guard let pid = pids[id],
                          let app = NSRunningApplication(processIdentifier: pid),
                          let frame = plan.targetFrames[id],
                          let rec = LinkedTileRecord.make(
                              id: id, app: app, display: runtime.display, displays: runtime.displays,
                              workArea: runtime.workArea, frame: frame, minimum: minSize, handle: handle
                          ) else { continue }
                    resolved[id] = rec
                    self.records[id] = rec
                }
            }

            var landedFrames = plan.targetFrames
            let gate = self.epoch
            let displays = runtime.displays
            let primaryTop = runtime.primaryTop

            // Own-process windows animate directly on MainActor.
            for id in windowIDs {
                guard let rec = resolved[id], let target = plan.targetFrames[id],
                      rec.handle == nil || rec.pid == ownPID else { continue }
                if Self.validScope(rec, displays: displays), let window = self.native(rec) {
                    window.setFrame(target, display: true, animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
                    landedFrames[id] = window.frame
                }
            }

            // External windows commit concurrently in one shot (single AX write per window).
            let externalPairs: [(CGWindowID, LinkedTileRecord, CGRect)] = windowIDs.compactMap { id in
                guard let rec = resolved[id], let target = plan.targetFrames[id],
                      rec.handle != nil, rec.pid != ownPID else { return nil }
                return (id, rec, target)
            }

            if !externalPairs.isEmpty {
                let results: [(CGWindowID, CGRect?)] = await withTaskGroup(of: (CGWindowID, CGRect?).self) { taskGroup in
                    for (id, rec, target) in externalPairs {
                        taskGroup.addTask {
                            let actual = await Self.writeExternalLayoutFrameConcurrently(
                                rec,
                                target: target,
                                token: token,
                                gate: gate,
                                displays: displays,
                                primaryTop: primaryTop
                            )
                            return (id, actual)
                        }
                    }
                    var collected: [(CGWindowID, CGRect?)] = []
                    for await pair in taskGroup {
                        collected.append(pair)
                    }
                    return collected
                }
                guard self.epoch.matches(token) else { return }
                for (id, actual) in results {
                    if let actual {
                        landedFrames[id] = actual
                    }
                }
            }

            for (id, frame) in landedFrames {
                self.records[id]?.frame = frame
            }
        }
    }

    private func beginNativeEdgeDrag(_ point: CGPoint) {
        drag = nil
        pending = false
        pendingFinal = false
        // Early exit for clicks nowhere near a managed edge.
        guard records.values.contains(where: { rect in
            rect.frame.insetBy(dx: -8, dy: -8).contains(point) &&
            !rect.frame.insetBy(dx: 8, dy: 8).contains(point)
        }) else { return }

        let screens = NSScreen.screens
        guard let top = screens.first(where: { $0.frame.origin == .zero })?.frame.maxY ?? screens.first?.frame.maxY else { return }
        let displays = screens.compactMap { screen in
            SpatialDockController.displayID(screen).map { SpatialDockDisplay(id: $0, bounds: CGDisplayBounds($0)) }
        }
        guard let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return }
        var live: [CGWindowID: (pid_t, CGRect)] = [:]
        var hit: CGWindowID?
        let dividerWinIDs = dividerWindowIDs()
        for row in rows {
            guard row[kCGWindowLayer as String] as? Int == 0,
                  (row[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let id = row[kCGWindowNumber as String] as? CGWindowID,
                  !dividerWinIDs.contains(id),
                  let pid = row[kCGWindowOwnerPID as String] as? pid_t,
                  let dict = row[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: dict as CFDictionary) else { continue }
            let cocoa = CGRect(x: frame.minX, y: top - frame.maxY, width: frame.width, height: frame.height)
            live[id] = (pid, cocoa)
            if hit == nil, cocoa.insetBy(dx: -2, dy: -2).contains(point) { hit = id }
        }
        guard let hit, let active = records[hit],
              let screen = screens.first(where: { SpatialDockController.displayID($0) == active.display }),
              LinkedWindowTiling.near(SpatialDockWorkArea.shared.visibleFrame(for: screen), active.workArea) else { return }
        let eligible = records.values.filter { record in
            guard record.space == active.space, record.display == active.display,
                  let actual = live[record.id], actual.0 == record.pid,
                  LinkedWindowTiling.near(actual.1, record.frame) else { return false }
            return Self.validScope(record, displays: displays)
        }
        guard let geometry = LinkedWindowTiling.begin(activeID: hit, point: point, tiles: eligible.map(\.tile)) else { return }
        let members = eligible.filter { geometry.sides[$0.id] != nil }
        let token = epoch.advance()
        drag = Drag(
            token: token,
            geometry: geometry,
            records: Dictionary(uniqueKeysWithValues: members.map { ($0.id, $0) }),
            displays: displays,
            primaryTop: top,
            expected: Dictionary(uniqueKeysWithValues: members.map { ($0.id, $0.frame) }),
            lastDivider: geometry.seam,
            startPoint: point,
            latestPoint: point
        )
    }

    private func request(final: Bool) {
        guard drag != nil else { return }
        pending = true
        pendingFinal = pendingFinal || final
        guard !updating, !scheduled else { return }
        let delay = final ? 0 : max(0, 1.0 / 60 - (ProcessInfo.processInfo.systemUptime - lastUpdate))
        if delay > 0 {
            scheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self else { return }
                self.scheduled = false
                self.launch()
            }
        } else {
            launch()
        }
    }

    private func launch() {
        guard !updating, pending, drag != nil else { return }
        let final = pendingFinal
        pending = false
        pendingFinal = false
        updating = true
        lastUpdate = ProcessInfo.processInfo.systemUptime
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.update(final: final)
            self.updating = false
            if self.pending { self.request(final: self.pendingFinal) }
        }
    }

    private func update(final: Bool) async {
        guard var state = drag, let active = state.records[state.geometry.activeID] else { return }
        guard let screen = NSScreen.screens.first(where: { SpatialDockController.displayID($0) == active.display }),
              LinkedWindowTiling.near(SpatialDockWorkArea.shared.visibleFrame(for: screen), active.workArea),
              let observed = await read(active, state: state) else {
            softAbort(state)
            return
        }
        guard epoch.matches(state.token) else { return }
        guard let plan = state.geometry.plan(observed: observed) else {
            softAbort(state)
            return
        }

        let p = drag?.latestPoint ?? state.latestPoint
        let mouseDelta = state.geometry.axis == .horizontal ? p.x - state.startPoint.x : p.y - state.startPoint.y
        let edgeDelta = plan.divider - state.geometry.seam
        if abs(edgeDelta) > 3 && (edgeDelta * mouseDelta < 0 || abs(edgeDelta) > abs(mouseDelta) + 8) {
            if final { softAbort(state) }
            return
        }

        let siblings = state.records.values.filter { $0.id != active.id }.sorted { $0.id < $1.id }
        for item in siblings {
            guard let frame = await read(item, state: state), epoch.matches(state.token),
                  let expected = state.expected[item.id], LinkedWindowTiling.near(frame, expected) else {
                softAbort(state)
                return
            }
        }

        let blocked = state.blockedDivider.map {
            ($0 > state.lastDivider && plan.divider >= $0 - 1) || ($0 < state.lastDivider && plan.divider <= $0 + 1)
        } ?? false
        var success = !blocked
        var unreadableWrite = false
        var written: [(LinkedTileRecord, CGRect, CGRect)] = []
        if !blocked {
            for item in siblings {
                guard let target = plan.frames[item.id], let old = state.expected[item.id],
                      epoch.matches(state.token) else { success = false; break }
                if LinkedWindowTiling.near(target, old, tolerance: 0.7) { continue }
                guard let actual = await write(item, target: target, expected: old, state: state),
                      epoch.matches(state.token) else {
                    success = false; unreadableWrite = true; break
                }
                written.append((item, old, actual))
                if !LinkedWindowTiling.near(actual, target) { success = false; break }
            }
        }
        if success {
            state.lastDivider = plan.divider
            state.blockedDivider = nil
            for (item, _, actual) in written { state.expected[item.id] = actual }
            if let key = seamKey(matching: state.geometry), let panel = dividerPanels[key], panel.isVisible {
                fadeSiblingBridges(except: key)
                let mid = activeSeams[key]?.bridgeMidpoint(at: plan.divider) ?? state.geometry.midpoint(at: plan.divider)
                panel.updateMidpoint(mid)
                let ratios = state.geometry.ratios(at: plan.divider)
                panel.setDragFeedback(lowPercent: ratios.low, highPercent: ratios.high, minSizeClamped: false)
            }
        } else {
            for (item, old, actual) in written.reversed() {
                guard epoch.matches(state.token),
                      let restored = await write(item, target: old, expected: actual, state: state),
                      LinkedWindowTiling.near(restored, old), epoch.matches(state.token) else {
                    softAbort(state); return
                }
                state.expected[item.id] = restored
            }
            if unreadableWrite { softAbort(state); return }
            if !blocked { state.blockedDivider = plan.divider }
        }

        if final {
            guard let activeTarget = state.geometry.frames(at: state.lastDivider)[active.id] else {
                softAbort(state); return
            }
            var actual = observed
            if !LinkedWindowTiling.near(observed, activeTarget) {
                guard let settled = await write(active, target: activeTarget, expected: observed, state: state),
                      LinkedWindowTiling.near(settled, activeTarget), epoch.matches(state.token) else {
                    softAbort(state); return
                }
                actual = settled
            }
            state.expected[active.id] = actual
            for (id, frame) in state.expected { records[id]?.frame = frame }
            for panel in dividerPanels.values { panel.endExternalDragFeedback() }
            restoreSiblingBridges()
            cancelGesture()
            scheduleDetection(delay: 0.12)
        } else {
            if let latest = drag, latest.token == state.token {
                state.latestPoint = latest.latestPoint
                state.didDrag = latest.didDrag
            }
            drag = state
        }
    }

    /// Hides the bridge and schedules re-detection instead of permanently deleting
    /// paired records when a window is temporarily hidden or a read times out.
    private func softAbort(_ state: Drag) {
        guard epoch.matches(state.token) else { return }
        for panel in dividerPanels.values { panel.endExternalDragFeedback() }
        hideAllDividers()
        cancelGesture()
        scheduleDetection(delay: 0.25)
    }

    // MARK: - Window Read / Write (Self-Process AX Safe)

    nonisolated private static func validScope(_ record: LinkedTileRecord, displays: [SpatialDockDisplay]) -> Bool {
        guard let running = NSRunningApplication(processIdentifier: record.pid),
              SpatialDockProcessIdentity.read(running) == record.identity, !running.isHidden,
              SpatialDockSpaceScope.topology(displays: displays)?.contains(where: {
                  $0.display == record.display && $0.isOrdinary && $0.currentID == record.space
              }) == true,
              SpatialDockSpaceScope.spaces(for: [record.id]) == [record.space],
              SpatialDockSpaceScope.workspaceWindowOrder(spaceID: record.space)?.contains(record.id) == true,
              LinkedTileRecord.visibleWindow(id: record.id, pid: record.pid) else { return false }
        return true
    }

    private func native(_ record: LinkedTileRecord) -> NSWindow? {
        guard record.pid == getpid(), let window = record.nativeIdentity?.window,
              NSApp.windows.contains(where: { $0 === window }), !(window is NSPanel), window.isVisible,
              !window.isMiniaturized, window.styleMask.contains(.resizable), !window.styleMask.contains(.fullScreen),
              SpatialDockPolicy.windowID(for: window.windowNumber) == record.id else { return nil }
        return window
    }

    private func read(_ record: LinkedTileRecord, state: Drag) async -> CGRect? {
        guard epoch.matches(state.token) else { return nil }
        if record.handle==nil || record.pid==getpid() {
            guard Self.validScope(record, displays: state.displays) else { return nil }
            return native(record)?.frame
        }
        let gate = epoch, token = state.token, top = state.primaryTop, displays = state.displays
        return await withCheckedContinuation { continuation in
            queue.async {
                guard gate.matches(token), Self.validScope(record, displays: displays),
                      let handle = record.handle, Self.validAX(handle, record: record) else {
                    continuation.resume(returning: nil); return
                }
                continuation.resume(returning: Self.axFrame(handle, top: top))
            }
        }
    }

    private func write(_ record: LinkedTileRecord, target: CGRect, expected: CGRect, state: Drag) async -> CGRect? {
        guard epoch.matches(state.token) else { return nil }
        if record.handle==nil || record.pid==getpid() {
            // Finder X's own windows are resized natively on the main thread, even if a handle was attached.
            guard Self.validScope(record, displays: state.displays), let window = native(record),
                  LinkedWindowTiling.near(window.frame, expected, tolerance: 6) else { return nil }
            window.setFrame(target, display: true, animate: false)
            return window.frame
        }
        let gate = epoch, token = state.token, top = state.primaryTop, displays = state.displays
        return await withCheckedContinuation { continuation in
            queue.async {
                guard gate.matches(token), Self.validScope(record, displays: displays),
                      let handle = record.handle, Self.validAX(handle, record: record),
                      let before = Self.axFrame(handle, top: top),
                      LinkedWindowTiling.near(before, expected, tolerance: 6) else {
                    continuation.resume(returning: nil); return
                }
                var point = CGPoint(x: round(target.origin.x), y: round(top - target.maxY))
                var size = CGSize(width: round(target.width), height: round(target.height))
                guard let posVal = AXValueCreate(.cgPoint, &point),
                      let sizeVal = AXValueCreate(.cgSize, &size) else {
                    continuation.resume(returning: nil); return
                }
                AXUIElementSetMessagingTimeout(handle, 0.12)
                _ = AXUIElementSetAttributeValue(handle, kAXPositionAttribute as CFString, posVal)
                _ = AXUIElementSetAttributeValue(handle, kAXSizeAttribute as CFString, sizeVal)
                _ = AXUIElementSetAttributeValue(handle, kAXPositionAttribute as CFString, posVal)
                continuation.resume(returning: Self.axFrame(handle, top: top))
            }
        }
    }

    nonisolated private static func findAXWindow(id: CGWindowID, pid: pid_t) -> AXUIElement? {
        guard pid != getpid() else { return nil }
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.15)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return nil }
        for win in windows {
            AXUIElementSetMessagingTimeout(win, 0.12)
            if SpatialDockAXWindowID.read(win) == id,
               DockWindowActionExecutor.isStandard(win),
               DockWindowActionExecutor.minimizedState(win) == .visible {
                return win
            }
        }
        return nil
    }

    nonisolated private static func validAX(_ handle: AXUIElement, record: LinkedTileRecord) -> Bool {
        guard record.pid != getpid() else { return false }
        AXUIElementSetMessagingTimeout(handle, 0.12)
        var owner: pid_t = 0, full: CFTypeRef?
        guard AXUIElementGetPid(handle, &owner) == .success, owner == record.pid,
              SpatialDockAXWindowID.read(handle) == record.id,
              DockWindowActionExecutor.isStandard(handle),
              DockWindowActionExecutor.minimizedState(handle) == .visible else { return false }
        _ = AXUIElementCopyAttributeValue(handle, "AXFullScreen" as CFString, &full)
        return (full as? NSNumber)?.boolValue != true
    }

    nonisolated static func axFrame(_ handle: AXUIElement, top: CGFloat) -> CGRect? {
        var p: CFTypeRef?, s: CFTypeRef?
        guard AXUIElementCopyAttributeValue(handle, kAXPositionAttribute as CFString, &p) == .success,
              AXUIElementCopyAttributeValue(handle, kAXSizeAttribute as CFString, &s) == .success,
              let p, let s,
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point),
              AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(x: point.x, y: top - point.y - size.height, width: size.width, height: size.height)
    }

    nonisolated static func axMinimum(_ handle: AXUIElement) -> CGSize {
        var value: CFTypeRef?, size = CGSize.zero
        for key in ["AXMinimumSize", "AXMinSize"] {
            if AXUIElementCopyAttributeValue(handle, key as CFString, &value) == .success, let value,
               CFGetTypeID(value) == AXValueGetTypeID(),
               AXValueGetValue(value as! AXValue, .cgSize, &size),
               size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 {
                return size
            }
        }
        return CGSize(width: 120, height: 80)
    }
}

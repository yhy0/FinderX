import CoreGraphics
import Foundation

// MARK: - Smart Cursor Trajectory Prediction & Spatial Heatmap Avoidance Engine

/// Pure, lightweight online cursor-avoidance engine for the desktop pet.
///
/// Combines three layers with zero offline training and negligible CPU cost:
/// 1. Exponentially-decaying per-screen spatial heatmap (`16 × 10` grid, 3-minute half-life)
///    to steer patrol waypoints away from the user's active working regions.
/// 2. Short-horizon smoothed velocity prediction (`0.45s` lookahead) to anticipate fast
///    cursor sweeps before the pointer reaches the pet.
/// 3. Intent-to-interact detection + hysteresis cooldown so slow, deliberate approaches
///    toward the pet center never flee—preserving effortless petting, right-clicking, and dragging.
final class PetCursorAvoidanceEngine {
    static let shared = PetCursorAvoidanceEngine()

    struct CursorSample: Sendable {
        let point: CGPoint
        let timestamp: TimeInterval
    }

    struct CursorMotionSnapshot: Sendable {
        let currentPoint: CGPoint
        let velocity: CGVector
        let speed: CGFloat
        let isDecelerating: Bool
        let predictedPoint: CGPoint
        let recentClickPoint: CGPoint?
        let recentClickAge: TimeInterval
    }

    enum AvoidanceAction: Equatable, Sendable {
        case none
        case evade(targetOrigin: CGPoint, targetEdge: PetScreenEdge, reason: String)
    }

    struct AvoidanceEvaluation: Equatable, Sendable {
        let action: AvoidanceAction
        let suggestedAlpha: CGFloat
    }

    private struct ScreenHeatGrid {
        static let cols = 16
        static let rows = 10
        static let halfLifeSeconds: TimeInterval = 180.0

        var screenFrame: CGRect
        var cells: [Double]
        var lastDecayTime: TimeInterval

        init(screenFrame: CGRect, now: TimeInterval) {
            self.screenFrame = screenFrame
            self.cells = Array(repeating: 0.0, count: Self.cols * Self.rows)
            self.lastDecayTime = now
        }

        mutating func applyDecay(now: TimeInterval) {
            let dt = now - lastDecayTime
            guard dt > 0.25 else { return }
            let factor = exp(-0.6931471805599453 * dt / Self.halfLifeSeconds)
            for i in cells.indices {
                cells[i] *= factor
                if cells[i] < 0.001 { cells[i] = 0.0 }
            }
            lastDecayTime = now
        }

        mutating func addHeat(at point: CGPoint, weight: Double, now: TimeInterval) {
            applyDecay(now: now)
            guard screenFrame.width > 1, screenFrame.height > 1 else { return }
            let nx = (point.x - screenFrame.minX) / screenFrame.width
            let ny = (point.y - screenFrame.minY) / screenFrame.height
            guard nx >= 0, nx <= 1, ny >= 0, ny <= 1 else { return }

            let cx = min(Self.cols - 1, max(0, Int(nx * CGFloat(Self.cols))))
            let cy = min(Self.rows - 1, max(0, Int(ny * CGFloat(Self.rows))))

            // 3x3 soft kernel so adjacent cells share spatial context smoothly
            for dy in -1...1 {
                for dx in -1...1 {
                    let gx = cx + dx
                    let gy = cy + dy
                    guard gx >= 0, gx < Self.cols, gy >= 0, gy < Self.rows else { continue }
                    let kernel: Double = (dx == 0 && dy == 0) ? 1.0 : ((dx == 0 || dy == 0) ? 0.38 : 0.18)
                    let idx = gy * Self.cols + gx
                    cells[idx] = min(24.0, cells[idx] + weight * kernel)
                }
            }
        }

        func normalizedHeat(at point: CGPoint, now: TimeInterval) -> Double {
            guard screenFrame.width > 1, screenFrame.height > 1 else { return 0.0 }
            let nx = (point.x - screenFrame.minX) / screenFrame.width
            let ny = (point.y - screenFrame.minY) / screenFrame.height
            guard nx >= 0, nx <= 1, ny >= 0, ny <= 1 else { return 0.0 }

            let cx = min(Self.cols - 1, max(0, Int(nx * CGFloat(Self.cols))))
            let cy = min(Self.rows - 1, max(0, Int(ny * CGFloat(Self.rows))))
            let raw = cells[cy * Self.cols + cx]
            let dt = max(0, now - lastDecayTime)
            let decayed = raw * exp(-0.6931471805599453 * dt / Self.halfLifeSeconds)
            // Smooth saturation into [0, 1]
            return 1.0 - exp(-decayed / 6.0)
        }
    }

    private var samples: [CursorSample] = []
    private var smoothedVelocity: CGVector = .zero
    private var previousSpeed: CGFloat = 0
    private var lastClickPoint: CGPoint?
    private var lastClickTime: TimeInterval = 0
    private var lastEvadeTime: TimeInterval = 0
    private var heatGrids: [String: ScreenHeatGrid] = [:]

    private static let maxSampleCount = 10
    private static let sampleWindowSeconds: TimeInterval = 1.2
    private static let lookaheadSeconds: CGFloat = 0.45
    private static let maxLookaheadDistance: CGFloat = 280.0
    private static let evadeCooldownSeconds: TimeInterval = 5.5

    init() {}

    // MARK: - Telemetry Ingestion

    func recordCursorSample(point: CGPoint, timestamp: TimeInterval, screenFrame: CGRect) {
        if let prev = samples.last {
            let dt = timestamp - prev.timestamp
            if dt > 0.005 && dt < 1.2 {
                let dx = point.x - prev.point.x
                let dy = point.y - prev.point.y
                let dist = hypot(dx, dy)
                if dist < 1400.0 {
                    let instVx = dx / CGFloat(dt)
                    let instVy = dy / CGFloat(dt)
                    let alpha: CGFloat = 0.42
                    previousSpeed = hypot(smoothedVelocity.dx, smoothedVelocity.dy)
                    smoothedVelocity = CGVector(
                        dx: smoothedVelocity.dx * (1.0 - alpha) + instVx * alpha,
                        dy: smoothedVelocity.dy * (1.0 - alpha) + instVy * alpha
                    )
                } else {
                    // Display jump / teleport: reset velocity without polluting heat
                    smoothedVelocity = .zero
                    previousSpeed = 0
                }
            } else if dt >= 1.2 {
                smoothedVelocity = .zero
                previousSpeed = 0
            }
        }

        samples.append(CursorSample(point: point, timestamp: timestamp))
        let cutoff = timestamp - Self.sampleWindowSeconds
        if samples.count > Self.maxSampleCount {
            samples.removeFirst(samples.count - Self.maxSampleCount)
        }
        while samples.count > 2, let first = samples.first, first.timestamp < cutoff {
            samples.removeFirst()
        }

        addHeat(at: point, weight: 0.55, timestamp: timestamp, screenFrame: screenFrame)
    }

    func recordClickOrScroll(point: CGPoint, timestamp: TimeInterval, screenFrame: CGRect, isClick: Bool) {
        if isClick {
            lastClickPoint = point
            lastClickTime = timestamp
        }
        addHeat(at: point, weight: isClick ? 3.2 : 1.4, timestamp: timestamp, screenFrame: screenFrame)
    }

    /// Extends the evasion cooldown from the moment a glide finishes so the pet settles calmly.
    func markEvadeCompleted(at now: TimeInterval) {
        lastEvadeTime = max(lastEvadeTime, now)
    }

    func resetForTesting() {
        samples.removeAll()
        smoothedVelocity = .zero
        previousSpeed = 0
        lastClickPoint = nil
        lastClickTime = 0
        lastEvadeTime = 0
        heatGrids.removeAll()
    }

    // MARK: - Prediction & Spatial Heat Query

    func currentMotionSnapshot(now: TimeInterval) -> CursorMotionSnapshot? {
        guard let latest = samples.last else { return nil }
        // Decay velocity if cursor has been still for > 0.25s
        let staleness = max(0, now - latest.timestamp)
        let velDecay: CGFloat = staleness > 0.25 ? CGFloat(exp(-staleness * 4.5)) : 1.0
        let vx = smoothedVelocity.dx * velDecay
        let vy = smoothedVelocity.dy * velDecay
        let speed = hypot(vx, vy)

        var leadDx = vx * Self.lookaheadSeconds
        var leadDy = vy * Self.lookaheadSeconds
        let leadDist = hypot(leadDx, leadDy)
        if leadDist > Self.maxLookaheadDistance, leadDist > 0.01 {
            let scale = Self.maxLookaheadDistance / leadDist
            leadDx *= scale
            leadDy *= scale
        }

        let predicted = CGPoint(x: latest.point.x + leadDx, y: latest.point.y + leadDy)
        let isDecelerating = (previousSpeed > 40.0) && (speed < previousSpeed * 0.78)
        let clickAge = lastClickTime > 0 ? max(0, now - lastClickTime) : 999.0

        return CursorMotionSnapshot(
            currentPoint: latest.point,
            velocity: CGVector(dx: vx, dy: vy),
            speed: speed,
            isDecelerating: isDecelerating,
            predictedPoint: predicted,
            recentClickPoint: lastClickPoint,
            recentClickAge: clickAge
        )
    }

    func normalizedHeat(at point: CGPoint, in screenFrame: CGRect, now: TimeInterval) -> Double {
        let key = screenKey(for: screenFrame)
        return heatGrids[key]?.normalizedHeat(at: point, now: now) ?? 0.0
    }

    /// Lower score = better (cooler & farther from active cursor).
    func scorePerimeterCandidate(
        origin: CGPoint,
        petSize: CGSize,
        screenFrame: CGRect,
        now: TimeInterval
    ) -> Double {
        let center = CGPoint(x: origin.x + petSize.width * 0.5, y: origin.y + petSize.height * 0.5)
        var cost = normalizedHeat(at: center, in: screenFrame, now: now) * 3.0

        if let motion = currentMotionSnapshot(now: now) {
            let safeRadius = max(210.0, hypot(petSize.width, petSize.height) * 0.82)
            let dCur = hypot(center.x - motion.currentPoint.x, center.y - motion.currentPoint.y)
            let dPred = hypot(center.x - motion.predictedPoint.x, center.y - motion.predictedPoint.y)
            let minDist = min(dCur, dPred)
            if minDist < safeRadius {
                let ratio = Double((safeRadius - minDist) / safeRadius)
                cost += 6.0 * ratio * ratio
            } else if minDist < safeRadius * 1.45 {
                let ratio = Double((safeRadius * 1.45 - minDist) / (safeRadius * 0.45))
                cost += 1.2 * ratio
            }
        }
        return cost
    }

    // MARK: - Real-Time Avoidance Decision

    func evaluateAvoidance(
        petFrame: CGRect,
        currentEdge: PetScreenEdge,
        visibleFrame: CGRect,
        screenFrame: CGRect,
        now: TimeInterval,
        isPinnedInterior: Bool
    ) -> AvoidanceEvaluation {
        guard !isPinnedInterior,
              let motion = currentMotionSnapshot(now: now) else {
            return AvoidanceEvaluation(action: .none, suggestedAlpha: 1.0)
        }

        let petCenter = CGPoint(x: petFrame.midX, y: petFrame.midY)
        let safeRadius = max(205.0, hypot(petFrame.width, petFrame.height) * 0.78)
        let dxCur = petCenter.x - motion.currentPoint.x
        let dyCur = petCenter.y - motion.currentPoint.y
        let distCur = hypot(dxCur, dyCur)
        let distPred = hypot(petCenter.x - motion.predictedPoint.x, petCenter.y - motion.predictedPoint.y)

        // Far outside safe zone -> completely calm
        if distCur > safeRadius * 1.15 && distPred > safeRadius * 0.95 {
            return AvoidanceEvaluation(action: .none, suggestedAlpha: 1.0)
        }

        // Intent-to-interact guard: if user hovers slowly over the pet or deliberately slows down
        // aiming straight at the pet center, DO NOT flee so they can pet / click / drag effortlessly.
        let hoverRect = petFrame.insetBy(dx: -14, dy: -14)
        let isHoveringSlowly = hoverRect.contains(motion.currentPoint) && motion.speed < 150.0
        if isHoveringSlowly {
            return AvoidanceEvaluation(action: .none, suggestedAlpha: 1.0)
        }

        if distCur > 1.0 && motion.speed > 10.0 && motion.speed < 230.0 && motion.isDecelerating {
            let toPetCos = (dxCur * motion.velocity.dx + dyCur * motion.velocity.dy) / (distCur * motion.speed)
            if toPetCos > 0.78 {
                return AvoidanceEvaluation(action: .none, suggestedAlpha: 1.0)
            }
        }

        // Determine if cursor is intruding on vision / workspace
        var triggerReason: String?
        let headingTowardPet: Bool = {
            guard distCur > 1.0, motion.speed > 1.0 else { return false }
            let cosAngle = (dxCur * motion.velocity.dx + dyCur * motion.velocity.dy) / (distCur * motion.speed)
            return cosAngle > 0.35
        }()
        if distPred < safeRadius * 0.78 && motion.speed >= 420.0 && headingTowardPet {
            triggerReason = "predicted_sweep"
        } else if distCur < safeRadius * 0.95 {
            let clickedNearbyOutsidePet: Bool = {
                guard motion.recentClickAge < 2.2, let clickPt = motion.recentClickPoint else { return false }
                return !petFrame.contains(clickPt) && hypot(clickPt.x - petCenter.x, clickPt.y - petCenter.y) < safeRadius * 1.15
            }()
            if clickedNearbyOutsidePet {
                triggerReason = "nearby_click"
            } else if !hoverRect.contains(motion.currentPoint) && motion.speed >= 55.0 {
                triggerReason = "cursor_proximity"
            } else if hoverRect.contains(motion.currentPoint) && motion.speed >= 150.0 {
                triggerReason = "fast_pass_over"
            }
        }

        guard let reason = triggerReason else {
            return AvoidanceEvaluation(action: .none, suggestedAlpha: 1.0)
        }

        let suggestedAlpha: CGFloat = (distCur < safeRadius * 0.72) ? 0.42 : 0.78

        // Cooldown prevents jittering back and forth if the user moves cursor rapidly
        guard now - lastEvadeTime >= Self.evadeCooldownSeconds else {
            return AvoidanceEvaluation(action: .none, suggestedAlpha: suggestedAlpha)
        }

        guard let best = chooseBestEscapeSpot(
            petFrame: petFrame,
            currentEdge: currentEdge,
            visibleFrame: visibleFrame,
            screenFrame: screenFrame,
            motion: motion,
            safeRadius: safeRadius,
            now: now
        ) else {
            return AvoidanceEvaluation(action: .none, suggestedAlpha: suggestedAlpha)
        }

        lastEvadeTime = now
        return AvoidanceEvaluation(
            action: .evade(targetOrigin: best.origin, targetEdge: best.edge, reason: reason),
            suggestedAlpha: suggestedAlpha
        )
    }

    // MARK: - Perimeter Escape Planner

    private func chooseBestEscapeSpot(
        petFrame: CGRect,
        currentEdge: PetScreenEdge,
        visibleFrame: CGRect,
        screenFrame: CGRect,
        motion: CursorMotionSnapshot,
        safeRadius: CGFloat,
        now: TimeInterval
    ) -> (origin: CGPoint, edge: PetScreenEdge)? {
        let inset: CGFloat = 8.0
        let minX = visibleFrame.minX + inset
        let maxX = max(minX + 10, visibleFrame.maxX - petFrame.width - inset)
        let minY = visibleFrame.minY + 4.0
        let maxY = max(minY + 10, visibleFrame.maxY - petFrame.height - inset)

        var candidates: [(origin: CGPoint, edge: PetScreenEdge)] = []
        let horizontalSamples = 7
        let verticalSamples = 5

        for i in 0..<horizontalSamples {
            let u = CGFloat(i) / CGFloat(horizontalSamples - 1)
            let x = minX + (maxX - minX) * u
            candidates.append((CGPoint(x: x, y: minY), .bottom))
            candidates.append((CGPoint(x: x, y: maxY), .top))
        }
        for i in 1..<(verticalSamples - 1) {
            let u = CGFloat(i) / CGFloat(verticalSamples - 1)
            let y = minY + (maxY - minY) * u
            candidates.append((CGPoint(x: minX, y: y), .left))
            candidates.append((CGPoint(x: maxX, y: y), .right))
        }

        let curOrigin = petFrame.origin
        var bestCandidate: (origin: CGPoint, edge: PetScreenEdge)?
        var bestScore = Double.infinity

        for cand in candidates {
            let moveDist = hypot(cand.origin.x - curOrigin.x, cand.origin.y - curOrigin.y)
            if moveDist < 90.0 { continue }

            let center = CGPoint(x: cand.origin.x + petFrame.width * 0.5, y: cand.origin.y + petFrame.height * 0.5)
            let dCur = hypot(center.x - motion.currentPoint.x, center.y - motion.currentPoint.y)
            let dPred = hypot(center.x - motion.predictedPoint.x, center.y - motion.predictedPoint.y)
            let minCursorDist = min(dCur, dPred)

            // Strongly prefer spots well outside both current and predicted cursor radius
            var score = normalizedHeat(at: center, in: screenFrame, now: now) * 3.2
            let desiredClearance = safeRadius + 80.0
            if minCursorDist < desiredClearance {
                let ratio = Double((desiredClearance - minCursorDist) / desiredClearance)
                score += 12.0 * ratio * ratio
            }

            // Prefer staying on the same edge for a short graceful sidestep when equally safe
            if cand.edge != currentEdge {
                score += 0.55
            }
            // Prefer reasonable travel distance (avoid racing to opposite corner unless needed)
            score += Double(moveDist) / 1800.0

            if score < bestScore {
                bestScore = score
                bestCandidate = cand
            }
        }

        return bestCandidate
    }

    // MARK: - Helpers

    private func addHeat(at point: CGPoint, weight: Double, timestamp: TimeInterval, screenFrame: CGRect) {
        guard screenFrame.width > 1, screenFrame.height > 1 else { return }
        let key = screenKey(for: screenFrame)
        var grid = heatGrids[key] ?? ScreenHeatGrid(screenFrame: screenFrame, now: timestamp)
        grid.addHeat(at: point, weight: weight, now: timestamp)
        heatGrids[key] = grid
    }

    private func screenKey(for frame: CGRect) -> String {
        "\(Int(frame.origin.x))_\(Int(frame.origin.y))_\(Int(frame.width))x\(Int(frame.height))"
    }
}

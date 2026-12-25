import Foundation
import CoreGraphics

/// Recognition is independent of event frequency: a lateral shake uses peak/valley
/// reversals; a deliberate circular shake uses a bounded, nearly closed winding.
/// Both paths share a once-per-drag activation latch.
struct ShelfShakeRecognizer {
    private var extremum: CGPoint?
    private var direction = 0
    private var turns: [TimeInterval] = []
    private var lastTime: TimeInterval?
    private var circularTrace = ShelfCircularTrace()
    private(set) var activated = false

    mutating func reset() { self = Self() }
    mutating func activate() { activated = true }

    mutating func sample(_ point: CGPoint, at time: TimeInterval) -> Bool {
        guard !activated else { return false }
        if let lastTime, time < lastTime || time - lastTime > 0.24 {
            extremum = nil; direction = 0; turns.removeAll(); circularTrace = ShelfCircularTrace()
        }
        lastTime = time
        if circularTrace.sample(point, at: time) {
            activated = true
            return true
        }
        guard let peak = extremum else { extremum = point; return false }
        let dx = point.x - peak.x
        let dy = abs(point.y - peak.y)
        if direction != 0 && dx * CGFloat(direction) > 0 {
            extremum = point
            return false
        }
        // A 10pt initial excursion and 15pt reversal detect modest deliberate shakes.
        let threshold: CGFloat = direction == 0 ? 10 : 15
        guard abs(dx) >= threshold else { return false }
        guard dy <= abs(dx) * 0.85 + 4 else {
            extremum = point; direction = 0; turns.removeAll()
            return false
        }
        let next = dx > 0 ? 1 : -1
        if direction != 0 {
            turns.append(time)
            turns.removeAll { time - $0 > 0.75 }
        }
        direction = next
        extremum = point
        if turns.count >= 3 {
            activated = true
            return true
        }
        return false
    }
}


/// Detect a deliberate compact circular/elliptical motion without treating an
/// ordinary curved file drag, diagonal movement or cursor jitter as a gesture.
private struct ShelfCircularTrace {
    private struct Sample {
        let point: CGPoint
        let time: TimeInterval
    }
    private var samples: [Sample] = []

    mutating func sample(_ point: CGPoint, at time: TimeInterval) -> Bool {
        // Spatial resampling also deduplicates native source / event-monitor
        // callbacks. No dense unbounded event history or background timer.
        samples.removeAll { time - $0.time > 0.95 }
        if let last = samples.last, distance(last.point, point) < 4 { return false }
        samples.append(Sample(point: point, time: time))
        if samples.count > 160 { samples.removeFirst(samples.count - 160) }
        guard samples.count >= 9 else { return false }
        var minX = point.x, maxX = point.x, minY = point.y, maxY = point.y
        for sample in samples {
            minX = min(minX, sample.point.x); maxX = max(maxX, sample.point.x)
            minY = min(minY, sample.point.y); maxY = max(maxY, sample.point.y)
        }
        guard maxX - minX >= 22, maxY - minY >= 22 else { return false }
        var lastCandidateTime = -Double.infinity
        for start in 0..<(samples.count - 8) {
            let first = samples[start]
            guard time - first.time >= 0.18, distance(first.point, point) <= 20,
                  first.time - lastCandidateTime >= 0.032 else { continue }
            lastCandidateTime = first.time
            if isClosedWinding(from: start, to: samples.count - 1) { return true }
        }
        return false
    }

    private func isClosedWinding(from start: Int, to end: Int) -> Bool {
        let first = samples[start].point
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        var length: CGFloat = 0, twiceArea: CGFloat = 0
        for i in (start + 1)...end {
            let point = samples[i].point
            minX = min(minX, point.x); maxX = max(maxX, point.x)
            minY = min(minY, point.y); maxY = max(maxY, point.y)
            let previous = samples[i - 1].point
            length += distance(previous, point)
            // Translation-invariant shoelace area, relative to first point.
            twiceArea += (previous.x - first.x) * (point.y - first.y) - (previous.y - first.y) * (point.x - first.x)
        }
        let width = maxX - minX, height = maxY - minY
        let diameter = max(width, height), minor = min(width, height)
        guard diameter <= 220, minor >= 22, minor >= diameter * 0.42,
              length >= 75, length >= diameter * 2.2,
              abs(twiceArea) >= 0.64 * width * height,
              distance(first, samples[end].point) <= min(20, max(8, diameter * 0.24)) else { return false }
        var signedTurn: Double = 0, totalTurn: Double = 0
        var previousVector: CGVector?
        for i in (start + 1)...end {
            let point = samples[i].point, previous = samples[i - 1].point
            let vector = CGVector(dx: point.x - previous.x, dy: point.y - previous.y)
            if let old = previousVector {
                let angle = atan2(Double(old.dx * vector.dy - old.dy * vector.dx),
                                  Double(old.dx * vector.dx + old.dy * vector.dy))
                // A reversal on a straight path and crossing scribbles are not
                // smooth circular motion, even when floating-point signs vary.
                guard abs(angle) < 2.35 else { return false }
                signedTurn += angle; totalTurn += abs(angle)
            }
            previousVector = vector
        }
        // Almost a full revolution, in either direction, with predominantly
        // consistent curvature. A semicircle or degenerate backtrack fails.
        return abs(signedTurn) >= 4.9 && abs(signedTurn) >= totalTurn * 0.80
    }

    private func distance(_ lhs: CGPoint, _ rhs: CGPoint) -> CGFloat {
        hypot(lhs.x - rhs.x, lhs.y - rhs.y)
    }
}

enum ShelfInteractionGeometry {
    static func exposedEdge(of screen: CGRect, at point: CGPoint, left: Bool, otherScreens: [CGRect]) -> Bool {
        let x = left ? screen.minX - 2 : screen.maxX + 2
        return !otherScreens.contains { $0 != screen && $0.contains(CGPoint(x: x, y: point.y)) }
    }

    static func compactTarget(near point: CGPoint, within visible: CGRect) -> CGRect {
        let width = min(236, max(80, visible.width - 24))
        let height = min(108, max(34, visible.height - 24))
        let right = point.x + 22
        let x = right + width <= visible.maxX - 12 ? right : point.x - width - 22
        return CGRect(x: min(max(x, visible.minX + 12), visible.maxX - width - 12),
                      y: min(max(point.y - height / 2, visible.minY + 12), visible.maxY - height - 12),
                      width: width, height: height).integral
    }
}

enum ShelfSelectionIdentity {
    static func restoredRows(selected: IndexSet, previous: [UUID], current: [UUID]) -> IndexSet {
        let ids = Set(selected.compactMap { previous.indices.contains($0) ? previous[$0] : nil })
        return IndexSet(current.indices.filter { ids.contains(current[$0]) })
    }
}

enum ShelfCaptureOwnership {
    /// Existing app-generated names and new collision-resistant UUID names only.
    static func isManagedName(_ name: String) -> Bool {
        name.range(of: #"^Screenshot_[0-9]{8}_[0-9]{6}_[0-9]{3}(_[A-Fa-f0-9]{8}-[A-Fa-f0-9]{4}-[A-Fa-f0-9]{4}-[A-Fa-f0-9]{4}-[A-Fa-f0-9]{12})?\.png$"#,
                   options: .regularExpression) != nil
    }
}

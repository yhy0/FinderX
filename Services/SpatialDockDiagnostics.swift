import Foundation

/// Unified native topology has two distinct OS calls plus a Quartz window
/// inventory. Keep worker, queue and main-actor delivery time separate.
struct SpatialDockUnifiedProbeTiming: Sendable {
    let epoch: UInt64
    let submitted: TimeInterval
    let workerStarted: TimeInterval
    var applicationInventory: TimeInterval?
    var topology: TimeInterval?
    var visibleWindows: TimeInterval?
    var verifyTopology: TimeInterval?
    var projection: TimeInterval?
    var workerFinished: TimeInterval = 0
    var delivered: TimeInterval = 0
    var stale = false
    var result = "unavailable"

    private func ms(_ duration: TimeInterval) -> Int { Int(max(0, duration) * 1000) }
    var totalMs: Int { ms(delivered - submitted) }
    var queueMs: Int { ms(workerStarted - submitted) }
    var workerMs: Int { ms(workerFinished - workerStarted) }
    var deliveryMs: Int { ms(delivered - workerFinished) }
    var stages: String {
        func stage(_ value: TimeInterval?) -> String { value.map { String(ms($0)) } ?? "na" }
        return "epoch=\(epoch) submitUptimeMs=\(ms(submitted)) workerStartUptimeMs=\(ms(workerStarted)) workerEndUptimeMs=\(ms(workerFinished)) mainUptimeMs=\(ms(delivered)) queueMs=\(queueMs) workerMs=\(workerMs) applicationInventoryMs=\(stage(applicationInventory)) topologyMs=\(stage(topology)) visibleWindowsMs=\(stage(visibleWindows)) verifyTopologyMs=\(stage(verifyTopology)) projectionMs=\(stage(projection)) deliveryMs=\(deliveryMs) result=\(result) stale=\(stale)"
    }
}

/// A bounded, thread-safe breadcrumb trail, read by the existing watchdog.
/// No stack walking, thread suspension, new polling or file I/O on the main
/// thread. Only the debug-enabled path creates a trace.
final class SpatialDockMainStageTracker: @unchecked Sendable {
    static let shared = SpatialDockMainStageTracker()
    struct Span: Sendable {
        let id: UInt64
        let context: String
        let stage: String
        let started: TimeInterval
        let ended: TimeInterval
        var duration: TimeInterval { max(0, ended - started) }
        var descriptor: String {
            "\(context)/\(stage)@\(Int(started * 1000))ms+\(Int(duration * 1000))ms"
        }
    }
    private struct Active {
        let context: String
        let stage: String
        let started: TimeInterval
    }
    private let lock = NSLock()
    private var sequence: UInt64 = 0
    private var active: [UInt64: Active] = [:]
    private var recent: [Span] = []
    private let capacity: Int
    init(capacity: Int = 64) { self.capacity = max(1, capacity) }

    func begin(context: String, stage: String, at now: TimeInterval) -> UInt64 {
        lock.withLock {
            sequence &+= 1
            active[sequence] = .init(context: context, stage: stage, started: now)
            return sequence
        }
    }

    @discardableResult
    func end(_ id: UInt64, at now: TimeInterval) -> Span? {
        lock.withLock {
            guard let value = active.removeValue(forKey: id) else { return nil }
            let span = Span(id: id, context: value.context, stage: value.stage, started: value.started, ended: max(value.started, now))
            // Only slow spans can explain a watchdog stall. Retaining all
            // tiny phases at steady-state would overwrite useful evidence.
            if span.duration >= 0.020 {
                recent.append(span)
                if recent.count > capacity { recent.removeFirst(recent.count - capacity) }
            }
            return span
        }
    }

    func activeStage(at now: TimeInterval) -> Span? {
        lock.withLock {
            guard let (id, value) = active.max(by: { $0.key < $1.key }) else { return nil }
            return Span(id: id, context: value.context, stage: value.stage, started: value.started, ended: max(value.started, now))
        }
    }

    func overlapping(since start: TimeInterval, until end: TimeInterval) -> [Span] {
        lock.withLock {
            let completed = recent.filter { $0.ended > start && $0.started < end }
            let pending = active.compactMap { id, value -> Span? in
                guard end > start, value.started < end else { return nil }
                return Span(id: id, context: value.context, stage: value.stage, started: value.started, ended: end)
            }
            return (completed + pending).sorted {
                let a = max(0, min($0.ended, end) - max($0.started, start))
                let b = max(0, min($1.ended, end) - max($1.started, start))
                return a == b ? $0.id < $1.id : a > b
            }.prefix(4).map { $0 }
        }
    }
}

/// One ordered main-thread preparation or commit. Repeated stages across
/// displays are accumulated; report the worst individual span separately.
@MainActor
final class SpatialDockMainTrace {
    let context: String
    let started: TimeInterval
    private let tracker: SpatialDockMainStageTracker
    private let clock: () -> TimeInterval
    private var current: UInt64?
    private var totals: [String: TimeInterval] = [:]
    private var worst: SpatialDockMainStageTracker.Span?
    private(set) var finished: TimeInterval?

    init(context: String, tracker: SpatialDockMainStageTracker = .shared,
         clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.context = context; self.tracker = tracker; self.clock = clock; self.started = clock()
    }

    func advance(_ stage: String) {
        guard finished == nil else { return }
        let now = clock()
        closeCurrent(at: now)
        current = tracker.begin(context: context, stage: stage, at: now)
    }

    private func closeCurrent(at now: TimeInterval) {
        guard let id = current else { return }
        current = nil
        guard let span = tracker.end(id, at: now) else { return }
        totals[span.stage, default: 0] += span.duration
        if span.duration > (worst?.duration ?? -1) { worst = span }
    }

    func finish() {
        guard finished == nil else { return }
        let now = clock()
        closeCurrent(at: now)
        finished = now
    }

    var totalMs: Int { Int(max(0, (finished ?? clock()) - started) * 1000) }
    var stages: String {
        let fields = totals.keys.sorted().map { key in "\(key)Ms=\(Int(max(0, totals[key] ?? 0) * 1000))" }
        let tail = worst.map { " longest=\($0.stage) longestMs=\(Int($0.duration * 1000))" } ?? ""
        return "\(context) startUptimeMs=\(Int(started * 1000)) endUptimeMs=\(Int((finished ?? clock()) * 1000)) totalMs=\(totalMs) " + fields.joined(separator: " ") + tail
    }
}

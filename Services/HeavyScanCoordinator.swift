import Foundation

/// Coordinates heavy disk-walking scans across two isolated concurrency lanes:
/// - `.bulkDisk`: full-disk/home-tree crawls (`SpaceScan`, `JunkScan`), max 1 at a time.
/// - `.interactive`: targeted foreground scans (`AppUninstaller`, `OrphanLeftovers`), max 1 at a time.
/// Separating lanes prevents a 2-minute `SpaceScan` from starving an interactive tab for 60+ seconds,
/// while dynamic worker capping keeps combined I/O concurrency thermal-friendly when both lanes run.
final class HeavyScanCoordinator: @unchecked Sendable {
    enum ScanLane: String {
        case bulkDisk
        case interactive
    }

    static let shared = HeavyScanCoordinator()

    private let bulkSemaphore: DispatchSemaphore
    private let interactiveSemaphore: DispatchSemaphore
    private let lock = NSLock()
    private var activeScans: [UUID: (lane: ScanLane, name: String)] = [:]

    init(maxConcurrentScans: Int = 1) {
        let cap = max(1, maxConcurrentScans)
        self.bulkSemaphore = DispatchSemaphore(value: cap)
        self.interactiveSemaphore = DispatchSemaphore(value: cap)
    }

    /// Thermal-friendly worker count cap shared by heavy scanners.
    /// Automatically scales down to at most 2 workers per scan when both lanes are active concurrently.
    static func recommendedWorkerCount(itemCount: Int, maxWorkers: Int = 4) -> Int {
        guard itemCount > 1 else { return max(0, itemCount) }
        let halfCores = max(2, ProcessInfo.processInfo.activeProcessorCount / 2)
        let effectiveMax = shared.activeLaneCount >= 2 ? min(maxWorkers, 2) : maxWorkers
        return min(itemCount, min(halfCores, max(1, effectiveMax)))
    }

    private var activeLaneCount: Int {
        lock.lock()
        let lanes = Set(activeScans.values.map(\.lane)).count
        lock.unlock()
        return lanes
    }

    /// Snapshot of currently executing heavy scan names for watchdog diagnostics.
    var activeScanDescriptions: [String] {
        lock.lock()
        let values = activeScans.values.map(\.name).sorted()
        lock.unlock()
        return values
    }

    /// Runs `work` under the lane's concurrency limit (defaults to `.bulkDisk` for backward compatibility).
    /// Returns `nil` if `control` is cancelled before a permit is acquired.
    @discardableResult
    func run<T>(
        name: String,
        lane: ScanLane = .bulkDisk,
        control: FileOperationCancellation,
        work: () -> T
    ) -> T? {
        let sem = semaphore(for: lane)
        guard acquire(semaphore: sem, name: name, control: control) else { return nil }
        let token = UUID()
        lock.lock()
        activeScans[token] = (lane, name)
        lock.unlock()

        defer {
            lock.lock()
            activeScans.removeValue(forKey: token)
            lock.unlock()
            sem.signal()
        }

        guard !control.isCancelled else { return nil }
        return work()
    }

    private func semaphore(for lane: ScanLane) -> DispatchSemaphore {
        switch lane {
        case .bulkDisk: return bulkSemaphore
        case .interactive: return interactiveSemaphore
        }
    }

    private func acquire(semaphore: DispatchSemaphore, name: String, control: FileOperationCancellation) -> Bool {
        let waitStart = ProcessInfo.processInfo.systemUptime
        while !control.isCancelled {
            if semaphore.wait(timeout: .now() + .milliseconds(100)) == .success {
                let waitedMs = Int((ProcessInfo.processInfo.systemUptime - waitStart) * 1000)
                if waitedMs >= 50 {
                    DebugLog.info("HeavyScan", "\(name) waited \(waitedMs)ms for active scan slot")
                }
                if control.isCancelled {
                    semaphore.signal()
                    return false
                }
                return true
            }
        }
        return false
    }
}

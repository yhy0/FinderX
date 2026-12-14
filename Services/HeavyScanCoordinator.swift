import Foundation

/// Serializes heavy disk-walking scans (`SpaceScan`, `JunkScan`, `AppUninstaller`, `OrphanLeftovers`)
/// so concurrent full-disk scans cannot stack 10+ I/O threads and spike CPU/memory.
/// Cancellation-aware: a queued scan exits immediately if its `FileOperationCancellation` is cancelled while waiting.
final class HeavyScanCoordinator: @unchecked Sendable {
    static let shared = HeavyScanCoordinator(maxConcurrentScans: 1)

    private let semaphore: DispatchSemaphore
    private let lock = NSLock()
    private var activeScans: [UUID: String] = [:]

    init(maxConcurrentScans: Int = 1) {
        self.semaphore = DispatchSemaphore(value: max(1, maxConcurrentScans))
    }

    /// Thermal-friendly worker count cap shared by heavy scanners (2–4 threads).
    static func recommendedWorkerCount(itemCount: Int, maxWorkers: Int = 4) -> Int {
        guard itemCount > 1 else { return max(0, itemCount) }
        let halfCores = max(2, ProcessInfo.processInfo.activeProcessorCount / 2)
        return min(itemCount, min(halfCores, max(1, maxWorkers)))
    }

    /// Snapshot of currently executing heavy scan names for watchdog diagnostics.
    var activeScanDescriptions: [String] {
        lock.lock()
        let values = Array(activeScans.values).sorted()
        lock.unlock()
        return values
    }

    /// Runs `work` under the heavy-scan concurrency limit.
    /// Returns `nil` if `control` is cancelled before a permit is acquired.
    @discardableResult
    func run<T>(
        name: String,
        control: FileOperationCancellation,
        work: () -> T
    ) -> T? {
        guard acquire(name: name, control: control) else { return nil }
        let token = UUID()
        lock.lock()
        activeScans[token] = name
        lock.unlock()

        defer {
            lock.lock()
            activeScans.removeValue(forKey: token)
            lock.unlock()
            semaphore.signal()
        }

        guard !control.isCancelled else { return nil }
        return work()
    }

    private func acquire(name: String, control: FileOperationCancellation) -> Bool {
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

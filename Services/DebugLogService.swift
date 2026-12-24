import AppKit
import Darwin
import Foundation
import OSLog

/// Lightweight, zero-dependency file + OSLog debug logger gated by `AppSettings.shared.debugLoggingEnabled`.
/// When debug logging is disabled, all logging, telemetry timers, and stall watchdogs are completely inactive (zero overhead).
enum DebugLog {
    private static let osLogger = Logger(subsystem: "com.local.FinderX", category: "Debug")
    private static let queue = DispatchQueue(label: "com.local.finderx.debuglog", qos: .utility)
    private static let maxLogFileBytes: UInt64 = 50 * 1024 * 1024

    static var isEnabled: Bool {
        AppSettings.shared.debugLoggingEnabled
    }

    static let logDirectoryURL: URL = {
        let base = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library", isDirectory: true)
        return base.appendingPathComponent("Logs/FinderX", isDirectory: true)
    }()

    static var logFileURL: URL {
        logDirectoryURL.appendingPathComponent("finderx-debug.log")
    }

    static func info(_ category: String, _ message: String) {
        write(level: "INFO", category: category, message: message)
    }

    static func warn(_ category: String, _ message: String) {
        write(level: "WARN", category: category, message: message)
    }

    static func error(_ category: String, _ message: String) {
        write(level: "ERROR", category: category, message: message)
    }

    /// Returns the current process physical footprint (`phys_footprint`) and resident size (`RSS`) in MB.
    static func currentProcessMemory() -> (footprintMB: Double, rssMB: Double) {
        var vmInfo = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<natural_t>.stride)
        let kr = withUnsafeMutablePointer(to: &vmInfo) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return (0, 0) }
        let footprintMB = Double(vmInfo.phys_footprint) / (1024.0 * 1024.0)
        let rssMB = Double(vmInfo.resident_size) / (1024.0 * 1024.0)
        return (footprintMB, rssMB)
    }

    static func currentFootprintMB() -> Double {
        currentProcessMemory().footprintMB
    }

    static func formatMemDelta(startMB: Double, endMB: Double) -> String {
        String(format: "%.1f->%.1fMB (delta=%+.1fMB)", startMB, endMB, endMB - startMB)
    }

    static func syncRuntimeMonitoring() {
        DebugSelfTelemetry.shared.syncState()
    }

    static func stopRuntimeMonitoring() {
        DebugSelfTelemetry.shared.stop()
    }

    static func recordPetFrame(ms: Double) {
        DebugSelfTelemetry.shared.recordPetFrame(ms: ms)
    }

    static func recordPetWorldFrame(ms: Double, actors: Int) {
        DebugSelfTelemetry.shared.recordPetWorldFrame(ms: ms, actors: actors)
    }

    private static func write(level: String, category: String, message: String) {
        guard AppSettings.shared.debugLoggingEnabled else { return }

        switch level {
        case "ERROR":
            osLogger.error("[\(category, privacy: .public)] \(message, privacy: .public)")
        case "WARN":
            osLogger.warning("[\(category, privacy: .public)] \(message, privacy: .public)")
        default:
            osLogger.info("[\(category, privacy: .public)] \(message, privacy: .public)")
        }

        let timestamp = ISO8601DateFormatter.string(
            from: Date(),
            timeZone: .current,
            formatOptions: [.withInternetDateTime, .withFractionalSeconds]
        )
        let line = "[\(timestamp)] [\(level)] [\(category)] \(message)\n"

        queue.async {
            let fm = FileManager.default
            do {
                try fm.createDirectory(at: logDirectoryURL, withIntermediateDirectories: true)
                let url = logFileURL
                if let attrs = try? fm.attributesOfItem(atPath: url.path),
                   let size = attrs[.size] as? UInt64,
                   size >= maxLogFileBytes {
                    let backup = logDirectoryURL.appendingPathComponent("finderx-debug.prev.log")
                    try? fm.removeItem(at: backup)
                    try? fm.moveItem(at: url, to: backup)
                }
                guard let data = line.data(using: .utf8) else { return }
                if fm.fileExists(atPath: url.path) {
                    let handle = try FileHandle(forWritingTo: url)
                    defer { try? handle.close() }
                    try handle.seekToEnd()
                    try handle.write(contentsOf: data)
                } else {
                    try data.write(to: url, options: .atomic)
                }
            } catch {
                // Best-effort logging only
            }
        }
    }
}

// MARK: - Self-Performance Heartbeat, Main-Thread Stall Watchdog & Render Frame Telemetry

/// Pure state helper for deciding whether a main-thread stall probe should be suppressed
/// (e.g. during modal dialogs, menu/drag tracking, system sleep, or the post-wake grace window).
struct MainThreadWatchdogSuppressionState {
    var isSystemAsleep: Bool = false
    var suppressUntilUptime: TimeInterval = 0
    var modalRunLoopDepth: Int = 0
    var trackingRunLoopDepth: Int = 0

    func shouldSuppress(at uptime: TimeInterval) -> Bool {
        isSystemAsleep
            || uptime < suppressUntilUptime
            || modalRunLoopDepth > 0
            || trackingRunLoopDepth > 0
    }

    mutating func markSleepOrSessionResigned() {
        isSystemAsleep = true
    }

    mutating func markWakeOrSessionActive(at uptime: TimeInterval, graceSeconds: TimeInterval = 6.0) {
        isSystemAsleep = false
        suppressUntilUptime = max(suppressUntilUptime, uptime + graceSeconds)
    }

    mutating func enterModalMode() {
        modalRunLoopDepth += 1
    }

    mutating func exitModalMode() {
        modalRunLoopDepth = max(0, modalRunLoopDepth - 1)
    }

    mutating func enterTrackingMode() {
        trackingRunLoopDepth += 1
    }

    mutating func exitTrackingMode() {
        trackingRunLoopDepth = max(0, trackingRunLoopDepth - 1)
    }

    mutating func reset() {
        isSystemAsleep = false
        suppressUntilUptime = 0
        modalRunLoopDepth = 0
        trackingRunLoopDepth = 0
    }
}

private final class DebugSelfTelemetry: @unchecked Sendable {
    static let shared = DebugSelfTelemetry()

    private let lock = NSLock()
    private let monitorQueue = DispatchQueue(label: "com.local.finderx.debug.selfperf", qos: .utility)
    private let watchdogQueue = DispatchQueue(label: "com.local.finderx.debug.watchdog", qos: .utility)

    private var heartbeatTimer: DispatchSourceTimer?
    private var watchdogTimer: DispatchSourceTimer?
    private var isRunning = false
    private var suppression = MainThreadWatchdogSuppressionState()
    private var workspaceObservers: [NSObjectProtocol] = []
    private var modalRunLoopObserver: CFRunLoopObserver?
    private var trackingRunLoopObserver: CFRunLoopObserver?

    private var prevCPUTicks: UInt64 = 0
    private var prevCPUTimeNs: UInt64 = 0
    private let timebaseInfo: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t(numer: 1, denom: 1)
        mach_timebase_info(&info)
        return info
    }()

    // Render frame accumulators (flushed every 60s heartbeat)
    private var petFrames: Int = 0
    private var petTotalMs: Double = 0
    private var petMaxMs: Double = 0
    private var lastPetSlowLogUptime: TimeInterval = 0

    private var worldFrames: Int = 0
    private var worldTotalMs: Double = 0
    private var worldMaxMs: Double = 0
    private var worldLastActors: Int = 0
    private var lastWorldSlowLogUptime: TimeInterval = 0

    private var lastStallLogUptime: TimeInterval = 0

    private init() {}

    func syncState() {
        if AppSettings.shared.debugLoggingEnabled {
            startIfNeeded()
        } else {
            stop()
        }
    }

    func startIfNeeded() {
        lock.lock()
        if isRunning {
            lock.unlock()
            return
        }
        isRunning = true
        suppression.reset()
        resetAccumulatorsLocked()
        lock.unlock()

        installWatchdogEnvironmentObservers()

        // Initialize baseline CPU ticks so the first 60s heartbeat reports accurate CPU%
        if let sample = readOwnTaskInfo() {
            lock.lock()
            prevCPUTicks = sample.cpuTicks
            prevCPUTimeNs = sample.timeNs
            lock.unlock()
        }

        let hb = DispatchSource.makeTimerSource(queue: monitorQueue)
        hb.schedule(deadline: .now() + 60.0, repeating: 60.0, leeway: .seconds(2))
        hb.setEventHandler { [weak self] in
            self?.emitSelfPerfHeartbeat()
        }
        hb.resume()

        let wd = DispatchSource.makeTimerSource(queue: watchdogQueue)
        wd.schedule(deadline: .now() + 1.0, repeating: .milliseconds(500), leeway: .milliseconds(50))
        wd.setEventHandler { [weak self] in
            self?.probeMainThreadStall()
        }
        wd.resume()

        lock.lock()
        if isRunning {
            heartbeatTimer = hb
            watchdogTimer = wd
            lock.unlock()
        } else {
            lock.unlock()
            hb.cancel()
            wd.cancel()
        }
    }

    func stop() {
        lock.lock()
        let hb = heartbeatTimer
        let wd = watchdogTimer
        heartbeatTimer = nil
        watchdogTimer = nil
        isRunning = false
        prevCPUTicks = 0
        prevCPUTimeNs = 0
        suppression.reset()
        resetAccumulatorsLocked()
        lock.unlock()

        hb?.cancel()
        wd?.cancel()
        removeWatchdogEnvironmentObservers()
    }

    private func installWatchdogEnvironmentObservers() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let active = self.isRunning
            let alreadyInstalled = !self.workspaceObservers.isEmpty || self.modalRunLoopObserver != nil
            self.lock.unlock()
            guard active, !alreadyInstalled else { return }

            let nc = NSWorkspace.shared.notificationCenter
            var tokens: [NSObjectProtocol] = []
            for sleepName in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
                let tok = nc.addObserver(forName: sleepName, object: nil, queue: nil) { [weak self] _ in
                    guard let self else { return }
                    self.lock.lock()
                    self.suppression.markSleepOrSessionResigned()
                    self.lock.unlock()
                }
                tokens.append(tok)
            }
            for wakeName in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
                let tok = nc.addObserver(forName: wakeName, object: nil, queue: nil) { [weak self] _ in
                    guard let self else { return }
                    let now = ProcessInfo.processInfo.systemUptime
                    self.lock.lock()
                    self.suppression.markWakeOrSessionActive(at: now, graceSeconds: 6.0)
                    self.lock.unlock()
                }
                tokens.append(tok)
            }

            let activities: CFRunLoopActivity = [.entry, .exit]
            let modalObs = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, activities.rawValue, true, 0) { [weak self] _, activity in
                guard let self else { return }
                self.lock.lock()
                if activity.contains(.entry) {
                    self.suppression.enterModalMode()
                } else if activity.contains(.exit) {
                    self.suppression.exitModalMode()
                }
                self.lock.unlock()
            }
            let trackingObs = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, activities.rawValue, true, 0) { [weak self] _, activity in
                guard let self else { return }
                self.lock.lock()
                if activity.contains(.entry) {
                    self.suppression.enterTrackingMode()
                } else if activity.contains(.exit) {
                    self.suppression.exitTrackingMode()
                }
                self.lock.unlock()
            }

            let mainRL = CFRunLoopGetMain()
            if let modalObs {
                CFRunLoopAddObserver(mainRL, modalObs, CFRunLoopMode(RunLoop.Mode.modalPanel.rawValue as CFString))
            }
            if let trackingObs {
                CFRunLoopAddObserver(mainRL, trackingObs, CFRunLoopMode(RunLoop.Mode.eventTracking.rawValue as CFString))
            }

            self.lock.lock()
            if self.isRunning {
                self.workspaceObservers = tokens
                self.modalRunLoopObserver = modalObs
                self.trackingRunLoopObserver = trackingObs
                self.lock.unlock()
            } else {
                self.lock.unlock()
                for tok in tokens { nc.removeObserver(tok) }
                if let modalObs {
                    CFRunLoopRemoveObserver(mainRL, modalObs, CFRunLoopMode(RunLoop.Mode.modalPanel.rawValue as CFString))
                    CFRunLoopObserverInvalidate(modalObs)
                }
                if let trackingObs {
                    CFRunLoopRemoveObserver(mainRL, trackingObs, CFRunLoopMode(RunLoop.Mode.eventTracking.rawValue as CFString))
                    CFRunLoopObserverInvalidate(trackingObs)
                }
            }
        }
    }

    private func removeWatchdogEnvironmentObservers() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let tokens = self.workspaceObservers
            let modalObs = self.modalRunLoopObserver
            let trackingObs = self.trackingRunLoopObserver
            self.workspaceObservers = []
            self.modalRunLoopObserver = nil
            self.trackingRunLoopObserver = nil
            self.lock.unlock()

            let nc = NSWorkspace.shared.notificationCenter
            for tok in tokens {
                nc.removeObserver(tok)
            }
            let mainRL = CFRunLoopGetMain()
            if let modalObs {
                CFRunLoopRemoveObserver(mainRL, modalObs, CFRunLoopMode(RunLoop.Mode.modalPanel.rawValue as CFString))
                CFRunLoopObserverInvalidate(modalObs)
            }
            if let trackingObs {
                CFRunLoopRemoveObserver(mainRL, trackingObs, CFRunLoopMode(RunLoop.Mode.eventTracking.rawValue as CFString))
                CFRunLoopObserverInvalidate(trackingObs)
            }
        }
    }

    func recordPetFrame(ms: Double) {
        guard AppSettings.shared.debugLoggingEnabled else { return }
        var shouldWarn = false
        let now = ProcessInfo.processInfo.systemUptime

        lock.lock()
        petFrames += 1
        petTotalMs += ms
        if ms > petMaxMs { petMaxMs = ms }
        if ms > 40.0, now - lastPetSlowLogUptime >= 10.0 {
            lastPetSlowLogUptime = now
            shouldWarn = true
        }
        lock.unlock()

        if shouldWarn {
            DebugLog.warn("Render", String(format: "PixelPet slow frame: %.2fms", ms))
        }
    }

    func recordPetWorldFrame(ms: Double, actors: Int) {
        guard AppSettings.shared.debugLoggingEnabled else { return }
        var shouldWarn = false
        let now = ProcessInfo.processInfo.systemUptime

        lock.lock()
        worldFrames += 1
        worldTotalMs += ms
        if ms > worldMaxMs { worldMaxMs = ms }
        worldLastActors = actors
        if ms > 16.0, now - lastWorldSlowLogUptime >= 10.0 {
            lastWorldSlowLogUptime = now
            shouldWarn = true
        }
        lock.unlock()

        if shouldWarn {
            DebugLog.warn("Render", String(format: "PixelPetWorld slow frame: %.2fms (actors=%d)", ms, actors))
        }
    }

    private func resetAccumulatorsLocked() {
        petFrames = 0
        petTotalMs = 0
        petMaxMs = 0
        worldFrames = 0
        worldTotalMs = 0
        worldMaxMs = 0
        worldLastActors = 0
    }

    private func readOwnTaskInfo() -> (cpuTicks: UInt64, timeNs: UInt64, threads: Int)? {
        var ti = proc_taskinfo()
        let stride = Int32(MemoryLayout<proc_taskinfo>.stride)
        guard proc_pidinfo(getpid(), PROC_PIDTASKINFO, 0, &ti, stride) == stride else {
            return nil
        }
        let ticks = ti.pti_total_user &+ ti.pti_total_system
        let nowNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        return (ticks, nowNs, Int(ti.pti_threadnum))
    }

    private func emitSelfPerfHeartbeat() {
        guard AppSettings.shared.debugLoggingEnabled else {
            stop()
            return
        }

        let mem = DebugLog.currentProcessMemory()
        var cpuPct = 0.0
        var threads = 0
        if let sample = readOwnTaskInfo() {
            threads = sample.threads
            let numer = Double(max(1, timebaseInfo.numer))
            let denom = Double(max(1, timebaseInfo.denom))
            lock.lock()
            if prevCPUTimeNs > 0, sample.timeNs > prevCPUTimeNs, sample.cpuTicks >= prevCPUTicks {
                let deltaTicks = Double(sample.cpuTicks - prevCPUTicks)
                let deltaCpuNs = deltaTicks * numer / denom
                let dtNs = Double(sample.timeNs - prevCPUTimeNs)
                if dtNs > 1_000_000 {
                    cpuPct = min(1600.0, max(0.0, (deltaCpuNs / dtNs) * 100.0))
                }
            }
            prevCPUTicks = sample.cpuTicks
            prevCPUTimeNs = sample.timeNs
            lock.unlock()
        }

        lock.lock()
        let pFrames = petFrames
        let pAvg = pFrames > 0 ? (petTotalMs / Double(pFrames)) : 0
        let pMax = petMaxMs
        let wFrames = worldFrames
        let wAvg = wFrames > 0 ? (worldTotalMs / Double(wFrames)) : 0
        let wMax = worldMaxMs
        let wActors = worldLastActors
        resetAccumulatorsLocked()
        lock.unlock()

        DispatchQueue.main.async {
            guard AppSettings.shared.debugLoggingEnabled else { return }
            let visibleList = NSApp.windows.filter(\.isVisible)
            let visibleWindows = visibleList.count
            let petOn = AppSettings.shared.showPixelPet ? 1 : 0
            let widgetsOn = AppSettings.shared.desktopWidgetsEnabled ? 1 : 0
            let worldOn = NSApp.windows.contains { $0.level == .screenSaver && $0.isVisible } ? 1 : 0

            var msg = String(
                format: "footprint=%.1fMB rss=%.1fMB cpu=%.1f%% threads=%d win=%d pet=%d widgets=%d world=%d",
                mem.footprintMB,
                mem.rssMB,
                cpuPct,
                threads,
                visibleWindows,
                petOn,
                widgetsOn,
                worldOn
            )
            if visibleWindows > 12 {
                var counts: [String: Int] = [:]
                for win in visibleList {
                    let cls = String(describing: type(of: win))
                    counts[cls, default: 0] += 1
                }
                let summary = counts
                    .sorted { lhs, rhs in lhs.value != rhs.value ? lhs.value > rhs.value : lhs.key < rhs.key }
                    .prefix(4)
                    .map { "\($0.key):\($0.value)" }
                    .joined(separator: ",")
                msg += " | winTypes=\(summary)"
            }
            if pFrames > 0 || petOn == 1 {
                msg += String(format: " | petDraw(n=%d avg=%.2fms max=%.2fms)", pFrames, pAvg, pMax)
            }
            if wFrames > 0 || worldOn == 1 {
                msg += String(format: " | worldDraw(n=%d avg=%.2fms max=%.2fms actors=%d)", wFrames, wAvg, wMax, wActors)
            }
            DebugLog.info("SelfPerf", msg)
        }
    }

    private func probeMainThreadStall() {
        guard AppSettings.shared.debugLoggingEnabled else {
            stop()
            return
        }

        let probeStartUptime = ProcessInfo.processInfo.systemUptime
        lock.lock()
        let suppressedBefore = suppression.shouldSuppress(at: probeStartUptime)
        lock.unlock()
        if suppressedBefore { return }

        let sem = DispatchSemaphore(value: 0)
        let start = CFAbsoluteTimeGetCurrent()
        DispatchQueue.main.async {
            sem.signal()
        }

        if sem.wait(timeout: .now() + .milliseconds(100)) == .timedOut {
            // Wait up to 10s for main thread to recover so we capture actual stall duration without hanging on exit.
            let recovered = sem.wait(timeout: .now() + .seconds(10)) == .success
            let stallMs = Int((CFAbsoluteTimeGetCurrent() - start) * 1000.0)
            guard AppSettings.shared.debugLoggingEnabled else { return }

            let now = ProcessInfo.processInfo.systemUptime
            var shouldLog = false
            lock.lock()
            let suppressedAfter = suppression.shouldSuppress(at: now)
            if !suppressedAfter, now - lastStallLogUptime >= 5.0 {
                lastStallLogUptime = now
                shouldLog = true
            }
            lock.unlock()

            if shouldLog {
                let activeScans = HeavyScanCoordinator.shared.activeScanDescriptions
                var details: [String] = []
                if !recovered {
                    details.append("still blocked >10s")
                }
                if !activeScans.isEmpty {
                    details.append("scans=\(activeScans.joined(separator: ","))")
                }
                let suffix = details.isEmpty ? "" : " (\(details.joined(separator: "; ")))"
                DebugLog.warn("MainThread", "Main thread stall: \(stallMs)ms\(suffix)")
            }
        }
    }
}

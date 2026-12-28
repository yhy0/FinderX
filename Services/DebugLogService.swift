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
    // Reject a probe that crossed a modal/tracking interval even when both
    // its start and its eventual delivery were outside that interval.
    private(set) var intervalRevision: UInt64 = 0

    func shouldSuppress(at uptime: TimeInterval) -> Bool {
        isSystemAsleep
            || uptime < suppressUntilUptime
            || modalRunLoopDepth > 0
            || trackingRunLoopDepth > 0
    }

    func shouldReportProbe(startRevision:UInt64, at uptime:TimeInterval) -> Bool {
        intervalRevision == startRevision && !shouldSuppress(at: uptime)
    }

    mutating func markSleepOrSessionResigned() {
        intervalRevision &+= 1
        isSystemAsleep = true
    }

    mutating func markWakeOrSessionActive(at uptime: TimeInterval, graceSeconds: TimeInterval = 6.0) {
        intervalRevision &+= 1
        isSystemAsleep = false
        suppressUntilUptime = max(suppressUntilUptime, uptime + graceSeconds)
    }

    mutating func enterModalMode() {
        intervalRevision &+= 1
        modalRunLoopDepth += 1
    }

    mutating func exitModalMode() {
        modalRunLoopDepth = max(0, modalRunLoopDepth - 1)
    }

    mutating func enterTrackingMode() {
        intervalRevision &+= 1
        trackingRunLoopDepth += 1
    }

    mutating func exitTrackingMode() {
        trackingRunLoopDepth = max(0, trackingRunLoopDepth - 1)
    }

    mutating func reset() {
        intervalRevision &+= 1
        isSystemAsleep = false
        suppressUntilUptime = 0
        modalRunLoopDepth = 0
        trackingRunLoopDepth = 0
    }
}

/// Capture thread CPU deltas only when the existing process CPU accounting
/// shows a hot interval. At most one two-sample episode per minute; unlike
/// wall-clock render spans, per-thread CPU counters represent execution.
struct DebugHotThreadTraceGate {
    enum Action: Equatable { case none, begin, finish }
    private var pending = false
    private var nextAllowed: TimeInterval = 0

    mutating func observe(cpuPercent: Double?, at uptime: TimeInterval) -> Action {
        guard let cpuPercent, cpuPercent.isFinite, cpuPercent >= 0 else {
            pending = false
            return .none
        }
        if pending {
            pending = false
            nextAllowed = uptime + 60
            return .finish
        }
        guard uptime >= nextAllowed, cpuPercent >= 90 else { return .none }
        pending = true
        nextAllowed = uptime + 60
        return .begin
    }
}

struct DebugHotThreadCounter: Equatable {
    let id: UInt64
    let name: String
    let cpuNanoseconds: UInt64

    struct Delta: Equatable {
        let id: UInt64
        let name: String
        let oneCorePercent: Double
    }

    /// Do not match across a disappearing thread or a reset counter. The
    /// kernel's 64-bit thread identifier also permits correlation with sample.
    static func hottest(before: [Self], after: [Self], seconds: Double, limit: Int = 6) -> [Delta] {
        guard seconds.isFinite, seconds > 0, limit > 0 else { return [] }
        let prior = Dictionary(before.map { ($0.id, $0.cpuNanoseconds) }, uniquingKeysWith: { _, second in second })
        return Array(after.compactMap { thread -> Delta? in
            guard let old = prior[thread.id], thread.cpuNanoseconds >= old else { return nil }
            let percent = Double(thread.cpuNanoseconds - old) / (seconds * 1_000_000_000) * 100
            guard percent.isFinite, percent >= 5 else { return nil }
            return Delta(id: thread.id, name: thread.name, oneCorePercent: percent)
        }.sorted { a, b in
            a.oneCorePercent == b.oneCorePercent ? a.id < b.id : a.oneCorePercent > b.oneCorePercent
        }.prefix(limit))
    }

    /// No stack unwinding, thread suspension, external profiling subprocess,
    /// or dereference of private dispatch-queue state. Each port and the
    /// returned Mach array are released, including threads outside the cap.
    static func readOwnThreads() -> [Self] {
        var threads: thread_act_array_t?
        var count: mach_msg_type_number_t = 0
        guard task_threads(mach_task_self_, &threads, &count) == KERN_SUCCESS,
              let threads else { return [] }
        defer {
            for i in 0..<Int(count) { mach_port_deallocate(mach_task_self_, threads[i]) }
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: threads),
                          vm_size_t(Int(count) * MemoryLayout<thread_t>.stride))
        }
        var values: [Self] = []
        for i in 0..<min(Int(count), 512) {
            var identity = thread_identifier_info_data_t()
            var size = mach_msg_type_number_t(MemoryLayout<thread_identifier_info_data_t>.stride / MemoryLayout<integer_t>.stride)
            let result = withUnsafeMutablePointer(to: &identity) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(size)) { info in
                    thread_info(threads[i], thread_flavor_t(THREAD_IDENTIFIER_INFO), info, &size)
                }
            }
            guard result == KERN_SUCCESS, identity.thread_id != 0 else { continue }
            var thread = proc_threadinfo()
            let stride = Int32(MemoryLayout<proc_threadinfo>.stride)
            // PROC_PIDLISTTHREADS returns kernel handle addresses, not this
            // thread identifier. PIDTHREADID64INFO explicitly accepts the ID.
            guard proc_pidinfo(getpid(), PROC_PIDTHREADID64INFO, identity.thread_id, &thread, stride) == stride else { continue }
            let name = withUnsafeBytes(of: &thread.pth_name) { bytes in
                String(decoding: bytes.prefix(while: { $0 != 0 }).prefix(48), as: UTF8.self)
                    .map { $0.isNewline || $0.isWhitespace ? "_" : $0 }
            }
            values.append(Self(id: identity.thread_id, name: String(name),
                               cpuNanoseconds: thread.pth_user_time &+ thread.pth_system_time))
        }
        return values
    }
}

private final class DebugSelfTelemetry: @unchecked Sendable {
    static let shared = DebugSelfTelemetry()

    private let lock = NSLock()
    private let monitorQueue = DispatchQueue(label: "com.local.finderx.debug.selfperf", qos: .utility)
    private let watchdogQueue = DispatchQueue(label: "com.local.finderx.debug.watchdog", qos: .utility)

    private var heartbeatTimer: DispatchSourceTimer?
    private var watchdogTimer: DispatchSourceTimer?
    private var hotThreadTimer: DispatchSourceTimer?
    private var hotThreadGate = DebugHotThreadTraceGate()
    private var hotThreadEpoch: UInt64 = 0
    private var hotThreadPrevious: (ticks: UInt64, timeNs: UInt64)?
    private var hotThreadBaseline: (time: TimeInterval, threads: [DebugHotThreadCounter])?
    private var mainThreadID: UInt64 = 0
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
        hotThreadEpoch &+= 1
        hotThreadGate = DebugHotThreadTraceGate()
        hotThreadPrevious = nil
        hotThreadBaseline = nil
        let epoch = hotThreadEpoch
        lock.unlock()

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            var id: UInt64 = 0
            pthread_threadid_np(nil, &id)
            self.lock.lock()
            if self.isRunning && self.hotThreadEpoch == epoch { self.mainThreadID = id }
            self.lock.unlock()
        }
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

        // Independent of a blocked main-thread watchdog. The normal tick is
        // one inexpensive proc_taskinfo read every 3s, debug logging only.
        let hot = DispatchSource.makeTimerSource(queue: monitorQueue)
        hot.schedule(deadline: .now() + 3, repeating: 3.0, leeway: .milliseconds(500))
        hot.setEventHandler { [weak self] in self?.probeHotThreads(epoch: epoch) }
        hot.resume()

        lock.lock()
        if isRunning && hotThreadEpoch == epoch {
            heartbeatTimer = hb
            watchdogTimer = wd
            hotThreadTimer = hot
            lock.unlock()
        } else {
            lock.unlock()
            hb.cancel()
            wd.cancel()
            hot.cancel()
        }
    }

    func stop() {
        lock.lock()
        let hb = heartbeatTimer
        let wd = watchdogTimer
        let hot = hotThreadTimer
        heartbeatTimer = nil
        watchdogTimer = nil
        hotThreadTimer = nil
        hotThreadEpoch &+= 1
        hotThreadGate = DebugHotThreadTraceGate()
        hotThreadPrevious = nil
        hotThreadBaseline = nil
        mainThreadID = 0
        isRunning = false
        prevCPUTicks = 0
        prevCPUTimeNs = 0
        suppression.reset()
        resetAccumulatorsLocked()
        lock.unlock()

        hb?.cancel()
        wd?.cancel()
        hot?.cancel()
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

    private func probeHotThreads(epoch: UInt64) {
        guard AppSettings.shared.debugLoggingEnabled else { return }
        guard let sample = readOwnTaskInfo() else { return }
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        guard isRunning, epoch == hotThreadEpoch else { lock.unlock(); return }
        let prior = hotThreadPrevious
        hotThreadPrevious = (sample.cpuTicks, sample.timeNs)
        var cpuPercent: Double?
        if !suppression.isSystemAsleep, let prior, sample.timeNs > prior.timeNs,
           sample.cpuTicks >= prior.ticks {
            let dt = Double(sample.timeNs - prior.timeNs)
            // A delayed tick after sleep or suspension cannot establish a
            // current sustained spike, so start from fresh counters.
            if dt >= 1_000_000_000, dt <= 10_000_000_000 {
                let delta = Double(sample.cpuTicks - prior.ticks) * Double(max(1, timebaseInfo.numer)) / Double(max(1, timebaseInfo.denom))
                cpuPercent = delta / dt * 100
            }
        }
        let action = hotThreadGate.observe(cpuPercent: cpuPercent, at: now)
        let baseline = hotThreadBaseline
        if action != .begin { hotThreadBaseline = nil }
        let mainID = mainThreadID
        lock.unlock()
        guard action != .none else { return }
        let threads = DebugHotThreadCounter.readOwnThreads()
        let collectedAt = ProcessInfo.processInfo.systemUptime
        lock.lock()
        guard isRunning, epoch == hotThreadEpoch else { lock.unlock(); return }
        if action == .begin {
            hotThreadBaseline = (collectedAt, threads)
            lock.unlock()
            return
        }
        lock.unlock()
        guard let baseline, collectedAt - baseline.time <= 10 else { return }
        let seconds = collectedAt - baseline.time
        let hottest = DebugHotThreadCounter.hottest(before: baseline.threads, after: threads, seconds: seconds)
        // Thread names are optional. IDs correlate with external sample
        // thread headings; an unnamed worker is not assumed to be any feature.
        let top = hottest.map { value in
            let name = value.id == mainID ? "main" : (value.name.isEmpty ? "unnamed" : value.name)
            return String(format: "%llu:%@=%.1f%%", value.id, name, value.oneCorePercent)
        }.joined(separator: ",")
        DebugLog.info("SelfPerf", String(format: "hotCPUTrace interval=%.2fs process=%.1f%% observedThreads=%d->%d top=[%@] (CPU deltas, not stack attribution)",
                                       seconds, cpuPercent ?? 0, baseline.threads.count, threads.count, top))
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
        let probeRevision = suppression.intervalRevision
        lock.unlock()
        if suppressedBefore { return }

        let sem = DispatchSemaphore(value: 0)
        let start = CFAbsoluteTimeGetCurrent()
        DispatchQueue.main.async {
            sem.signal()
        }

        if sem.wait(timeout: .now() + .milliseconds(100)) == .timedOut {
            // Snapshot the active Dock call while the main actor is still
            // delayed, not just after it resumes. Never suspend a thread.
            let dockAtTimeout = SpatialDockMainStageTracker.shared.activeStage(at: ProcessInfo.processInfo.systemUptime)
            // Wait up to 10s for main thread to recover so we capture actual stall duration without hanging on exit.
            let recovered = sem.wait(timeout: .now() + .seconds(10)) == .success
            let stallMs = Int((CFAbsoluteTimeGetCurrent() - start) * 1000.0)
            guard AppSettings.shared.debugLoggingEnabled else { return }

            let now = ProcessInfo.processInfo.systemUptime
            var shouldLog = false
            lock.lock()
            if suppression.shouldReportProbe(startRevision:probeRevision,at:now), now - lastStallLogUptime >= 5.0 {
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
                if let dockAtTimeout { details.append("dockAtTimeout=\(dockAtTimeout.descriptor)") }
                let overlaps = SpatialDockMainStageTracker.shared.overlapping(since: probeStartUptime, until: now)
                if !overlaps.isEmpty {
                    details.append("dockOverlaps=\(overlaps.map(\.descriptor).joined(separator: ","))")
                }
                let suffix = details.isEmpty ? "" : " (\(details.joined(separator: "; ")))"
                DebugLog.warn("MainThread", "Main thread stall: \(stallMs)ms\(suffix)")
            }
        }
    }
}

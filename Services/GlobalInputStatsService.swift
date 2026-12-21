import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Darwin
import Foundation
import IOKit

// MARK: - Live Pulse & Snapshot Models

enum InputPulseKind: Sendable {
    case keyDown(keyCode: UInt16, isRightHalf: Bool)
    case mouseClick(isRight: Bool)
    case scroll
}

struct InputPulseEvent: Sendable {
    let kind: InputPulseKind
    let timestamp: TimeInterval
    let recentKeysPerMinute: Int
}

struct DailyInputRecord: Codable, Equatable {
    var dateKey: String              // "yyyy-MM-dd"
    var keystrokes: Int = 0
    var leftClicks: Int = 0
    var rightClicks: Int = 0
    var scrollEvents: Int = 0
    var mouseDistancePixels: Double = 0
    var hourlyKeystrokes: [Int] = Array(repeating: 0, count: 24)
    var keyCodeCounts: [String: Int] = [:]

    var totalClicks: Int { leftClicks + rightClicks }

    /// Approximate physical cursor travel distance in meters (assuming ~110 pt/inch ≈ 4330 pt/m).
    var mouseDistanceMeters: Double {
        mouseDistancePixels / 4330.0
    }
}

struct KeyCategoryStat: Equatable {
    let label: String
    let count: Int
}

struct SecureInputLockInfo: Equatable, Sendable {
    let pid: pid_t?
    let processName: String?
    let isLoginWindow: Bool

    var displayProcessName: String {
        if let processName, !processName.isEmpty {
            return processName
        }
        return L("未知进程", "Unknown Process")
    }
}

struct InputStatsSnapshot: Equatable {
    let isMonitoring: Bool
    let hasPermission: Bool
    let secureInputLock: SecureInputLockInfo?
    let today: DailyInputRecord
    let recentDays: [DailyInputRecord]     // Up to 7 most recent days including today (oldest -> newest)
    let recent30Days: [DailyInputRecord]   // Up to 30 most recent days including today (oldest -> newest)
    let allRecords: [DailyInputRecord]     // All stored daily records sorted by dateKey ascending
    let keysPerMinute: Int
    let topKeyCategories: [KeyCategoryStat]
}

// MARK: - Dedicated Background CFRunLoop Event Tap Runner

/// Hosts `CGEventTap` on a dedicated lightweight background `Thread` + `CFRunLoop`
/// so WindowServer events are returned in microseconds and NEVER block or contend
/// with Finder X's main AppKit UI RunLoop.
private final class EventTapRunner: @unchecked Sendable {
    private let lock = NSLock()
    private var eventTap: CFMachPort?
    private var runLoop: CFRunLoop?
    private var runLoopSource: CFRunLoopSource?
    private var isStopped = false
    private var lastModifierRawFlags: UInt64 = 0
    private var recentTimeoutTimestamps: [TimeInterval] = []
    private static let maxTimeoutsInWindow = 3
    private static let timeoutWindowSeconds: TimeInterval = 30

    private let onEvent: @Sendable (CGEventType, UInt16, Bool) -> Void
    private let onCircuitBroken: @Sendable () -> Void

    init(
        onEvent: @escaping @Sendable (CGEventType, UInt16, Bool) -> Void,
        onCircuitBroken: @escaping @Sendable () -> Void
    ) {
        self.onEvent = onEvent
        self.onCircuitBroken = onCircuitBroken
    }

    /// Normalizes Apple Silicon / modern Mac Globe keyCode (179) to canonical Fn keyCode (63).
    fileprivate static func normalizedKeyCode(_ keyCode: UInt16) -> UInt16 {
        keyCode == 179 ? 63 : keyCode
    }

    /// Accurately detects press edges for Left/Right modifier keys (including Right ⌘ 54, Right ⌥ 61, and Fn/Globe 63/179)
    /// using IOKit device-dependent modifier bits with fallback to device-independent masks.
    fileprivate static func isModifierPress(
        keyCode: UInt16,
        currentRawFlags cur: UInt64,
        previousRawFlags prev: UInt64
    ) -> Bool {
        let code = normalizedKeyCode(keyCode)
        switch code {
        case 55: // Left Command
            return checkPairedModifier(deviceBit: 0x0000_0008, pairMask: 0x0000_0018, genericBit: CGEventFlags.maskCommand.rawValue, cur: cur, prev: prev)
        case 54: // Right Command
            return checkPairedModifier(deviceBit: 0x0000_0010, pairMask: 0x0000_0018, genericBit: CGEventFlags.maskCommand.rawValue, cur: cur, prev: prev)
        case 58: // Left Option
            return checkPairedModifier(deviceBit: 0x0000_0020, pairMask: 0x0000_0060, genericBit: CGEventFlags.maskAlternate.rawValue, cur: cur, prev: prev)
        case 61: // Right Option
            return checkPairedModifier(deviceBit: 0x0000_0040, pairMask: 0x0000_0060, genericBit: CGEventFlags.maskAlternate.rawValue, cur: cur, prev: prev)
        case 56: // Left Shift
            return checkPairedModifier(deviceBit: 0x0000_0002, pairMask: 0x0000_0006, genericBit: CGEventFlags.maskShift.rawValue, cur: cur, prev: prev)
        case 60: // Right Shift
            return checkPairedModifier(deviceBit: 0x0000_0004, pairMask: 0x0000_0006, genericBit: CGEventFlags.maskShift.rawValue, cur: cur, prev: prev)
        case 59: // Left Control
            return checkPairedModifier(deviceBit: 0x0000_0001, pairMask: 0x0000_2001, genericBit: CGEventFlags.maskControl.rawValue, cur: cur, prev: prev)
        case 62: // Right Control
            return checkPairedModifier(deviceBit: 0x0000_2000, pairMask: 0x0000_2001, genericBit: CGEventFlags.maskControl.rawValue, cur: cur, prev: prev)
        case 57: // Caps Lock (toggles on each press)
            let bit = CGEventFlags.maskAlphaShift.rawValue
            return (cur & bit) != (prev & bit)
        case 63: // Fn / Globe
            let fnBit = CGEventFlags.maskSecondaryFn.rawValue
            return (cur & fnBit) != 0 && (prev & fnBit) == 0
        default:
            return false
        }
    }

    private static func checkPairedModifier(
        deviceBit: UInt64,
        pairMask: UInt64,
        genericBit: UInt64,
        cur: UInt64,
        prev: UInt64
    ) -> Bool {
        // Prefer hardware-specific left/right bit whenever the OS provides device-dependent bits
        if ((cur | prev) & pairMask) != 0 {
            return (cur & deviceBit) != 0 && (prev & deviceBit) == 0
        }
        // Fallback for virtual/remote keyboards that only populate device-independent modifier flags
        return (cur & genericBit) != 0 && (prev & genericBit) == 0
    }

    /// Starts a strictly passive `.listenOnly` CGEventTap asynchronously on a dedicated
    /// background RunLoop. Never uses `.defaultTap` and never blocks the calling thread.
    func startAsync(completion: @escaping @Sendable (Bool) -> Void) {
        let thread = Thread { [self] in
            Thread.current.name = "com.local.FinderX.GlobalInputEventTap"
            let keyOnlyMask: CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.flagsChanged.rawValue)

            let refcon = Unmanaged.passUnretained(self).toOpaque()
            let callback: CGEventTapCallBack = { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let runner = Unmanaged<EventTapRunner>.fromOpaque(userInfo).takeUnretainedValue()
                if type == .tapDisabledByTimeout {
                    runner.handleTimeout()
                    return Unmanaged.passUnretained(event)
                }
                if type == .tapDisabledByUserInput {
                    runner.reEnableTapIfActive()
                    return Unmanaged.passUnretained(event)
                }
                if type == .keyDown {
                    let keyCode = EventTapRunner.normalizedKeyCode(UInt16(event.getIntegerValueField(.keyboardEventKeycode)))
                    let isAutoRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
                    runner.onEvent(.keyDown, keyCode, isAutoRepeat)
                } else if type == .flagsChanged {
                    let keyCode = EventTapRunner.normalizedKeyCode(UInt16(event.getIntegerValueField(.keyboardEventKeycode)))
                    let rawFlags = event.flags.rawValue
                    let prev = runner.lastModifierRawFlags
                    runner.lastModifierRawFlags = rawFlags
                    if EventTapRunner.isModifierPress(keyCode: keyCode, currentRawFlags: rawFlags, previousRawFlags: prev) {
                        runner.onEvent(.keyDown, keyCode, false)
                    }
                }
                return Unmanaged.passUnretained(event)
            }

            // Strictly use passive .listenOnly so WindowServer input delivery can NEVER be stalled.
            guard let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .listenOnly,
                eventsOfInterest: keyOnlyMask,
                callback: callback,
                userInfo: refcon
            ) else {
                completion(false)
                return
            }

            let rl = CFRunLoopGetCurrent()
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)

            self.lock.lock()
            let aborted = self.isStopped
            if !aborted {
                self.eventTap = tap
                self.runLoop = rl
                self.runLoopSource = source
            }
            self.lock.unlock()

            if aborted {
                CFMachPortInvalidate(tap)
                completion(false)
                return
            }

            CFRunLoopAddSource(rl, source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            completion(true)

            CFRunLoopRun()

            self.lock.lock()
            let cleanupTap = self.eventTap
            let cleanupSource = self.runLoopSource
            self.eventTap = nil
            self.runLoopSource = nil
            self.runLoop = nil
            self.lock.unlock()

            if let cleanupTap {
                CGEvent.tapEnable(tap: cleanupTap, enable: false)
                CFMachPortInvalidate(cleanupTap)
            }
            if let cleanupSource {
                CFRunLoopRemoveSource(rl, cleanupSource, .commonModes)
            }
        }
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    private func handleTimeout() {
        let now = Date().timeIntervalSince1970
        lock.lock()
        guard !isStopped, let tap = eventTap else {
            lock.unlock()
            return
        }
        recentTimeoutTimestamps.removeAll { now - $0 > Self.timeoutWindowSeconds }
        recentTimeoutTimestamps.append(now)
        let count = recentTimeoutTimestamps.count
        let shouldBreak = count >= Self.maxTimeoutsInWindow
        if shouldBreak {
            isStopped = true
        }
        let rl = runLoop
        lock.unlock()

        if shouldBreak {
            DebugLog.error("InputStats", "listenOnly CGEventTap timed out \(count) times in \(Int(Self.timeoutWindowSeconds))s; stopping tap and falling back to passive NSEvent monitor")
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            if let rl {
                CFRunLoopStop(rl)
                CFRunLoopWakeUp(rl)
            }
            onCircuitBroken()
        } else {
            DebugLog.warn("InputStats", "listenOnly CGEventTap disabled by timeout (\(count)/\(Self.maxTimeoutsInWindow)); re-enabling")
            CGEvent.tapEnable(tap: tap, enable: true)
        }
    }

    private func reEnableTapIfActive() {
        lock.lock()
        let tap = isStopped ? nil : eventTap
        lock.unlock()
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: true)
        }
    }

    func stop() {
        lock.lock()
        isStopped = true
        let tap = eventTap
        let rl = runLoop
        lock.unlock()

        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let rl {
            CFRunLoopStop(rl)
            CFRunLoopWakeUp(rl)
        }
    }
}

// MARK: - Shared Global Input Monitor & Statistics Service

/// Single shared read-only `CGEventTap` / passive `NSEvent` service powering both Keyboard/Mouse Statistics
/// and Pixel Desktop Pet typing/click animations.
///
/// Privacy invariant: NEVER records characters, text content, or active app titles—
/// only aggregate counts, distances, and coarse key-category tallies.
@MainActor
final class GlobalInputStatsService {
    static let shared = GlobalInputStatsService()

    private var tapRunner: EventTapRunner?
    private var isStartingTap = false
    private var tapCircuitBroken = false
    private var passiveGlobalMouseMonitor: Any?
    private var passiveGlobalKeyMonitor: Any?
    private var passiveLocalMonitor: Any?
    private var lastPassiveModifierRawFlags: UInt64 = 0
    private var lastLocalModifierRawFlags: UInt64 = 0
    private var appDidBecomeActiveObserver: NSObjectProtocol?
    private var workspaceTokens: [NSObjectProtocol] = []
    private var snapshotSubscribers: [UUID: (InputStatsSnapshot) -> Void] = [:]
    private var pulseSubscribers: [UUID: (InputPulseEvent) -> Void] = [:]

    private var recordsByDate: [String: DailyInputRecord] = [:]
    private var lastMousePoint: CGPoint?
    private var stationaryMouseTicks = 0
    private var activeMouseSampleInterval: TimeInterval = 0
    private var lastScrollCountedAt: TimeInterval = 0
    private var recentKeyTimestamps: [TimeInterval] = []
    private let persistenceQueue = DispatchQueue(label: "com.local.FinderX.GlobalInputStats.persistence", qos: .utility)
    private let secureInputQueue = DispatchQueue(label: "com.local.FinderX.GlobalInputStats.secureInput", qos: .utility)
    private var mouseDistanceTimer: Timer?
    private var saveTimer: Timer?
    private var publishTimer: Timer?
    private var isDirty = false
    private var wantsRunning = false
    private var isTerminating = false
    private var isSystemAsleep = false
    private var isScreenAsleep = false
    private var isSessionLocked = false
    private var isSessionOrScreenPaused: Bool {
        isSystemAsleep || isScreenAsleep || isSessionLocked
    }
    private var cachedSecureInputLock: SecureInputLockInfo?
    private var isProbingSecureInput = false
    private var lastSecureInputProbeTime: TimeInterval = 0
    private var lastLoggedSecureInputLock: SecureInputLockInfo?

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.calendar = Calendar(identifier: .gregorian)
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        return df
    }()

    private static let rightHalfKeyCodes: Set<UInt16> = [
        // Y, U, I, O, P, H, J, K, L, N, M, Return, Delete, Brackets, Punctuation, Arrows
        16, 32, 34, 31, 35, 4, 38, 40, 37, 45, 46,
        36, 51, 33, 30, 41, 39, 43, 47, 44, 42,
        24, 27, 25, 29, 28, 26, 22, 123, 124, 125, 126
    ]

    private init() {
        loadFromDisk()
        appDidBecomeActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.wantsRunning, !self.isSessionOrScreenPaused else { return }
                self.startIfPermitted()
                self.refreshSecureInputLockAsync(force: true)
                self.publishSnapshot()
            }
        }
        installWorkspaceObservers()
    }

    private func installWorkspaceObservers() {
        let ws = NSWorkspace.shared.notificationCenter
        let pause: () -> Void = { [weak self] in
            guard let self else { return }
            self.mouseDistanceTimer?.invalidate()
            self.mouseDistanceTimer = nil
            self.activeMouseSampleInterval = 0
            self.publishTimer?.invalidate()
            self.publishTimer = nil
            self.lastMousePoint = nil
            if self.isDirty {
                self.saveToDisk()
            }
        }
        let resumeIfActive: (Bool) -> Void = { [weak self] isWake in
            guard let self, !self.isSessionOrScreenPaused else { return }
            guard self.wantsRunning, !self.isTerminating else { return }
            if isWake {
                self.tapCircuitBroken = false
            }
            self.startTimers()
            self.startIfPermitted()
            self.refreshSecureInputLockAsync(force: true)
        }

        workspaceTokens.append(ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isSystemAsleep = true
                pause()
            }
        })
        workspaceTokens.append(ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isSystemAsleep = false
                resumeIfActive(true)
            }
        })
        workspaceTokens.append(ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isScreenAsleep = true
                pause()
            }
        })
        workspaceTokens.append(ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isScreenAsleep = false
                resumeIfActive(false)
            }
        })
        workspaceTokens.append(ws.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isSessionLocked = true
                pause()
            }
        })
        workspaceTokens.append(ws.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isSystemAsleep = false
                self.isScreenAsleep = false
                self.isSessionLocked = false
                resumeIfActive(false)
            }
        })
    }

    var isMonitoring: Bool {
        (tapRunner != nil || passiveGlobalKeyMonitor != nil)
            && (PermissionManager.isGranted(.accessibility) || PermissionManager.isGranted(.inputMonitoring))
    }

    var hasAccessibilityPermission: Bool {
        PermissionManager.isGranted(.accessibility)
            || PermissionManager.isGranted(.inputMonitoring)
    }

    // MARK: - Subscriptions

    @discardableResult
    func subscribeSnapshots(_ handler: @escaping (InputStatsSnapshot) -> Void) -> UUID {
        let id = UUID()
        snapshotSubscribers[id] = handler
        syncRunningState()
        handler(currentSnapshot())
        return id
    }

    func unsubscribeSnapshots(_ id: UUID) {
        snapshotSubscribers.removeValue(forKey: id)
        syncRunningState()
    }

    @discardableResult
    func subscribeLivePulse(_ handler: @escaping (InputPulseEvent) -> Void) -> UUID {
        let id = UUID()
        pulseSubscribers[id] = handler
        syncRunningState()
        return id
    }

    func unsubscribeLivePulse(_ id: UUID) {
        pulseSubscribers.removeValue(forKey: id)
        syncRunningState()
    }

    // MARK: - Lifecycle

    func syncRunningState() {
        if isTerminating {
            wantsRunning = false
            stop()
            return
        }
        let s = AppSettings.shared
        let featureNeedsTap = s.inputStatsEnabled
            || s.showPixelPet
            || !snapshotSubscribers.isEmpty
            || !pulseSubscribers.isEmpty

        wantsRunning = featureNeedsTap
        if featureNeedsTap {
            startTimers()
            startIfPermitted()
        } else {
            stop()
        }
    }

    func shutdownForTermination() {
        isTerminating = true
        wantsRunning = false
        stop()
    }

    func requestPermissionAndStart() {
        tapCircuitBroken = false
        startTimers()
        startIfPermitted()
        if tapRunner == nil && passiveGlobalKeyMonitor == nil && !isStartingTap {
            if PermissionManager.isAdHocSigned() {
                PermissionManager.resetStalePermissionsAndOpenSettings(for: [.accessibility, .inputMonitoring]) { [weak self] in
                    self?.startIfPermitted()
                    self?.publishSnapshot()
                }
            } else {
                _ = PermissionManager.requestAccessibilityPrompt()
                _ = PermissionManager.requestInputMonitoringPrompt()
                PermissionManager.openSettings(for: .accessibility)
            }
        }
        publishSnapshot()
    }

    func startIfPermitted() {
        guard !isTerminating else { return }
        startTimers()
        installPassiveMouseMonitorsIfNeeded()
        let axGranted = PermissionManager.isGranted(.accessibility)
        let imGranted = PermissionManager.isGranted(.inputMonitoring)

        guard axGranted || imGranted else {
            removePassiveGlobalKeyMonitor()
            tearDownEventTapOnly()
            publishSnapshot()
            return
        }

        // If Input Monitoring is granted and circuit is healthy, prefer passive .listenOnly CGEventTap.
        if imGranted && !tapCircuitBroken && tapRunner == nil && !isStartingTap {
            isStartingTap = true
            let runner = EventTapRunner(
                onEvent: { [weak self] type, keyCode, isAutoRepeat in
                    DispatchQueue.main.async {
                        self?.handleEvent(type: type, keyCode: keyCode, isAutoRepeat: isAutoRepeat)
                    }
                },
                onCircuitBroken: { [weak self] in
                    DispatchQueue.main.async {
                        guard let self else { return }
                        self.tapCircuitBroken = true
                        self.tapRunner = nil
                        if self.wantsRunning && PermissionManager.isGranted(.accessibility) {
                            self.installPassiveGlobalKeyMonitorIfNeeded()
                        }
                        self.publishSnapshot()
                    }
                }
            )
            runner.startAsync { [weak self] started in
                DispatchQueue.main.async {
                    guard let self else {
                        runner.stop()
                        return
                    }
                    self.isStartingTap = false
                    guard self.wantsRunning else {
                        runner.stop()
                        return
                    }
                    if started {
                        self.removePassiveGlobalKeyMonitor()
                        self.tapRunner = runner
                        PermissionManager.recordGrantedPermissionsSnapshot()
                        DebugLog.info("InputStats", "Shared global key monitor started on background RunLoop (mode=listenOnly)")
                    } else {
                        runner.stop()
                        if PermissionManager.isGranted(.accessibility) {
                            self.installPassiveGlobalKeyMonitorIfNeeded()
                        }
                    }
                    self.publishSnapshot()
                }
            }
            return
        }

        // Otherwise (Accessibility-only or tap circuit-broken): use passive non-blocking NSEvent global key monitor.
        // Never fall back to blocking .defaultTap.
        if tapRunner == nil && axGranted && passiveGlobalKeyMonitor == nil {
            installPassiveGlobalKeyMonitorIfNeeded()
            PermissionManager.recordGrantedPermissionsSnapshot()
            publishSnapshot()
        }
    }

    private func tearDownEventTapOnly() {
        isStartingTap = false
        tapRunner?.stop()
        tapRunner = nil
    }

    private func installPassiveGlobalKeyMonitorIfNeeded() {
        guard passiveGlobalKeyMonitor == nil else { return }
        passiveGlobalKeyMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.keyDown, .flagsChanged]
        ) { [weak self] event in
            let eventType = event.type
            let keyCode = EventTapRunner.normalizedKeyCode(event.keyCode)
            let isRepeat = (eventType == .keyDown) ? event.isARepeat : false
            let rawFlags = UInt64(event.modifierFlags.rawValue)
            Task { @MainActor [weak self] in
                guard let self else { return }
                if eventType == .keyDown {
                    self.handleEvent(type: .keyDown, keyCode: keyCode, isAutoRepeat: isRepeat)
                } else if eventType == .flagsChanged {
                    let prev = self.lastPassiveModifierRawFlags
                    self.lastPassiveModifierRawFlags = rawFlags
                    if EventTapRunner.isModifierPress(keyCode: keyCode, currentRawFlags: rawFlags, previousRawFlags: prev) {
                        self.handleEvent(type: .keyDown, keyCode: keyCode, isAutoRepeat: false)
                    }
                }
            }
        }
        DebugLog.info("InputStats", "Shared global key monitor started (mode=passiveNSEvent)")
    }

    private func removePassiveGlobalKeyMonitor() {
        if let m = passiveGlobalKeyMonitor {
            NSEvent.removeMonitor(m)
            passiveGlobalKeyMonitor = nil
        }
    }

    /// Passive AppKit monitors for mouse clicks & scroll (never block or delay UI clicks).
    private func installPassiveMouseMonitorsIfNeeded() {
        if passiveGlobalMouseMonitor == nil {
            passiveGlobalMouseMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown, .scrollWheel]
            ) { [weak self] event in
                let cgType: CGEventType
                switch event.type {
                case .leftMouseDown: cgType = .leftMouseDown
                case .rightMouseDown: cgType = .rightMouseDown
                case .scrollWheel: cgType = .scrollWheel
                default: return
                }
                Task { @MainActor [weak self] in
                    self?.handleEvent(type: cgType, keyCode: 0, isAutoRepeat: false)
                }
            }
        }
        if passiveLocalMonitor == nil {
            passiveLocalMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown, .scrollWheel]
            ) { [weak self] event in
                guard let self else { return event }
                // Avoid double-counting local keys/modifiers when global key CGEventTap is active.
                // (passiveGlobalKeyMonitor only receives events for OTHER apps, so local monitor still counts Finder X keys.)
                if (event.type == .keyDown || event.type == .flagsChanged) && self.tapRunner != nil { return event }
                if event.type == .flagsChanged {
                    let keyCode = EventTapRunner.normalizedKeyCode(event.keyCode)
                    let rawFlags = UInt64(event.modifierFlags.rawValue)
                    let prev = self.lastLocalModifierRawFlags
                    self.lastLocalModifierRawFlags = rawFlags
                    if EventTapRunner.isModifierPress(keyCode: keyCode, currentRawFlags: rawFlags, previousRawFlags: prev) {
                        Task { @MainActor [weak self] in
                            self?.handleEvent(type: .keyDown, keyCode: keyCode, isAutoRepeat: false)
                        }
                    }
                    return event
                }
                let cgType: CGEventType
                switch event.type {
                case .keyDown: cgType = .keyDown
                case .leftMouseDown: cgType = .leftMouseDown
                case .rightMouseDown: cgType = .rightMouseDown
                case .scrollWheel: cgType = .scrollWheel
                default: return event
                }
                let keyCode: UInt16 = (event.type == .keyDown) ? EventTapRunner.normalizedKeyCode(event.keyCode) : 0
                let isRepeat = (event.type == .keyDown) ? event.isARepeat : false
                Task { @MainActor [weak self] in
                    self?.handleEvent(type: cgType, keyCode: keyCode, isAutoRepeat: isRepeat)
                }
                return event
            }
        }
    }

    private func removePassiveMouseMonitors() {
        if let m = passiveGlobalMouseMonitor {
            NSEvent.removeMonitor(m)
            passiveGlobalMouseMonitor = nil
        }
        if let m = passiveLocalMonitor {
            NSEvent.removeMonitor(m)
            passiveLocalMonitor = nil
        }
    }

    func stop() {
        mouseDistanceTimer?.invalidate()
        mouseDistanceTimer = nil
        activeMouseSampleInterval = 0
        stationaryMouseTicks = 0
        saveTimer?.invalidate()
        saveTimer = nil
        publishTimer?.invalidate()
        publishTimer = nil
        removePassiveMouseMonitors()
        removePassiveGlobalKeyMonitor()
        tearDownEventTapOnly()
        lastMousePoint = nil
        if isDirty {
            saveToDisk(sync: true)
        }
    }

    func resetTodayStats() {
        let key = todayKey()
        recordsByDate[key] = DailyInputRecord(dateKey: key)
        recentKeyTimestamps.removeAll()
        isDirty = true
        saveToDisk()
        publishSnapshot()
    }

    func refreshStatus() {
        if wantsRunning {
            startIfPermitted()
        }
        refreshSecureInputLockAsync(force: true)
        publishSnapshot()
    }

    /// Asynchronously probes macOS Secure Event Input off `@MainActor` so `IORegistryEntryCreateCFProperty`
    /// and `proc_pidpath` never stall the UI thread.
    private func refreshSecureInputLockAsync(force: Bool = false) {
        guard !isSessionOrScreenPaused, !isProbingSecureInput else { return }
        let now = Date().timeIntervalSince1970
        if !force && (now - lastSecureInputProbeTime) < 4.0 {
            return
        }
        isProbingSecureInput = true
        lastSecureInputProbeTime = now
        secureInputQueue.async { [weak self] in
            let rawLock = Self.probeSecureInputLockOffMain()
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isProbingSecureInput = false
                let resolved = rawLock.map { self.enrichSecureInputLockOnMain($0) }
                let changed = resolved != self.cachedSecureInputLock
                self.cachedSecureInputLock = resolved
                if resolved != self.lastLoggedSecureInputLock {
                    self.lastLoggedSecureInputLock = resolved
                    if let lock = resolved {
                        let pidText = lock.pid.map { String($0) } ?? "unknown"
                        DebugLog.info("InputStats", "Secure Event Input is locked by \(lock.displayProcessName) (pid=\(pidText)); normal keyDown events are blocked by macOS")
                    } else {
                        DebugLog.info("InputStats", "Secure Event Input lock cleared; normal keyDown monitoring resumed")
                    }
                }
                if changed && !self.snapshotSubscribers.isEmpty {
                    self.publishSnapshot()
                }
            }
        }
    }

    nonisolated private static func probeSecureInputLockOffMain() -> SecureInputLockInfo? {
        let root = IORegistryGetRootEntry(kIOMainPortDefault)
        if root != 0 {
            defer { IOObjectRelease(root) }
            if let users = IORegistryEntryCreateCFProperty(
                root,
                "IOConsoleUsers" as CFString,
                kCFAllocatorDefault,
                0
            )?.takeRetainedValue() as? [[String: Any]] {
                let currentUID = Int(getuid())
                let orderedUsers = users.sorted { lhs, rhs in
                    let lMatch = (lhs["kCGSessionUserIDKey"] as? Int) == currentUID
                    let rMatch = (rhs["kCGSessionUserIDKey"] as? Int) == currentUID
                    if lMatch != rMatch { return lMatch }
                    let lOnConsole = (lhs["kCGSSessionOnConsoleKey"] as? Bool) ?? false
                    let rOnConsole = (rhs["kCGSSessionOnConsoleKey"] as? Bool) ?? false
                    return lOnConsole && !rOnConsole
                }
                for user in orderedUsers {
                    if let rawPID = (user["kCGSSessionSecureInputPID"] as? NSNumber)?.int32Value, rawPID > 0 {
                        let pid = pid_t(rawPID)
                        var pathBuf = [CChar](repeating: 0, count: 4096)
                        let pathLen = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count))
                        let executableName: String? = pathLen > 0
                            ? (String(cString: pathBuf) as NSString).lastPathComponent
                            : nil
                        let isLoginWindow = (executableName?.lowercased() == "loginwindow")
                        return SecureInputLockInfo(
                            pid: pid,
                            processName: isLoginWindow ? "loginwindow" : executableName,
                            isLoginWindow: isLoginWindow
                        )
                    }
                }
            }
        }

        if IsSecureEventInputEnabled() {
            return SecureInputLockInfo(pid: nil, processName: nil, isLoginWindow: false)
        }
        return nil
    }

    private func enrichSecureInputLockOnMain(_ raw: SecureInputLockInfo) -> SecureInputLockInfo {
        guard let pid = raw.pid else { return raw }
        let runningApp = NSRunningApplication(processIdentifier: pid)
        let localizedName = runningApp?.localizedName
        let bundleID = runningApp?.bundleIdentifier
        let isLoginWindow = raw.isLoginWindow || (bundleID == "com.apple.loginwindow")
        let resolvedName: String? = isLoginWindow
            ? "loginwindow"
            : (localizedName?.isEmpty == false ? localizedName : raw.processName)
        return SecureInputLockInfo(
            pid: pid,
            processName: resolvedName,
            isLoginWindow: isLoginWindow
        )
    }

    // MARK: - Event Handling

    private func handleEvent(type: CGEventType, keyCode: UInt16, isAutoRepeat: Bool) {
        let now = Date()
        let nowTs = now.timeIntervalSince1970
        let key = Self.dateFormatter.string(from: now)
        var record = recordsByDate[key] ?? DailyInputRecord(dateKey: key)
        let hour = Calendar.current.component(.hour, from: now)

        switch type {
        case .keyDown:
            if isAutoRepeat { return }
            let normCode = EventTapRunner.normalizedKeyCode(keyCode)
            record.keystrokes += 1
            if record.hourlyKeystrokes.indices.contains(hour) {
                record.hourlyKeystrokes[hour] += 1
            }
            let codeKey = String(normCode)
            record.keyCodeCounts[codeKey, default: 0] += 1
            recordsByDate[key] = record
            isDirty = true

            recentKeyTimestamps.append(nowTs)
            pruneOldKeyTimestamps(now: nowTs)
            let kpm = currentKeysPerMinute(now: nowTs)
            emitPulse(InputPulseEvent(
                kind: .keyDown(keyCode: normCode, isRightHalf: Self.rightHalfKeyCodes.contains(normCode)),
                timestamp: nowTs,
                recentKeysPerMinute: kpm
            ))

        case .leftMouseDown:
            record.leftClicks += 1
            recordsByDate[key] = record
            isDirty = true
            recordAvoidancePointerEvent(timestamp: nowTs, isClick: true)
            emitPulse(InputPulseEvent(
                kind: .mouseClick(isRight: false),
                timestamp: nowTs,
                recentKeysPerMinute: currentKeysPerMinute(now: nowTs)
            ))

        case .rightMouseDown:
            record.rightClicks += 1
            recordsByDate[key] = record
            isDirty = true
            recordAvoidancePointerEvent(timestamp: nowTs, isClick: true)
            emitPulse(InputPulseEvent(
                kind: .mouseClick(isRight: true),
                timestamp: nowTs,
                recentKeysPerMinute: currentKeysPerMinute(now: nowTs)
            ))

        case .scrollWheel:
            // Throttle high-frequency trackpad momentum scroll events (max ~8/sec)
            guard nowTs - lastScrollCountedAt >= 0.12 else { return }
            lastScrollCountedAt = nowTs
            record.scrollEvents += 1
            recordsByDate[key] = record
            isDirty = true
            recordAvoidancePointerEvent(timestamp: nowTs, isClick: false)
            emitPulse(InputPulseEvent(
                kind: .scroll,
                timestamp: nowTs,
                recentKeysPerMinute: currentKeysPerMinute(now: nowTs)
            ))

        default:
            break
        }
    }

    /// Lightweight cursor travel sampling (~6.6 Hz active, 0.60s stationary backoff, paused when locked/asleep).
    private func sampleMouseDistance() {
        guard !isSessionOrScreenPaused else { return }
        let loc = NSEvent.mouseLocation
        let nowTs = Date().timeIntervalSince1970
        if let screenFrame = screenFrameContaining(point: loc) {
            PetCursorAvoidanceEngine.shared.recordCursorSample(point: loc, timestamp: nowTs, screenFrame: screenFrame)
        }
        var moved = false
        if let prev = lastMousePoint {
            let dx = Double(loc.x - prev.x)
            let dy = Double(loc.y - prev.y)
            let dist = hypot(dx, dy)
            // Ignore zero movement or sudden cross-display jumps (> 1200pt in one tick)
            if dist > 1.0 && dist < 1200.0 {
                moved = true
                let key = Self.dateFormatter.string(from: Date())
                var record = recordsByDate[key] ?? DailyInputRecord(dateKey: key)
                record.mouseDistancePixels += dist
                recordsByDate[key] = record
                isDirty = true
            }
        }
        lastMousePoint = loc
        if moved {
            stationaryMouseTicks = 0
            scheduleMouseDistanceTimer(interval: 0.15)
        } else {
            stationaryMouseTicks &+= 1
            if stationaryMouseTicks >= 14 {
                scheduleMouseDistanceTimer(interval: 0.60)
            }
        }
    }

    private func recordAvoidancePointerEvent(timestamp: TimeInterval, isClick: Bool) {
        let loc = NSEvent.mouseLocation
        if let screenFrame = screenFrameContaining(point: loc) {
            PetCursorAvoidanceEngine.shared.recordClickOrScroll(point: loc, timestamp: timestamp, screenFrame: screenFrame, isClick: isClick)
        }
    }

    private func screenFrameContaining(point: CGPoint) -> CGRect? {
        if let exact = NSScreen.screens.first(where: { $0.frame.contains(point) }) {
            return exact.frame
        }
        return (NSScreen.main ?? NSScreen.screens.first)?.frame
    }

    private func emitPulse(_ pulse: InputPulseEvent) {
        guard !pulseSubscribers.isEmpty else { return }
        for handler in pulseSubscribers.values {
            handler(pulse)
        }
    }

    private func pruneOldKeyTimestamps(now: TimeInterval) {
        let cutoff = now - 15.0
        if let firstValid = recentKeyTimestamps.firstIndex(where: { $0 >= cutoff }) {
            if firstValid > 0 {
                recentKeyTimestamps.removeFirst(firstValid)
            }
        } else {
            recentKeyTimestamps.removeAll(keepingCapacity: true)
        }
    }

    private func currentKeysPerMinute(now: TimeInterval) -> Int {
        pruneOldKeyTimestamps(now: now)
        // 15-second sliding window projected to keys per minute
        return recentKeyTimestamps.count * 4
    }

    // MARK: - Timers & Publishing

    private func scheduleMouseDistanceTimer(interval: TimeInterval) {
        guard !isSessionOrScreenPaused else { return }
        if mouseDistanceTimer != nil && abs(activeMouseSampleInterval - interval) < 0.01 {
            return
        }
        mouseDistanceTimer?.invalidate()
        activeMouseSampleInterval = interval
        let mTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.sampleMouseDistance()
            }
        }
        mTimer.tolerance = interval >= 0.5 ? 0.2 : 0.05
        mouseDistanceTimer = mTimer
    }

    private func startTimers() {
        if !isSessionOrScreenPaused {
            scheduleMouseDistanceTimer(interval: stationaryMouseTicks >= 14 ? 0.60 : 0.15)
        }

        if !isSessionOrScreenPaused && publishTimer == nil {
            let pTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, !self.isSessionOrScreenPaused else { return }
                    if self.tapRunner == nil && self.passiveGlobalKeyMonitor == nil && self.wantsRunning {
                        self.startIfPermitted()
                    }
                    if !self.snapshotSubscribers.isEmpty {
                        self.refreshSecureInputLockAsync()
                        self.publishSnapshot()
                    }
                }
            }
            pTimer.tolerance = 0.3
            publishTimer = pTimer
        }

        if saveTimer == nil {
            let sTimer = Timer.scheduledTimer(withTimeInterval: 30.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.isDirty else { return }
                    self.saveToDisk()
                }
            }
            sTimer.tolerance = 5.0
            saveTimer = sTimer
        }
    }

    func currentSnapshot() -> InputStatsSnapshot {
        let now = Date()
        let key = Self.dateFormatter.string(from: now)
        let today = recordsByDate[key] ?? DailyInputRecord(dateKey: key)

        let cal = Calendar.current
        var recent30: [DailyInputRecord] = []
        recent30.reserveCapacity(30)
        for offset in stride(from: -29, through: 0, by: 1) {
            if let date = cal.date(byAdding: .day, value: offset, to: now) {
                let dKey = Self.dateFormatter.string(from: date)
                recent30.append(recordsByDate[dKey] ?? DailyInputRecord(dateKey: dKey))
            }
        }
        let recent = Array(recent30.suffix(7))

        var allRecords = recordsByDate.values.sorted { $0.dateKey < $1.dateKey }
        if recordsByDate[key] == nil {
            allRecords.append(today)
        }

        return InputStatsSnapshot(
            isMonitoring: isMonitoring,
            hasPermission: hasAccessibilityPermission,
            secureInputLock: cachedSecureInputLock,
            today: today,
            recentDays: recent,
            recent30Days: recent30,
            allRecords: allRecords,
            keysPerMinute: currentKeysPerMinute(now: now.timeIntervalSince1970),
            topKeyCategories: Self.categorizeKeyCodes(today.keyCodeCounts)
        )
    }

    private func publishSnapshot() {
        guard !snapshotSubscribers.isEmpty else { return }
        let snap = currentSnapshot()
        for handler in snapshotSubscribers.values {
            handler(snap)
        }
    }

    private static func categorizeKeyCodes(_ counts: [String: Int]) -> [KeyCategoryStat] {
        var letters = 0
        var space = 0
        var enter = 0
        var backspace = 0
        var arrows = 0
        var numbers = 0

        let letterCodes: Set<Int> = [0,1,2,3,4,5,6,7,8,9,11,12,13,14,15,16,17,31,32,34,35,37,38,40,45,46]
        let numberCodes: Set<Int> = [18,19,20,21,22,23,25,26,28,29]
        let arrowCodes: Set<Int> = [123,124,125,126]

        for (raw, count) in counts {
            guard let code = Int(raw) else { continue }
            if letterCodes.contains(code) {
                letters += count
            } else if code == 49 {
                space += count
            } else if code == 36 || code == 76 {
                enter += count
            } else if code == 51 || code == 117 {
                backspace += count
            } else if arrowCodes.contains(code) {
                arrows += count
            } else if numberCodes.contains(code) {
                numbers += count
            }
        }

        let all = [
            KeyCategoryStat(label: L("字母", "Letters"), count: letters),
            KeyCategoryStat(label: L("空格", "Space"), count: space),
            KeyCategoryStat(label: L("退格", "Delete"), count: backspace),
            KeyCategoryStat(label: L("回车", "Return"), count: enter),
            KeyCategoryStat(label: L("方向", "Arrows"), count: arrows),
            KeyCategoryStat(label: L("数字", "Numbers"), count: numbers)
        ]
        return all.filter { $0.count > 0 }.sorted { $0.count > $1.count }
    }

    // MARK: - Persistence

    private func todayKey() -> String {
        Self.dateFormatter.string(from: Date())
    }

    private var storageURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("FinderX/input_stats.json")
    }

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode([String: DailyInputRecord].self, from: data) else {
            return
        }
        recordsByDate = decoded
    }

    func saveToDisk(sync: Bool = false) {
        let snapshot = recordsByDate
        let url = storageURL
        isDirty = false
        let work: @Sendable () -> Void = {
            let dir = url.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
        if sync {
            persistenceQueue.sync(execute: work)
        } else {
            persistenceQueue.async(execute: work)
        }
    }
}

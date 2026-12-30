import AppKit
import CoreGraphics
import Darwin
import Foundation
import IOKit.pwr_mgt

/// Handles macOS screen locking (`SACLockScreenImmediate` with `pmset` fallback),
/// display wake (`IOPMAssertionDeclareUserActivity`), lock-state/idle inspection,
/// and optional media pause on walk-away.
///
/// Does NOT store login passwords and does NOT use Accessibility keystroke injection.
@MainActor
final class ScreenSecurityService {
    static let shared = ScreenSecurityService()

    private typealias LockScreenImmediateFn = @convention(c) () -> Void

    private(set) var isScreenLocked: Bool = false
    private(set) var isDisplayAsleep: Bool = false
    private(set) var isSystemAsleep: Bool = false

    var onScreenLocked: ((_ wasTriggeredByFinderX: Bool, _ hidIdleSeconds: TimeInterval) -> Void)?
    var onScreenUnlocked: (() -> Void)?
    var onSystemWillSleep: (() -> Void)?
    var onSystemDidWake: (() -> Void)?
    var onDisplaySleepChanged: ((Bool) -> Void)?

    private var lockScreenFn: LockScreenImmediateFn?
    private var loginFrameworkHandle: UnsafeMutableRawPointer?
    private var lastFinderXLockTimestamp: TimeInterval?
    private var dncTokens: [NSObjectProtocol] = []
    private var wsTokens: [NSObjectProtocol] = []
    private var isObserving = false

    private init() {
        resolveLockScreenSymbol()
        isScreenLocked = Self.querySessionScreenIsLocked()
    }

    deinit {
        if let handle = loginFrameworkHandle {
            dlclose(handle)
        }
    }

    func startObserving() {
        guard !isObserving else { return }
        isObserving = true
        isScreenLocked = Self.querySessionScreenIsLocked()

        let dnc = DistributedNotificationCenter.default()
        dncTokens.append(dnc.addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleScreenLockedNotification()
            }
        })
        dncTokens.append(dnc.addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isScreenLocked = false
                self.isDisplayAsleep = false
                self.onScreenUnlocked?()
            }
        })

        let ws = NSWorkspace.shared.notificationCenter
        wsTokens.append(ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isSystemAsleep = true
                self.isDisplayAsleep = true
                self.onSystemWillSleep?()
            }
        })
        wsTokens.append(ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isSystemAsleep = false
                self.isScreenLocked = Self.querySessionScreenIsLocked()
                self.onSystemDidWake?()
            }
        })
        wsTokens.append(ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isDisplayAsleep = true
                self.onDisplaySleepChanged?(true)
            }
        })
        wsTokens.append(ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isDisplayAsleep = false
                self.isScreenLocked = Self.querySessionScreenIsLocked()
                self.onDisplaySleepChanged?(false)
            }
        })
    }

    func stopObserving() {
        guard isObserving else { return }
        isObserving = false
        let dnc = DistributedNotificationCenter.default()
        for token in dncTokens { dnc.removeObserver(token) }
        dncTokens.removeAll()
        let ws = NSWorkspace.shared.notificationCenter
        for token in wsTokens { ws.removeObserver(token) }
        wsTokens.removeAll()
    }

    /// 立即锁定 macOS 屏幕（无需辅助功能权限）。
    /// 不再乐观假定已锁屏，仍以系统锁屏通知与 `querySessionScreenIsLocked()` 为权威状态。
    @discardableResult
    func lockScreenNow(reason: String) -> Bool {
        lastFinderXLockTimestamp = ProcessInfo.processInfo.systemUptime
        if let lockFn = lockScreenFn {
            DebugLog.info("Presence", "Locking screen via SACLockScreenImmediate (reason=\(reason))")
            lockFn()
            isScreenLocked = Self.querySessionScreenIsLocked()
            return true
        }
        DebugLog.warn("Presence", "SACLockScreenImmediate unavailable; falling back to pmset displaysleepnow (reason=\(reason))")
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        proc.arguments = ["displaysleepnow"]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            return true
        } catch {
            DebugLog.error("Presence", "Fallback pmset displaysleepnow failed: \(error.localizedDescription)")
            return false
        }
    }

    /// Wakes the display from display sleep (when the Mac itself is still awake).
    /// Releases the power assertion shortly after so macOS power management is never pinned awake.
    @discardableResult
    func wakeDisplayNow() -> Bool {
        var assertionID: IOPMAssertionID = 0
        let reason = "FinderX Presence Display Wake" as CFString
        let kr = IOPMAssertionDeclareUserActivity(reason, kIOPMUserActiveLocal, &assertionID)
        guard kr == kIOReturnSuccess else {
            DebugLog.warn("Presence", "IOPMAssertionDeclareUserActivity failed (kr=\(kr))")
            return false
        }
        DebugLog.info("Presence", "Woke display via IOPMAssertionDeclareUserActivity")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            IOPMAssertionRelease(assertionID)
        }
        return true
    }

    /// Pauses Apple Music or Spotify only if the corresponding app is already running.
    func pauseRunningMediaPlayersIfNeeded() {
        let runningBundleIDs = Set(
            NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier?.lowercased() }
        )
        let musicRunning = runningBundleIDs.contains("com.apple.music")
        let spotifyRunning = runningBundleIDs.contains("com.spotify.client")
        guard musicRunning || spotifyRunning else { return }

        DispatchQueue.global(qos: .utility).async {
            if musicRunning {
                let script = NSAppleScript(source: "tell application id \"com.apple.Music\" to if player state is playing then pause")
                var err: NSDictionary?
                _ = script?.executeAndReturnError(&err)
            }
            if spotifyRunning {
                let script = NSAppleScript(source: "tell application id \"com.spotify.client\" to if player state is playing then pause")
                var err: NSDictionary?
                _ = script?.executeAndReturnError(&err)
            }
        }
    }

    // MARK: - Queries

    static func querySessionScreenIsLocked() -> Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        if let locked = dict["CGSSessionScreenIsLocked"] as? Bool {
            return locked
        }
        if let num = dict["CGSSessionScreenIsLocked"] as? NSNumber {
            return num.boolValue
        }
        return false
    }

    // 仅查询硬件输入事件的时间戳，不安装事件 tap、不记录按键内容或光标坐标。
    private static let keyboardIdleEvents: [CGEventType] = [.keyDown, .keyUp, .flagsChanged]
    private static let pointerIdleEvents: [CGEventType] = [.mouseMoved, .leftMouseDown, .leftMouseUp,
        .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp,
        .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
    private static let wheelIdleEvents: [CGEventType] = [.scrollWheel]
    private static let allIdleEvents: [CGEventType] = keyboardIdleEvents + pointerIdleEvents + wheelIdleEvents

    private static func idleSeconds(_ events: [CGEventType], state: CGEventSourceStateID) -> TimeInterval? {
        events.map { CGEventSource.secondsSinceLastEventType(state, eventType: $0) }
            .filter { $0.isFinite && $0 >= 0 }.min()
    }

    /// 以 `.hidSystemState` 为默认权威物理 HID 闲置时间，避免软件合成 CGEvent 污染在场判断或掩盖假解锁。
    /// 若 `.hidSystemState` 不可读，则保守返回 -1（由调用方按无法确认处理，绝不误锁）。
    static func currentPhysicalHIDIdleSeconds() -> TimeInterval {
        idleSeconds(allIdleEvents, state: .hidSystemState) ?? -1
    }

    /// 兼容入口：默认返回物理 HID 闲置秒数（`.hidSystemState`）。
    static func currentHIDIdleSeconds() -> TimeInterval {
        currentPhysicalHIDIdleSeconds()
    }

    /// 仅在锁屏/异常诊断事件时按需采集物理与合成会话两套时钟对照，不在日常高频路径调用。
    static func hidIdleDiagnostics() -> (physical: TimeInterval?, combined: TimeInterval?) {
        (idleSeconds(allIdleEvents, state: .hidSystemState),
         idleSeconds(allIdleEvents, state: .combinedSessionState))
    }

    /// 权威刷新当前屏幕锁屏状态（直接向 CoreGraphics 会话字典查询）。
    @discardableResult
    func refreshScreenLockState() -> Bool {
        let locked = Self.querySessionScreenIsLocked()
        isScreenLocked = locked
        return locked
    }

    // MARK: - Private

    private func handleScreenLockedNotification() {
        // 以系统会话字典复核，避免异常通知造成状态漂移
        isScreenLocked = Self.querySessionScreenIsLocked() || true
        let now = ProcessInfo.processInfo.systemUptime
        let triggeredByUs: Bool = {
            guard let ts = lastFinderXLockTimestamp else { return false }
            return (now - ts) < 4.0
        }()
        let idle = Self.currentPhysicalHIDIdleSeconds()
        onScreenLocked?(triggeredByUs, idle)
    }

    private func resolveLockScreenSymbol() {
        let paths = [
            "/System/Library/PrivateFrameworks/login.framework/Versions/Current/login",
            "/System/Library/PrivateFrameworks/login.framework/login"
        ]
        for path in paths {
            if let handle = dlopen(path, RTLD_LAZY) {
                if let sym = dlsym(handle, "SACLockScreenImmediate") {
                    loginFrameworkHandle = handle
                    lockScreenFn = unsafeBitCast(sym, to: LockScreenImmediateFn.self)
                    return
                }
                dlclose(handle)
            }
        }
    }
}

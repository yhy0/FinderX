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

    /// Locks the macOS screen immediately without requiring Accessibility permission.
    @discardableResult
    func lockScreenNow(reason: String) -> Bool {
        lastFinderXLockTimestamp = ProcessInfo.processInfo.systemUptime
        if let lockFn = lockScreenFn {
            DebugLog.info("Presence", "Locking screen via SACLockScreenImmediate (reason=\(reason))")
            lockFn()
            isScreenLocked = true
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

    // Timestamp-only queries; no event tap, key code, cursor coordinates or
    // captured input payload. Reuse groups for concise diagnostic breakdowns.
    private static let keyboardIdleEvents: [CGEventType] = [.keyDown, .keyUp, .flagsChanged]
    private static let pointerIdleEvents: [CGEventType] = [.mouseMoved, .leftMouseDown, .leftMouseUp,
        .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp,
        .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
    private static let wheelIdleEvents: [CGEventType] = [.scrollWheel]

    private static func idleSeconds(_ events: [CGEventType], state: CGEventSourceStateID = .combinedSessionState) -> TimeInterval? {
        events.map { CGEventSource.secondsSinceLastEventType(state, eventType: $0) }
            .filter { $0.isFinite && $0 >= 0 }.min()
    }

    static func currentHIDIdleSeconds() -> TimeInterval {
        idleSeconds(keyboardIdleEvents + pointerIdleEvents + wheelIdleEvents) ?? -1
    }

    /// Extra diagnostics only on an already-due debug trace. The HID system
    /// and combined session clocks can differ; neither proves physical presence.
    static func hidIdleDiagnostics() -> (keyboard: TimeInterval?, pointer: TimeInterval?, wheel: TimeInterval?, hidSystem: TimeInterval?) {
        (idleSeconds(keyboardIdleEvents), idleSeconds(pointerIdleEvents), idleSeconds(wheelIdleEvents),
         idleSeconds(keyboardIdleEvents + pointerIdleEvents + wheelIdleEvents, state: .hidSystemState))
    }

    // MARK: - Private

    private func handleScreenLockedNotification() {
        isScreenLocked = true
        let now = ProcessInfo.processInfo.systemUptime
        let triggeredByUs: Bool = {
            guard let ts = lastFinderXLockTimestamp else { return false }
            return (now - ts) < 4.0
        }()
        let idle = Self.currentHIDIdleSeconds()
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

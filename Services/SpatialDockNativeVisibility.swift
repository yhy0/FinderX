import AppKit
import CoreGraphics
import Foundation
import Security
import Darwin

/// A temporary lease of exactly the native preferences needed for edge suppression.
/// nil means the user had no explicit value; it must be removed, not replaced by a default.
struct SpatialNativeDockPreferences: Codable, Equatable {
    var autohide: Bool?
    var delay: Double?
    // Native fullscreen uses continued edge pressure ("dig"), not autohide-delay.
    var fullscreenDelay: Double? = nil
    static let suppressed = Self(autohide: true, delay: 999, fullscreenDelay: 999)

    /// Restore only values still owned by this lease. A change in System Settings/⌥⌘D
    /// is not a request for Finder X to fight the user or reset unrelated preferences.
    func restoring(original: Self, ownsFullscreenDelay: Bool = true) -> Self {
        var result = self
        if delay == Self.suppressed.delay { result.delay = original.delay }
        if ownsFullscreenDelay, fullscreenDelay == Self.suppressed.fullscreenDelay {
            result.fullscreenDelay = original.fullscreenDelay
        }
        // A newly chosen wake delay is also an explicit change to auto-hide.
        // An original (yet unwritten) value may be present after a partial write.
        let fullscreenUnchanged = !ownsFullscreenDelay || fullscreenDelay == Self.suppressed.fullscreenDelay || fullscreenDelay == original.fullscreenDelay
        if autohide == Self.suppressed.autohide,
           delay == Self.suppressed.delay || delay == original.delay,
           fullscreenUnchanged {
            result.autohide = original.autohide
        }
        return result
    }

    static func decode(autohide: Any?, delay: Any?, fullscreenDelay: Any? = nil) -> Self? {
        var result = Self(autohide: nil, delay: nil)
        if let autohide {
            guard let n = autohide as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return nil }
            result.autohide = n.boolValue
        }
        if let delay {
            guard let n = delay as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                  n.doubleValue.isFinite, n.doubleValue >= 0 else { return nil }
            result.delay = n.doubleValue
        }
        if let fullscreenDelay {
            guard let n = fullscreenDelay as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                  n.doubleValue.isFinite, n.doubleValue >= 0 else { return nil }
            result.fullscreenDelay = n.doubleValue
        }
        return result
    }
}

/// Global system Dock must never be hidden for a preview or an incomplete
/// ordinary-desktop rail. nil means keep the existing lease across fullscreen.
enum SpatialNativeDockVisibilityPolicy {
    static func eligible(enabled: Bool, mode: SpatialDockMode, displayCount: Int,
                         supported: Bool, accessibility: Bool) -> Bool {
        enabled && supported && accessibility && mode.runs(displayCount: displayCount)
    }

    static func desired(eligible: Bool, displayCount: Int, displays: Set<CGDirectDisplayID>,
                        blocked: Set<CGDirectDisplayID>, visible: Set<CGDirectDisplayID>) -> Bool? {
        guard eligible, displayCount > 0, displays.count == displayCount else { return false }
        let ordinary = displays.subtracting(blocked)
        guard !ordinary.isEmpty else { return nil }
        return ordinary.isSubset(of: visible)
    }
}

enum SpatialNativeDockLeaseError: Error {
    case unavailable, busy, invalidPreferences, invalidJournal, writeFailed, restartFailed
}

/// Independent, low-frequency transaction. Used by the headless child only; no
/// AppKit event loop, no timers. An exclusive lock spans the entire lease.
struct SpatialNativeDockLease {
    let directory: URL
    // Legacy v1 journals owned only the desktop keys. Read and write exactly
    // those keys when recovering them, even if a fullscreen preference exists.
    var read: (Bool) throws -> SpatialNativeDockPreferences
    var write: (SpatialNativeDockPreferences, Bool) throws -> Void
    var reload: () throws -> Void
    var journal: URL { directory.appendingPathComponent("restore-v1.plist") }

    struct Record: Codable, Equatable {
        let version: Int
        let original: SpatialNativeDockPreferences
    }

    func withLock<T>(_ body: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let fd = open(directory.appendingPathComponent("lease.lock").path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw SpatialNativeDockLeaseError.unavailable }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw SpatialNativeDockLeaseError.busy }
        defer { flock(fd, LOCK_UN) }
        return try body()
    }

    /// Caller holds lock. Journal is durable before any preferences are touched.
    func acquire() throws {
        try recover()
        let original = try read(true)
        // A preexisting identical system configuration belongs to the user, not us.
        guard original != .suppressed else { return }
        let data = try PropertyListEncoder().encode(Record(version: 2, original: original))
        try data.write(to: journal, options: .atomic)
        do {
            try write(.suppressed, true)
            try reload()
        } catch {
            // Includes a partially applied write and failed Dock restart.
            try? recover()
            throw error
        }
    }

    /// Caller holds lock. Leave the record for a later recovery if any step fails.
    func recover() throws {
        guard FileManager.default.fileExists(atPath: journal.path) else { return }
        let data = try Data(contentsOf: journal)
        guard data.count <= 4096, let record = try? PropertyListDecoder().decode(Record.self, from: data),
              (record.version == 1 || record.version == 2),
              record.original.delay.map({ $0.isFinite && $0 >= 0 }) ?? true,
              record.original.fullscreenDelay.map({ $0.isFinite && $0 >= 0 }) ?? true else {
            throw SpatialNativeDockLeaseError.invalidJournal
        }
        let ownsFullscreenDelay = record.version == 2
        let current = try read(ownsFullscreenDelay)
        // A v1 journal never owned the fullscreen key. Never restore it from a
        // missing v1 value, even if the user independently chose our delay.
        var original = record.original
        if !ownsFullscreenDelay { original.fullscreenDelay = nil }
        // The same compare-and-restore rules handle partial application. Never
        // replace the entire Dock preference domain.
        let restored = current.restoring(original: original, ownsFullscreenDelay: ownsFullscreenDelay)
        if current != restored { try write(restored, ownsFullscreenDelay) }
        // If the previous process died after restoring the keys but before reloading
        // Dock, restarting once here is safe and completes the interrupted transaction.
        if current != restored || current == original { try reload() }
        try FileManager.default.removeItem(at: journal)
    }

    static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("FinderX/NativeDockLease", isDirectory: true)
    }

    static let isSupported: Bool = {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        return (SecTaskCopyValueForEntitlement(task, "com.apple.security.app-sandbox" as CFString, nil) as? Bool) != true
    }()

    private static let domain = "com.apple.dock" as CFString

    static func systemRead(includeFullscreenDelay: Bool = true) throws -> SpatialNativeDockPreferences {
        guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost),
              let snapshot = SpatialNativeDockPreferences.decode(
                autohide: CFPreferencesCopyValue("autohide" as CFString, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost),
                delay: CFPreferencesCopyValue("autohide-delay" as CFString, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost),
                fullscreenDelay: includeFullscreenDelay ? CFPreferencesCopyValue("digduration-duration" as CFString, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) : nil
              ) else { throw SpatialNativeDockLeaseError.invalidPreferences }
        return snapshot
    }

    static func systemWrite(_ value: SpatialNativeDockPreferences, includeFullscreenDelay: Bool) throws {
        var changes: [String: Any] = [:]
        var removals: [String] = []
        if let autohide = value.autohide { changes["autohide"] = autohide } else { removals.append("autohide") }
        if let delay = value.delay { changes["autohide-delay"] = delay } else { removals.append("autohide-delay") }
        if includeFullscreenDelay {
            if let fullscreenDelay = value.fullscreenDelay { changes["digduration-duration"] = fullscreenDelay }
            else { removals.append("digduration-duration") }
        }
        CFPreferencesSetMultiple(changes as CFDictionary, removals as CFArray,
                                 domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost),
              try systemRead(includeFullscreenDelay: includeFullscreenDelay) == value else { throw SpatialNativeDockLeaseError.writeFailed }
    }

    static func reloadDock() throws {
        // macOS has no supported API to change the wake delay live. Reload once
        // after the leased keys, only at acquire/release. No shell interpolation, no sudo.
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        task.arguments = ["Dock"]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try task.run()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else {
            // Dock may already be relaunching on a Space/display change; preferences
            // are applied when the next Dock instance starts.
            if NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").isEmpty { return }
            throw SpatialNativeDockLeaseError.restartFailed
        }
    }

    static func system() -> Self {
        Self(directory: defaultDirectory, read: systemRead, write: systemWrite, reload: reloadDock)
    }

    static let helperArgument = "--spatial-native-dock-lease"
    static let recoveryArgument = "--spatial-native-dock-recover"

    /// Headless executable entry. stdin is a pipe owned by the application.
    /// EOF covers ordinary disable/quit and SIGKILL/crash of the parent itself.
    static func runHelper(recoveryOnly: Bool) -> Int32 {
        guard isSupported else { return 1 }
        let lease = system()
        do {
            try lease.withLock {
                if recoveryOnly { try lease.recover(); return }
                try lease.acquire()
                // If the parent vanished during acquire, avoid SIGPIPE terminating us
                // before restoration. This affects only the headless helper.
                signal(SIGPIPE, SIG_IGN)
                _ = try? FileHandle.standardOutput.write(contentsOf: Data("READY\n".utf8))
                // Read exactly one byte or EOF. No timers or repeated work in the child.
                _ = try? FileHandle.standardInput.read(upToCount: 1)
                try lease.recover()
            }
            return 0
        } catch { return 1 }
    }
}

/// Main-process control. The helper owns the transaction and lasts only while needed.
/// User changes while the lease is active are not overwritten by periodic refreshes.
@MainActor
final class SpatialNativeDockVisibility {
    static let shared = SpatialNativeDockVisibility()
    static let didChange = Notification.Name("FinderXSpatialNativeDockVisibilityChanged")
    private var task: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var desired = false
    private var failed = false
    private var startupChecked = false
    private var lastVerification: TimeInterval = -.infinity
    private var verifying = false
    private(set) var active = false
    var hasFailure: Bool { failed }
    private init() {}

    func recoverAtStartup() {
        guard !startupChecked else { return }
        startupChecked = true
        guard SpatialNativeDockLease.isSupported,
              FileManager.default.fileExists(atPath: SpatialNativeDockLease.defaultDirectory.appendingPathComponent("restore-v1.plist").path) else { return }
        launch(recoveryOnly: true)
    }

    func setDesired(_ value: Bool) {
        guard desired != value else { return }
        desired = value
        if !value {
            failed = false
            closeInput()
        }
        reconcile()
    }

    /// Piggybacks on the existing Spatial Dock refresh; no new timer or
    /// main-thread preferences I/O. A native setting change is an escape,
    /// not a reason to rewrite the preference repeatedly.
    func checkForExternalOverride() {
        let now = ProcessInfo.processInfo.systemUptime
        guard active, desired, !verifying, now - lastVerification >= 6,
              let task else { return }
        lastVerification = now
        verifying = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let prefs = try? SpatialNativeDockLease.systemRead()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.verifying = false
                guard self.task === task, self.active, self.desired,
                      let prefs, prefs != .suppressed else { return }
                // The helper preserves externally changed keys while releasing
                // only those still owned by Finder X.
                AppSettings.shared.spatialDockHidesNativeDock = false
                self.setDesired(false)
            }
        }
    }

    private func reconcile() {
        guard desired, !failed, task == nil, SpatialNativeDockLease.isSupported else { return }
        launch(recoveryOnly: false)
    }

    private func closeInput() {
        try? input?.close()
        input = nil
    }

    private func publish(_ value: Bool) {
        active = value
        if value { lastVerification = ProcessInfo.processInfo.systemUptime }
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    private func launch(recoveryOnly: Bool) {
        guard task == nil, let executable = Bundle.main.executableURL else { return }
        let process = Process()
        let stdinPipe = Pipe(), stdoutPipe = Pipe()
        process.executableURL = executable
        process.arguments = [recoveryOnly ? SpatialNativeDockLease.recoveryArgument : SpatialNativeDockLease.helperArgument]
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = FileHandle.nullDevice
        // XCTest's Bundle.main points at the test runner; do not spawn it as a helper.
        guard executable.lastPathComponent == "FinderX" else { return }
        task = process
        input = stdinPipe.fileHandleForWriting
        output = stdoutPipe.fileHandleForReading
        output?.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            guard String(decoding: data, as: UTF8.self).contains("READY") else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.task === process, self.desired, self.input != nil else { return }
                self.publish(true)
            }
        }
        process.terminationHandler = { [weak self] finished in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.task === finished else { return }
                let unexpected = self.input != nil && !recoveryOnly
                self.closeInput()
                self.output?.readabilityHandler = nil
                try? self.output?.close()
                self.output = nil
                self.task = nil
                let abnormal = finished.terminationStatus != 0
                if abnormal || (self.desired && unexpected) { self.failed = true }
                if recoveryOnly && !abnormal && !self.desired { self.failed = false }
                self.publish(false)
                if abnormal || unexpected {
                    DebugLog.warn("SpatialDock", "Native Dock lease or recovery failed (\(finished.terminationStatus))")
                    // A child killed independently of its parent must be recovered too.
                    // Exactly one retry; a later app launch also checks the durable record.
                    if !recoveryOnly,
                       FileManager.default.fileExists(atPath: SpatialNativeDockLease.defaultDirectory.appendingPathComponent("restore-v1.plist").path) {
                        self.launch(recoveryOnly: true)
                        return
                    }
                }
                self.reconcile()
            }
        }
        do {
            try process.run()
        } catch {
            closeInput()
            output?.readabilityHandler = nil; try? output?.close(); output = nil
            task = nil; failed = desired; publish(false)
        }
    }
}

import AppKit
import CoreFoundation
import CoreServices
import UniformTypeIdentifiers

enum LegacyFolderHandlers {
    static let domain = "com.apple.LaunchServices/com.apple.launchservices.secure"

    static func removing(_ bundleID: String, from handlers: [[String: Any]]) -> [[String: Any]] {
        handlers.compactMap { original in
            guard original["LSHandlerContentType"] as? String == UTType.folder.identifier else { return original }
            var updated = original
            let roleKeys = ["LSHandlerRoleAll", "LSHandlerRoleViewer", "LSHandlerRoleEditor", "LSHandlerRoleShell"]
            for role in roleKeys where (updated[role] as? String)?.caseInsensitiveCompare(bundleID) == .orderedSame {
                updated.removeValue(forKey: role)
            }
            if updated.count != original.count && !roleKeys.contains(where: { updated[$0] != nil }) { return nil }
            return updated
        }
    }

    static func clean(bundleID: String, domain: String = Self.domain) throws {
        let response = try defaults(["export", domain, "-"])
        guard response.status == 0, !response.data.isEmpty else { return }
        guard let plist = try? PropertyListSerialization.propertyList(from: response.data, format: nil),
              let dictionary = plist as? [String: Any],
              let rawHandlers = dictionary["LSHandlers"] as? [[String: Any]] else { return }
        let cleaned = removing(bundleID, from: rawHandlers)
        if NSArray(array: cleaned) == NSArray(array: rawHandlers) { return }
        let xml = try PropertyListSerialization.data(fromPropertyList: cleaned, format: .xml, options: 0)
        try write(["write", domain, "LSHandlers", String(decoding: xml, as: UTF8.self)])
    }

    static func write(_ arguments: [String]) throws {
        let response = try defaults(arguments)
        guard response.status == 0 else { throw preferenceError() }
    }

    private static func defaults(_ arguments: [String]) throws -> (status: Int32, data: Data) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, data)
    }

    private static func preferenceError() -> Error {
        NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError, userInfo: [
            NSLocalizedDescriptionKey: L("无法更新 macOS 的文件夹处理器设置。", "Could not update the macOS folder handler preferences.")
        ])
    }
}

@MainActor
final class DefaultFileViewer {
    struct Status {
        let folder: String?
        let reveal: String?
        let bundleID: String
        let folderChangeRejected: Bool
        let isRevealEnabled: Bool
        let managedRevealCount: Int
        let globalNative: Bool

        var needsRevealRecovery: Bool { usesNonNativeReveal || (!isRevealEnabled && managedRevealCount > 0) }

        var isFolderEnabled: Bool { bundleIDsMatch(folder, bundleID) }

        // NSFileViewer is a global, undocumented redirection. A non-Finder
        // target can be rejected by a sandboxed sender before any event arrives.
        var usesNonNativeReveal: Bool {
            !globalNative
        }

        static func hasNonNativeReveal(_ bundleID: String?) -> Bool {
            guard let bundleID else { return false }
            return !bundleIDsMatch(bundleID, "com.apple.finder")
        }

        @MainActor var description: String {
            let revealName = DefaultFileViewer.displayName(reveal, ownBundleID: bundleID)
            let folderName = DefaultFileViewer.displayName(folder, ownBundleID: bundleID)
            let current = L("在访达中显示：\(revealName)\n打开文件夹：\(folderName)",
                            "Show in Finder: \(revealName)\nOpen Folders: \(folderName)")
            var lines = [current]
            if isRevealEnabled && globalNative {
                lines.append(L("自动兼容：已记录 \(managedRevealCount) 个应用关联；沙盒、未知应用保留原生。启用或关闭后部分应用需重新启动。", "Compatible routing: \(managedRevealCount) app associations recorded; sandboxed and unknown apps stay native. Some apps need a restart after enabling or disabling."))
            }
            if usesNonNativeReveal {
                lines.append(L("全局关联非原生，自动兼容分流已暂停。请恢复原生访达。", "Global redirection is not native; compatible routing is paused. Restore native Finder."))
            }
            if !isRevealEnabled && managedRevealCount > 0 {
                lines.append(L("还有 \(managedRevealCount) 个应用关联未恢复，请重试。", "\(managedRevealCount) app associations still need recovery. Please retry."))
            }
            if folderChangeRejected {
                lines.append(L("macOS 拒绝了文件夹默认应用的更改。", "macOS rejected the change to the default folder app."))
            }
            return lines.joined(separator: "\n")
        }
    }

    struct Association {
        let previousKey: String
        let read: () -> String?
        let write: (String?) async throws -> Void
        var restoreTarget: (String?) -> String? = { $0 }
    }

    private struct ChangeError: LocalizedError {
        let errorDescription: String?
    }

    private static let viewerKey = "NSFileViewer" as CFString
    static let shared = DefaultFileViewer(
        bundleID: Bundle.main.bundleIdentifier ?? AppSettings.bundleIdentifier,
        defaults: .standard,
        folder: Association(
            previousKey: "FinderX.PreviousFolderHandler",
            read: {
                NSWorkspace.shared.urlForApplication(toOpen: .folder).flatMap { Bundle(url: $0)?.bundleIdentifier }
            },
            write: { bundleID in
                let workspace = NSWorkspace.shared
                let appURL: URL
                if bundleID == (Bundle.main.bundleIdentifier ?? AppSettings.bundleIdentifier) {
                    appURL = Bundle.main.bundleURL
                } else if let bundleID, let url = workspace.urlForApplication(withBundleIdentifier: bundleID) {
                    appURL = url
                } else {
                    appURL = FileActions.finderURL
                }
                guard appURL.pathExtension == "app",
                      workspace.urlsForApplications(toOpen: .folder).contains(where: {
                          bundleIDsMatch(Bundle(url: $0)?.bundleIdentifier, bundleID)
                      }) else {
                    throw ChangeError(errorDescription: L("macOS 尚未登记此应用为文件夹处理器。",
                                                          "macOS has not registered this app as a folder handler."))
                }
                try await workspace.setDefaultApplication(at: appURL, toOpen: .folder)
            },
            restoreTarget: { previous in
                if let previous, NSWorkspace.shared.urlForApplication(withBundleIdentifier: previous) != nil {
                    return previous
                }
                return "com.apple.finder"
            }
        ),
        reveal: Association(
            previousKey: "FinderX.PreviousRevealHandler",
            read: {
                _ = synchronizeViewerPreference()
                return CFPreferencesCopyValue(viewerKey, kCFPreferencesAnyApplication,
                                              kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? String
            },
            write: { bundleID in
                CFPreferencesSetValue(viewerKey, bundleID.map { $0 as CFString }, kCFPreferencesAnyApplication,
                                      kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
                guard synchronizeViewerPreference() else {
                    throw ChangeError(errorDescription: L("无法保存系统偏好设置。", "Could not save the system preference."))
                }
            }
        ),
        routingStore: .system,
        globalIsNative: { globalRevealIsNative() },
        observesApplications: true,
        cleanLegacyFolderOverrides: { bundleID in
            try LegacyFolderHandlers.clean(bundleID: bundleID)
        }
    )

    private let bundleID: String
    private let defaults: UserDefaults
    private let folder: Association
    private let reveal: Association
    private let cleanLegacyFolderOverrides: (String) throws -> Void
    private let routing: SelectiveRevealRouting
    private let globalIsNative: () -> Bool
    private var changing = false
    private var folderChangeRejected = false

    init(bundleID: String, defaults: UserDefaults, folder: Association, reveal: Association,
         routingStore: SelectiveRevealRouting.DomainStore, globalIsNative: (() -> Bool)? = nil,
         observesApplications: Bool = false,
         cleanLegacyFolderOverrides: @escaping (String) throws -> Void = { _ in }) {
        self.bundleID = bundleID
        self.defaults = defaults
        self.folder = folder
        self.reveal = reveal
        self.cleanLegacyFolderOverrides = cleanLegacyFolderOverrides
        let native = globalIsNative ?? { !Status.hasNonNativeReveal(reveal.read()) }
        self.globalIsNative = native
        self.routing = SelectiveRevealRouting(ownID: bundleID, defaults: defaults, store: routingStore,
                                              globalIsNative: native, observesApplications: observesApplications)
    }

    var status: Status {
        Status(folder: folder.read(), reveal: reveal.read(), bundleID: bundleID,
               folderChangeRejected: folderChangeRejected, isRevealEnabled: routing.enabled,
               managedRevealCount: routing.managed.count, globalNative: globalIsNative())
    }

    func setRevealEnabled(_ enabled: Bool) async throws {
        try beginChange()
        defer { changing = false }
        if enabled {
            // Upgrade a legacy Finder X global override, never take another
            // viewer's global association without explicit native recovery.
            if bundleIDsMatch(reveal.read(), bundleID) { try await recoverGlobalNative() }
            try routing.setEnabled(true)
        } else {
            try await disableCompatibilityRouting(restoreExternalGlobal: false)
        }
    }

    /// Explicit native recovery, separate from restoring a previous third-party
    /// viewer. Never touches the folder association or other global preferences.
    func restoreNativeReveal() async throws {
        try beginChange()
        defer { changing = false }
        try await disableCompatibilityRouting(restoreExternalGlobal: true)
    }

    private func disableCompatibilityRouting(restoreExternalGlobal: Bool) async throws {
        // Attempt both independent recovery paths even if an app domain fails.
        var failure: Error?
        do { try routing.setEnabled(false) } catch { failure = error }
        if restoreExternalGlobal || bundleIDsMatch(reveal.read(), bundleID) {
            do { try await recoverGlobalNative(allowExternal: restoreExternalGlobal) } catch { if failure == nil { failure = error } }
        }
        if let failure { throw failure }
    }

    private func recoverGlobalNative(allowExternal: Bool = false) async throws {
        let current = reveal.read()
        if Status.hasNonNativeReveal(current) {
            // Recheck ownership at the actual write boundary. Only the explicit
            // native recovery action may remove another viewer's global value.
            guard allowExternal || bundleIDsMatch(current, bundleID) else { throw SelectiveRevealRouting.RoutingError.globalNotNative }
            try await reveal.write(nil)
        }
        guard globalIsNative() else { throw verificationError() }
        defaults.removeObject(forKey: reveal.previousKey)
    }

    /// Old releases used a global override. Remove only our old global value,
    /// but do not opt existing users into writing third-party app preferences.
    func startCompatibilityRouting() async {
        guard !changing else { return }
        changing = true
        defer { changing = false }
        if bundleIDsMatch(reveal.read(), bundleID) {
            do { try await recoverGlobalNative() }
            catch { DebugLog.info("RevealRouting", "Legacy global reveal recovery incomplete") }
        }
        routing.start()
    }

    func stopCompatibilityRouting() { routing.stopObserving() }

    func setFolderEnabled(_ enabled: Bool) async throws {
        try beginChange()
        defer { changing = false }
        try await changeFolder(enabled)
    }

    func restoreDefaults() async throws {
        try beginChange()
        defer { changing = false }
        var failures: [String] = []
        do {
            try await disableCompatibilityRouting(restoreExternalGlobal: false)
        } catch {
            failures.append(L("在访达中显示：\(error.localizedDescription)", "Show in Finder: \(error.localizedDescription)"))
        }
        do {
            try await changeFolder(false)
        } catch {
            failures.append(L("打开文件夹：\(error.localizedDescription)", "Open Folders: \(error.localizedDescription)"))
        }
        if !failures.isEmpty {
            throw ChangeError(errorDescription: failures.joined(separator: "\n"))
        }
    }

    private func beginChange() throws {
        guard !changing else {
            throw ChangeError(errorDescription: L("正在更新系统关联。", "System associations are being updated."))
        }
        changing = true
    }

    private func changeFolder(_ enabled: Bool) async throws {
        folderChangeRejected = false
        do {
            try await change(folder, enabled: enabled) {
                if !enabled { try cleanLegacyFolderOverrides(bundleID) }
            }
        } catch where enabled && Self.isRejectedFolderChange(error) {
            folderChangeRejected = true
        }
    }

    private static func isRejectedFolderChange(_ error: Error) -> Bool {
        let error = error as NSError
        let cause = error.userInfo[NSUnderlyingErrorKey] as? NSError ?? error
        // CoreServicesUIAgent rejects public.folder as a bindable type with paramErr.
        // A refusal from the user or an unrelated failure follows the normal error path.
        return cause.domain == NSOSStatusErrorDomain && cause.code == Int(paramErr)
    }

    private func change(_ association: Association, enabled: Bool, cleanup: () throws -> Void = {}) async throws {
        let current = association.read()
        let isOwned = bundleIDsMatch(current, bundleID)
        if enabled {
            guard !isOwned else { return }
            defaults.set(current, forKey: association.previousKey)
            try await association.write(bundleID)
            try verify(association, matches: bundleID)
            return
        }

        try cleanup()
        if isOwned {
            let restore = association.restoreTarget(defaults.string(forKey: association.previousKey))
            if !bundleIDsMatch(association.read(), restore) {
                try await association.write(restore)
                try verify(association, matches: restore)
            }
        } else if bundleIDsMatch(association.read(), bundleID) {
            throw verificationError()
        }
        defaults.removeObject(forKey: association.previousKey)
    }

    private func verify(_ association: Association, matches expected: String?) throws {
        guard bundleIDsMatch(association.read(), expected) else { throw verificationError() }
    }

    private func verificationError() -> ChangeError {
        ChangeError(errorDescription: L("macOS 回读的默认应用与设置不一致。", "macOS reported a different default application."))
    }

    private static func globalRevealIsNative() -> Bool {
        for (user, host) in [(kCFPreferencesCurrentUser, kCFPreferencesAnyHost),
                             (kCFPreferencesCurrentUser, kCFPreferencesCurrentHost),
                             (kCFPreferencesAnyUser, kCFPreferencesAnyHost),
                             (kCFPreferencesAnyUser, kCFPreferencesCurrentHost)] {
            guard CFPreferencesSynchronize(kCFPreferencesAnyApplication, user, host) else { return false }
            if let value = CFPreferencesCopyValue(viewerKey, kCFPreferencesAnyApplication, user, host) {
                guard let id = value as? String, !Status.hasNonNativeReveal(id) else { return false }
            }
        }
        return true
    }

    private static func synchronizeViewerPreference() -> Bool {
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }

    private static func displayName(_ bundleID: String?, ownBundleID: String) -> String {
        guard let bundleID, !bundleID.isEmpty else { return L("访达（系统默认）", "Finder (System Default)") }
        if bundleIDsMatch(bundleID, ownBundleID) { return "Finder X" }
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return FileManager.default.displayName(atPath: appURL.path)
        }
        return bundleID
    }
}

private func bundleIDsMatch(_ lhs: String?, _ rhs: String?) -> Bool {
    guard let lhs, let rhs else { return lhs == nil && rhs == nil }
    return lhs.caseInsensitiveCompare(rhs) == .orderedSame
}

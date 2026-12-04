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

        var isRevealEnabled: Bool {
            bundleIDsMatch(reveal, bundleID)
        }

        var isFolderEnabled: Bool { bundleIDsMatch(folder, bundleID) }

        @MainActor var description: String {
            let revealName = DefaultFileViewer.displayName(reveal, ownBundleID: bundleID)
            let folderName = DefaultFileViewer.displayName(folder, ownBundleID: bundleID)
            let current = L("在访达中显示：\(revealName)\n打开文件夹：\(folderName)",
                            "Show in Finder: \(revealName)\nOpen Folders: \(folderName)")
            guard folderChangeRejected else { return current }
            return current + "\n" + L("macOS 拒绝了文件夹默认应用的更改。", "macOS rejected the change to the default folder app.")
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
        cleanLegacyFolderOverrides: { bundleID in
            try LegacyFolderHandlers.clean(bundleID: bundleID)
        }
    )

    private let bundleID: String
    private let defaults: UserDefaults
    private let folder: Association
    private let reveal: Association
    private let cleanLegacyFolderOverrides: (String) throws -> Void
    private var changing = false
    private var folderChangeRejected = false

    init(bundleID: String, defaults: UserDefaults, folder: Association, reveal: Association,
         cleanLegacyFolderOverrides: @escaping (String) throws -> Void = { _ in }) {
        self.bundleID = bundleID
        self.defaults = defaults
        self.folder = folder
        self.reveal = reveal
        self.cleanLegacyFolderOverrides = cleanLegacyFolderOverrides
    }

    var status: Status {
        Status(folder: folder.read(), reveal: reveal.read(), bundleID: bundleID,
               folderChangeRejected: folderChangeRejected)
    }

    func setRevealEnabled(_ enabled: Bool) async throws {
        try beginChange()
        defer { changing = false }
        try await change(reveal, enabled: enabled)
    }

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
            try await change(reveal, enabled: false)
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

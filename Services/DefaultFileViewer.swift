import AppKit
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
        guard response.status == 0 else { throw preferenceError() }
        let plist = try PropertyListSerialization.propertyList(from: response.data, format: nil)
        guard let dictionary = plist as? [String: Any], let rawHandlers = dictionary["LSHandlers"] else { return }
        guard let handlers = rawHandlers as? [[String: Any]] else { throw preferenceError() }
        let cleaned = removing(bundleID, from: handlers)
        if NSArray(array: cleaned) == NSArray(array: handlers) { return }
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
enum DefaultFileViewer {
    private static let previousHandlerKey = "FinderX.PreviousFolderHandler"

    static var isEnabled: Bool {
        sameBundleID(currentHandler) || sameBundleID(legacyHandler)
    }

    static func setEnabled(_ enabled: Bool) async throws {
        let workspace = NSWorkspace.shared
        let defaults = UserDefaults.standard
        let bundleID = AppSettings.bundleIdentifier

        if enabled {
            if !sameBundleID(currentHandler) {
                defaults.set(currentHandler, forKey: previousHandlerKey)
                try await workspace.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: .folder)
            }
            try LegacyFolderHandlers.write(["write", "-g", "NSFileViewer", "-string", bundleID])
        } else {
            if sameBundleID(currentHandler) {
                let previous = defaults.string(forKey: previousHandlerKey)
                    .flatMap(workspace.urlForApplication(withBundleIdentifier:))
                let finder = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app", isDirectory: true)
                try await workspace.setDefaultApplication(at: previous ?? finder, toOpen: .folder)
            }
            try LegacyFolderHandlers.clean(bundleID: bundleID)
            if sameBundleID(legacyHandler) {
                try LegacyFolderHandlers.write(["delete", "-g", "NSFileViewer"])
            }
            defaults.removeObject(forKey: previousHandlerKey)
        }
    }

    private static var currentHandler: String? {
        NSWorkspace.shared.urlForApplication(toOpen: .folder).flatMap { Bundle(url: $0)?.bundleIdentifier }
    }

    private static var legacyHandler: String? {
        UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["NSFileViewer"] as? String
    }

    private static func sameBundleID(_ value: String?) -> Bool {
        value?.caseInsensitiveCompare(AppSettings.bundleIdentifier) == .orderedSame
    }
}

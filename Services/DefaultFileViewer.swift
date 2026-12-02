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
enum DefaultFileViewer {
    private static let previousHandlerKey = "FinderX.PreviousFolderHandler"

    static var isEnabled: Bool {
        sameBundleID(legacyHandler)
    }

    static var activeViewerDisplayName: String {
        guard let bundleID = legacyHandler, !bundleID.isEmpty else {
            return L("访达（系统默认）", "Finder (System Default)")
        }
        if sameBundleID(bundleID) {
            return "Finder X"
        }
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return FileManager.default.displayName(atPath: appURL.path)
        }
        return bundleID
    }

    static func setEnabled(_ enabled: Bool) async throws {
        let workspace = NSWorkspace.shared
        let defaults = UserDefaults.standard
        let bundleID = AppSettings.bundleIdentifier

        if enabled {
            if !sameBundleID(currentHandler) {
                defaults.set(currentHandler, forKey: previousHandlerKey)
                let appURL = Bundle.main.bundleURL
                if FileManager.default.fileExists(atPath: appURL.path) {
                    try? await workspace.setDefaultApplication(at: appURL, toOpen: .folder)
                }
            }
            if !sameBundleID(currentHandler) {
                try? LegacyFolderHandlers.write([
                    "write", LegacyFolderHandlers.domain, "LSHandlers", "-array-add",
                    "{LSHandlerContentType=\"public.folder\";LSHandlerRoleAll=\"\(bundleID)\";}"
                ])
            }
            try LegacyFolderHandlers.write(["write", "-g", "NSFileViewer", "-string", bundleID])
        } else {
            if sameBundleID(currentHandler) {
                let previous = defaults.string(forKey: previousHandlerKey)
                    .flatMap(workspace.urlForApplication(withBundleIdentifier:))
                    .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
                let finder = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app", isDirectory: true)
                let target = previous ?? finder
                if (try? await workspace.setDefaultApplication(at: target, toOpen: .folder)) == nil, target != finder {
                    try? await workspace.setDefaultApplication(at: finder, toOpen: .folder)
                }
            }
            try? LegacyFolderHandlers.clean(bundleID: bundleID)
            if sameBundleID(legacyHandler) {
                try? LegacyFolderHandlers.write(["delete", "-g", "NSFileViewer"])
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

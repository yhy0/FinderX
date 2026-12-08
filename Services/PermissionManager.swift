import AppKit
import ApplicationServices
import FinderSync
import Foundation

/// Unified permission checker and System Settings deep-link helper for Finder X.
enum PermissionKind {
    case fullDiskAccess
    case accessibility
    case screenRecording
    case automation
    case finderSync

    var settingsURL: URL? {
        let raw: String
        switch self {
        case .fullDiskAccess:
            raw = "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
        case .accessibility:
            raw = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case .screenRecording:
            raw = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        case .automation:
            raw = "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
        case .finderSync:
            return nil
        }
        return URL(string: raw)
    }
}

enum PermissionManager {
    static func isGranted(_ kind: PermissionKind) -> Bool {
        switch kind {
        case .fullDiskAccess:
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            let probePaths = [
                "\(home)/Library/Application Support/com.apple.TCC/TCC.db",
                "/Library/Application Support/com.apple.TCC/TCC.db",
                "\(home)/Library/Mail",
                "\(home)/Library/Safari/Bookmarks.plist"
            ]
            for path in probePaths {
                if FileManager.default.isReadableFile(atPath: path) {
                    return true
                }
            }
            return false

        case .accessibility:
            return AXIsProcessTrusted()

        case .screenRecording:
            return CGPreflightScreenCaptureAccess()

        case .automation:
            return true

        case .finderSync:
            return FIFinderSyncController.isExtensionEnabled
        }
    }

    @discardableResult
    static func requestAccessibilityPrompt() -> Bool {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    static func openSettings(for kind: PermissionKind) {
        if kind == .finderSync {
            FIFinderSyncController.showExtensionManagementInterface()
            return
        }
        if let url = kind.settingsURL {
            NSWorkspace.shared.open(url)
        }
    }
}

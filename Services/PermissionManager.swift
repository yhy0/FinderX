import AppKit
import ApplicationServices
import FinderSync
import Foundation
import ServiceManagement

/// Finder X 统一系统权限检测与系统设置深链跳转入口。
enum PermissionKind {
    case fullDiskAccess
    case accessibility
    case automation
    case finderSync

    var settingsURL: URL? {
        let raw: String
        switch self {
        case .fullDiskAccess:
            raw = "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
        case .accessibility:
            raw = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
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
            return probePaths.contains { FileManager.default.isReadableFile(atPath: $0) }

        case .accessibility:
            return AXIsProcessTrusted()

        case .automation:
            return finderAutomationStatus(prompt: false) == noErr

        case .finderSync:
            return FIFinderSyncController.isExtensionEnabled
        }
    }

    @discardableResult
    static func requestAccessibilityPrompt() -> Bool {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    static func finderAutomationStatus(prompt: Bool) -> OSStatus {
        let finder = NSAppleEventDescriptor(bundleIdentifier: "com.apple.finder")
        return AEDeterminePermissionToAutomateTarget(finder.aeDesc, typeWildCard, typeWildCard, prompt)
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

/// Finder X 自身开机登录自启管理（基于 macOS 13+ 原生 `SMAppService.mainApp`，零外部 Helper 进程）。
enum LaunchAtLoginManager {
    static var status: SMAppService.Status {
        SMAppService.mainApp.status
    }

    static var isEnabled: Bool {
        status == .enabled
    }

    static var requiresApproval: Bool {
        status == .requiresApproval
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            if SMAppService.mainApp.status != .enabled {
                try SMAppService.mainApp.register()
            }
        } else {
            if SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval {
                try SMAppService.mainApp.unregister()
            }
        }
    }

    static func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

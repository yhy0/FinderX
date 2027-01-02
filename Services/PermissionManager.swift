import AppKit
import ApplicationServices
import CoreBluetooth
import FinderSync
import Foundation
import Security
import ServiceManagement

/// Finder X 统一系统权限检测与系统设置深链跳转入口。
enum PermissionKind: String, CaseIterable {
    case fullDiskAccess
    case accessibility
    case inputMonitoring
    case automation
    case bluetooth
    case finderSync

    var displayName: String {
        switch self {
        case .fullDiskAccess: return L("完全磁盘访问", "Full Disk Access")
        case .accessibility: return L("辅助功能", "Accessibility")
        case .inputMonitoring: return L("输入监控", "Input Monitoring")
        case .automation: return L("自动化（访达）", "Automation (Finder)")
        case .bluetooth: return L("蓝牙", "Bluetooth")
        case .finderSync: return L("访达扩展", "Finder Extension")
        }
    }

    var featureSummary: String {
        switch self {
        case .fullDiskAccess: return L("空间清理深度扫描与缓存分析", "Deep space cleanup & cache scanning")
        case .accessibility: return L("剪贴板直接粘贴、自定义访达右键菜单、文件选择器增强条、Dock 再次点击收起与菜单栏应用收束", "Clipboard direct paste, Finder context menu, file dialog bar, Dock click minimize & menu bar apps")
        case .inputMonitoring: return L("全局键鼠次数统计与像素桌宠联动", "Global input stats & pixel pet reactions")
        case .automation: return L("访达简介、废纸篓与当前路径识别", "Finder Get Info, Trash & active folder detection")
        case .bluetooth: return L("设备临场感知（离开自动锁屏与可选靠近唤醒）", "Device Presence (auto-lock on away & optional wake on approach)")
        case .finderSync: return L("访达右键集成菜单项", "Finder right-click menu items")
        }
    }

    /// Corresponding `tccutil` service identifier, if managed by macOS TCC.
    var tccService: String? {
        switch self {
        case .fullDiskAccess: return "SystemPolicyAllFiles"
        case .accessibility: return "Accessibility"
        case .inputMonitoring: return "ListenEvent"
        case .automation: return "AppleEvents"
        case .bluetooth: return "BluetoothAlways"
        case .finderSync: return nil
        }
    }

    var settingsURL: URL? {
        let raw: String
        switch self {
        case .fullDiskAccess:
            raw = "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
        case .accessibility:
            raw = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case .inputMonitoring:
            raw = "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
        case .automation:
            raw = "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
        case .bluetooth:
            raw = "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth"
        case .finderSync:
            return nil
        }
        return URL(string: raw)
    }
}

struct PermissionFeatureUsage {
    let name: String
    let isEnabled: Bool
    let isCore: Bool

    init(name: String, isEnabled: Bool, isCore: Bool = false) {
        self.name = name
        self.isEnabled = isEnabled
        self.isCore = isCore
    }
}

enum PermissionManager {
    @MainActor
    static func dependentFeatures(for kind: PermissionKind) -> [PermissionFeatureUsage] {
        let s = AppSettings.shared
        switch kind {
        case .fullDiskAccess:
            return [
                PermissionFeatureUsage(name: L("隐私目录与访达收藏同步", "Protected Folders & Finder Sync"), isEnabled: true, isCore: true),
                PermissionFeatureUsage(name: L("空间分析与垃圾深度清理", "Space & Junk Deep Scan"), isEnabled: true, isCore: true),
                PermissionFeatureUsage(name: L("应用卸载与残留扫描", "App Uninstaller & Leftovers"), isEnabled: true, isCore: true)
            ]
        case .accessibility:
            return [
                PermissionFeatureUsage(name: L("自定义访达右键菜单", "Finder Context Menu"), isEnabled: s.replacesFinderContextMenu),
                PermissionFeatureUsage(name: L("文件选择器增强条", "File Dialog Companion Bar"), isEnabled: s.fileDialogCompanionEnabled),
                PermissionFeatureUsage(name: L("Dock 再次点击收起", "Dock Click to Minimize"), isEnabled: s.dockClickMinimizeEnabled),
                PermissionFeatureUsage(name: L("空间感知 Dock", "Spatial Dock"), isEnabled: s.spatialDockEnabled),
                PermissionFeatureUsage(name: L("剪贴板直接粘贴", "Clipboard Direct Paste"), isEnabled: s.clipboardEnabled && s.clipboardDirectPaste),
                PermissionFeatureUsage(name: L("菜单栏应用收束", "Menu Bar Apps Panel"), isEnabled: true, isCore: true)
            ]
        case .inputMonitoring:
            return [
                PermissionFeatureUsage(name: L("键鼠输入热力图", "Input Heatmap & Stats"), isEnabled: s.inputStatsEnabled),
                PermissionFeatureUsage(name: L("像素桌宠打字联动", "Pixel Pet Typing Reactions"), isEnabled: s.showPixelPet)
            ]
        case .automation:
            return [
                PermissionFeatureUsage(name: L("访达隐藏路径栏识别", "Finder Path Detection"), isEnabled: s.replacesFinderContextMenu),
                PermissionFeatureUsage(name: L("访达简介与废纸篓调用", "Finder Get Info & Trash"), isEnabled: true, isCore: true)
            ]
        case .bluetooth:
            return [
                PermissionFeatureUsage(name: L("设备临场感知 (Presence)", "Device Presence"), isEnabled: s.presenceEnabled)
            ]
        case .finderSync:
            return [
                PermissionFeatureUsage(name: L("访达原生右键扩展菜单", "Finder Native Right-Click Items"), isEnabled: true, isCore: true)
            ]
        }
    }

    /// Returns true when the permission is granted in macOS, has toggleable dependent features,
    /// and every dependent feature is currently turned off in Finder X.
    @MainActor
    static func isGrantedButCurrentlyUnused(_ kind: PermissionKind) -> Bool {
        guard isGranted(kind) else { return false }
        let deps = dependentFeatures(for: kind)
        guard !deps.isEmpty, deps.allSatisfy({ !$0.isCore }) else { return false }
        return deps.allSatisfy { !$0.isEnabled }
    }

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

        case .inputMonitoring:
            return CGPreflightListenEventAccess()

        case .automation:
            return finderAutomationStatus(prompt: false) == noErr

        case .bluetooth:
            return CBManager.authorization == .allowedAlways

        case .finderSync:
            return FIFinderSyncController.isExtensionEnabled
        }
    }

    @discardableResult
    static func requestAccessibilityPrompt() -> Bool {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    @discardableResult
    static func requestInputMonitoringPrompt() -> Bool {
        CGRequestListenEventAccess()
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

    // MARK: - Unified Ad-Hoc Upgrade Permission Recovery

    /// Returns `true` if the running binary is ad-hoc signed (no persistent certificate chain).
    static func isAdHocSigned() -> Bool {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let selfCode = code else { return true }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(selfCode, [], &staticCode) == errSecSuccess, let sCode = staticCode else { return true }
        var infoCF: CFDictionary?
        guard SecCodeCopySigningInformation(sCode, SecCSFlags(rawValue: kSecCSSigningInformation), &infoCF) == errSecSuccess,
              let info = infoCF as? [String: Any] else {
            return true
        }
        let certs = info[kSecCodeInfoCertificates as String] as? [Any]
        return certs == nil || certs!.isEmpty
    }

    static func currentAppVersion() -> String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    /// Unique fingerprint of the current installed binary (version + executable mtime).
    static func currentBuildFingerprint() -> String {
        let version = currentAppVersion()
        let execPath = Bundle.main.executablePath ?? ""
        let mtime: Int = {
            guard !execPath.isEmpty,
                  let attrs = try? FileManager.default.attributesOfItem(atPath: execPath),
                  let date = attrs[.modificationDate] as? Date else {
                return 0
            }
            return Int(date.timeIntervalSince1970)
        }()
        return "\(version)-\(mtime)"
    }

    /// Records every permission currently granted so future ad-hoc upgrades can detect regressions.
    @MainActor
    static func recordGrantedPermissionsSnapshot() {
        var recorded = AppStorage.previouslyGrantedPermissions
        for kind in PermissionKind.allCases {
            if isGranted(kind) {
                recorded.insert(kind.rawValue)
            }
        }
        if GlobalInputStatsService.shared.isMonitoring {
            recorded.insert(PermissionKind.inputMonitoring.rawValue)
        }
        if recorded != AppStorage.previouslyGrantedPermissions {
            AppStorage.previouslyGrantedPermissions = recorded
        }
    }

    /// Returns permissions that were previously granted on an earlier build but are now inactive.
    @MainActor
    static func stalePermissions() -> [PermissionKind] {
        let previous = AppStorage.previouslyGrantedPermissions
        guard !previous.isEmpty else { return [] }

        let inputTapActive = GlobalInputStatsService.shared.isMonitoring
        var stale: [PermissionKind] = []

        for kind in PermissionKind.allCases where previous.contains(kind.rawValue) {
            switch kind {
            case .accessibility:
                if !isGranted(.accessibility) { stale.append(.accessibility) }
            case .inputMonitoring:
                // If Accessibility already powers the active CGEventTap, don't false-alarm on Input Monitoring.
                if !isGranted(.inputMonitoring) && !inputTapActive {
                    stale.append(.inputMonitoring)
                }
            case .fullDiskAccess:
                if !isGranted(.fullDiskAccess) { stale.append(.fullDiskAccess) }
            case .automation:
                let status = finderAutomationStatus(prompt: false)
                // Ignore procNotFound (-600) when Finder isn't running; flag only real denial/stale states.
                if status != noErr && status != OSStatus(procNotFound) {
                    stale.append(.automation)
                }
            case .bluetooth:
                if !isGranted(.bluetooth) { stale.append(.bluetooth) }
            case .finderSync:
                if !isGranted(.finderSync) { stale.append(.finderSync) }
            }
        }
        return stale
    }

    /// Clears stale TCC entries for the specified permissions off the main thread, re-triggers
    /// system prompts where applicable, and opens the highest-priority System Settings pane.
    static func resetStalePermissionsAndOpenSettings(
        for kinds: [PermissionKind],
        completion: (@MainActor () -> Void)? = nil
    ) {
        let targetKinds = kinds.isEmpty ? [.accessibility, .inputMonitoring] : kinds
        let bundleID = Bundle.main.bundleIdentifier ?? AppSettings.bundleIdentifier
        var seenServices = Set<String>()
        let services = targetKinds.compactMap(\.tccService).filter { seenServices.insert($0).inserted }

        Task.detached(priority: .userInitiated) {
            for service in services {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
                proc.arguments = ["reset", service, bundleID]
                proc.standardOutput = Pipe()
                proc.standardError = Pipe()
                try? proc.run()
                proc.waitUntilExit()
            }
            await MainActor.run {
                if targetKinds.contains(.accessibility) {
                    _ = requestAccessibilityPrompt()
                }
                if targetKinds.contains(.inputMonitoring) {
                    _ = requestInputMonitoringPrompt()
                }
                if targetKinds.contains(.automation) {
                    _ = finderAutomationStatus(prompt: true)
                }

                let preferredOrder: [PermissionKind] = [.accessibility, .inputMonitoring, .fullDiskAccess, .automation, .bluetooth, .finderSync]
                if let primary = preferredOrder.first(where: { targetKinds.contains($0) }) {
                    openSettings(for: primary)
                }
                completion?()
            }
        }
    }

    /// Detects when an ad-hoc-signed Finder X has been upgraded/rebuilt and any previously granted
    /// macOS permissions went stale, then offers a single unified one-click reset & settings jump
    /// at most once per build.
    @MainActor
    static func checkAndPromptIfStaleAfterUpgrade() {
        let currentVersion = currentAppVersion()
        let currentBuild = currentBuildFingerprint()
        let previousVersion = AppStorage.lastLaunchedAppVersion
        let previousBuild = AppStorage.lastLaunchedBuildFingerprint

        // Snapshot any permissions that are currently healthy.
        recordGrantedPermissionsSnapshot()

        let buildChanged = (previousBuild != nil && previousBuild != currentBuild)
            || (previousVersion != nil && previousVersion != currentVersion)

        AppStorage.lastLaunchedAppVersion = currentVersion
        AppStorage.lastLaunchedBuildFingerprint = currentBuild

        guard isAdHocSigned(),
              buildChanged,
              AppStorage.lastPromptedStaleBuild != currentBuild else {
            return
        }

        let stale = stalePermissions()
        guard !stale.isEmpty else { return }

        AppStorage.lastPromptedStaleBuild = currentBuild

        let bulletLines = stale.map { "• \($0.displayName)（\($0.featureSummary)）" }.joined(separator: "\n")
        let fdaHint = stale.contains(.fullDiskAccess)
            ? L("\n\n提示：「完全磁盘访问」受系统保护，若开关仍显示开启，请在系统设置中先关闭再重新开启。", "\n\nNote: Full Disk Access is system-protected; if its toggle still looks ON, turn it OFF and back ON in System Settings.")
            : ""

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.icon = NSApp.applicationIconImage
        alert.messageText = L("检测到 Finder X 已更新，以下权限需重新生效", "Finder X Was Updated — Refresh Permissions")
        alert.informativeText = L(
            "开源社区版采用本地签名，版本更新后 macOS 会使旧版权限缓存失效（即使系统设置中的开关仍显示开启）。本次受影响的权限：\n\n\(bulletLines)\(fdaHint)\n\n点击下方按钮将自动清理旧记录并打开系统设置，重新勾选 Finder X 即可恢复。",
            "Community builds use ad-hoc signing, so macOS invalidates cached permissions after an update even when toggles look ON. Affected permissions:\n\n\(bulletLines)\(fdaHint)\n\nClick below to clear stale TCC records and open System Settings to re-enable Finder X."
        )
        alert.addButton(withTitle: L("一键清理旧记录并前往设置", "Clear Stale Entries & Open Settings"))
        alert.addButton(withTitle: L("稍后再说", "Later"))

        if alert.runModal() == .alertFirstButtonReturn {
            resetStalePermissionsAndOpenSettings(for: stale) {
                FinderRightClickMenu.shared.refresh()
                DockClickMinimizeService.shared.syncRunningState()
                GlobalInputStatsService.shared.syncRunningState()
            }
        }
    }
}

struct LaunchAtLoginPathConflict: LocalizedError {
    static let installedPath = "/Applications/Finder X.app"
    let runningPath: String

    var errorDescription: String? {
        L(
            "系统登录项绑定的是 \(Self.installedPath)，而当前运行的 Finder X 位于另一个路径：\n\(runningPath)\n\nmacOS 因此拒绝了此次更改，现有的系统登录项未被修改。请退出当前副本，改从 \(Self.installedPath) 启动后再更改开机自启动设置，或打开登录项设置进行管理。",
            "The system login item is bound to \(Self.installedPath), but this copy of Finder X is running from a different path:\n\(runningPath)\n\nmacOS therefore refused this change. The existing system login item was not modified. Quit this copy and open \(Self.installedPath) to change Launch at Login, or open Login Items settings to manage it."
        )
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
        let before = SMAppService.mainApp.status
        var loginItemExists = before == .enabled || before == .requiresApproval
        do {
            if enabled {
                if before != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else if loginItemExists {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            let after = SMAppService.mainApp.status
            loginItemExists = loginItemExists || after == .enabled || after == .requiresApproval
            if let conflict = currentPathConflict(error: error, loginItemExists: loginItemExists) {
                throw conflict
            }
            throw error
        }
        // A different copy can fail silently. Never present an unapplied change as success.
        let after = SMAppService.mainApp.status
        let applied = enabled
            ? (after == .enabled || after == .requiresApproval)
            : (after != .enabled && after != .requiresApproval)
        if !applied {
            let error = NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))
            if let conflict = currentPathConflict(error: error, loginItemExists: false) {
                throw conflict
            }
        }
    }

    private static func currentPathConflict(error: Error, loginItemExists: Bool) -> LaunchAtLoginPathConflict? {
        let installed = URL(fileURLWithPath: LaunchAtLoginPathConflict.installedPath)
        let data = try? Data(contentsOf: installed.appendingPathComponent("Contents/Info.plist"))
        let plist = data.flatMap { try? PropertyListSerialization.propertyList(from: $0, options: [], format: nil) } as? [String: Any]
        let installedID = plist?["CFBundleIdentifier"] as? String
        let matchingInstalledApp = installedID != nil && installedID == Bundle.main.bundleIdentifier
        return pathConflict(error: error, runningPath: Bundle.main.bundleURL.path,
                            loginItemExists: loginItemExists,
                            matchingInstalledApp: matchingInstalledApp)
    }

    static func pathConflict(error: Error, runningPath: String, loginItemExists: Bool,
                             matchingInstalledApp: Bool) -> LaunchAtLoginPathConflict? {
        if let conflict = error as? LaunchAtLoginPathConflict { return conflict }
        func normalized(_ path: String) -> String {
            URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
        }
        let running = normalized(runningPath)
        guard running != normalized(LaunchAtLoginPathConflict.installedPath) else { return nil }
        guard loginItemExists || (matchingInstalledApp && isPermissionDenied(error as NSError)) else { return nil }
        return LaunchAtLoginPathConflict(runningPath: running)
    }

    private static func isPermissionDenied(_ error: NSError, depth: Int = 0) -> Bool {
        if error.domain == NSPOSIXErrorDomain && (error.code == Int(EPERM) || error.code == Int(EACCES)) {
            return true
        }
        if error.domain == NSCocoaErrorDomain &&
            (error.code == NSFileWriteNoPermissionError || error.code == NSFileReadNoPermissionError) {
            return true
        }
        // The mismatched copy may report no registered login item. Service Management
        // can reject it with an invalid-parameter, signature, or authorization error.
        if error.domain == "SMAppServiceErrorDomain" &&
            [1, kSMErrorInvalidSignature, kSMErrorAuthorizationFailure].contains(error.code) {
            return true
        }
        let texts = [
            error.localizedDescription,
            error.localizedFailureReason ?? "",
            error.userInfo[NSDebugDescriptionErrorKey] as? String ?? ""
        ].map { $0.lowercased() }
        if texts.contains(where: {
            $0.contains("operation not permitted") || $0.contains("permission denied") ||
            $0.contains("does not match container codesign info")
        }) {
            return true
        }
        guard depth < 8 else { return false }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError,
           isPermissionDenied(underlying, depth: depth + 1) {
            return true
        }
        if let multiple = error.userInfo[NSMultipleUnderlyingErrorsKey] as? [NSError] {
            return multiple.contains { isPermissionDenied($0, depth: depth + 1) }
        }
        return false
    }

    static func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    @MainActor
    static func presentPathConflict(_ conflict: LaunchAtLoginPathConflict, in window: NSWindow?) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("无法更新开机自启动设置", "Could Not Update Launch at Login")
        alert.informativeText = conflict.errorDescription ?? ""
        alert.addButton(withTitle: L("打开登录项设置", "Open Login Items Settings"))
        let cancel = alert.addButton(withTitle: L("取消", "Cancel"))
        cancel.keyEquivalent = "\u{1b}"
        NSApp.activate(ignoringOtherApps: true)
        AlertPresenter.present(alert, in: window) { response in
            if response == .alertFirstButtonReturn {
                SMAppService.openSystemSettingsLoginItems()
            }
        }
    }
}

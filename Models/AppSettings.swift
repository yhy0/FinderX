import AppKit
import Foundation

extension Notification.Name {
    static let appSettingsDidChange = Notification.Name("FinderX.appSettingsDidChange")
    static let appEffectiveAppearanceDidChange = Notification.Name("FinderX.appEffectiveAppearanceDidChange")
}

enum EnterKeyAction: String, CaseIterable {
    case rename
    case open

    var title: String {
        switch self {
        case .rename: return L("重命名", "Rename")
        case .open: return L("打开", "Open")
        }
    }
}

enum BackspaceKeyAction: String, CaseIterable {
    case moveToTrash
    case goUp
    case none

    var title: String {
        switch self {
        case .moveToTrash: return L("删除（移到废纸篓）", "Delete (Move to Trash)")
        case .goUp: return L("返回上级目录", "Go to Parent Folder")
        case .none: return L("无操作", "Do Nothing")
        }
    }
}

enum AppBackgroundMaterial: String, CaseIterable {
    case liquidGlass
    case frostedGlass
    case solid

    var title: String {
        switch self {
        case .liquidGlass:
            if #available(macOS 26.0, *) {
                return L("原生液态玻璃 (Liquid Glass)", "Liquid Glass (macOS 26+)")
            } else {
                return L("液态玻璃（当前系统自动降级为毛玻璃）", "Liquid Glass (Auto Frosted on this macOS)")
            }
        case .frostedGlass:
            return L("经典毛玻璃 (Frosted Glass)", "Classic Frosted Glass")
        case .solid:
            return L("纯色背景 (Solid)", "Solid Background")
        }
    }
}

enum AppAppearance: String, CaseIterable {
    case system
    case light
    case dark

    var title: String {
        switch self {
        case .system: return L("跟随系统", "Follow System")
        case .light: return L("浅色", "Light")
        case .dark: return L("深色", "Dark")
        }
    }

    var symbol: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    var appearanceName: NSAppearance.Name? {
        switch self {
        case .system: return nil
        case .light: return .aqua
        case .dark: return .darkAqua
        }
    }
}

enum AppFontWeight: String, CaseIterable {
    case light
    case regular
    case medium
    case semibold
    case bold

    var title: String {
        switch self {
        case .light: return L("细体 (Light)", "Light")
        case .regular: return L("常规 (Regular)", "Regular")
        case .medium: return L("中等 (Medium)", "Medium")
        case .semibold: return L("半粗 (Semibold)", "Semibold")
        case .bold: return L("粗体 (Bold)", "Bold")
        }
    }

    var nsWeight: NSFont.Weight {
        switch self {
        case .light: return .light
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        }
    }

    var fontManagerWeight: Int {
        switch self {
        case .light: return 3
        case .regular: return 5
        case .medium: return 6
        case .semibold: return 8
        case .bold: return 9
        }
    }
}

// A setting change carries identities only, never preference values. Legacy notifications
// without key information intentionally invalidate all consumers for compatibility.
enum AppSettingsDomain: String, CaseIterable {
    case appearance, language, typography, fileBrowser, cleanup, inputStats, quota, fileDialog, debug, spotlight, indexGuard, hud, desktop, clipboard, dock, inputSource, battery, shelf, presence, general
}

enum AppSettingsKey: String, CaseIterable {
    case enterKeyAction
    case backspaceKeyAction
    case confirmBeforeTrash
    case calculateFolderSizes
    case openExternalPathsInSinglePane
    case replacesFinderContextMenu
    case fileDialogCompanionEnabled
    case fileDialogJumpHotKeyEnabled
    case fileDialogJumpHotKey
    case activeFoldersEnabled
    case showMenuBarIcon
    case menuBarExtrasHideOriginalIcons
    case hasCompletedOnboarding
    case showHiddenFilesGlobal
    case fontFamilyName
    case fontSize
    case fontWeight
    case terminalAppPath
    case editorAppPath
    case language
    case appearance
    case backgroundMaterial
    case glassTranslucency
    case spaceOldFileDays
    case spaceActiveProjectDays
    case thumbnailItemSize
    case ignoredOrphanPaths
    case ignoredJunkPaths
    case customPurgePaths
    case desktopWidgetsEnabled
    case showSystemMonitorWidget
    case showDesktopBoxWidget
    case showProductivityWidget
    case desktopWidgetsLocked
    case systemMonitorWidgetOrigin
    case desktopBoxWidgetOrigin
    case productivityWidgetOrigin
    case desktopBoxDirectoryPath
    case hideNativeDesktopIcons
    case inputStatsEnabled
    case llmQuotaEnabled
    case openRouterAPIKey
    case showPixelPet
    case pixelPetOrigin
    case pixelPetTheme
    case pixelPetScale
    case pixelPetAutoRoam
    case pixelPetAvoidCursor
    case pixelPetAudioRhythm
    case pixelPetZodiacShichenAutoSwitch
    case pixelPetVisualStyle
    case dragonExpressionMode
    case clipboardEnabled
    case clipboardDirectPaste
    case clipboardPasteAsPlainText
    case clipboardRemoveTrailingNewline
    case clipboardRetentionDays
    case clipboardIgnoreSensitive
    case clipboardIgnoreEphemeral
    case clipboardShowDuringScreenShare
    case clipboardSoundEnabled
    case clipboardQuickPasteModifier
    case clipboardHotKey
    case clipboardIgnoredApps
    case dockClickMinimizeEnabled
    case dockHoverWindowListEnabled
    case dockHoverChromeProfileLabelsEnabled
    case spatialDockEnabled // legacy Boolean; used only to migrate old prototypes
    case spatialDockMode
    case spatialDockAppMoveMode
    case spatialDockHidesNativeDock
    case dockClickBehavior
    case dockClickFallbackToHide
    case dockClickExcludedApps
    case appInputSourceAutoSwitchEnabled
    case appInputSourceShowIndicator
    case appInputSourceIndicatorPosition
    case appInputSourceRules
    case hasSeededDefaultInputSourceRules
    case debugLoggingEnabled
    case batteryKeepAwakeEnabled
    case batteryLowProtectionEnabled
    case batteryLowProtectionThreshold
    case batteryPowerAlertsEnabled
    case batteryChargeLimitEnabled
    case batteryChargeLimitPercent
    case developerIndexGuardEnabled
    case developerIndexGuardNotificationsEnabled
    case developerIndexGuardReminderHistory
    case developerIndexGuardRoots
    case developerIndexGuardCustomDirectories
    case spotlightGlobalHotKeyEnabled
    case spotlightHotKey
    case spotlightGitHubSearchAlias
    case spotlightGoogleSearchAlias
    case spotlightClipboardSearchAlias
    case spotlightCleanSearchAlias
    case spotlightRemoveSearchAlias
    case windowManagementEnabled
    case linkedWindowDividerEnabled
    case windowManagementShortcuts
    case fileShelfTTLSeconds
    case fileShelfAutoCaptureScreenshots
    case fileShelfAutoCaptureCopiedFiles
    case fileShelfRemoveAfterDragOut
    case dynamicIslandHUDEnabled
    case notchControlCenterHoverEnabled
    case notchDropZoneEnabled
    case islandInputSourceHUDEnabled
    case islandScreenshotPreviewEnabled
    case islandScrollVolumeEnabled
    case externalDisplayDeepDimmingEnabled
    case systemMediaVolumeHUDEnabled
    case presenceEnabled
    case presenceTrustedDevices
    case presenceLockOnAwayEnabled
    case presenceWakeOnApproachEnabled
    case presencePauseMediaOnAway
    case presenceManualLockGuardEnabled
    case presenceMatchMode
    case presenceDepartureProtectionSeconds

    var storageKey: String { "FinderX." + rawValue }
    var domain: AppSettingsDomain {
        switch self {
        case .appearance, .backgroundMaterial, .glassTranslucency: return .appearance
        case .language: return .language
        case .fontFamilyName, .fontSize, .fontWeight, .thumbnailItemSize: return .typography
        case .enterKeyAction, .backspaceKeyAction, .confirmBeforeTrash, .calculateFolderSizes, .openExternalPathsInSinglePane, .replacesFinderContextMenu, .showHiddenFilesGlobal, .terminalAppPath, .editorAppPath: return .fileBrowser
        case .spaceOldFileDays, .spaceActiveProjectDays, .ignoredOrphanPaths, .ignoredJunkPaths, .customPurgePaths: return .cleanup
        case .inputStatsEnabled: return .inputStats
        case .llmQuotaEnabled, .openRouterAPIKey: return .quota
        case .fileDialogCompanionEnabled, .fileDialogJumpHotKeyEnabled, .fileDialogJumpHotKey, .activeFoldersEnabled: return .fileDialog
        case .debugLoggingEnabled: return .debug
        case .developerIndexGuardEnabled, .developerIndexGuardNotificationsEnabled, .developerIndexGuardReminderHistory, .developerIndexGuardRoots, .developerIndexGuardCustomDirectories: return .indexGuard
        case .spotlightGlobalHotKeyEnabled, .spotlightHotKey, .spotlightGitHubSearchAlias, .spotlightGoogleSearchAlias, .spotlightClipboardSearchAlias, .spotlightCleanSearchAlias, .spotlightRemoveSearchAlias, .windowManagementEnabled, .linkedWindowDividerEnabled, .windowManagementShortcuts: return .spotlight
        case .dynamicIslandHUDEnabled, .notchControlCenterHoverEnabled, .notchDropZoneEnabled, .islandInputSourceHUDEnabled, .islandScreenshotPreviewEnabled, .islandScrollVolumeEnabled, .externalDisplayDeepDimmingEnabled, .systemMediaVolumeHUDEnabled: return .hud
        case .desktopWidgetsEnabled, .desktopWidgetsLocked, .desktopBoxWidgetOrigin, .desktopBoxDirectoryPath, .showSystemMonitorWidget, .showDesktopBoxWidget, .showProductivityWidget, .systemMonitorWidgetOrigin, .productivityWidgetOrigin, .hideNativeDesktopIcons, .showPixelPet, .pixelPetOrigin, .pixelPetTheme, .pixelPetScale, .pixelPetAutoRoam, .pixelPetAvoidCursor, .pixelPetAudioRhythm, .pixelPetZodiacShichenAutoSwitch, .pixelPetVisualStyle, .dragonExpressionMode: return .desktop
        case .clipboardEnabled, .clipboardDirectPaste, .clipboardPasteAsPlainText, .clipboardRemoveTrailingNewline, .clipboardRetentionDays, .clipboardIgnoreSensitive, .clipboardIgnoreEphemeral, .clipboardShowDuringScreenShare, .clipboardSoundEnabled, .clipboardQuickPasteModifier, .clipboardHotKey, .clipboardIgnoredApps: return .clipboard
        case .dockClickMinimizeEnabled, .dockHoverWindowListEnabled, .dockHoverChromeProfileLabelsEnabled, .spatialDockEnabled, .spatialDockMode, .spatialDockAppMoveMode, .spatialDockHidesNativeDock, .dockClickBehavior, .dockClickFallbackToHide, .dockClickExcludedApps: return .dock
        case .appInputSourceAutoSwitchEnabled, .appInputSourceShowIndicator, .appInputSourceIndicatorPosition, .appInputSourceRules, .hasSeededDefaultInputSourceRules: return .inputSource
        case .batteryKeepAwakeEnabled, .batteryLowProtectionEnabled, .batteryLowProtectionThreshold, .batteryPowerAlertsEnabled, .batteryChargeLimitEnabled, .batteryChargeLimitPercent: return .battery
        case .fileShelfTTLSeconds, .fileShelfAutoCaptureScreenshots, .fileShelfAutoCaptureCopiedFiles, .fileShelfRemoveAfterDragOut: return .shelf
        case .presenceEnabled, .presenceTrustedDevices, .presenceLockOnAwayEnabled, .presenceWakeOnApproachEnabled, .presencePauseMediaOnAway, .presenceManualLockGuardEnabled, .presenceMatchMode, .presenceDepartureProtectionSeconds: return .presence
        case .showMenuBarIcon, .menuBarExtrasHideOriginalIcons, .hasCompletedOnboarding: return .general
        }
    }
}

extension Notification {
    static let appSettingsChangedKeysUserInfoKey = "FinderX.changedSettingsKeys"

    var changedSettingsKeys: Set<AppSettingsKey>? {
        guard name == .appSettingsDidChange,
              let names = userInfo?[Self.appSettingsChangedKeysUserInfoKey] as? [String] else { return nil }
        let keys = Set(names.compactMap(AppSettingsKey.init(rawValue:)))
        return keys.count == Set(names).count ? keys : nil
    }

    func affectsSettings(_ keys: AppSettingsKey...) -> Bool {
        guard let changedSettingsKeys else { return true }
        return !changedSettingsKeys.isDisjoint(with: keys)
    }

    func affectsSettingsDomain(_ domains: AppSettingsDomain...) -> Bool {
        guard let changedSettingsKeys else { return true }
        return changedSettingsKeys.contains { domains.contains($0.domain) }
    }
}

final class AppSettings {
    // A packaged application has its own Keychain identity. Regression
    // executables use injected stores and must never read the real secret.
    static let shared = AppSettings(openRouterSecretStorage:
        Bundle.main.bundleIdentifier == bundleIdentifier && NSClassFromString("XCTestCase") == nil
        ? KeychainOpenRouterSecretStorage() : nil)
    static let bundleIdentifier = "com.local.FinderX"
    static let availableFontSizes: [CGFloat] = [11, 12, 13, 14, 15, 16, 18, 20]
    static let availableOldFileDays: [Int] = [30, 60, 90, 180]
    static let availableActiveProjectDays: [Int] = [7, 14, 30]
    static let availableThumbnailSizes: [CGFloat] = [76, 96, 128, 156]
    static let availablePresenceDepartureProtectionSeconds = PresenceDepartureProtection.options

    static let knownTerminalPaths: [String] = [
        "/Applications/Warp.app",
        "/Applications/iTerm.app",
        "/Applications/Ghostty.app",
        "/Applications/WezTerm.app",
        "/Applications/Alacritty.app",
        "/Applications/kitty.app",
        "/Applications/Hyper.app",
        "/System/Applications/Utilities/Terminal.app"
    ]

    static let knownEditorPaths: [String] = [
        "/Applications/Visual Studio Code.app",
        "/Applications/Cursor.app",
        "/Applications/Antigravity.app",
        "/Applications/Zed.app",
        "/Applications/Windsurf.app",
        "/Applications/Trae.app",
        "/Applications/Sublime Text.app",
        "/Applications/Xcode.app",
        "/Applications/IntelliJ IDEA.app",
        "/Applications/PyCharm.app",
        "/Applications/WebStorm.app",
        "/Applications/GoLand.app",
        "/System/Applications/TextEdit.app"
    ]

    private let defaults: UserDefaults
    private let notificationCenter: NotificationCenter
    private let openRouterCredentials: OpenRouterCredentialStore?

    private typealias Keys = AppSettingsKey

    init(defaults: UserDefaults = .standard, notificationCenter: NotificationCenter = .default,
         openRouterSecretStorage: OpenRouterSecretStorage? = nil) {
        self.defaults = defaults
        self.notificationCenter = notificationCenter
        self.openRouterCredentials = openRouterSecretStorage.map {
            OpenRouterCredentialStore(defaults: defaults, key: Keys.openRouterAPIKey.storageKey, storage: $0)
        }
        let defaultTerminal = Self.firstExistingPath(Self.knownTerminalPaths) ?? "/System/Applications/Utilities/Terminal.app"
        let defaultEditor = Self.firstExistingPath(Self.knownEditorPaths) ?? "/System/Applications/TextEdit.app"
        let defaultMaterial: AppBackgroundMaterial
        if #available(macOS 26.0, *) {
            defaultMaterial = .liquidGlass
        } else {
            defaultMaterial = .frostedGlass
        }

        // Persist a conservative one-time migration only when legacy timing
        // existed. The new preference always wins; old technical knobs no longer
        // participate in configuration or need to be deleted for rollback.
        let protectionKey = Keys.presenceDepartureProtectionSeconds.storageKey
        if !defaults.bool(forKey: Self.presenceProtectionMigrationKey),
           defaults.object(forKey: "FinderX.presenceAwayConfirmSeconds") != nil
            || defaults.object(forKey: "FinderX.presenceSignalLossTimeoutSeconds") != nil {
            // Registered defaults may be inherited by another suite in this
            // process; a dedicated migration marker distinguishes an explicit
            // choice from a registration fallback.
            if defaults.double(forKey: protectionKey) <= Double(PresenceDepartureProtection.recommendedSeconds) {
                defaults.set(Self.migratedPresenceProtection(defaults: defaults), forKey: protectionKey)
            }
            defaults.set(true, forKey: Self.presenceProtectionMigrationKey)
        }

        defaults.register(defaults: [
            Keys.enterKeyAction.storageKey: EnterKeyAction.rename.rawValue,
            Keys.backspaceKeyAction.storageKey: BackspaceKeyAction.moveToTrash.rawValue,
            Keys.confirmBeforeTrash.storageKey: true,
            Keys.calculateFolderSizes.storageKey: false,
            Keys.openExternalPathsInSinglePane.storageKey: true,
            Keys.fileDialogCompanionEnabled.storageKey: false,
            Keys.fileDialogJumpHotKeyEnabled.storageKey: true,
            Keys.activeFoldersEnabled.storageKey: true,
            Keys.showMenuBarIcon.storageKey: false,
            Keys.menuBarExtrasHideOriginalIcons.storageKey: false,
            Keys.hasCompletedOnboarding.storageKey: false,
            Keys.showHiddenFilesGlobal.storageKey: true,
            Keys.fontFamilyName.storageKey: "",
            Keys.fontSize.storageKey: 13.0,
            Keys.fontWeight.storageKey: AppFontWeight.regular.rawValue,
            Keys.terminalAppPath.storageKey: defaultTerminal,
            Keys.editorAppPath.storageKey: defaultEditor,
            Keys.language.storageKey: AppLanguage.zhHans.rawValue,
            Keys.appearance.storageKey: AppAppearance.system.rawValue,
            Keys.backgroundMaterial.storageKey: defaultMaterial.rawValue,
            Keys.glassTranslucency.storageKey: 0.55,
            Keys.spaceOldFileDays.storageKey: 90,
            Keys.spaceActiveProjectDays.storageKey: 14,
            Keys.thumbnailItemSize.storageKey: 96.0,
            Keys.desktopWidgetsEnabled.storageKey: false,
            Keys.showSystemMonitorWidget.storageKey: true,
            Keys.showDesktopBoxWidget.storageKey: true,
            Keys.showProductivityWidget.storageKey: true,
            Keys.desktopWidgetsLocked.storageKey: false,
            Keys.hideNativeDesktopIcons.storageKey: false,
            Keys.inputStatsEnabled.storageKey: true,
            Keys.llmQuotaEnabled.storageKey: true,
            Keys.showPixelPet.storageKey: false,
            Keys.pixelPetTheme.storageKey: PixelPetTheme.zodiacDragon.rawValue,
            Keys.pixelPetScale.storageKey: PixelPetScale.medium.rawValue,
            Keys.pixelPetAutoRoam.storageKey: true,
            Keys.pixelPetAvoidCursor.storageKey: true,
            Keys.pixelPetAudioRhythm.storageKey: false,
            Keys.pixelPetZodiacShichenAutoSwitch.storageKey: false,
            Keys.pixelPetVisualStyle.storageKey: PetVisualStyle.inkStorybook.rawValue,
            Keys.dragonExpressionMode.storageKey: DragonExpressionMode.auto.rawValue,
            Keys.clipboardEnabled.storageKey: true,
            Keys.clipboardDirectPaste.storageKey: true,
            Keys.clipboardPasteAsPlainText.storageKey: false,
            Keys.clipboardRemoveTrailingNewline.storageKey: false,
            Keys.clipboardRetentionDays.storageKey: ClipboardRetentionOption.forever.rawValue,
            Keys.clipboardIgnoreSensitive.storageKey: true,
            Keys.clipboardIgnoreEphemeral.storageKey: true,
            Keys.batteryKeepAwakeEnabled.storageKey: false,
            Keys.batteryLowProtectionEnabled.storageKey: true,
            Keys.batteryLowProtectionThreshold.storageKey: 20,
            Keys.batteryPowerAlertsEnabled.storageKey: true,
            Keys.batteryChargeLimitEnabled.storageKey: false,
            Keys.batteryChargeLimitPercent.storageKey: 80,
            Keys.clipboardShowDuringScreenShare.storageKey: true,
            Keys.clipboardSoundEnabled.storageKey: false,
            Keys.clipboardQuickPasteModifier.storageKey: 0,
            Keys.dockClickMinimizeEnabled.storageKey: true,
            Keys.dockHoverWindowListEnabled.storageKey: false,
            Keys.dockHoverChromeProfileLabelsEnabled.storageKey: false,
            Keys.spatialDockEnabled.storageKey: false,
            Keys.dockClickBehavior.storageKey: DockClickBehavior.minimizeWindows.rawValue,
            Keys.dockClickFallbackToHide.storageKey: false,
            Keys.appInputSourceAutoSwitchEnabled.storageKey: true,
            Keys.appInputSourceShowIndicator.storageKey: true,
            Keys.appInputSourceIndicatorPosition.storageKey: InputSourceIndicatorPosition.topCenter.rawValue,
            Keys.hasSeededDefaultInputSourceRules.storageKey: false,
            Keys.debugLoggingEnabled.storageKey: false,
            Keys.developerIndexGuardEnabled.storageKey: true,
            Keys.developerIndexGuardNotificationsEnabled.storageKey: true,
            Keys.developerIndexGuardRoots.storageKey: [String](),
            Keys.spotlightGlobalHotKeyEnabled.storageKey: true,
            Keys.spotlightGitHubSearchAlias.storageKey: "gh",
            Keys.spotlightGoogleSearchAlias.storageKey: "g",
            Keys.spotlightClipboardSearchAlias.storageKey: "cb",
            Keys.spotlightCleanSearchAlias.storageKey: "clean",
            Keys.spotlightRemoveSearchAlias.storageKey: "remove",
            Keys.windowManagementEnabled.storageKey: true,
            Keys.linkedWindowDividerEnabled.storageKey: true,
            Keys.fileShelfTTLSeconds.storageKey: 300,
            Keys.fileShelfAutoCaptureScreenshots.storageKey: true,
            Keys.fileShelfAutoCaptureCopiedFiles.storageKey: true,
            Keys.fileShelfRemoveAfterDragOut.storageKey: false,
            Keys.dynamicIslandHUDEnabled.storageKey: true,
            Keys.notchControlCenterHoverEnabled.storageKey: true,
            Keys.notchDropZoneEnabled.storageKey: true,
            Keys.islandInputSourceHUDEnabled.storageKey: true,
            Keys.islandScreenshotPreviewEnabled.storageKey: true,
            Keys.islandScrollVolumeEnabled.storageKey: false,
            Keys.externalDisplayDeepDimmingEnabled.storageKey: true,
            Keys.systemMediaVolumeHUDEnabled.storageKey: true,
            Keys.presenceEnabled.storageKey: false,
            Keys.presenceLockOnAwayEnabled.storageKey: true,
            Keys.presenceWakeOnApproachEnabled.storageKey: false,
            Keys.presencePauseMediaOnAway.storageKey: false,
            Keys.presenceManualLockGuardEnabled.storageKey: true,
            Keys.presenceMatchMode.storageKey: PresenceDeviceMatchMode.anyTrustedNear.rawValue,
            Keys.presenceDepartureProtectionSeconds.storageKey: PresenceDepartureProtection.recommendedSeconds
        ])
    }

    static func firstExistingPath(_ candidates: [String]) -> String? {
        candidates.first { FileManager.default.fileExists(atPath: $0) }
    }

    static func installedApps(from candidates: [String], ensuring currentPath: String) -> [String] {
        var result = candidates.filter { FileManager.default.fileExists(atPath: $0) }
        if !currentPath.isEmpty && FileManager.default.fileExists(atPath: currentPath) && !result.contains(currentPath) {
            result.insert(currentPath, at: 0)
        }
        return result
    }

    var enterKeyAction: EnterKeyAction {
        get { EnterKeyAction(rawValue: defaults.string(forKey: Keys.enterKeyAction.storageKey) ?? "") ?? .rename }
        set {
            setAndNotify(newValue.rawValue, key: .enterKeyAction)
        }
    }

    var backspaceKeyAction: BackspaceKeyAction {
        get { BackspaceKeyAction(rawValue: defaults.string(forKey: Keys.backspaceKeyAction.storageKey) ?? "") ?? .moveToTrash }
        set {
            setAndNotify(newValue.rawValue, key: .backspaceKeyAction)
        }
    }

    var confirmBeforeTrash: Bool {
        get { defaults.bool(forKey: Keys.confirmBeforeTrash.storageKey) }
        set {
            setAndNotify(newValue, key: .confirmBeforeTrash)
        }
    }

    var calculateFolderSizes: Bool {
        get { defaults.bool(forKey: Keys.calculateFolderSizes.storageKey) }
        set {
            setAndNotify(newValue, key: .calculateFolderSizes)
        }
    }

    var openExternalPathsInSinglePane: Bool {
        get { defaults.bool(forKey: Keys.openExternalPathsInSinglePane.storageKey) }
        set {
            setAndNotify(newValue, key: .openExternalPathsInSinglePane)
        }
    }

    var replacesFinderContextMenu: Bool {
        get { defaults.bool(forKey: Keys.replacesFinderContextMenu.storageKey) }
        set {
            setAndNotify(newValue, key: .replacesFinderContextMenu)
        }
    }

    var fileDialogCompanionEnabled: Bool {
        get { defaults.bool(forKey: Keys.fileDialogCompanionEnabled.storageKey) }
        set {
            setAndNotify(newValue, key: .fileDialogCompanionEnabled)
        }
    }

    var fileDialogJumpHotKeyEnabled: Bool {
        get { defaults.bool(forKey: Keys.fileDialogJumpHotKeyEnabled.storageKey) }
        set {
            setAndNotify(newValue, key: .fileDialogJumpHotKeyEnabled)
        }
    }

    var fileDialogJumpHotKey: ClipboardShortcut {
        get {
            guard let data = defaults.data(forKey: Keys.fileDialogJumpHotKey.storageKey),
                  let decoded = try? JSONDecoder().decode(ClipboardShortcut.self, from: data) else {
                return .defaultFileDialogJumpShortcut
            }
            return decoded
        }
        set {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            if let data = try? encoder.encode(newValue) { setAndNotify(data, key: .fileDialogJumpHotKey) }
        }
    }

    var activeFoldersEnabled: Bool {
        get { defaults.bool(forKey: Keys.activeFoldersEnabled.storageKey) }
        set {
            setAndNotify(newValue, key: .activeFoldersEnabled)
        }
    }

    var showMenuBarIcon: Bool {
        get { defaults.bool(forKey: Keys.showMenuBarIcon.storageKey) }
        set {
            setAndNotify(newValue, key: .showMenuBarIcon)
        }
    }

    var menuBarExtrasHideOriginalIcons: Bool {
        get { defaults.bool(forKey: Keys.menuBarExtrasHideOriginalIcons.storageKey) }
        set { setAndNotify(newValue, key: .menuBarExtrasHideOriginalIcons) }
    }

    var hasCompletedOnboarding: Bool {
        get { defaults.bool(forKey: Keys.hasCompletedOnboarding.storageKey) }
        set { defaults.set(newValue, forKey: Keys.hasCompletedOnboarding.storageKey) }
    }

    var showHiddenFilesGlobal: Bool {
        get { defaults.bool(forKey: Keys.showHiddenFilesGlobal.storageKey) }
        set {
            setAndNotify(newValue, key: .showHiddenFilesGlobal)
        }
    }

    var terminalAppPath: String {
        get { defaults.string(forKey: Keys.terminalAppPath.storageKey) ?? "/System/Applications/Utilities/Terminal.app" }
        set {
            setAndNotify(newValue, key: .terminalAppPath)
        }
    }

    var editorAppPath: String {
        get { defaults.string(forKey: Keys.editorAppPath.storageKey) ?? "/System/Applications/TextEdit.app" }
        set {
            setAndNotify(newValue, key: .editorAppPath)
        }
    }

    var language: AppLanguage {
        get { AppLanguage(rawValue: defaults.string(forKey: Keys.language.storageKey) ?? "") ?? .zhHans }
        set {
            setAndNotify(newValue.rawValue, key: .language)
        }
    }

    var appearance: AppAppearance {
        get { AppAppearance(rawValue: defaults.string(forKey: Keys.appearance.storageKey) ?? "") ?? .system }
        set {
            guard appearance != newValue else { return }
            setAndNotify(newValue.rawValue, key: .appearance)
        }
    }

    var backgroundMaterial: AppBackgroundMaterial {
        get { AppBackgroundMaterial(rawValue: defaults.string(forKey: Keys.backgroundMaterial.storageKey) ?? "") ?? .liquidGlass }
        set {
            setAndNotify(newValue.rawValue, key: .backgroundMaterial)
        }
    }

    /// 0.0 (more solid / higher contrast) ... 1.0 (more transparent / glassy)
    var glassTranslucency: CGFloat {
        get {
            let val = CGFloat(defaults.double(forKey: Keys.glassTranslucency.storageKey))
            return max(0.0, min(1.0, val))
        }
        set {
            setAndNotify(Double(max(0.0, min(1.0, newValue))), key: .glassTranslucency)
        }
    }

    var fontFamilyName: String {
        get { defaults.string(forKey: Keys.fontFamilyName.storageKey) ?? "" }
        set {
            setAndNotify(newValue, key: .fontFamilyName)
        }
    }

    var fontSize: CGFloat {
        get {
            let val = CGFloat(defaults.double(forKey: Keys.fontSize.storageKey))
            return max(10, min(22, val > 0 ? val : 13))
        }
        set {
            setAndNotify(Double(max(10, min(22, newValue))), key: .fontSize)
        }
    }

    var fontWeight: AppFontWeight {
        get { AppFontWeight(rawValue: defaults.string(forKey: Keys.fontWeight.storageKey) ?? "") ?? .regular }
        set {
            setAndNotify(newValue.rawValue, key: .fontWeight)
        }
    }

    var listRowHeight: CGFloat {
        max(26, ceil(fontSize + 13))
    }

    var spaceOldFileDays: Int {
        get {
            let v = defaults.integer(forKey: Keys.spaceOldFileDays.storageKey)
            return v > 0 ? v : 90
        }
        set {
            setAndNotify(max(1, newValue), key: .spaceOldFileDays)
        }
    }

    var spaceActiveProjectDays: Int {
        get {
            let v = defaults.integer(forKey: Keys.spaceActiveProjectDays.storageKey)
            return v > 0 ? v : 14
        }
        set {
            setAndNotify(max(1, newValue), key: .spaceActiveProjectDays)
        }
    }

    var ignoredOrphanPaths: [String] {
        get { defaults.stringArray(forKey: Keys.ignoredOrphanPaths.storageKey) ?? [] }
        set {
            setAndNotify(newValue, key: .ignoredOrphanPaths)
        }
    }

    func addIgnoredOrphanPath(_ path: String) {
        let std = URL(fileURLWithPath: path).standardizedFileURL.path
        var current = ignoredOrphanPaths
        if !current.contains(std) {
            current.append(std)
            ignoredOrphanPaths = current
        }
    }

    var ignoredJunkPaths: [String] {
        get { defaults.stringArray(forKey: Keys.ignoredJunkPaths.storageKey) ?? [] }
        set {
            setAndNotify(newValue, key: .ignoredJunkPaths)
        }
    }

    func addIgnoredJunkPath(_ path: String) {
        let std = URL(fileURLWithPath: path).standardizedFileURL.path
        var current = ignoredJunkPaths
        if !current.contains(std) {
            current.append(std)
            ignoredJunkPaths = current
        }
    }

    func removeIgnoredJunkPath(_ path: String) {
        let std = URL(fileURLWithPath: path).standardizedFileURL.path
        ignoredJunkPaths = ignoredJunkPaths.filter { $0 != std }
    }

    var customPurgePaths: [String] {
        get { defaults.stringArray(forKey: Keys.customPurgePaths.storageKey) ?? [] }
        set {
            setAndNotify(newValue, key: .customPurgePaths)
        }
    }

    func addCustomPurgePath(_ path: String) {
        let std = URL(fileURLWithPath: path).standardizedFileURL.path
        var current = customPurgePaths
        if !current.contains(std) {
            current.append(std)
            customPurgePaths = current
        }
    }

    func removeCustomPurgePath(_ path: String) {
        let std = URL(fileURLWithPath: path).standardizedFileURL.path
        customPurgePaths = customPurgePaths.filter { $0 != std }
    }

    var desktopWidgetsEnabled: Bool {
        get { defaults.bool(forKey: Keys.desktopWidgetsEnabled.storageKey) }
        set {
            setAndNotify(newValue, key: .desktopWidgetsEnabled)
        }
    }

    var showSystemMonitorWidget: Bool {
        get { defaults.bool(forKey: Keys.showSystemMonitorWidget.storageKey) }
        set {
            setAndNotify(newValue, key: .showSystemMonitorWidget)
        }
    }

    var showDesktopBoxWidget: Bool {
        get { defaults.bool(forKey: Keys.showDesktopBoxWidget.storageKey) }
        set {
            setAndNotify(newValue, key: .showDesktopBoxWidget)
        }
    }

    var desktopWidgetsLocked: Bool {
        get { defaults.bool(forKey: Keys.desktopWidgetsLocked.storageKey) }
        set {
            setAndNotify(newValue, key: .desktopWidgetsLocked)
        }
    }

    var systemMonitorWidgetOrigin: NSPoint? {
        get {
            guard let raw = defaults.string(forKey: Keys.systemMonitorWidgetOrigin.storageKey) else { return nil }
            let pt = NSPointFromString(raw)
            return pt == .zero && raw != "{0, 0}" ? nil : pt
        }
        set {
            if let newValue {
                defaults.set(NSStringFromPoint(newValue), forKey: Keys.systemMonitorWidgetOrigin.storageKey)
            } else {
                defaults.removeObject(forKey: Keys.systemMonitorWidgetOrigin.storageKey)
            }
        }
    }

    var desktopBoxWidgetOrigin: NSPoint? {
        get {
            guard let raw = defaults.string(forKey: Keys.desktopBoxWidgetOrigin.storageKey) else { return nil }
            let pt = NSPointFromString(raw)
            return pt == .zero && raw != "{0, 0}" ? nil : pt
        }
        set {
            if let newValue {
                defaults.set(NSStringFromPoint(newValue), forKey: Keys.desktopBoxWidgetOrigin.storageKey)
            } else {
                defaults.removeObject(forKey: Keys.desktopBoxWidgetOrigin.storageKey)
            }
        }
    }

    var desktopBoxDirectoryPath: String {
        get {
            if let saved = defaults.string(forKey: Keys.desktopBoxDirectoryPath.storageKey), !saved.isEmpty {
                return saved
            }
            return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first?.path
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop").path
        }
        set {
            setAndNotify(newValue, key: .desktopBoxDirectoryPath)
        }
    }

    var showProductivityWidget: Bool {
        get { defaults.bool(forKey: Keys.showProductivityWidget.storageKey) }
        set {
            setAndNotify(newValue, key: .showProductivityWidget)
        }
    }

    var productivityWidgetOrigin: NSPoint? {
        get {
            guard let raw = defaults.string(forKey: Keys.productivityWidgetOrigin.storageKey) else { return nil }
            let pt = NSPointFromString(raw)
            return pt == .zero && raw != "{0, 0}" ? nil : pt
        }
        set {
            if let newValue {
                defaults.set(NSStringFromPoint(newValue), forKey: Keys.productivityWidgetOrigin.storageKey)
            } else {
                defaults.removeObject(forKey: Keys.productivityWidgetOrigin.storageKey)
            }
        }
    }

    var hideNativeDesktopIcons: Bool {
        get { defaults.bool(forKey: Keys.hideNativeDesktopIcons.storageKey) }
        set {
            setAndNotify(newValue, key: .hideNativeDesktopIcons)
        }
    }

    // MARK: - Input Stats, LLM Quota & Pixel Pet Settings

    var inputStatsEnabled: Bool {
        get { defaults.bool(forKey: Keys.inputStatsEnabled.storageKey) }
        set {
            setAndNotify(newValue, key: .inputStatsEnabled)
        }
    }

    var llmQuotaEnabled: Bool {
        get { defaults.bool(forKey: Keys.llmQuotaEnabled.storageKey) }
        set {
            setAndNotify(newValue, key: .llmQuotaEnabled)
        }
    }

    var openRouterAPIKey: String {
        get {
            #if DEBUG
            // Preserve explicit test overrides without consulting a Keychain.
            if let override = defaults.volatileDomain(forName: UserDefaults.argumentDomain)[Keys.openRouterAPIKey.storageKey] as? String {
                return override
            }
            #endif
            return openRouterCredentials?.read() ?? ""
        }
        set { _ = saveOpenRouterAPIKey(newValue) }
    }

    @discardableResult
    func saveOpenRouterAPIKey(_ value: String) -> Bool {
        guard let openRouterCredentials,
              openRouterCredentials.write(value) else {
            DebugLog.warn("Quota", "OpenRouter credential could not be saved to Keychain")
            return false
        }
        notificationCenter.post(name: .appSettingsDidChange, object: nil,
                                userInfo: [Notification.appSettingsChangedKeysUserInfoKey: [Keys.openRouterAPIKey.rawValue]])
        return true
    }

    var showPixelPet: Bool {
        get { defaults.bool(forKey: Keys.showPixelPet.storageKey) }
        set {
            setAndNotify(newValue, key: .showPixelPet)
        }
    }

    var pixelPetOrigin: NSPoint? {
        get {
            guard let raw = defaults.string(forKey: Keys.pixelPetOrigin.storageKey) else { return nil }
            let pt = NSPointFromString(raw)
            return pt == .zero && raw != "{0, 0}" ? nil : pt
        }
        set {
            if let newValue {
                defaults.set(NSStringFromPoint(newValue), forKey: Keys.pixelPetOrigin.storageKey)
            } else {
                defaults.removeObject(forKey: Keys.pixelPetOrigin.storageKey)
            }
        }
    }

    var pixelPetTheme: PixelPetTheme {
        get { PixelPetTheme(rawValue: defaults.string(forKey: Keys.pixelPetTheme.storageKey) ?? "") ?? .zodiacDragon }
        set {
            setAndNotify(newValue.rawValue, key: .pixelPetTheme)
        }
    }

    var pixelPetScale: PixelPetScale {
        get { PixelPetScale(rawValue: defaults.integer(forKey: Keys.pixelPetScale.storageKey)) ?? .medium }
        set {
            setAndNotify(newValue.rawValue, key: .pixelPetScale)
        }
    }

    var pixelPetAutoRoam: Bool {
        get { defaults.bool(forKey: Keys.pixelPetAutoRoam.storageKey) }
        set {
            setAndNotify(newValue, key: .pixelPetAutoRoam)
        }
    }

    var pixelPetAvoidCursor: Bool {
        get { defaults.bool(forKey: Keys.pixelPetAvoidCursor.storageKey) }
        set {
            setAndNotify(newValue, key: .pixelPetAvoidCursor)
        }
    }

    var pixelPetAudioRhythm: Bool {
        get { defaults.bool(forKey: Keys.pixelPetAudioRhythm.storageKey) }
        set {
            setAndNotify(newValue, key: .pixelPetAudioRhythm)
        }
    }

    var pixelPetZodiacShichenAutoSwitch: Bool {
        get { defaults.bool(forKey: Keys.pixelPetZodiacShichenAutoSwitch.storageKey) }
        set {
            setAndNotify(newValue, key: .pixelPetZodiacShichenAutoSwitch)
        }
    }

    var pixelPetVisualStyle: PetVisualStyle {
        get { PetVisualStyle(rawValue: defaults.string(forKey: Keys.pixelPetVisualStyle.storageKey) ?? "") ?? .inkStorybook }
        set {
            setAndNotify(newValue.rawValue, key: .pixelPetVisualStyle)
        }
    }

    var dragonExpressionMode: DragonExpressionMode {
        get { DragonExpressionMode(rawValue: defaults.string(forKey: Keys.dragonExpressionMode.storageKey) ?? "") ?? .auto }
        set {
            setAndNotify(newValue.rawValue, key: .dragonExpressionMode)
        }
    }

    func resetDesktopWidgetPositions() {
        updateSettings([(.systemMonitorWidgetOrigin, nil), (.desktopBoxWidgetOrigin, nil),
                        (.productivityWidgetOrigin, nil), (.pixelPetOrigin, nil)])
    }

    // MARK: - Clipboard History Settings

    var clipboardEnabled: Bool {
        get { defaults.bool(forKey: Keys.clipboardEnabled.storageKey) }
        set {
            setAndNotify(newValue, key: .clipboardEnabled)
        }
    }

    var clipboardDirectPaste: Bool {
        get { defaults.bool(forKey: Keys.clipboardDirectPaste.storageKey) }
        set {
            setAndNotify(newValue, key: .clipboardDirectPaste)
        }
    }

    var clipboardPasteAsPlainText: Bool {
        get { defaults.bool(forKey: Keys.clipboardPasteAsPlainText.storageKey) }
        set {
            setAndNotify(newValue, key: .clipboardPasteAsPlainText)
        }
    }

    var clipboardRemoveTrailingNewline: Bool {
        get { defaults.bool(forKey: Keys.clipboardRemoveTrailingNewline.storageKey) }
        set {
            setAndNotify(newValue, key: .clipboardRemoveTrailingNewline)
        }
    }

    var clipboardRetentionDays: Int {
        get {
            guard defaults.object(forKey: Keys.clipboardRetentionDays.storageKey) != nil else { return ClipboardRetentionOption.forever.rawValue }
            return max(0, defaults.integer(forKey: Keys.clipboardRetentionDays.storageKey))
        }
        set {
            setAndNotify(max(0, newValue), key: .clipboardRetentionDays)
        }
    }

    var clipboardIgnoreSensitive: Bool {
        get { defaults.bool(forKey: Keys.clipboardIgnoreSensitive.storageKey) }
        set {
            setAndNotify(newValue, key: .clipboardIgnoreSensitive)
        }
    }

    var clipboardIgnoreEphemeral: Bool {
        get { defaults.bool(forKey: Keys.clipboardIgnoreEphemeral.storageKey) }
        set {
            setAndNotify(newValue, key: .clipboardIgnoreEphemeral)
        }
    }

    var clipboardShowDuringScreenShare: Bool {
        get { defaults.bool(forKey: Keys.clipboardShowDuringScreenShare.storageKey) }
        set {
            setAndNotify(newValue, key: .clipboardShowDuringScreenShare)
        }
    }

    var clipboardSoundEnabled: Bool {
        get { defaults.bool(forKey: Keys.clipboardSoundEnabled.storageKey) }
        set {
            setAndNotify(newValue, key: .clipboardSoundEnabled)
        }
    }

    var clipboardQuickPasteModifier: ClipboardQuickPasteModifier {
        get { ClipboardQuickPasteModifier(rawValue: defaults.integer(forKey: Keys.clipboardQuickPasteModifier.storageKey)) ?? .command }
        set {
            setAndNotify(newValue.rawValue, key: .clipboardQuickPasteModifier)
        }
    }

    var clipboardHotKey: ClipboardShortcut {
        get {
            guard let data = defaults.data(forKey: Keys.clipboardHotKey.storageKey),
                  let decoded = try? JSONDecoder().decode(ClipboardShortcut.self, from: data) else {
                return .defaultDrawerShortcut
            }
            return decoded
        }
        set {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            if let data = try? encoder.encode(newValue) { setAndNotify(data, key: .clipboardHotKey) }
        }
    }

    var clipboardIgnoredApps: [ClipboardIgnoredApp] {
        get {
            guard let data = defaults.data(forKey: Keys.clipboardIgnoredApps.storageKey),
                  let decoded = try? JSONDecoder().decode([ClipboardIgnoredApp].self, from: data) else {
                return ClipboardIgnoredApp.defaultApps
            }
            return decoded
        }
        set {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            if let data = try? encoder.encode(newValue) { setAndNotify(data, key: .clipboardIgnoredApps) }
        }
    }

    // MARK: - Dock Click Minimize & Per-App Input Source Settings

    var dockClickMinimizeEnabled: Bool {
        get { defaults.bool(forKey: Keys.dockClickMinimizeEnabled.storageKey) }
        set {
            setAndNotify(newValue, key: .dockClickMinimizeEnabled)
        }
    }

    /// Legacy true maps to multi-display only. Do not register a new raw-value
    /// default that would mask an existing stored Boolean during migration.
    var spatialDockMode: SpatialDockMode {
        get {
            if let raw = defaults.string(forKey: Keys.spatialDockMode.storageKey) {
                return SpatialDockMode(rawValue: raw) ?? .off
            }
            return defaults.bool(forKey: Keys.spatialDockEnabled.storageKey) ? .multipleDisplays : .off
        }
        set { setAndNotify(newValue.rawValue, key: .spatialDockMode) }
    }
    var spatialDockAppMoveMode: SpatialDockAppMoveMode {
        get { defaults.string(forKey: Keys.spatialDockAppMoveMode.storageKey).flatMap(SpatialDockAppMoveMode.init(rawValue:)) ?? .automatic }
        set { setAndNotify(newValue.rawValue, key: .spatialDockAppMoveMode) }
    }
    var spatialDockEnabled: Bool { spatialDockMode.enabled }
    var spatialDockHidesNativeDock: Bool {
        get { defaults.bool(forKey: Keys.spatialDockHidesNativeDock.storageKey) }
        set { setAndNotify(newValue, key: .spatialDockHidesNativeDock) }
    }

    var dockHoverWindowListEnabled: Bool {
        get { defaults.bool(forKey: Keys.dockHoverWindowListEnabled.storageKey) }
        set { setAndNotify(newValue, key: .dockHoverWindowListEnabled) }
    }

    var dockHoverChromeProfileLabelsEnabled: Bool {
        get { defaults.bool(forKey: Keys.dockHoverChromeProfileLabelsEnabled.storageKey) }
        set { setAndNotify(newValue, key: .dockHoverChromeProfileLabelsEnabled) }
    }

    var dockClickBehavior: DockClickBehavior {
        get { DockClickBehavior(rawValue: defaults.string(forKey: Keys.dockClickBehavior.storageKey) ?? "") ?? .minimizeWindows }
        set {
            setAndNotify(newValue.rawValue, key: .dockClickBehavior)
        }
    }

    var dockClickFallbackToHide: Bool {
        get { defaults.bool(forKey: Keys.dockClickFallbackToHide.storageKey) }
        set {
            setAndNotify(newValue, key: .dockClickFallbackToHide)
        }
    }

    var dockClickExcludedApps: [DockClickExcludedApp] {
        get {
            guard let data = defaults.data(forKey: Keys.dockClickExcludedApps.storageKey),
                  let decoded = try? JSONDecoder().decode([DockClickExcludedApp].self, from: data) else {
                return []
            }
            return decoded
        }
        set {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            if let data = try? encoder.encode(newValue) { setAndNotify(data, key: .dockClickExcludedApps) }
        }
    }

    var appInputSourceAutoSwitchEnabled: Bool {
        get { defaults.bool(forKey: Keys.appInputSourceAutoSwitchEnabled.storageKey) }
        set {
            setAndNotify(newValue, key: .appInputSourceAutoSwitchEnabled)
        }
    }

    var appInputSourceShowIndicator: Bool {
        get { defaults.bool(forKey: Keys.appInputSourceShowIndicator.storageKey) }
        set {
            setAndNotify(newValue, key: .appInputSourceShowIndicator)
        }
    }

    var appInputSourceIndicatorPosition: InputSourceIndicatorPosition {
        get { InputSourceIndicatorPosition(rawValue: defaults.string(forKey: Keys.appInputSourceIndicatorPosition.storageKey) ?? "") ?? .topCenter }
        set {
            setAndNotify(newValue.rawValue, key: .appInputSourceIndicatorPosition)
        }
    }

    var appInputSourceRules: [AppInputSourceRule] {
        get {
            guard let data = defaults.data(forKey: Keys.appInputSourceRules.storageKey),
                  let decoded = try? JSONDecoder().decode([AppInputSourceRule].self, from: data) else {
                return []
            }
            return decoded
        }
        set {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            if let data = try? encoder.encode(newValue) { setAndNotify(data, key: .appInputSourceRules) }
        }
    }

    var hasSeededDefaultInputSourceRules: Bool {
        get { defaults.bool(forKey: Keys.hasSeededDefaultInputSourceRules.storageKey) }
        set { defaults.set(newValue, forKey: Keys.hasSeededDefaultInputSourceRules.storageKey) }
    }

    var debugLoggingEnabled: Bool {
        get { defaults.bool(forKey: Keys.debugLoggingEnabled.storageKey) }
        set {
            setAndNotify(newValue, key: .debugLoggingEnabled)
        }
    }

    var thumbnailItemSize: CGFloat {
        get {
            let v = CGFloat(defaults.double(forKey: Keys.thumbnailItemSize.storageKey))
            return max(64, min(180, v > 0 ? v : 96))
        }
        set {
            setAndNotify(Double(max(64, min(180, newValue))), key: .thumbnailItemSize)
        }
    }

    func resetFontToDefault() {
        updateSettings([(.fontFamilyName, ""), (.fontSize, 13.0), (.fontWeight, AppFontWeight.regular.rawValue)])
    }

    func listFont(sizeDelta: CGFloat = 0, monospacedDigits: Bool = false) -> NSFont {
        let targetSize = max(10, fontSize + sizeDelta)
        let weight = fontWeight

        if fontFamilyName.isEmpty {
            if monospacedDigits {
                return NSFont.monospacedDigitSystemFont(ofSize: targetSize, weight: weight.nsWeight)
            }
            return NSFont.systemFont(ofSize: targetSize, weight: weight.nsWeight)
        }

        let traits: NSFontTraitMask = (weight == .bold || weight == .semibold) ? .boldFontMask : []
        if let fmFont = NSFontManager.shared.font(
            withFamily: fontFamilyName,
            traits: traits,
            weight: weight.fontManagerWeight,
            size: targetSize
        ) {
            return fmFont
        }

        let desc = NSFontDescriptor(fontAttributes: [
            .family: fontFamilyName,
            .traits: [NSFontDescriptor.TraitKey.weight: weight.nsWeight]
        ])
        if let descFont = NSFont(descriptor: desc, size: targetSize) {
            return descFont
        }

        return NSFont.systemFont(ofSize: targetSize, weight: weight.nsWeight)
    }

    // MARK: - Smart Battery Life Guard & Keep-Awake

    var batteryKeepAwakeEnabled: Bool {
        get { defaults.bool(forKey: Keys.batteryKeepAwakeEnabled.storageKey) }
        set { setAndNotify(newValue, key: .batteryKeepAwakeEnabled) }
    }

    var batteryLowProtectionEnabled: Bool {
        get { defaults.bool(forKey: Keys.batteryLowProtectionEnabled.storageKey) }
        set { setAndNotify(newValue, key: .batteryLowProtectionEnabled) }
    }

    var batteryLowProtectionThreshold: Int {
        get {
            let v = defaults.integer(forKey: Keys.batteryLowProtectionThreshold.storageKey)
            return v == 0 ? 20 : max(10, min(50, v))
        }
        set { setAndNotify(max(10, min(50, newValue)), key: .batteryLowProtectionThreshold) }
    }

    var batteryPowerAlertsEnabled: Bool {
        get { defaults.bool(forKey: Keys.batteryPowerAlertsEnabled.storageKey) }
        set { setAndNotify(newValue, key: .batteryPowerAlertsEnabled) }
    }

    var batteryChargeLimitEnabled: Bool {
        get { defaults.bool(forKey: Keys.batteryChargeLimitEnabled.storageKey) }
        set { setAndNotify(newValue, key: .batteryChargeLimitEnabled) }
    }

    var batteryChargeLimitPercent: Int {
        get {
            let v = defaults.integer(forKey: Keys.batteryChargeLimitPercent.storageKey)
            return v == 0 ? 80 : max(60, min(95, v))
        }
        set { setAndNotify(max(60, min(95, newValue)), key: .batteryChargeLimitPercent) }
    }

    // MARK: - Developer Index Guard (default discovery, user-approved roots)
    var developerIndexGuardEnabled: Bool {
        get { defaults.bool(forKey: Keys.developerIndexGuardEnabled.storageKey) }
        set { setAndNotify(newValue, key: .developerIndexGuardEnabled) }
    }

    var developerIndexGuardNotificationsEnabled: Bool {
        get { defaults.bool(forKey: Keys.developerIndexGuardNotificationsEnabled.storageKey) }
        set { setAndNotify(newValue, key: .developerIndexGuardNotificationsEnabled) }
    }

    /// Internal presentation history, not a user preference change. Persist
    /// only bounded opaque digests and avoid broadcasting unrelated settings events.
    var developerIndexGuardReminderHistory: [String] {
        get { DeveloperIndexReminderPolicy.normalizedHistory(defaults.stringArray(forKey: Keys.developerIndexGuardReminderHistory.storageKey) ?? []) }
        set {
            let values = DeveloperIndexReminderPolicy.normalizedHistory(newValue)
            guard values != developerIndexGuardReminderHistory else { return }
            defaults.set(values, forKey: Keys.developerIndexGuardReminderHistory.storageKey)
        }
    }

    var developerIndexGuardRoots: [String] {
        get { defaults.stringArray(forKey: Keys.developerIndexGuardRoots.storageKey) ?? [] }
        set { setAndNotify(Array(newValue.prefix(DeveloperIndexGuardScanner.maximumRoots)), key: .developerIndexGuardRoots) }
    }

    /// Explicitly selected exclusion candidates, independent of root discovery.
    var developerIndexGuardCustomDirectories: [DeveloperIndexCustomDirectory] {
        get {
            guard let data = defaults.data(forKey: Keys.developerIndexGuardCustomDirectories.storageKey),
                  let values = try? JSONDecoder().decode([DeveloperIndexCustomDirectory].self, from: data) else { return [] }
            var paths = Set<String>()
            return Array(values.filter { paths.insert($0.path).inserted }.prefix(DeveloperIndexCustomDirectory.maximumCount))
        }
        set {
            var paths = Set<String>()
            let values = Array(newValue.filter { paths.insert($0.path).inserted }.prefix(DeveloperIndexCustomDirectory.maximumCount))
            guard values != developerIndexGuardCustomDirectories else { return }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            if let data = try? encoder.encode(values) { setAndNotify(data, key: .developerIndexGuardCustomDirectories) }
        }
    }

    // MARK: - Global Spotlight Command Palette & Window Management

    var spotlightGlobalHotKeyEnabled: Bool {
        get { defaults.bool(forKey: Keys.spotlightGlobalHotKeyEnabled.storageKey) }
        set {
            setAndNotify(newValue, key: .spotlightGlobalHotKeyEnabled)
        }
    }

    var spotlightHotKey: ClipboardShortcut {
        get {
            guard let data = defaults.data(forKey: Keys.spotlightHotKey.storageKey),
                  let decoded = try? JSONDecoder().decode(ClipboardShortcut.self, from: data) else {
                return .defaultSpotlightShortcut
            }
            return decoded
        }
        set {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            if let data = try? encoder.encode(newValue) { setAndNotify(data, key: .spotlightHotKey) }
        }
    }

    var spotlightGitHubSearchAlias: String {
        defaults.string(forKey: Keys.spotlightGitHubSearchAlias.storageKey) ?? "gh"
    }
    var spotlightGoogleSearchAlias: String {
        defaults.string(forKey: Keys.spotlightGoogleSearchAlias.storageKey) ?? "g"
    }
    var spotlightClipboardSearchAlias: String {
        defaults.string(forKey: Keys.spotlightClipboardSearchAlias.storageKey) ?? "cb"
    }
    var spotlightCleanSearchAlias: String {
        defaults.string(forKey: Keys.spotlightCleanSearchAlias.storageKey) ?? "clean"
    }
    var spotlightRemoveSearchAlias: String {
        defaults.string(forKey: Keys.spotlightRemoveSearchAlias.storageKey) ?? "remove"
    }
    /// Update both atomically: aliases cannot collide or replace reserved
    /// existing commands. Empty disables the corresponding provider.
    /// The clipboard/cleanup/uninstaller aliases keep their stored values and
    /// still participate in collision checks.
    @discardableResult
    func setSpotlightWebSearchAliases(github: String, google: String) -> Bool {
        setSpotlightSearchAliases(github: github, google: google,
            clipboard: spotlightClipboardSearchAlias, clean: spotlightCleanSearchAlias, remove: spotlightRemoveSearchAlias)
    }

    /// Update all Spotlight prefixes atomically. Non-empty aliases must be
    /// pairwise distinct; empty disables that prefix.
    @discardableResult
    func setSpotlightSearchAliases(github: String, google: String, clipboard: String, clean: String, remove: String) -> Bool {
        guard let gh=SpotlightWebQuickSearch.normalizedAlias(github),
              let g=SpotlightWebQuickSearch.normalizedAlias(google),
              let cb=SpotlightWebQuickSearch.normalizedAlias(clipboard),
              let clean=SpotlightWebQuickSearch.normalizedAlias(clean),
              let remove=SpotlightWebQuickSearch.normalizedAlias(remove) else {return false}
        let active=[gh,g,cb,clean,remove].filter{!$0.isEmpty}
        guard Set(active).count == active.count else {return false}
        updateSettings([(.spotlightGitHubSearchAlias,gh),(.spotlightGoogleSearchAlias,g),
                        (.spotlightClipboardSearchAlias,cb),(.spotlightCleanSearchAlias,clean),(.spotlightRemoveSearchAlias,remove)])
        return true
    }

    var windowManagementEnabled: Bool {
        get { defaults.bool(forKey: Keys.windowManagementEnabled.storageKey) }
        set {
            setAndNotify(newValue, key: .windowManagementEnabled)
        }
    }

    var linkedWindowDividerEnabled: Bool {
        get { defaults.bool(forKey: Keys.linkedWindowDividerEnabled.storageKey) }
        set {
            setAndNotify(newValue, key: .linkedWindowDividerEnabled)
        }
    }

    var windowManagementShortcuts: [String: ClipboardShortcut] {
        get {
            guard let data = defaults.data(forKey: Keys.windowManagementShortcuts.storageKey),
                  let decoded = try? JSONDecoder().decode([String: ClipboardShortcut].self, from: data) else {
                return [:]
            }
            return decoded
        }
        set {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            if let data = try? encoder.encode(newValue) { setAndNotify(data, key: .windowManagementShortcuts) }
        }
    }

    func windowManagementShortcut(for action: WindowSnapAction) -> ClipboardShortcut {
        windowManagementShortcuts[action.rawValue] ?? action.defaultShortcut
    }

    func setWindowManagementShortcut(_ shortcut: ClipboardShortcut, for action: WindowSnapAction) {
        var current = windowManagementShortcuts
        current[action.rawValue] = shortcut
        windowManagementShortcuts = current
    }

    func resetWindowManagementShortcuts() {
        setAndNotify(nil, key: .windowManagementShortcuts)
    }

    // MARK: - File Shelf Lifecycle & Auto-Capture

    static let fileShelfTTLOptions: [(seconds: Int, zh: String, en: String)] = [
        (60, "1 分钟", "1 Minute"),
        (180, "3 分钟", "3 Minutes"),
        (300, "5 分钟（默认）", "5 Minutes (Default)"),
        (600, "10 分钟", "10 Minutes"),
        (1800, "30 分钟", "30 Minutes"),
        (3600, "1 小时", "1 Hour"),
        (0, "永不自动清理", "Never Auto-Clear")
    ]

    /// 暂存架非固定条目的自动清理周期（秒），默认 300 秒（5 分钟）；0 表示永不自动清理。
    /// 仅移除暂存架列表记录，绝不删除或改动原文件。
    var fileShelfTTLSeconds: Int {
        get {
            guard defaults.object(forKey: Keys.fileShelfTTLSeconds.storageKey) != nil else { return 300 }
            return max(0, defaults.integer(forKey: Keys.fileShelfTTLSeconds.storageKey))
        }
        set {
            setAndNotify(max(0, newValue), key: .fileShelfTTLSeconds)
        }
    }

    var fileShelfAutoCaptureScreenshots: Bool {
        get { defaults.bool(forKey: Keys.fileShelfAutoCaptureScreenshots.storageKey) }
        set {
            setAndNotify(newValue, key: .fileShelfAutoCaptureScreenshots)
        }
    }

    var fileShelfAutoCaptureCopiedFiles: Bool {
        get { defaults.bool(forKey: Keys.fileShelfAutoCaptureCopiedFiles.storageKey) }
        set {
            setAndNotify(newValue, key: .fileShelfAutoCaptureCopiedFiles)
        }
    }

    /// 从暂存架拖出文件并投递成功后，自动从暂存架移除对应条目（不删除磁盘上的原文件）。
    var fileShelfRemoveAfterDragOut: Bool {
        get { defaults.bool(forKey: Keys.fileShelfRemoveAfterDragOut.storageKey) }
        set {
            setAndNotify(newValue, key: .fileShelfRemoveAfterDragOut)
        }
    }

    // MARK: - Dynamic Island & System HUD

    var dynamicIslandHUDEnabled: Bool {
        get { defaults.bool(forKey: Keys.dynamicIslandHUDEnabled.storageKey) }
        set {
            setAndNotify(newValue, key: .dynamicIslandHUDEnabled)
        }
    }

    var notchControlCenterHoverEnabled: Bool {
        get { defaults.bool(forKey: Keys.notchControlCenterHoverEnabled.storageKey) }
        set { setAndNotify(newValue, key: .notchControlCenterHoverEnabled) }
    }

    var notchDropZoneEnabled: Bool {
        get { defaults.bool(forKey: Keys.notchDropZoneEnabled.storageKey) }
        set { setAndNotify(newValue, key: .notchDropZoneEnabled) }
    }

    var islandInputSourceHUDEnabled: Bool {
        get { defaults.bool(forKey: Keys.islandInputSourceHUDEnabled.storageKey) }
        set { setAndNotify(newValue, key: .islandInputSourceHUDEnabled) }
    }

    var islandScreenshotPreviewEnabled: Bool {
        get { defaults.bool(forKey: Keys.islandScreenshotPreviewEnabled.storageKey) }
        set { setAndNotify(newValue, key: .islandScreenshotPreviewEnabled) }
    }

    /// 悬停在顶部灵动岛/悬浮胶囊上滚轮微调音量（默认关闭，防止浏览网页时误触）。
    var islandScrollVolumeEnabled: Bool {
        get { defaults.bool(forKey: Keys.islandScrollVolumeEnabled.storageKey) }
        set { setAndNotify(newValue, key: .islandScrollVolumeEnabled) }
    }

    /// 外接显示器深度调光作为默认无缝底层能力始终开启（避免历史持久化 false 锁死低亮度曲线）。
    var externalDisplayDeepDimmingEnabled: Bool {
        get { true }
        set { setAndNotify(true, key: .externalDisplayDeepDimmingEnabled) }
    }

    var systemMediaVolumeHUDEnabled: Bool {
        get { defaults.bool(forKey: Keys.systemMediaVolumeHUDEnabled.storageKey) }
        set {
            setAndNotify(newValue, key: .systemMediaVolumeHUDEnabled)
        }
    }

    // MARK: - Device Presence (BLE Proximity)

    var presenceEnabled: Bool {
        get { defaults.bool(forKey: Keys.presenceEnabled.storageKey) }
        set {
            setAndNotify(newValue, key: .presenceEnabled)
        }
    }

    var presenceTrustedDevices: [PresenceTrustedDevice] {
        get {
            guard let data = defaults.data(forKey: Keys.presenceTrustedDevices.storageKey),
                  let decoded = try? JSONDecoder().decode([PresenceTrustedDevice].self, from: data) else {
                return []
            }
            return decoded
        }
        set {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            if let data = try? encoder.encode(newValue) { setAndNotify(data, key: .presenceTrustedDevices) }
        }
    }

    var presenceLockOnAwayEnabled: Bool {
        get { defaults.bool(forKey: Keys.presenceLockOnAwayEnabled.storageKey) }
        set {
            setAndNotify(newValue, key: .presenceLockOnAwayEnabled)
        }
    }

    var presenceWakeOnApproachEnabled: Bool {
        get { defaults.bool(forKey: Keys.presenceWakeOnApproachEnabled.storageKey) }
        set {
            setAndNotify(newValue, key: .presenceWakeOnApproachEnabled)
        }
    }

    var presencePauseMediaOnAway: Bool {
        get { defaults.bool(forKey: Keys.presencePauseMediaOnAway.storageKey) }
        set {
            setAndNotify(newValue, key: .presencePauseMediaOnAway)
        }
    }

    var presenceManualLockGuardEnabled: Bool {
        get { defaults.bool(forKey: Keys.presenceManualLockGuardEnabled.storageKey) }
        set {
            setAndNotify(newValue, key: .presenceManualLockGuardEnabled)
        }
    }

    var presenceMatchMode: PresenceDeviceMatchMode {
        get { PresenceDeviceMatchMode(rawValue: defaults.string(forKey: Keys.presenceMatchMode.storageKey) ?? "") ?? .anyTrustedNear }
        set {
            setAndNotify(newValue.rawValue, key: .presenceMatchMode)
        }
    }

    /// Only expose one user-facing departure protection duration. The radio
    /// thresholds, dwell and packet-loss windows are now algorithm-owned.
    private static let presenceProtectionMigrationKey = "FinderX.presenceProtectionMigrated"
    var presenceDepartureProtectionSeconds: TimeInterval {
        get { TimeInterval(Self.normalizedPresenceProtection(defaults.double(forKey: Keys.presenceDepartureProtectionSeconds.storageKey))) }
        set {
            defaults.set(true, forKey: Self.presenceProtectionMigrationKey)
            setAndNotify(Self.normalizedPresenceProtection(newValue), key: .presenceDepartureProtectionSeconds)
        }
    }

    private static func normalizedPresenceProtection(_ value: TimeInterval) -> Int {
        PresenceDepartureProtection.normalized(value)
    }

    /// One-way conservative fallback for older settings. Do not retain hidden
    /// signal thresholds or separate timeout knobs. Longer legacy values map to
    /// the longest current preset; radio-loss safety windows remain independent.
    private static func migratedPresenceProtection(defaults: UserDefaults) -> Int {
        let legacy = max(Double(PresenceDepartureProtection.recommendedSeconds), defaults.double(forKey: "FinderX.presenceAwayConfirmSeconds"),
                         defaults.double(forKey: "FinderX.presenceSignalLossTimeoutSeconds"))
        return normalizedPresenceProtection(legacy)
    }

    private func setAndNotify(_ value: Any?, key: AppSettingsKey) {
        updateSettings([(key, value)])
    }

    private func updateSettings(_ updates: [(AppSettingsKey, Any?)]) {
        var changed: Set<AppSettingsKey> = []
        for (key, value) in updates {
            let previous = defaults.object(forKey: key.storageKey)
            // Foundation property-list values bridge to NSObject, including NSNumber,
            // arrays and NSData. Avoid unnecessary persistence and observer fan-out.
            if let old = previous as? NSObject, let value, old.isEqual(value) { continue }
            if previous == nil && value == nil { continue }
            if let value { defaults.set(value, forKey: key.storageKey) }
            else { defaults.removeObject(forKey: key.storageKey) }
            changed.insert(key)
        }
        guard !changed.isEmpty else { return }
        notificationCenter.post(name: .appSettingsDidChange, object: nil,
                                userInfo: [Notification.appSettingsChangedKeysUserInfoKey: changed.map(\.rawValue).sorted()])
    }
}

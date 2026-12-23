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

final class AppSettings {
    static let shared = AppSettings()
    static let bundleIdentifier = "com.local.FinderX"
    static let availableFontSizes: [CGFloat] = [11, 12, 13, 14, 15, 16, 18, 20]
    static let availableOldFileDays: [Int] = [30, 60, 90, 180]
    static let availableActiveProjectDays: [Int] = [7, 14, 30]
    static let availableThumbnailSizes: [CGFloat] = [76, 96, 128, 156]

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

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let enterKeyAction = "FinderX.enterKeyAction"
        static let backspaceKeyAction = "FinderX.backspaceKeyAction"
        static let confirmBeforeTrash = "FinderX.confirmBeforeTrash"
        static let calculateFolderSizes = "FinderX.calculateFolderSizes"
        static let openExternalPathsInSinglePane = "FinderX.openExternalPathsInSinglePane"
        static let replacesFinderContextMenu = "FinderX.replacesFinderContextMenu"
        static let fileDialogCompanionEnabled = "FinderX.fileDialogCompanionEnabled"
        static let showMenuBarIcon = "FinderX.showMenuBarIcon"
        static let hasCompletedOnboarding = "FinderX.hasCompletedOnboarding"
        static let showHiddenFilesGlobal = "FinderX.showHiddenFilesGlobal"
        static let fontFamilyName = "FinderX.fontFamilyName"
        static let fontSize = "FinderX.fontSize"
        static let fontWeight = "FinderX.fontWeight"
        static let terminalAppPath = "FinderX.terminalAppPath"
        static let editorAppPath = "FinderX.editorAppPath"
        static let language = "FinderX.language"
        static let appearance = "FinderX.appearance"
        static let backgroundMaterial = "FinderX.backgroundMaterial"
        static let glassTranslucency = "FinderX.glassTranslucency"
        static let spaceOldFileDays = "FinderX.spaceOldFileDays"
        static let spaceActiveProjectDays = "FinderX.spaceActiveProjectDays"
        static let thumbnailItemSize = "FinderX.thumbnailItemSize"
        static let ignoredOrphanPaths = "FinderX.ignoredOrphanPaths"
        static let ignoredJunkPaths = "FinderX.ignoredJunkPaths"
        static let customPurgePaths = "FinderX.customPurgePaths"
        static let desktopWidgetsEnabled = "FinderX.desktopWidgetsEnabled"
        static let showSystemMonitorWidget = "FinderX.showSystemMonitorWidget"
        static let showDesktopBoxWidget = "FinderX.showDesktopBoxWidget"
        static let showProductivityWidget = "FinderX.showProductivityWidget"
        static let desktopWidgetsLocked = "FinderX.desktopWidgetsLocked"
        static let systemMonitorWidgetOrigin = "FinderX.systemMonitorWidgetOrigin"
        static let desktopBoxWidgetOrigin = "FinderX.desktopBoxWidgetOrigin"
        static let productivityWidgetOrigin = "FinderX.productivityWidgetOrigin"
        static let desktopBoxDirectoryPath = "FinderX.desktopBoxDirectoryPath"
        static let hideNativeDesktopIcons = "FinderX.hideNativeDesktopIcons"
        static let inputStatsEnabled = "FinderX.inputStatsEnabled"
        static let llmQuotaEnabled = "FinderX.llmQuotaEnabled"
        static let openRouterAPIKey = "FinderX.openRouterAPIKey"
        static let showPixelPet = "FinderX.showPixelPet"
        static let pixelPetOrigin = "FinderX.pixelPetOrigin"
        static let pixelPetTheme = "FinderX.pixelPetTheme"
        static let pixelPetScale = "FinderX.pixelPetScale"
        static let pixelPetAutoRoam = "FinderX.pixelPetAutoRoam"
        static let pixelPetAvoidCursor = "FinderX.pixelPetAvoidCursor"
        static let pixelPetAudioRhythm = "FinderX.pixelPetAudioRhythm"
        static let pixelPetZodiacShichenAutoSwitch = "FinderX.pixelPetZodiacShichenAutoSwitch"
        static let pixelPetVisualStyle = "FinderX.pixelPetVisualStyle"
        static let dragonExpressionMode = "FinderX.dragonExpressionMode"
        static let clipboardEnabled = "FinderX.clipboardEnabled"
        static let clipboardDirectPaste = "FinderX.clipboardDirectPaste"
        static let clipboardPasteAsPlainText = "FinderX.clipboardPasteAsPlainText"
        static let clipboardRemoveTrailingNewline = "FinderX.clipboardRemoveTrailingNewline"
        static let clipboardRetentionDays = "FinderX.clipboardRetentionDays"
        static let clipboardIgnoreSensitive = "FinderX.clipboardIgnoreSensitive"
        static let clipboardIgnoreEphemeral = "FinderX.clipboardIgnoreEphemeral"
        static let clipboardShowDuringScreenShare = "FinderX.clipboardShowDuringScreenShare"
        static let clipboardSoundEnabled = "FinderX.clipboardSoundEnabled"
        static let clipboardQuickPasteModifier = "FinderX.clipboardQuickPasteModifier"
        static let clipboardHotKey = "FinderX.clipboardHotKey"
        static let clipboardIgnoredApps = "FinderX.clipboardIgnoredApps"
        static let dockClickMinimizeEnabled = "FinderX.dockClickMinimizeEnabled"
        static let dockClickBehavior = "FinderX.dockClickBehavior"
        static let dockClickFallbackToHide = "FinderX.dockClickFallbackToHide"
        static let dockClickExcludedApps = "FinderX.dockClickExcludedApps"
        static let appInputSourceAutoSwitchEnabled = "FinderX.appInputSourceAutoSwitchEnabled"
        static let appInputSourceShowIndicator = "FinderX.appInputSourceShowIndicator"
        static let appInputSourceIndicatorPosition = "FinderX.appInputSourceIndicatorPosition"
        static let appInputSourceRules = "FinderX.appInputSourceRules"
        static let hasSeededDefaultInputSourceRules = "FinderX.hasSeededDefaultInputSourceRules"
        static let debugLoggingEnabled = "FinderX.debugLoggingEnabled"
        static let batteryKeepAwakeEnabled = "FinderX.batteryKeepAwakeEnabled"
        static let batteryLowProtectionEnabled = "FinderX.batteryLowProtectionEnabled"
        static let batteryLowProtectionThreshold = "FinderX.batteryLowProtectionThreshold"
        static let batteryPowerAlertsEnabled = "FinderX.batteryPowerAlertsEnabled"
        static let batteryChargeLimitEnabled = "FinderX.batteryChargeLimitEnabled"
        static let batteryChargeLimitPercent = "FinderX.batteryChargeLimitPercent"
        static let spotlightGlobalHotKeyEnabled = "FinderX.spotlightGlobalHotKeyEnabled"
        static let spotlightHotKey = "FinderX.spotlightHotKey"
        static let windowManagementEnabled = "FinderX.windowManagementEnabled"
        static let windowManagementShortcuts = "FinderX.windowManagementShortcuts"
        static let fileShelfTTLSeconds = "FinderX.fileShelfTTLSeconds"
        static let fileShelfAutoCaptureScreenshots = "FinderX.fileShelfAutoCaptureScreenshots"
        static let fileShelfAutoCaptureCopiedFiles = "FinderX.fileShelfAutoCaptureCopiedFiles"
        static let dynamicIslandHUDEnabled = "FinderX.dynamicIslandHUDEnabled"
        static let systemMediaVolumeHUDEnabled = "FinderX.systemMediaVolumeHUDEnabled"
    }

    private init() {
        let defaultTerminal = Self.firstExistingPath(Self.knownTerminalPaths) ?? "/System/Applications/Utilities/Terminal.app"
        let defaultEditor = Self.firstExistingPath(Self.knownEditorPaths) ?? "/System/Applications/TextEdit.app"
        let defaultMaterial: AppBackgroundMaterial
        if #available(macOS 26.0, *) {
            defaultMaterial = .liquidGlass
        } else {
            defaultMaterial = .frostedGlass
        }

        defaults.register(defaults: [
            Keys.enterKeyAction: EnterKeyAction.rename.rawValue,
            Keys.backspaceKeyAction: BackspaceKeyAction.moveToTrash.rawValue,
            Keys.confirmBeforeTrash: true,
            Keys.calculateFolderSizes: false,
            Keys.openExternalPathsInSinglePane: true,
            Keys.fileDialogCompanionEnabled: false,
            Keys.showMenuBarIcon: false,
            Keys.hasCompletedOnboarding: false,
            Keys.showHiddenFilesGlobal: true,
            Keys.fontFamilyName: "",
            Keys.fontSize: 13.0,
            Keys.fontWeight: AppFontWeight.regular.rawValue,
            Keys.terminalAppPath: defaultTerminal,
            Keys.editorAppPath: defaultEditor,
            Keys.language: AppLanguage.zhHans.rawValue,
            Keys.appearance: AppAppearance.system.rawValue,
            Keys.backgroundMaterial: defaultMaterial.rawValue,
            Keys.glassTranslucency: 0.55,
            Keys.spaceOldFileDays: 90,
            Keys.spaceActiveProjectDays: 14,
            Keys.thumbnailItemSize: 96.0,
            Keys.desktopWidgetsEnabled: false,
            Keys.showSystemMonitorWidget: true,
            Keys.showDesktopBoxWidget: true,
            Keys.showProductivityWidget: true,
            Keys.desktopWidgetsLocked: false,
            Keys.hideNativeDesktopIcons: false,
            Keys.inputStatsEnabled: true,
            Keys.llmQuotaEnabled: true,
            Keys.openRouterAPIKey: "",
            Keys.showPixelPet: false,
            Keys.pixelPetTheme: PixelPetTheme.zodiacDragon.rawValue,
            Keys.pixelPetScale: PixelPetScale.medium.rawValue,
            Keys.pixelPetAutoRoam: true,
            Keys.pixelPetAvoidCursor: true,
            Keys.pixelPetAudioRhythm: false,
            Keys.pixelPetZodiacShichenAutoSwitch: false,
            Keys.pixelPetVisualStyle: PetVisualStyle.layeredPaper.rawValue,
            Keys.dragonExpressionMode: DragonExpressionMode.auto.rawValue,
            Keys.clipboardEnabled: true,
            Keys.clipboardDirectPaste: true,
            Keys.clipboardPasteAsPlainText: false,
            Keys.clipboardRemoveTrailingNewline: false,
            Keys.clipboardRetentionDays: ClipboardRetentionOption.forever.rawValue,
            Keys.clipboardIgnoreSensitive: true,
            Keys.clipboardIgnoreEphemeral: true,
            Keys.batteryKeepAwakeEnabled: false,
            Keys.batteryLowProtectionEnabled: true,
            Keys.batteryLowProtectionThreshold: 20,
            Keys.batteryPowerAlertsEnabled: true,
            Keys.batteryChargeLimitEnabled: false,
            Keys.batteryChargeLimitPercent: 80,
            Keys.clipboardShowDuringScreenShare: true,
            Keys.clipboardSoundEnabled: false,
            Keys.clipboardQuickPasteModifier: 0,
            Keys.dockClickMinimizeEnabled: true,
            Keys.dockClickBehavior: DockClickBehavior.minimizeWindows.rawValue,
            Keys.dockClickFallbackToHide: true,
            Keys.appInputSourceAutoSwitchEnabled: true,
            Keys.appInputSourceShowIndicator: true,
            Keys.appInputSourceIndicatorPosition: InputSourceIndicatorPosition.topCenter.rawValue,
            Keys.hasSeededDefaultInputSourceRules: false,
            Keys.debugLoggingEnabled: false,
            Keys.spotlightGlobalHotKeyEnabled: true,
            Keys.windowManagementEnabled: true,
            Keys.fileShelfTTLSeconds: 300,
            Keys.fileShelfAutoCaptureScreenshots: true,
            Keys.fileShelfAutoCaptureCopiedFiles: true,
            Keys.dynamicIslandHUDEnabled: true,
            Keys.systemMediaVolumeHUDEnabled: true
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
        get { EnterKeyAction(rawValue: defaults.string(forKey: Keys.enterKeyAction) ?? "") ?? .rename }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.enterKeyAction)
            notifyChanged()
        }
    }

    var backspaceKeyAction: BackspaceKeyAction {
        get { BackspaceKeyAction(rawValue: defaults.string(forKey: Keys.backspaceKeyAction) ?? "") ?? .moveToTrash }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.backspaceKeyAction)
            notifyChanged()
        }
    }

    var confirmBeforeTrash: Bool {
        get { defaults.bool(forKey: Keys.confirmBeforeTrash) }
        set {
            defaults.set(newValue, forKey: Keys.confirmBeforeTrash)
            notifyChanged()
        }
    }

    var calculateFolderSizes: Bool {
        get { defaults.bool(forKey: Keys.calculateFolderSizes) }
        set {
            defaults.set(newValue, forKey: Keys.calculateFolderSizes)
            notifyChanged()
        }
    }

    var openExternalPathsInSinglePane: Bool {
        get { defaults.bool(forKey: Keys.openExternalPathsInSinglePane) }
        set {
            defaults.set(newValue, forKey: Keys.openExternalPathsInSinglePane)
            notifyChanged()
        }
    }

    var replacesFinderContextMenu: Bool {
        get { defaults.bool(forKey: Keys.replacesFinderContextMenu) }
        set {
            defaults.set(newValue, forKey: Keys.replacesFinderContextMenu)
            notifyChanged()
        }
    }

    var fileDialogCompanionEnabled: Bool {
        get { defaults.bool(forKey: Keys.fileDialogCompanionEnabled) }
        set {
            defaults.set(newValue, forKey: Keys.fileDialogCompanionEnabled)
            notifyChanged()
        }
    }

    var showMenuBarIcon: Bool {
        get { defaults.bool(forKey: Keys.showMenuBarIcon) }
        set {
            defaults.set(newValue, forKey: Keys.showMenuBarIcon)
            notifyChanged()
        }
    }

    var hasCompletedOnboarding: Bool {
        get { defaults.bool(forKey: Keys.hasCompletedOnboarding) }
        set { defaults.set(newValue, forKey: Keys.hasCompletedOnboarding) }
    }

    var showHiddenFilesGlobal: Bool {
        get { defaults.bool(forKey: Keys.showHiddenFilesGlobal) }
        set {
            defaults.set(newValue, forKey: Keys.showHiddenFilesGlobal)
            notifyChanged()
        }
    }

    var terminalAppPath: String {
        get { defaults.string(forKey: Keys.terminalAppPath) ?? "/System/Applications/Utilities/Terminal.app" }
        set {
            defaults.set(newValue, forKey: Keys.terminalAppPath)
            notifyChanged()
        }
    }

    var editorAppPath: String {
        get { defaults.string(forKey: Keys.editorAppPath) ?? "/System/Applications/TextEdit.app" }
        set {
            defaults.set(newValue, forKey: Keys.editorAppPath)
            notifyChanged()
        }
    }

    var language: AppLanguage {
        get { AppLanguage(rawValue: defaults.string(forKey: Keys.language) ?? "") ?? .zhHans }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.language)
            notifyChanged()
        }
    }

    var appearance: AppAppearance {
        get { AppAppearance(rawValue: defaults.string(forKey: Keys.appearance) ?? "") ?? .system }
        set {
            guard appearance != newValue else { return }
            defaults.set(newValue.rawValue, forKey: Keys.appearance)
            notifyChanged()
        }
    }

    var backgroundMaterial: AppBackgroundMaterial {
        get { AppBackgroundMaterial(rawValue: defaults.string(forKey: Keys.backgroundMaterial) ?? "") ?? .liquidGlass }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.backgroundMaterial)
            notifyChanged()
        }
    }

    /// 0.0 (more solid / higher contrast) ... 1.0 (more transparent / glassy)
    var glassTranslucency: CGFloat {
        get {
            let val = CGFloat(defaults.double(forKey: Keys.glassTranslucency))
            return max(0.0, min(1.0, val))
        }
        set {
            defaults.set(Double(max(0.0, min(1.0, newValue))), forKey: Keys.glassTranslucency)
            notifyChanged()
        }
    }

    var fontFamilyName: String {
        get { defaults.string(forKey: Keys.fontFamilyName) ?? "" }
        set {
            defaults.set(newValue, forKey: Keys.fontFamilyName)
            notifyChanged()
        }
    }

    var fontSize: CGFloat {
        get {
            let val = CGFloat(defaults.double(forKey: Keys.fontSize))
            return max(10, min(22, val > 0 ? val : 13))
        }
        set {
            defaults.set(Double(max(10, min(22, newValue))), forKey: Keys.fontSize)
            notifyChanged()
        }
    }

    var fontWeight: AppFontWeight {
        get { AppFontWeight(rawValue: defaults.string(forKey: Keys.fontWeight) ?? "") ?? .regular }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.fontWeight)
            notifyChanged()
        }
    }

    var listRowHeight: CGFloat {
        max(26, ceil(fontSize + 13))
    }

    var spaceOldFileDays: Int {
        get {
            let v = defaults.integer(forKey: Keys.spaceOldFileDays)
            return v > 0 ? v : 90
        }
        set {
            defaults.set(max(1, newValue), forKey: Keys.spaceOldFileDays)
            notifyChanged()
        }
    }

    var spaceActiveProjectDays: Int {
        get {
            let v = defaults.integer(forKey: Keys.spaceActiveProjectDays)
            return v > 0 ? v : 14
        }
        set {
            defaults.set(max(1, newValue), forKey: Keys.spaceActiveProjectDays)
            notifyChanged()
        }
    }

    var ignoredOrphanPaths: [String] {
        get { defaults.stringArray(forKey: Keys.ignoredOrphanPaths) ?? [] }
        set {
            defaults.set(newValue, forKey: Keys.ignoredOrphanPaths)
            notifyChanged()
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
        get { defaults.stringArray(forKey: Keys.ignoredJunkPaths) ?? [] }
        set {
            defaults.set(newValue, forKey: Keys.ignoredJunkPaths)
            notifyChanged()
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
        get { defaults.stringArray(forKey: Keys.customPurgePaths) ?? [] }
        set {
            defaults.set(newValue, forKey: Keys.customPurgePaths)
            notifyChanged()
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
        get { defaults.bool(forKey: Keys.desktopWidgetsEnabled) }
        set {
            defaults.set(newValue, forKey: Keys.desktopWidgetsEnabled)
            notifyChanged()
        }
    }

    var showSystemMonitorWidget: Bool {
        get { defaults.bool(forKey: Keys.showSystemMonitorWidget) }
        set {
            defaults.set(newValue, forKey: Keys.showSystemMonitorWidget)
            notifyChanged()
        }
    }

    var showDesktopBoxWidget: Bool {
        get { defaults.bool(forKey: Keys.showDesktopBoxWidget) }
        set {
            defaults.set(newValue, forKey: Keys.showDesktopBoxWidget)
            notifyChanged()
        }
    }

    var desktopWidgetsLocked: Bool {
        get { defaults.bool(forKey: Keys.desktopWidgetsLocked) }
        set {
            defaults.set(newValue, forKey: Keys.desktopWidgetsLocked)
            notifyChanged()
        }
    }

    var systemMonitorWidgetOrigin: NSPoint? {
        get {
            guard let raw = defaults.string(forKey: Keys.systemMonitorWidgetOrigin) else { return nil }
            let pt = NSPointFromString(raw)
            return pt == .zero && raw != "{0, 0}" ? nil : pt
        }
        set {
            if let newValue {
                defaults.set(NSStringFromPoint(newValue), forKey: Keys.systemMonitorWidgetOrigin)
            } else {
                defaults.removeObject(forKey: Keys.systemMonitorWidgetOrigin)
            }
        }
    }

    var desktopBoxWidgetOrigin: NSPoint? {
        get {
            guard let raw = defaults.string(forKey: Keys.desktopBoxWidgetOrigin) else { return nil }
            let pt = NSPointFromString(raw)
            return pt == .zero && raw != "{0, 0}" ? nil : pt
        }
        set {
            if let newValue {
                defaults.set(NSStringFromPoint(newValue), forKey: Keys.desktopBoxWidgetOrigin)
            } else {
                defaults.removeObject(forKey: Keys.desktopBoxWidgetOrigin)
            }
        }
    }

    var desktopBoxDirectoryPath: String {
        get {
            if let saved = defaults.string(forKey: Keys.desktopBoxDirectoryPath), !saved.isEmpty {
                return saved
            }
            return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first?.path
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop").path
        }
        set {
            defaults.set(newValue, forKey: Keys.desktopBoxDirectoryPath)
            notifyChanged()
        }
    }

    var showProductivityWidget: Bool {
        get { defaults.bool(forKey: Keys.showProductivityWidget) }
        set {
            defaults.set(newValue, forKey: Keys.showProductivityWidget)
            notifyChanged()
        }
    }

    var productivityWidgetOrigin: NSPoint? {
        get {
            guard let raw = defaults.string(forKey: Keys.productivityWidgetOrigin) else { return nil }
            let pt = NSPointFromString(raw)
            return pt == .zero && raw != "{0, 0}" ? nil : pt
        }
        set {
            if let newValue {
                defaults.set(NSStringFromPoint(newValue), forKey: Keys.productivityWidgetOrigin)
            } else {
                defaults.removeObject(forKey: Keys.productivityWidgetOrigin)
            }
        }
    }

    var hideNativeDesktopIcons: Bool {
        get { defaults.bool(forKey: Keys.hideNativeDesktopIcons) }
        set {
            defaults.set(newValue, forKey: Keys.hideNativeDesktopIcons)
            notifyChanged()
        }
    }

    // MARK: - Input Stats, LLM Quota & Pixel Pet Settings

    var inputStatsEnabled: Bool {
        get { defaults.bool(forKey: Keys.inputStatsEnabled) }
        set {
            defaults.set(newValue, forKey: Keys.inputStatsEnabled)
            notifyChanged()
        }
    }

    var llmQuotaEnabled: Bool {
        get { defaults.bool(forKey: Keys.llmQuotaEnabled) }
        set {
            defaults.set(newValue, forKey: Keys.llmQuotaEnabled)
            notifyChanged()
        }
    }

    var openRouterAPIKey: String {
        get { defaults.string(forKey: Keys.openRouterAPIKey) ?? "" }
        set {
            defaults.set(newValue, forKey: Keys.openRouterAPIKey)
            notifyChanged()
        }
    }

    var showPixelPet: Bool {
        get { defaults.bool(forKey: Keys.showPixelPet) }
        set {
            defaults.set(newValue, forKey: Keys.showPixelPet)
            notifyChanged()
        }
    }

    var pixelPetOrigin: NSPoint? {
        get {
            guard let raw = defaults.string(forKey: Keys.pixelPetOrigin) else { return nil }
            let pt = NSPointFromString(raw)
            return pt == .zero && raw != "{0, 0}" ? nil : pt
        }
        set {
            if let newValue {
                defaults.set(NSStringFromPoint(newValue), forKey: Keys.pixelPetOrigin)
            } else {
                defaults.removeObject(forKey: Keys.pixelPetOrigin)
            }
        }
    }

    var pixelPetTheme: PixelPetTheme {
        get { PixelPetTheme(rawValue: defaults.string(forKey: Keys.pixelPetTheme) ?? "") ?? .zodiacDragon }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.pixelPetTheme)
            notifyChanged()
        }
    }

    var pixelPetScale: PixelPetScale {
        get { PixelPetScale(rawValue: defaults.integer(forKey: Keys.pixelPetScale)) ?? .medium }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.pixelPetScale)
            notifyChanged()
        }
    }

    var pixelPetAutoRoam: Bool {
        get { defaults.bool(forKey: Keys.pixelPetAutoRoam) }
        set {
            defaults.set(newValue, forKey: Keys.pixelPetAutoRoam)
            notifyChanged()
        }
    }

    var pixelPetAvoidCursor: Bool {
        get { defaults.bool(forKey: Keys.pixelPetAvoidCursor) }
        set {
            defaults.set(newValue, forKey: Keys.pixelPetAvoidCursor)
            notifyChanged()
        }
    }

    var pixelPetAudioRhythm: Bool {
        get { defaults.bool(forKey: Keys.pixelPetAudioRhythm) }
        set {
            defaults.set(newValue, forKey: Keys.pixelPetAudioRhythm)
            notifyChanged()
        }
    }

    var pixelPetZodiacShichenAutoSwitch: Bool {
        get { defaults.bool(forKey: Keys.pixelPetZodiacShichenAutoSwitch) }
        set {
            defaults.set(newValue, forKey: Keys.pixelPetZodiacShichenAutoSwitch)
            notifyChanged()
        }
    }

    var pixelPetVisualStyle: PetVisualStyle {
        get { PetVisualStyle(rawValue: defaults.string(forKey: Keys.pixelPetVisualStyle) ?? "") ?? .layeredPaper }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.pixelPetVisualStyle)
            notifyChanged()
        }
    }

    var dragonExpressionMode: DragonExpressionMode {
        get { DragonExpressionMode(rawValue: defaults.string(forKey: Keys.dragonExpressionMode) ?? "") ?? .auto }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.dragonExpressionMode)
            notifyChanged()
        }
    }

    func resetDesktopWidgetPositions() {
        defaults.removeObject(forKey: Keys.systemMonitorWidgetOrigin)
        defaults.removeObject(forKey: Keys.desktopBoxWidgetOrigin)
        defaults.removeObject(forKey: Keys.productivityWidgetOrigin)
        defaults.removeObject(forKey: Keys.pixelPetOrigin)
        notifyChanged()
    }

    // MARK: - Clipboard History Settings

    var clipboardEnabled: Bool {
        get { defaults.bool(forKey: Keys.clipboardEnabled) }
        set {
            defaults.set(newValue, forKey: Keys.clipboardEnabled)
            notifyChanged()
        }
    }

    var clipboardDirectPaste: Bool {
        get { defaults.bool(forKey: Keys.clipboardDirectPaste) }
        set {
            defaults.set(newValue, forKey: Keys.clipboardDirectPaste)
            notifyChanged()
        }
    }

    var clipboardPasteAsPlainText: Bool {
        get { defaults.bool(forKey: Keys.clipboardPasteAsPlainText) }
        set {
            defaults.set(newValue, forKey: Keys.clipboardPasteAsPlainText)
            notifyChanged()
        }
    }

    var clipboardRemoveTrailingNewline: Bool {
        get { defaults.bool(forKey: Keys.clipboardRemoveTrailingNewline) }
        set {
            defaults.set(newValue, forKey: Keys.clipboardRemoveTrailingNewline)
            notifyChanged()
        }
    }

    var clipboardRetentionDays: Int {
        get {
            guard defaults.object(forKey: Keys.clipboardRetentionDays) != nil else { return ClipboardRetentionOption.forever.rawValue }
            return max(0, defaults.integer(forKey: Keys.clipboardRetentionDays))
        }
        set {
            defaults.set(max(0, newValue), forKey: Keys.clipboardRetentionDays)
            notifyChanged()
        }
    }

    var clipboardIgnoreSensitive: Bool {
        get { defaults.bool(forKey: Keys.clipboardIgnoreSensitive) }
        set {
            defaults.set(newValue, forKey: Keys.clipboardIgnoreSensitive)
            notifyChanged()
        }
    }

    var clipboardIgnoreEphemeral: Bool {
        get { defaults.bool(forKey: Keys.clipboardIgnoreEphemeral) }
        set {
            defaults.set(newValue, forKey: Keys.clipboardIgnoreEphemeral)
            notifyChanged()
        }
    }

    var clipboardShowDuringScreenShare: Bool {
        get { defaults.bool(forKey: Keys.clipboardShowDuringScreenShare) }
        set {
            defaults.set(newValue, forKey: Keys.clipboardShowDuringScreenShare)
            notifyChanged()
        }
    }

    var clipboardSoundEnabled: Bool {
        get { defaults.bool(forKey: Keys.clipboardSoundEnabled) }
        set {
            defaults.set(newValue, forKey: Keys.clipboardSoundEnabled)
            notifyChanged()
        }
    }

    var clipboardQuickPasteModifier: ClipboardQuickPasteModifier {
        get { ClipboardQuickPasteModifier(rawValue: defaults.integer(forKey: Keys.clipboardQuickPasteModifier)) ?? .command }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.clipboardQuickPasteModifier)
            notifyChanged()
        }
    }

    var clipboardHotKey: ClipboardShortcut {
        get {
            guard let data = defaults.data(forKey: Keys.clipboardHotKey),
                  let decoded = try? JSONDecoder().decode(ClipboardShortcut.self, from: data) else {
                return .defaultDrawerShortcut
            }
            return decoded
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Keys.clipboardHotKey)
            }
            notifyChanged()
        }
    }

    var clipboardIgnoredApps: [ClipboardIgnoredApp] {
        get {
            guard let data = defaults.data(forKey: Keys.clipboardIgnoredApps),
                  let decoded = try? JSONDecoder().decode([ClipboardIgnoredApp].self, from: data) else {
                return ClipboardIgnoredApp.defaultApps
            }
            return decoded
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Keys.clipboardIgnoredApps)
            }
            notifyChanged()
        }
    }

    // MARK: - Dock Click Minimize & Per-App Input Source Settings

    var dockClickMinimizeEnabled: Bool {
        get { defaults.bool(forKey: Keys.dockClickMinimizeEnabled) }
        set {
            defaults.set(newValue, forKey: Keys.dockClickMinimizeEnabled)
            notifyChanged()
        }
    }

    var dockClickBehavior: DockClickBehavior {
        get { DockClickBehavior(rawValue: defaults.string(forKey: Keys.dockClickBehavior) ?? "") ?? .minimizeWindows }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.dockClickBehavior)
            notifyChanged()
        }
    }

    var dockClickFallbackToHide: Bool {
        get { defaults.bool(forKey: Keys.dockClickFallbackToHide) }
        set {
            defaults.set(newValue, forKey: Keys.dockClickFallbackToHide)
            notifyChanged()
        }
    }

    var dockClickExcludedApps: [DockClickExcludedApp] {
        get {
            guard let data = defaults.data(forKey: Keys.dockClickExcludedApps),
                  let decoded = try? JSONDecoder().decode([DockClickExcludedApp].self, from: data) else {
                return []
            }
            return decoded
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Keys.dockClickExcludedApps)
            }
            notifyChanged()
        }
    }

    var appInputSourceAutoSwitchEnabled: Bool {
        get { defaults.bool(forKey: Keys.appInputSourceAutoSwitchEnabled) }
        set {
            defaults.set(newValue, forKey: Keys.appInputSourceAutoSwitchEnabled)
            notifyChanged()
        }
    }

    var appInputSourceShowIndicator: Bool {
        get { defaults.bool(forKey: Keys.appInputSourceShowIndicator) }
        set {
            defaults.set(newValue, forKey: Keys.appInputSourceShowIndicator)
            notifyChanged()
        }
    }

    var appInputSourceIndicatorPosition: InputSourceIndicatorPosition {
        get { InputSourceIndicatorPosition(rawValue: defaults.string(forKey: Keys.appInputSourceIndicatorPosition) ?? "") ?? .topCenter }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.appInputSourceIndicatorPosition)
            notifyChanged()
        }
    }

    var appInputSourceRules: [AppInputSourceRule] {
        get {
            guard let data = defaults.data(forKey: Keys.appInputSourceRules),
                  let decoded = try? JSONDecoder().decode([AppInputSourceRule].self, from: data) else {
                return []
            }
            return decoded
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Keys.appInputSourceRules)
            }
            notifyChanged()
        }
    }

    var hasSeededDefaultInputSourceRules: Bool {
        get { defaults.bool(forKey: Keys.hasSeededDefaultInputSourceRules) }
        set { defaults.set(newValue, forKey: Keys.hasSeededDefaultInputSourceRules) }
    }

    var debugLoggingEnabled: Bool {
        get { defaults.bool(forKey: Keys.debugLoggingEnabled) }
        set {
            defaults.set(newValue, forKey: Keys.debugLoggingEnabled)
            notifyChanged()
        }
    }

    var thumbnailItemSize: CGFloat {
        get {
            let v = CGFloat(defaults.double(forKey: Keys.thumbnailItemSize))
            return max(64, min(180, v > 0 ? v : 96))
        }
        set {
            defaults.set(Double(max(64, min(180, newValue))), forKey: Keys.thumbnailItemSize)
            notifyChanged()
        }
    }

    func resetFontToDefault() {
        defaults.set("", forKey: Keys.fontFamilyName)
        defaults.set(13.0, forKey: Keys.fontSize)
        defaults.set(AppFontWeight.regular.rawValue, forKey: Keys.fontWeight)
        notifyChanged()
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
        get { defaults.bool(forKey: Keys.batteryKeepAwakeEnabled) }
        set { defaults.set(newValue, forKey: Keys.batteryKeepAwakeEnabled); notifyChanged() }
    }

    var batteryLowProtectionEnabled: Bool {
        get { defaults.bool(forKey: Keys.batteryLowProtectionEnabled) }
        set { defaults.set(newValue, forKey: Keys.batteryLowProtectionEnabled); notifyChanged() }
    }

    var batteryLowProtectionThreshold: Int {
        get {
            let v = defaults.integer(forKey: Keys.batteryLowProtectionThreshold)
            return v == 0 ? 20 : max(10, min(50, v))
        }
        set { defaults.set(max(10, min(50, newValue)), forKey: Keys.batteryLowProtectionThreshold); notifyChanged() }
    }

    var batteryPowerAlertsEnabled: Bool {
        get { defaults.bool(forKey: Keys.batteryPowerAlertsEnabled) }
        set { defaults.set(newValue, forKey: Keys.batteryPowerAlertsEnabled); notifyChanged() }
    }

    var batteryChargeLimitEnabled: Bool {
        get { defaults.bool(forKey: Keys.batteryChargeLimitEnabled) }
        set { defaults.set(newValue, forKey: Keys.batteryChargeLimitEnabled); notifyChanged() }
    }

    var batteryChargeLimitPercent: Int {
        get {
            let v = defaults.integer(forKey: Keys.batteryChargeLimitPercent)
            return v == 0 ? 80 : max(60, min(95, v))
        }
        set { defaults.set(max(60, min(95, newValue)), forKey: Keys.batteryChargeLimitPercent); notifyChanged() }
    }

    // MARK: - Global Spotlight Command Palette & Window Management

    var spotlightGlobalHotKeyEnabled: Bool {
        get { defaults.bool(forKey: Keys.spotlightGlobalHotKeyEnabled) }
        set {
            defaults.set(newValue, forKey: Keys.spotlightGlobalHotKeyEnabled)
            notifyChanged()
        }
    }

    var spotlightHotKey: ClipboardShortcut {
        get {
            guard let data = defaults.data(forKey: Keys.spotlightHotKey),
                  let decoded = try? JSONDecoder().decode(ClipboardShortcut.self, from: data) else {
                return .defaultSpotlightShortcut
            }
            return decoded
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Keys.spotlightHotKey)
            }
            notifyChanged()
        }
    }

    var windowManagementEnabled: Bool {
        get { defaults.bool(forKey: Keys.windowManagementEnabled) }
        set {
            defaults.set(newValue, forKey: Keys.windowManagementEnabled)
            notifyChanged()
        }
    }

    var windowManagementShortcuts: [String: ClipboardShortcut] {
        get {
            guard let data = defaults.data(forKey: Keys.windowManagementShortcuts),
                  let decoded = try? JSONDecoder().decode([String: ClipboardShortcut].self, from: data) else {
                return [:]
            }
            return decoded
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Keys.windowManagementShortcuts)
            }
            notifyChanged()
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
        defaults.removeObject(forKey: Keys.windowManagementShortcuts)
        notifyChanged()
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
            guard defaults.object(forKey: Keys.fileShelfTTLSeconds) != nil else { return 300 }
            return max(0, defaults.integer(forKey: Keys.fileShelfTTLSeconds))
        }
        set {
            defaults.set(max(0, newValue), forKey: Keys.fileShelfTTLSeconds)
            notifyChanged()
        }
    }

    var fileShelfAutoCaptureScreenshots: Bool {
        get { defaults.bool(forKey: Keys.fileShelfAutoCaptureScreenshots) }
        set {
            defaults.set(newValue, forKey: Keys.fileShelfAutoCaptureScreenshots)
            notifyChanged()
        }
    }

    var fileShelfAutoCaptureCopiedFiles: Bool {
        get { defaults.bool(forKey: Keys.fileShelfAutoCaptureCopiedFiles) }
        set {
            defaults.set(newValue, forKey: Keys.fileShelfAutoCaptureCopiedFiles)
            notifyChanged()
        }
    }

    // MARK: - Dynamic Island & System HUD

    var dynamicIslandHUDEnabled: Bool {
        get { defaults.bool(forKey: Keys.dynamicIslandHUDEnabled) }
        set {
            defaults.set(newValue, forKey: Keys.dynamicIslandHUDEnabled)
            notifyChanged()
        }
    }

    var systemMediaVolumeHUDEnabled: Bool {
        get { defaults.bool(forKey: Keys.systemMediaVolumeHUDEnabled) }
        set {
            defaults.set(newValue, forKey: Keys.systemMediaVolumeHUDEnabled)
            notifyChanged()
        }
    }

    private func notifyChanged() {
        NotificationCenter.default.post(name: .appSettingsDidChange, object: nil)
    }
}

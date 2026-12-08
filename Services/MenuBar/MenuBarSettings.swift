import Foundation

/// 菜单栏管理设置（复用统一的 `AppStorage` 与 `AppStorageKeys`）。
enum MenuBarSettings {
    private static var defaults: UserDefaults { AppStorage.defaults }

    private static func bool(forKey key: String, defaultValue: Bool) -> Bool {
        guard defaults.object(forKey: key) != nil else { return defaultValue }
        return defaults.bool(forKey: key)
    }

    private static func double(forKey key: String, defaultValue: Double) -> Double {
        guard defaults.object(forKey: key) != nil else { return defaultValue }
        return defaults.double(forKey: key)
    }

    private static func notify() {
        NotificationCenter.default.post(name: .menuBarStateDidChange, object: nil)
    }

    static var enabled: Bool {
        get { bool(forKey: AppStorageKeys.menuBarEnabled, defaultValue: true) }
        set { defaults.set(newValue, forKey: AppStorageKeys.menuBarEnabled); notify() }
    }

    static var showOnHover: Bool {
        get { bool(forKey: AppStorageKeys.menuBarShowOnHover, defaultValue: true) }
        set { defaults.set(newValue, forKey: AppStorageKeys.menuBarShowOnHover); notify() }
    }

    static var showOnClick: Bool {
        get { bool(forKey: AppStorageKeys.menuBarShowOnClick, defaultValue: true) }
        set { defaults.set(newValue, forKey: AppStorageKeys.menuBarShowOnClick); notify() }
    }

    static var showOnScroll: Bool {
        get { bool(forKey: AppStorageKeys.menuBarShowOnScroll, defaultValue: true) }
        set { defaults.set(newValue, forKey: AppStorageKeys.menuBarShowOnScroll); notify() }
    }

    static var showOnHoverDelay: Double {
        get { double(forKey: AppStorageKeys.menuBarShowOnHoverDelay, defaultValue: 0.2) }
        set { defaults.set(max(0, min(2.0, newValue)), forKey: AppStorageKeys.menuBarShowOnHoverDelay); notify() }
    }

    static var autoRehide: Bool {
        get { bool(forKey: AppStorageKeys.menuBarAutoRehide, defaultValue: true) }
        set { defaults.set(newValue, forKey: AppStorageKeys.menuBarAutoRehide); notify() }
    }

    static var rehideStrategy: RehideStrategy {
        get {
            guard defaults.object(forKey: AppStorageKeys.menuBarRehideStrategy) != nil else { return .smart }
            return RehideStrategy(rawValue: defaults.integer(forKey: AppStorageKeys.menuBarRehideStrategy)) ?? .smart
        }
        set { defaults.set(newValue.rawValue, forKey: AppStorageKeys.menuBarRehideStrategy); notify() }
    }

    static var rehideDelay: Double {
        get { double(forKey: AppStorageKeys.menuBarRehideDelay, defaultValue: 15.0) }
        set { defaults.set(max(1.0, min(30.0, newValue)), forKey: AppStorageKeys.menuBarRehideDelay); notify() }
    }

    static var showSectionDividers: Bool {
        get { bool(forKey: AppStorageKeys.menuBarShowSectionDividers, defaultValue: true) }
        set { defaults.set(newValue, forKey: AppStorageKeys.menuBarShowSectionDividers); notify() }
    }

    static var canToggleAlwaysHidden: Bool {
        get { bool(forKey: AppStorageKeys.menuBarCanToggleAlwaysHidden, defaultValue: true) }
        set { defaults.set(newValue, forKey: AppStorageKeys.menuBarCanToggleAlwaysHidden); notify() }
    }

    static var hideApplicationMenus: Bool {
        get { bool(forKey: AppStorageKeys.menuBarHideApplicationMenus, defaultValue: true) }
        set { defaults.set(newValue, forKey: AppStorageKeys.menuBarHideApplicationMenus); notify() }
    }

    static var useIceBar: Bool {
        get { bool(forKey: AppStorageKeys.menuBarUseIceBar, defaultValue: false) }
        set { defaults.set(newValue, forKey: AppStorageKeys.menuBarUseIceBar); notify() }
    }

    static var showIceIcon: Bool {
        get { bool(forKey: AppStorageKeys.menuBarShowIceIcon, defaultValue: true) }
        set { defaults.set(newValue, forKey: AppStorageKeys.menuBarShowIceIcon); notify() }
    }

    static var enableAlwaysHidden: Bool {
        get { bool(forKey: AppStorageKeys.menuBarEnableAlwaysHidden, defaultValue: false) }
        set { defaults.set(newValue, forKey: AppStorageKeys.menuBarEnableAlwaysHidden); notify() }
    }

    enum RehideStrategy: Int, CaseIterable {
        case smart = 0
        case timed = 1
        case focusedApp = 2

        var title: String {
            switch self {
            case .smart: return L("智能隐藏", "Smart")
            case .timed: return L("定时隐藏", "Timed")
            case .focusedApp: return L("切换应用时", "Focused App")
            }
        }
    }
}

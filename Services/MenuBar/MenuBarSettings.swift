import AppKit
import Foundation

/// UserDefaults-backed settings for Finder X Menu Bar Manager.
enum MenuBarSettings {
    private static let defaults = UserDefaults.standard

    private enum Keys {
        static let enabled = "FinderX.menuBar.enabled"
        static let showOnHover = "FinderX.menuBar.showOnHover"
        static let showOnClick = "FinderX.menuBar.showOnClick"
        static let showOnScroll = "FinderX.menuBar.showOnScroll"
        static let autoRehide = "FinderX.menuBar.autoRehide"
        static let rehideStrategy = "FinderX.menuBar.rehideStrategy"
        static let rehideDelay = "FinderX.menuBar.rehideDelay"
        static let showOnHoverDelay = "FinderX.menuBar.showOnHoverDelay"
        static let showSectionDividers = "FinderX.menuBar.showSectionDividers"
        static let canToggleAlwaysHidden = "FinderX.menuBar.canToggleAlwaysHidden"
        static let hideApplicationMenus = "FinderX.menuBar.hideApplicationMenus"
        static let useIceBar = "FinderX.menuBar.useIceBar"
        static let showIceIcon = "FinderX.menuBar.showIceIcon"
        static let enableAlwaysHidden = "FinderX.menuBar.enableAlwaysHidden"
    }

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

    // MARK: - Master Switch

    static var enabled: Bool {
        get { bool(forKey: Keys.enabled, defaultValue: false) }
        set { defaults.set(newValue, forKey: Keys.enabled); notify() }
    }

    // MARK: - Show Triggers

    static var showOnHover: Bool {
        get { bool(forKey: Keys.showOnHover, defaultValue: true) }
        set { defaults.set(newValue, forKey: Keys.showOnHover); notify() }
    }

    static var showOnClick: Bool {
        get { bool(forKey: Keys.showOnClick, defaultValue: true) }
        set { defaults.set(newValue, forKey: Keys.showOnClick); notify() }
    }

    static var showOnScroll: Bool {
        get { bool(forKey: Keys.showOnScroll, defaultValue: true) }
        set { defaults.set(newValue, forKey: Keys.showOnScroll); notify() }
    }

    static var showOnHoverDelay: Double {
        get { double(forKey: Keys.showOnHoverDelay, defaultValue: 0.2) }
        set { defaults.set(max(0, min(2.0, newValue)), forKey: Keys.showOnHoverDelay); notify() }
    }

    // MARK: - Auto Rehide

    static var autoRehide: Bool {
        get { bool(forKey: Keys.autoRehide, defaultValue: true) }
        set { defaults.set(newValue, forKey: Keys.autoRehide); notify() }
    }

    static var rehideStrategy: RehideStrategy {
        get {
            guard defaults.object(forKey: Keys.rehideStrategy) != nil else { return .smart }
            return RehideStrategy(rawValue: defaults.integer(forKey: Keys.rehideStrategy)) ?? .smart
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.rehideStrategy); notify() }
    }

    static var rehideDelay: Double {
        get { double(forKey: Keys.rehideDelay, defaultValue: 15.0) }
        set { defaults.set(max(1.0, min(30.0, newValue)), forKey: Keys.rehideDelay); notify() }
    }

    // MARK: - Advanced & Appearance

    static var showSectionDividers: Bool {
        get { bool(forKey: Keys.showSectionDividers, defaultValue: false) }
        set { defaults.set(newValue, forKey: Keys.showSectionDividers); notify() }
    }

    static var canToggleAlwaysHidden: Bool {
        get { bool(forKey: Keys.canToggleAlwaysHidden, defaultValue: true) }
        set { defaults.set(newValue, forKey: Keys.canToggleAlwaysHidden); notify() }
    }

    static var hideApplicationMenus: Bool {
        get { bool(forKey: Keys.hideApplicationMenus, defaultValue: true) }
        set { defaults.set(newValue, forKey: Keys.hideApplicationMenus); notify() }
    }

    static var useIceBar: Bool {
        get { bool(forKey: Keys.useIceBar, defaultValue: false) }
        set { defaults.set(newValue, forKey: Keys.useIceBar); notify() }
    }

    static var showIceIcon: Bool {
        get { bool(forKey: Keys.showIceIcon, defaultValue: true) }
        set { defaults.set(newValue, forKey: Keys.showIceIcon); notify() }
    }

    static var enableAlwaysHidden: Bool {
        get { bool(forKey: Keys.enableAlwaysHidden, defaultValue: false) }
        set { defaults.set(newValue, forKey: Keys.enableAlwaysHidden); notify() }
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

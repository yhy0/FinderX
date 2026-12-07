import Foundation

/// Centralized registry of all UserDefaults keys used outside `AppSettings` so key names
/// never drift or collide and all persisted state remains discoverable in one place.
enum AppStorageKeys {
    // Sidebar
    static let customSidebarBookmarks = "FinderX.CustomSidebarBookmarks"
    static let sidebarFavoriteOrder = "FinderX.SidebarFavoriteOrder"
    static let hiddenFinderFavorites = "FinderX.HiddenFinderFavorites"
    static let collapsedSidebarSections = "FinderX.CollapsedSidebarSections"

    // Multi-pane Workspace
    static let savedPanePaths = "FinderX.SavedPanePaths"
    static let workspaceLayout = "FinderX.WorkspaceLayout"

    // Finder Tags
    static let knownCustomTags = "FinderX.KnownCustomTags"

    // Updater
    static let checkForUpdatesAutomatically = "FinderX.checkForUpdatesAutomatically"
    static let lastRemindedRelease = "FinderX.lastRemindedRelease"

    // Archive Settings & Password Book Preferences
    static let archiveCompression = "FinderX.archiveCompression"
    static let archiveExtraction = "FinderX.archiveExtraction"
    static let autoTryPasswordBook = "FinderX.archive.autoTryPasswordBook"
    static let autoSaveDecryptionPassword = "FinderX.archive.autoSaveDecryptionPassword"
}

/// Typed convenience wrapper over `UserDefaults` for workspace, sidebar, and tag persistence.
enum AppStorage {
    static var defaults: UserDefaults { .standard }

    static var workspaceLayoutRaw: Int {
        get { defaults.integer(forKey: AppStorageKeys.workspaceLayout) }
        set { defaults.set(newValue, forKey: AppStorageKeys.workspaceLayout) }
    }

    static var savedPanePaths: [String]? {
        get { defaults.stringArray(forKey: AppStorageKeys.savedPanePaths) }
        set { defaults.set(newValue, forKey: AppStorageKeys.savedPanePaths) }
    }

    static var collapsedSidebarSections: [String]? {
        get { defaults.stringArray(forKey: AppStorageKeys.collapsedSidebarSections) }
        set { defaults.set(newValue, forKey: AppStorageKeys.collapsedSidebarSections) }
    }

    static var knownCustomTags: [String] {
        get { defaults.stringArray(forKey: AppStorageKeys.knownCustomTags) ?? [] }
        set { defaults.set(newValue, forKey: AppStorageKeys.knownCustomTags) }
    }
}

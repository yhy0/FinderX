import Foundation

/// Centralized registry of all UserDefaults keys used outside `AppSettings` so key names
/// never drift or collide and all persisted state remains discoverable in one place.
enum AppStorageKeys {
    // Sidebar
    static let customSidebarBookmarks = "FinderX.CustomSidebarBookmarks"
    static let sidebarFavoriteOrder = "FinderX.SidebarFavoriteOrder"
    static let hiddenFinderFavorites = "FinderX.HiddenFinderFavorites"
    static let hiddenSidebarLocations = "FinderX.HiddenSidebarLocations"
    static let collapsedSidebarSections = "FinderX.CollapsedSidebarSections"

    // Multi-pane Workspace & Tab Session
    static let savedPanePaths = "FinderX.SavedPanePaths"
    static let workspaceLayout = "FinderX.WorkspaceLayout"
    static let workspaceTabSession = "FinderX.WorkspaceTabSession"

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

    // System Monitor & Fan Control
    static let fanControlMode = "FinderX.FanControlMode"
    static let processSortColumn = "FinderX.ProcessSortColumn"
    static let processSortAscending = "FinderX.ProcessSortAscending"

    // Workspace & UI State
    static let filePaneSortColumn = "FinderX.FilePaneSortColumn"
    static let filePaneSortAscending = "FinderX.FilePaneSortAscending"
    static let filePaneBrowsingMode = "FinderX.FilePaneBrowsingMode"
    static let spaceCleanupSectionIndex = "FinderX.SpaceCleanupSectionIndex"
    static let clipboardDrawerPinned = "FinderX.ClipboardDrawerPinned"
    static let desktopBoxCollapsed = "FinderX.DesktopBoxCollapsed"

    // Unified upgrade permission recovery
    static let previouslyGrantedPermissions = "FinderX.PreviouslyGrantedPermissions"
    static let lastLaunchedAppVersion = "FinderX.LastLaunchedAppVersion"
    static let lastLaunchedBuildFingerprint = "FinderX.LastLaunchedBuildFingerprint"
    static let lastPromptedStaleBuild = "FinderX.LastPromptedStaleBuild"

    // File Dialog Companion
    static let fileDialogRecentPaths = "FinderX.FileDialogRecentPaths"

    // Connect to Server
    static let favoriteServerURLs = "FinderX.FavoriteServerURLs"
    static let recentServerURLs = "FinderX.RecentServerURLs"
}

enum WorkspaceTabColorTag: String, Codable, CaseIterable {
    case none
    case blue
    case green
    case orange
    case red
    case purple
    case pink
    case teal

    var title: String {
        switch self {
        case .none: return L("无颜色", "None")
        case .blue: return L("蓝色", "Blue")
        case .green: return L("绿色", "Green")
        case .orange: return L("橙色", "Orange")
        case .red: return L("红色", "Red")
        case .purple: return L("紫色", "Purple")
        case .pink: return L("粉色", "Pink")
        case .teal: return L("青色", "Teal")
        }
    }
}

struct PersistedTabItem: Codable {
    enum Kind: String, Codable {
        case space
        case workspace
        case folder
        case diff
    }

    var id: UUID
    var kind: Kind
    var customTitle: String?
    var colorTag: WorkspaceTabColorTag
    var isPinned: Bool

    // Workspace state
    var layoutRaw: Int?
    var panePaths: [String]?
    var activePaneIndex: Int?

    // Space / Folder state
    var directoryPath: String?

    // Diff state
    var diffLeftPath: String?
    var diffRightPath: String?
}

struct PersistedTabSession: Codable {
    var tabs: [PersistedTabItem]
    var activeTabID: UUID?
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

    static var workspaceTabSession: PersistedTabSession? {
        get {
            guard let data = defaults.data(forKey: AppStorageKeys.workspaceTabSession) else { return nil }
            return try? JSONDecoder().decode(PersistedTabSession.self, from: data)
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: AppStorageKeys.workspaceTabSession)
            } else {
                defaults.removeObject(forKey: AppStorageKeys.workspaceTabSession)
            }
        }
    }

    static var collapsedSidebarSections: [String]? {
        get { defaults.stringArray(forKey: AppStorageKeys.collapsedSidebarSections) }
        set { defaults.set(newValue, forKey: AppStorageKeys.collapsedSidebarSections) }
    }

    static var knownCustomTags: [String] {
        get { defaults.stringArray(forKey: AppStorageKeys.knownCustomTags) ?? [] }
        set { defaults.set(newValue, forKey: AppStorageKeys.knownCustomTags) }
    }

    static var fanControlModeRaw: Int {
        get { defaults.integer(forKey: AppStorageKeys.fanControlMode) }
        set { defaults.set(newValue, forKey: AppStorageKeys.fanControlMode) }
    }

    static var filePaneSortColumnRaw: String? {
        get { defaults.string(forKey: AppStorageKeys.filePaneSortColumn) }
        set { defaults.set(newValue, forKey: AppStorageKeys.filePaneSortColumn) }
    }

    static var filePaneSortAscending: Bool? {
        get {
            defaults.object(forKey: AppStorageKeys.filePaneSortAscending) as? Bool
        }
        set { defaults.set(newValue, forKey: AppStorageKeys.filePaneSortAscending) }
    }

    static var filePaneBrowsingModeRaw: Int {
        get { defaults.integer(forKey: AppStorageKeys.filePaneBrowsingMode) }
        set { defaults.set(newValue, forKey: AppStorageKeys.filePaneBrowsingMode) }
    }

    static var spaceCleanupSectionIndex: Int {
        get { defaults.integer(forKey: AppStorageKeys.spaceCleanupSectionIndex) }
        set { defaults.set(newValue, forKey: AppStorageKeys.spaceCleanupSectionIndex) }
    }

    static var processSortColumnRaw: String? {
        get { defaults.string(forKey: AppStorageKeys.processSortColumn) }
        set { defaults.set(newValue, forKey: AppStorageKeys.processSortColumn) }
    }

    static var processSortAscending: Bool? {
        get { defaults.object(forKey: AppStorageKeys.processSortAscending) as? Bool }
        set { defaults.set(newValue, forKey: AppStorageKeys.processSortAscending) }
    }

    static var clipboardDrawerPinned: Bool {
        get { defaults.bool(forKey: AppStorageKeys.clipboardDrawerPinned) }
        set { defaults.set(newValue, forKey: AppStorageKeys.clipboardDrawerPinned) }
    }

    static var desktopBoxCollapsed: Bool {
        get { defaults.bool(forKey: AppStorageKeys.desktopBoxCollapsed) }
        set { defaults.set(newValue, forKey: AppStorageKeys.desktopBoxCollapsed) }
    }

    static var previouslyGrantedPermissions: Set<String> {
        get { Set(defaults.stringArray(forKey: AppStorageKeys.previouslyGrantedPermissions) ?? []) }
        set { defaults.set(Array(newValue).sorted(), forKey: AppStorageKeys.previouslyGrantedPermissions) }
    }

    static var lastLaunchedAppVersion: String? {
        get { defaults.string(forKey: AppStorageKeys.lastLaunchedAppVersion) }
        set { defaults.set(newValue, forKey: AppStorageKeys.lastLaunchedAppVersion) }
    }

    static var lastLaunchedBuildFingerprint: String? {
        get { defaults.string(forKey: AppStorageKeys.lastLaunchedBuildFingerprint) }
        set { defaults.set(newValue, forKey: AppStorageKeys.lastLaunchedBuildFingerprint) }
    }

    static var lastPromptedStaleBuild: String? {
        get { defaults.string(forKey: AppStorageKeys.lastPromptedStaleBuild) }
        set { defaults.set(newValue, forKey: AppStorageKeys.lastPromptedStaleBuild) }
    }

    static var fileDialogRecentPaths: [String] {
        get { defaults.stringArray(forKey: AppStorageKeys.fileDialogRecentPaths) ?? [] }
        set { defaults.set(newValue, forKey: AppStorageKeys.fileDialogRecentPaths) }
    }

    static func recordFileDialogRecentPath(_ path: String) {
        let std = URL(fileURLWithPath: path).standardizedFileURL.path
        var list = fileDialogRecentPaths.filter { $0 != std }
        list.insert(std, at: 0)
        if list.count > 12 {
            list = Array(list.prefix(12))
        }
        fileDialogRecentPaths = list
    }

    static var favoriteServerURLs: [String] {
        get { defaults.stringArray(forKey: AppStorageKeys.favoriteServerURLs) ?? [] }
        set { defaults.set(newValue, forKey: AppStorageKeys.favoriteServerURLs) }
    }

    static var recentServerURLs: [String] {
        get { defaults.stringArray(forKey: AppStorageKeys.recentServerURLs) ?? [] }
        set { defaults.set(newValue, forKey: AppStorageKeys.recentServerURLs) }
    }
}

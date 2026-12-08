import Foundation

/// Centralized registry of all UserDefaults keys used outside `AppSettings` so key names
/// never drift or collide and all persisted state remains discoverable in one place.
enum AppStorageKeys {
    // Sidebar
    static let customSidebarBookmarks = "FinderX.CustomSidebarBookmarks"
    static let sidebarFavoriteOrder = "FinderX.SidebarFavoriteOrder"
    static let hiddenFinderFavorites = "FinderX.HiddenFinderFavorites"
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
}

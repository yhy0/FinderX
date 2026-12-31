import AppKit
import Foundation

extension Notification.Name {
    static let sidebarFavoritesDidChange = Notification.Name("FinderX.sidebarFavoritesDidChange")
}

/// The plain table deliberately bypasses AppKit's additional source-list
/// selection, but must recreate the native sidebar's optical content margins.
/// Keep the selection, standard cells, volume cells and headers on one grid.
private enum FileSidebarMetrics {
    static let sideInset: CGFloat = 11
    static let selectionInset: CGFloat = 1
    static let iconInset: CGFloat = 6
    static let iconWidth: CGFloat = 19
    static let iconTextGap: CGFloat = 8
    static let headerInset: CGFloat = 4
    static let trailingInset: CGFloat = 6
    static let rowHeight: CGFloat = 30
}

private final class SidebarTableView: NSTableView {
    var onDraggingEnded: (() -> Void)?

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDraggingEnded?()
        if NSTableView.instancesRespond(to: #selector(NSDraggingDestination.draggingExited(_:))) {
            super.draggingExited(sender)
        }
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        onDraggingEnded?()
        if NSTableView.instancesRespond(to: #selector(NSDraggingDestination.draggingEnded(_:))) {
            super.draggingEnded(sender)
        }
    }
}

final class SidebarViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    var onSelectURL: ((URL) -> Void)?
    var onShowSpace: ((URL) -> Void)?
    var onSelectRecents: (() -> Void)?
    var onSelectTag: ((FinderTag) -> Void)?
    var onOpenAirDrop: (() -> Void)?
    var onOpenAirDropWindow: (() -> Void)?
    var onAirDropFiles: (([URL]) -> Void)?
    var onOpenTrash: (() -> Void)?
    var onWillEjectVolume: ((URL) -> Void)?
    var onTransfer: ((FileTransferRequest) -> Void)?

    private static let customBookmarksKey = AppStorageKeys.customSidebarBookmarks
    private static let favoriteOrderKey = AppStorageKeys.sidebarFavoriteOrder
    private static let hiddenFavoritesKey = AppStorageKeys.hiddenFinderFavorites
    private static let hiddenLocationsKey = AppStorageKeys.hiddenSidebarLocations
    static let hiddenAirDropKey = "builtin:airDrop"
    static var airDropTooltip: String {
        L("隔空投送：点击直接发送当前选中的文件（未选中时打开隔空投送窗口）；也可把文件拖到这里发送",
          "AirDrop: click to send the currently selected files (opens the AirDrop window when nothing is selected); you can also drop files here to send them")
    }
    static let hiddenTrashKey = "builtin:trash"
    private static let collapsedSectionsKey = AppStorageKeys.collapsedSidebarSections
    private static let favoriteRowPasteboardType = NSPasteboard.PasteboardType("com.local.FinderX.sidebarFavoriteRow")
    private static let hoverTransferDelay: TimeInterval = 1.0

    private enum SectionID: String {
        case favorites = "favorites"
        case locations = "locations"
        case tags = "tags"

        var title: String {
            switch self {
            case .favorites: return L("个人收藏", "Favorites")
            case .locations: return L("位置", "Locations")
            case .tags: return L("标签", "Tags")
            }
        }
    }

    private enum Row: Equatable {
        case header(SectionID, isCollapsed: Bool)
        case recents
        case airDrop
        case trash
        case location(title: String, url: URL, isFavorite: Bool, isCustom: Bool, symbolFallback: String?, usesItemIcon: Bool = false, isEjectable: Bool = false, volumeCapacity: VolumeCapacityInfo? = nil)
        case tag(FinderTag)
    }

    private var collapsedSections: Set<String> = []
    private var rows: [Row] = []
    private var displayedLanguage = AppSettings.shared.language
    private var sharedFileListWatcher: DirectoryWatcher?
    private var favoriteSnapshot: [FavoriteEntry] = []
    private var locationSnapshot: [Row] = []
    private var tagSnapshot: [FinderTag] = []
    private var sidebarGeneration = 0
    private var snapshotInFlight = false
    private var hasLocationSnapshot = false
    private var isSourceDragging = false
    private var isDropTracking = false
    private static let snapshotQueue = DispatchQueue(label: "FinderX.sidebar.snapshot", qos: .utility, attributes: .concurrent)
    private var hoverDropRow: Int?
    private var hoverDropStartedAt: Date?
    private var hoverDropArmed = false
    private weak var hoverDropHighlightView: NSTableRowView?
    private var hoverDropTimer: Timer?
    private let scrollView = GlassScrollView()
    private let tableView = SidebarTableView()
    private var selectionCapsule: TableSelectionCapsuleController?
    private var isFocusReceded = false
    private var isPointerOverSidebar = false

    private final class SidebarRootView: NSView {
        var onHoverChanged: ((Bool) -> Void)?
        private var trackingRef: NSTrackingArea?

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            refreshTrackingArea(&trackingRef, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect])
        }

        override func mouseEntered(with event: NSEvent) {
            onHoverChanged?(true)
        }

        override func mouseExited(with event: NSEvent) {
            onHoverChanged?(false)
        }
    }

    override func loadView() {
        let root = SidebarRootView()
        root.wantsLayer = true
        root.onHoverChanged = { [weak self] hovering in
            guard let self, self.isPointerOverSidebar != hovering else { return }
            self.isPointerOverSidebar = hovering
            self.applyFocusRecession(animated: true)
        }
        self.view = root
    }

    func setFocusReceded(_ receded: Bool, animated: Bool = true) {
        guard isFocusReceded != receded else { return }
        isFocusReceded = receded
        applyFocusRecession(animated: animated)
    }

    private func applyFocusRecession(animated: Bool) {
        let targetAlpha: CGFloat = (isFocusReceded && !isPointerOverSidebar) ? 0.62 : 1.0
        guard abs(scrollView.alphaValue - targetAlpha) > 0.01 else { return }
        if animated && !FinderMotion.shouldReduceMotion && view.window?.isVisible == true {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = FinderMotion.Duration.standard
                ctx.timingFunction = FinderMotion.Timing.easeOut
                scrollView.animator().alphaValue = targetAlpha
            }
        } else {
            scrollView.alphaValue = targetAlpha
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        if let saved = AppStorage.collapsedSidebarSections {
            collapsedSections = Set(saved)
        }
        setupTable()
        tagSnapshot = FinderTagStore.allTags()
        reloadLocations()
        startWatchingFinderFavorites()

        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(self, selector: #selector(volumesChanged), name: NSWorkspace.didMountNotification, object: nil)
        nc.addObserver(self, selector: #selector(volumesChanged), name: NSWorkspace.didUnmountNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(tagCatalogChanged), name: FinderTagStore.catalogChanged, object: nil
        )
        NotificationCenter.default.addObserver(self, selector: #selector(settingsDidChange), name: .appSettingsDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(favoritesDidChange), name: .sidebarFavoritesDidChange, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(applicationDidBecomeActive), name: NSApplication.didBecomeActiveNotification, object: nil
        )
    }

    deinit {
        hoverDropTimer?.invalidate()
        sharedFileListWatcher?.stop()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }

    private func startWatchingFinderFavorites() {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.apple.sharedfilelist")
        guard FileManager.default.fileExists(atPath: dir.path) else { return }
        sharedFileListWatcher = DirectoryWatcher(url: dir, debounce: 0.3) { [weak self] in
            self?.syncFinderFavoritesIfNeeded()
        }
    }

    @objc private func applicationDidBecomeActive() {
        syncFinderFavoritesIfNeeded()
    }

    private func syncFinderFavoritesIfNeeded() {
        // Directory resolution and volume metadata are potentially remote I/O.
        // Coalesce refresh requests instead of reading Finder bookmark files here.
        reloadLocations()
    }

    @objc private func tagCatalogChanged() {
        tagSnapshot = FinderTagStore.allTags(forceReload: true)
        publishLocations()
    }

    @objc private func favoritesDidChange() { reloadLocations() }

    @objc private func settingsDidChange() {
        let language = AppSettings.shared.language
        guard language != displayedLanguage else { return }
        displayedLanguage = language
        reloadLocations()
    }

    private func setupTable() {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("SidebarCol"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        // Modern AppKit can draw source-list selection independently of
        // NSTableRowView.drawSelection. The sliding glass capsule owns the
        // selection fill; keep the native sidebar split material unchanged.
        tableView.style = .plain
        tableView.selectionHighlightStyle = .none
        tableView.backgroundColor = .clear
        tableView.rowHeight = FileSidebarMetrics.rowHeight
        tableView.intercellSpacing = NSSize(width: 0, height: 1)
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(rowClicked)
        tableView.registerForDraggedTypes([Self.favoriteRowPasteboardType, .fileURL])
        tableView.setDraggingSourceOperationMask(.move, forLocal: true)
        tableView.onDraggingEnded = { [weak self] in
            guard let self else { return }
            self.isDropTracking = false
            self.clearHoverDropState()
            self.publishLocations()
        }

        selectionCapsule = TableSelectionCapsuleController(
            tableView: tableView,
            cornerRadius: 8,
            // The outer scroll inset supplies the breathing room. Keep one
            // inner glass surface around the entire icon and label.
            insets: NSEdgeInsets(top: 0, left: FileSidebarMetrics.selectionInset,
                                 bottom: 1, right: FileSidebarMetrics.selectionInset),
            prefersUnadornedNativeGlass: true
        )

        let menu = NSMenu()
        menu.delegate = self
        tableView.menu = menu

        scrollView.documentView = tableView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor, constant: 6),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: FileSidebarMetrics.sideInset),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -FileSidebarMetrics.sideInset),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    @objc private func volumesChanged() {
        reloadLocations()
    }

    private func toggleSection(_ section: SectionID) {
        if collapsedSections.contains(section.rawValue) {
            collapsedSections.remove(section.rawValue)
        } else {
            collapsedSections.insert(section.rawValue)
        }
        AppStorage.collapsedSidebarSections = Array(collapsedSections)
        publishLocations()
    }

    // MARK: - Mirror Native macOS Finder Sidebar (Collapsible Sections + Custom Order)

    func reloadLocations() {
        sidebarGeneration &+= 1
        // Always keep the old snapshot visible while disk/bookmark resolution runs.
        publishLocations()
        startLocationSnapshotIfNeeded()
    }

    private func startLocationSnapshotIfNeeded() {
        guard !snapshotInFlight else { return }
        snapshotInFlight = true
        let generation = sidebarGeneration
        let language = displayedLanguage
        let defaults = AppStorage.defaults
        let hidden = Set(defaults.stringArray(forKey: Self.hiddenFavoritesKey) ?? [])
        let custom = defaults.stringArray(forKey: Self.customBookmarksKey) ?? []
        let order = defaults.stringArray(forKey: Self.favoriteOrderKey) ?? []
        Self.snapshotQueue.async { [weak self] in
            let favorites = Self.resolveFavorites(hidden: hidden, customPaths: custom, savedOrder: order, language: language)
            let locations = Self.readLocationRows(language: language)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.snapshotInFlight = false
                if self.sidebarGeneration == generation {
                    self.favoriteSnapshot = favorites
                    self.locationSnapshot = locations
                    self.hasLocationSnapshot = true
                    self.publishLocations()
                } else {
                    self.startLocationSnapshotIfNeeded()
                }
            }
        }
    }

    private func publishLocations() {
        guard !isSourceDragging, !isDropTracking else { return }
        var items: [Row] = [.recents]
        let favCollapsed = collapsedSections.contains(SectionID.favorites.rawValue)
        items.append(.header(.favorites, isCollapsed: favCollapsed))
        if !favCollapsed {
            for fav in resolvedFavoriteEntries() {
                items.append(.location(title: fav.title, url: fav.url, isFavorite: true,
                                       isCustom: fav.isCustom, symbolFallback: fav.symbolFallback))
            }
        }
        let locCollapsed = collapsedSections.contains(SectionID.locations.rawValue)
        items.append(.header(.locations, isCollapsed: locCollapsed))
        if !locCollapsed {
            let hiddenLocs = Self.hiddenLocationKeys()
            for row in locationSnapshot {
                if case .location(_, let url, _, _, _, _, _, _) = row,
                   hiddenLocs.contains(Self.locationVisibilityKey(for: url)) {
                    continue
                }
                items.append(row)
            }
            if !hiddenLocs.contains(Self.hiddenAirDropKey) { items.append(.airDrop) }
            if !hiddenLocs.contains(Self.hiddenTrashKey) { items.append(.trash) }
        }
        if !tagSnapshot.isEmpty {
            let tagsCollapsed = collapsedSections.contains(SectionID.tags.rawValue)
            items.append(.header(.tags, isCollapsed: tagsCollapsed))
            if !tagsCollapsed { items += tagSnapshot.map(Row.tag) }
        }
        guard rows != items else { return }
        let selection = tableView.selectedRow
        let oldSelection = rows.indices.contains(selection) ? rows[selection] : nil
        self.rows = items
        tableView.reloadData()
        if let oldSelection, let index = items.firstIndex(where: { sameRowIdentity($0, oldSelection) }) {
            tableView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            selectionCapsule?.sync(toRow: index, animated: false)
        } else {
            selectionCapsule?.sync(toRow: tableView.selectedRow, animated: false)
        }
    }

    private func sameRowIdentity(_ lhs: Row, _ rhs: Row) -> Bool {
        if case .location(_, let a, let favA, _, _, _, _, _) = lhs,
           case .location(_, let b, let favB, _, _, _, _, _) = rhs {
            return a == b && favA == favB
        }
        return lhs == rhs
    }

    static func locationVisibilityKey(for url: URL) -> String {
        url.standardizedFileURL.path
    }

    static func hiddenLocationKeys(defaults: UserDefaults = .standard) -> Set<String> {
        Set(defaults.stringArray(forKey: hiddenLocationsKey) ?? [])
    }

    static func hideLocation(key: String, defaults: UserDefaults = .standard) {
        var hidden = hiddenLocationKeys(defaults: defaults)
        hidden.insert(key)
        defaults.set(hidden.sorted(), forKey: hiddenLocationsKey)
    }

    static func unhideLocation(key: String, defaults: UserDefaults = .standard) {
        var hidden = hiddenLocationKeys(defaults: defaults)
        hidden.remove(key)
        defaults.set(hidden.sorted(), forKey: hiddenLocationsKey)
    }

    static func restoreAllHiddenLocations(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: hiddenLocationsKey)
    }

    nonisolated private static func normalizedLocationTitle(_ title: String) -> String {
        title.components(separatedBy: .whitespacesAndNewlines).joined().lowercased()
    }

    nonisolated static func resolveCloudStorageEntries(
        in cloudStorageDir: URL,
        existingPaths: Set<String> = [],
        existingNormalizedTitles: Set<String> = []
    ) -> [(title: String, url: URL)] {
        let fm = FileManager.default
        guard let rawProviders = try? fm.contentsOfDirectory(
            at: cloudStorageDir,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let sortedProviders = rawProviders.sorted { lhs, rhs in
            let lSym = (try? lhs.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? false
            let rSym = (try? rhs.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? false
            if lSym != rSym { return !lSym }
            return lhs.lastPathComponent < rhs.lastPathComponent
        }

        struct Candidate {
            let baseName: String
            let normalizedBase: String
            let suffix: String
            let url: URL
        }

        var seenRealPaths = Set(existingPaths.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().standardizedFileURL.path })
        var candidates: [Candidate] = []
        var titleCounts: [String: Int] = [:]

        for provider in sortedProviders {
            let std = provider.standardizedFileURL
            let realPath = std.resolvingSymlinksInPath().standardizedFileURL.path
            guard !seenRealPaths.contains(realPath), !existingPaths.contains(std.path) else { continue }
            seenRealPaths.insert(realPath)

            let rawName = provider.lastPathComponent
            let baseName: String
            let suffix: String
            if let dashIdx = rawName.firstIndex(of: "-") {
                baseName = String(rawName[..<dashIdx])
                suffix = String(rawName[rawName.index(after: dashIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                baseName = rawName
                suffix = ""
            }
            let normalized = normalizedLocationTitle(baseName)
            titleCounts[normalized, default: 0] += 1
            candidates.append(Candidate(baseName: baseName, normalizedBase: normalized, suffix: suffix, url: std))
        }

        return candidates.map { entry in
            let hasConflict = (titleCounts[entry.normalizedBase] ?? 0) > 1
                || existingNormalizedTitles.contains(entry.normalizedBase)
            let display = (hasConflict && !entry.suffix.isEmpty)
                ? "\(entry.baseName) (\(entry.suffix))"
                : entry.baseName
            return (title: display, url: entry.url)
        }
    }

    nonisolated private static func readLocationRows(language: AppLanguage) -> [Row] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        func local(_ zh: String, _ en: String) -> String { language == .en ? en : zh }
        var items: [Row] = []
        var addedLocationPaths = Set<String>()
        var existingNormalizedTitles = Set<String>()

        let icloudURL = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs").standardizedFileURL
        if fm.fileExists(atPath: icloudURL.path) {
            addedLocationPaths.insert(icloudURL.path)
            let icloudTitle = local("iCloud 云盘", "iCloud Drive")
            existingNormalizedTitles.insert(normalizedLocationTitle(icloudTitle))
            items.append(.location(title: icloudTitle, url: icloudURL, isFavorite: false, isCustom: false, symbolFallback: "icloud"))
        }

        let cloudStorageDir = home.appendingPathComponent("Library/CloudStorage")
        for entry in resolveCloudStorageEntries(
            in: cloudStorageDir,
            existingPaths: addedLocationPaths,
            existingNormalizedTitles: existingNormalizedTitles
        ) {
            addedLocationPaths.insert(entry.url.path)
            items.append(.location(title: entry.title, url: entry.url, isFavorite: false, isCustom: false, symbolFallback: nil, usesItemIcon: true))
        }

        let homeStd = home.standardizedFileURL
        addedLocationPaths.insert(homeStd.path)
        items.append(.location(title: homeStd.lastPathComponent, url: homeStd, isFavorite: false, isCustom: false, symbolFallback: "house"))

        addedLocationPaths.insert("/")
        let rootURL = URL(fileURLWithPath: "/")
        items.append(.location(title: "Macintosh HD", url: rootURL, isFavorite: false, isCustom: false, symbolFallback: "internaldrive", usesItemIcon: true, volumeCapacity: VolumeCapacityInfo.read(for: rootURL)))

        let volumeKeys: [URLResourceKey] = [.volumeNameKey, .volumeIsEjectableKey, .volumeIsRemovableKey, .volumeIsInternalKey, .volumeIsLocalKey, .volumeIsRootFileSystemKey]
        if let mounted = fm.mountedVolumeURLs(includingResourceValuesForKeys: volumeKeys, options: [.skipHiddenVolumes]) {
            for vol in mounted {
                let std = vol.standardizedFileURL
                guard !addedLocationPaths.contains(std.path) else { continue }
                addedLocationPaths.insert(std.path)
                let values = try? std.resourceValues(forKeys: Set(volumeKeys))
                let name = values?.volumeName ?? std.lastPathComponent
                let isRoot = (std.path == "/") || (values?.volumeIsRootFileSystem == true)
                let isEjectable = !isRoot && (
                    std.path.hasPrefix("/Volumes/") ||
                    (values?.volumeIsEjectable == true) ||
                    (values?.volumeIsRemovable == true) ||
                    (values?.volumeIsInternal == false) ||
                    (values?.volumeIsLocal == false)
                )
                let isNetworkVolume = (values?.volumeIsLocal == false)
                let fallbackSymbol = isNetworkVolume ? "externaldrive.connected.to.line.below" : "externaldrive"
                items.append(.location(title: name, url: std, isFavorite: false, isCustom: false, symbolFallback: fallbackSymbol, usesItemIcon: true, isEjectable: isEjectable, volumeCapacity: VolumeCapacityInfo.read(for: std)))
            }
        }

        return items
    }

    struct FavoriteEntry {
        let title: String
        let url: URL
        let isCustom: Bool
        let symbolFallback: String?
    }

    static func isFavorite(_ url: URL, defaults: UserDefaults = .standard) -> Bool {
        let targetPath = url.standardizedFileURL.path
        return resolvedFavoriteEntries(defaults: defaults).contains { $0.url.standardizedFileURL.path == targetPath }
    }

    @discardableResult
    static func addFavorite(_ url: URL, defaults: UserDefaults = .standard) -> Bool {
        let path = url.standardizedFileURL.path
        guard !isFavorite(url, defaults: defaults) else { return false }

        var custom = defaults.stringArray(forKey: customBookmarksKey) ?? []
        var hidden = Set(defaults.stringArray(forKey: hiddenFavoritesKey) ?? [])
        var currentOrder = resolvedFavoriteEntries(defaults: defaults).map { $0.url.standardizedFileURL.path }

        let wasHidden = hidden.remove(path) != nil
        if !wasHidden && !custom.contains(path) {
            custom.append(path)
        }
        if !currentOrder.contains(path) {
            currentOrder.append(path)
        }

        defaults.set(custom, forKey: customBookmarksKey)
        defaults.set(Array(hidden), forKey: hiddenFavoritesKey)
        defaults.set(currentOrder, forKey: favoriteOrderKey)
        NotificationCenter.default.post(name: .sidebarFavoritesDidChange, object: nil)
        return true
    }

    @discardableResult
    static func removeFavorite(_ url: URL, defaults: UserDefaults = .standard) -> Bool {
        let path = url.standardizedFileURL.path
        guard isFavorite(url, defaults: defaults) else { return false }

        var custom = defaults.stringArray(forKey: customBookmarksKey) ?? []
        let wasCustom = custom.contains(path)
        custom.removeAll { $0 == path }
        defaults.set(custom, forKey: customBookmarksKey)

        if !wasCustom {
            var hidden = defaults.stringArray(forKey: hiddenFavoritesKey) ?? []
            if !hidden.contains(path) {
                hidden.append(path)
                defaults.set(hidden, forKey: hiddenFavoritesKey)
            }
        }

        if var order = defaults.stringArray(forKey: favoriteOrderKey) {
            order.removeAll { $0 == path }
            defaults.set(order, forKey: favoriteOrderKey)
        }
        NotificationCenter.default.post(name: .sidebarFavoritesDidChange, object: nil)
        return true
    }

    @discardableResult
    static func toggleFavorite(_ url: URL, defaults: UserDefaults = .standard) -> Bool {
        if isFavorite(url, defaults: defaults) {
            removeFavorite(url, defaults: defaults)
            return false
        } else {
            addFavorite(url, defaults: defaults)
            return true
        }
    }

    private func resolvedFavoriteEntries() -> [FavoriteEntry] {
        // Reordering uses the displayed snapshot, avoiding a second Finder bookmark read.
        // Apply any new persisted order immediately while the asynchronous refresh catches up.
        let order = AppStorage.defaults.stringArray(forKey: Self.favoriteOrderKey) ?? []
        let byPath = Dictionary(uniqueKeysWithValues: favoriteSnapshot.map { ($0.url.path, $0) })
        var used = Set<String>()
        let ordered = order.compactMap { path -> FavoriteEntry? in
            guard used.insert(path).inserted else { return nil }
            return byPath[path]
        }
        return ordered + favoriteSnapshot.filter { !used.contains($0.url.path) }
    }

    static func resolvedFavoriteEntries(defaults: UserDefaults = .standard) -> [FavoriteEntry] {
        resolveFavorites(hidden: Set(defaults.stringArray(forKey: hiddenFavoritesKey) ?? []),
                         customPaths: defaults.stringArray(forKey: customBookmarksKey) ?? [],
                         savedOrder: defaults.stringArray(forKey: favoriteOrderKey) ?? [],
                         language: AppSettings.shared.language)
    }

    nonisolated private static func resolveFavorites(hidden: Set<String>, customPaths: [String], savedOrder: [String], language: AppLanguage) -> [FavoriteEntry] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        func local(_ zh: String, _ en: String) -> String { language == .en ? en : zh }

        var entriesByPath: [String: FavoriteEntry] = [:]
        var naturalOrder: [String] = []

        let finderFavorites = loadFinderFavoriteURLs()
        if !finderFavorites.isEmpty {
            for url in finderFavorites {
                let std = url.standardizedFileURL
                guard fm.fileExists(atPath: std.path),
                      !hidden.contains(std.path),
                      entriesByPath[std.path] == nil else { continue }
                entriesByPath[std.path] = FavoriteEntry(
                    title: displayName(for: std, language: language),
                    url: std,
                    isCustom: false,
                    symbolFallback: nil
                )
                naturalOrder.append(std.path)
            }
        } else {
            let defaults: [(String, URL, String?)] = [
                (local("应用程序", "Applications"), URL(fileURLWithPath: "/Applications"), "app.badge"),
                (local("桌面", "Desktop"), home.appendingPathComponent("Desktop"), "menubar.dock.rectangle"),
                (local("文稿", "Documents"), home.appendingPathComponent("Documents"), "doc"),
                (local("下载", "Downloads"), home.appendingPathComponent("Downloads"), "arrow.down.circle"),
                (local("影片", "Movies"), home.appendingPathComponent("Movies"), "film"),
                (local("音乐", "Music"), home.appendingPathComponent("Music"), "music.note"),
                (local("图片", "Pictures"), home.appendingPathComponent("Pictures"), "photo")
            ]
            for (title, url, sym) in defaults {
                let std = url.standardizedFileURL
                guard fm.fileExists(atPath: std.path),
                      !hidden.contains(std.path),
                      entriesByPath[std.path] == nil else { continue }
                entriesByPath[std.path] = FavoriteEntry(
                    title: title,
                    url: std,
                    isCustom: false,
                    symbolFallback: sym
                )
                naturalOrder.append(std.path)
            }
        }

        for path in customPaths {
            let url = URL(fileURLWithPath: path).standardizedFileURL
            guard fm.fileExists(atPath: url.path),
                  entriesByPath[url.path] == nil else { continue }
            entriesByPath[url.path] = FavoriteEntry(
                title: displayName(for: url, language: language),
                url: url,
                isCustom: true,
                symbolFallback: nil
            )
            naturalOrder.append(url.path)
        }

        guard !savedOrder.isEmpty else {
            return naturalOrder.compactMap { entriesByPath[$0] }
        }

        var ordered: [FavoriteEntry] = []
        var used = Set<String>()
        for path in savedOrder {
            if let entry = entriesByPath[path], !used.contains(path) {
                ordered.append(entry)
                used.insert(path)
            }
        }
        // Automatically append any newly added native Finder favorites not yet in savedOrder
        for path in naturalOrder where !used.contains(path) {
            if let entry = entriesByPath[path] {
                ordered.append(entry)
                used.insert(path)
            }
        }
        return ordered
    }

    nonisolated private static func finderFavoriteCandidateFiles() -> [URL] {
        let baseDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.apple.sharedfilelist")
        let prefix = "com.apple.LSSharedFileList.FavoriteItems.sfl"
        if let contents = try? FileManager.default.contentsOfDirectory(
            at: baseDir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            let matches = contents.filter { $0.lastPathComponent.hasPrefix(prefix) }
            if !matches.isEmpty {
                return matches.sorted { lhs, rhs in
                    let d1 = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    let d2 = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    if d1 != d2 { return d1 > d2 }
                    return lhs.lastPathComponent > rhs.lastPathComponent
                }
            }
        }
        return ["sfl4", "sfl3", "sfl2"].map { baseDir.appendingPathComponent("com.apple.LSSharedFileList.FavoriteItems.\($0)") }
    }

    nonisolated private static func loadFinderFavoriteURLs() -> [URL] {
        for fileURL in finderFavoriteCandidateFiles() {
            guard let data = try? Data(contentsOf: fileURL) else { continue }
            guard let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: data) else { continue }
            unarchiver.requiresSecureCoding = false
            let root = unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? NSDictionary
            unarchiver.finishDecoding()

            guard let rawItems = root?["items"] as? [NSDictionary] else { continue }

            var resolved: [URL] = []
            for entry in rawItems {
                guard let bookmarkData = entry["Bookmark"] as? Data else { continue }
                var isStale = false
                if let url = try? URL(
                    resolvingBookmarkData: bookmarkData,
                    options: [.withoutUI, .withoutMounting],
                    relativeTo: nil,
                    bookmarkDataIsStale: &isStale
                ) {
                    var isDir: ObjCBool = false
                    if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                        resolved.append(url)
                    }
                }
            }
            if !resolved.isEmpty {
                return resolved
            }
        }
        return []
    }

    nonisolated private static func displayName(for url: URL, language: AppLanguage) -> String {
        func local(_ zh: String, _ en: String) -> String { language == .en ? en : zh }
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        let std = url.standardizedFileURL
        if std == home { return home.lastPathComponent }
        if std.path == "/Applications" { return local("应用程序", "Applications") }
        if std == home.appendingPathComponent(".Trash").standardizedFileURL { return local("废纸篓", "Trash") }
        if std.deletingLastPathComponent().standardizedFileURL == home {
            switch std.lastPathComponent {
            case "Desktop": return local("桌面", "Desktop")
            case "Documents": return local("文稿", "Documents")
            case "Downloads": return local("下载", "Downloads")
            case "Movies": return local("影片", "Movies")
            case "Music": return local("音乐", "Music")
            case "Pictures": return local("图片", "Pictures")
            default: break
            }
        }
        let cloudPrefix = home.appendingPathComponent("Library/CloudStorage").path + "/"
        if std.path.hasPrefix(cloudPrefix) {
            let raw = std.lastPathComponent
            if let dashIdx = raw.firstIndex(of: "-") {
                return String(raw[..<dashIdx])
            }
        }
        return std.lastPathComponent
    }

    private func favoriteRowBounds() -> (start: Int, end: Int)? {
        guard let headerIdx = rows.firstIndex(where: {
            if case .header(.favorites, let collapsed) = $0 { return !collapsed }
            return false
        }) else { return nil }
        let start = headerIdx + 1
        var end = start
        while end < rows.count {
            if case .location(_, _, true, _, _, _, _, _) = rows[end] {
                end += 1
            } else {
                break
            }
        }
        return (start, end)
    }

    @objc private func rowClicked() {
        let row = tableView.clickedRow >= 0 ? tableView.clickedRow : tableView.selectedRow
        guard row >= 0 && row < rows.count else { return }
        switch rows[row] {
        case .header(let section, _):
            toggleSection(section)
        case .recents:
            onSelectRecents?()
        case .airDrop:
            onOpenAirDrop?()
        case .trash:
            onOpenTrash?()
        case .location(_, let url, _, _, _, _, _, _):
            onSelectURL?(url)
        case .tag(let tag):
            onSelectTag?(tag)
        }
    }

    @objc private func ejectButtonClicked(_ sender: NSButton) {
        let row = tableView.row(for: sender)
        guard row >= 0, row < rows.count,
              case .location(let title, let url, _, _, _, _, true, _) = rows[row] else {
            return
        }
        ejectVolume(at: url, name: title)
    }

    private func ejectVolume(at url: URL, name: String) {
        let alert = NSAlert()
        alert.icon = NSApp.applicationIconImage
        alert.messageText = L("确定要推出“\(name)”吗？", "Are you sure you want to eject “\(name)”?")
        alert.informativeText = url.path
        alert.addButton(withTitle: L("推出", "Eject"))
        alert.addButton(withTitle: L("取消", "Cancel"))

        let performEject: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.onWillEjectVolume?(url)
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                do {
                    try NSWorkspace.shared.unmountAndEjectDevice(at: url)
                    DispatchQueue.main.async {
                        self?.reloadLocations()
                    }
                } catch {
                    DispatchQueue.main.async {
                        guard let self else { return }
                        let errAlert = NSAlert()
                        errAlert.alertStyle = .warning
                        errAlert.icon = NSApp.applicationIconImage
                        errAlert.messageText = L("无法推出“\(name)”", "Couldn’t Eject “\(name)”")
                        errAlert.informativeText = error.localizedDescription + "\n\n" + L(
                            "可以立即扫描占用此卷宗的进程并一键解锁推出。",
                            "You can inspect which processes are locking this volume and unlock & eject it."
                        )
                        errAlert.addButton(withTitle: L("查看占用并解锁…", "Inspect Locks & Unlock…"))
                        errAlert.addButton(withTitle: L("取消", "Cancel"))
                        let handleErr: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
                            guard let self, resp == .alertFirstButtonReturn else { return }
                            self.openVolumeLockInspector(url: url, name: name)
                        }
                        if let window = self.view.window {
                            errAlert.beginSheetModal(for: window, completionHandler: handleErr)
                        } else {
                            handleErr(errAlert.runModal())
                        }
                    }
                }
            }
        }

        if let window = view.window {
            alert.beginSheetModal(for: window, completionHandler: performEject)
        } else {
            performEject(alert.runModal())
        }
    }

    @objc private func headerToggleClicked(_ sender: NSButton) {
        if let raw = sender.identifier?.rawValue, let section = SectionID(rawValue: raw) {
            toggleSection(section)
        }
    }

    // MARK: - Drag to Reorder Favorites, Pin Folder, or Move/Copy into Sidebar Location

    private func clearHoverDropState() {
        hoverDropTimer?.invalidate()
        hoverDropTimer = nil
        // Clear the exact layer we painted, even if that row number now
        // belongs to another view or has scrolled out of the reuse viewport.
        hoverDropHighlightView?.layer?.backgroundColor = nil
        hoverDropHighlightView = nil
        hoverDropRow = nil
        hoverDropStartedAt = nil
        hoverDropArmed = false
        selectionCapsule?.setSuppressed(false)
    }

    private func armHoverDropHighlight(for row: Int) {
        guard hoverDropRow == row else { return }
        hoverDropArmed = true
        if let rowView = tableView.rowView(atRow: row, makeIfNecessary: false) {
            hoverDropHighlightView = rowView
            selectionCapsule?.setSuppressed(row == tableView.selectedRow)
            rowView.wantsLayer = true
            rowView.layer?.cornerRadius = 6
            rowView.layer?.cornerCurve = .continuous
            rowView.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.28).cgColor
        }
    }

    private func trackHoverRow(_ row: Int, immediate: Bool) {
        if hoverDropRow != row {
            clearHoverDropState()
            hoverDropRow = row
            hoverDropStartedAt = Date()
            if immediate {
                armHoverDropHighlight(for: row)
            } else {
                hoverDropTimer = Timer.scheduledTimer(withTimeInterval: Self.hoverTransferDelay, repeats: false) { [weak self] _ in
                    self?.armHoverDropHighlight(for: row)
                }
            }
        } else if !hoverDropArmed, let started = hoverDropStartedAt,
                  Date().timeIntervalSince(started) >= Self.hoverTransferDelay {
            armHoverDropHighlight(for: row)
        }
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard row >= 0 && row < rows.count,
              case .location(_, let url, true, _, _, _, _, _) = rows[row] else {
            return nil
        }
        let item = NSPasteboardItem()
        item.setString(url.standardizedFileURL.path, forType: Self.favoriteRowPasteboardType)
        return item
    }

    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet) {
        isSourceDragging = true
    }

    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        isSourceDragging = false
        isDropTracking = false
        clearHoverDropState()
        publishLocations()
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        guard hasLocationSnapshot else { return [] }
        isDropTracking = true
        if info.draggingPasteboard.types?.contains(Self.favoriteRowPasteboardType) == true {
            clearHoverDropState()
            guard let bounds = favoriteRowBounds() else { return [] }
            let clamped = min(max(row, bounds.start), bounds.end)
            tableView.setDropRow(clamped, dropOperation: .above)
            return .move
        }

        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
              !urls.isEmpty else {
            clearHoverDropState()
            return []
        }

        let hasPinnableFolder = urls.allSatisfy { isNavigableFolder($0) }

        if dropOperation == .on, row >= 0, row < rows.count {
            switch rows[row] {
            case .airDrop:
                trackHoverRow(row, immediate: true)
                return .copy
            case .trash:
                trackHoverRow(row, immediate: true)
                return .move
            case .location(_, _, let isFavorite, _, _, _, _, _):
                // Non-folder items (e.g. .app, files) or Locations rows immediately arm drop-to-move/copy.
                // Folders hovering on a Favorite row arm drop-to-move/copy after 1s hover.
                let immediate = !isFavorite || !hasPinnableFolder
                trackHoverRow(row, immediate: immediate)
                if hoverDropArmed || immediate {
                    return fileDropOperation(info)
                }
                return .link
            default:
                break
            }
        }

        clearHoverDropState()
        guard hasPinnableFolder, let bounds = favoriteRowBounds() else {
            return []
        }
        let clamped = min(max(row, bounds.start), bounds.end)
        tableView.setDropRow(clamped, dropOperation: .above)
        return .link
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        guard hasLocationSnapshot else { return false }
        defer {
            isDropTracking = false
            publishLocations()
        }
        let wasHoverArmed = hoverDropArmed && hoverDropRow == row
        clearHoverDropState()

        if info.draggingPasteboard.types?.contains(Self.favoriteRowPasteboardType) == true,
           let draggedPath = info.draggingPasteboard.string(forType: Self.favoriteRowPasteboardType),
           let bounds = favoriteRowBounds() {
            var currentPaths = resolvedFavoriteEntries().map { $0.url.standardizedFileURL.path }
            guard let sourceIdx = currentPaths.firstIndex(of: draggedPath) else { return false }
            var targetIdx = min(max(row - bounds.start, 0), currentPaths.count)
            currentPaths.remove(at: sourceIdx)
            if targetIdx > sourceIdx { targetIdx -= 1 }
            currentPaths.insert(draggedPath, at: targetIdx)
            AppStorage.defaults.set(currentPaths, forKey: Self.favoriteOrderKey)
            reloadLocations()
            return true
        }

        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
              !urls.isEmpty else {
            return false
        }

        let hasPinnableFolder = urls.allSatisfy { isNavigableFolder($0) }

        if dropOperation == .on, row >= 0, row < rows.count {
            switch rows[row] {
            case .airDrop:
                onAirDropFiles?(urls)
                return true
            case .trash:
                confirmMoveToTrash(urls)
                return true
            case .location(_, let destURL, let isFavorite, _, _, _, _, _):
                if wasHoverArmed || !isFavorite || !hasPinnableFolder {
                    let operation = fileDropOperation(info)
                    guard !operation.isEmpty else { return false }
                    confirmTransfer(FileTransferRequest(urls: urls, destination: destURL, copy: operation == .copy))
                    return true
                }
            default:
                break
            }
        }

        let dirPaths = urls.filter { isNavigableFolder($0) }.map { $0.standardizedFileURL.path }
        guard !dirPaths.isEmpty else { return false }

        var custom = AppStorage.defaults.stringArray(forKey: Self.customBookmarksKey) ?? []
        var hidden = Set(AppStorage.defaults.stringArray(forKey: Self.hiddenFavoritesKey) ?? [])
        var currentOrder = resolvedFavoriteEntries().map { $0.url.standardizedFileURL.path }
        let insertBase = favoriteRowBounds().map { min(max(row - $0.start, 0), currentOrder.count) } ?? currentOrder.count

        var changed = false
        var offset = 0
        for path in dirPaths {
            if hidden.remove(path) != nil {
                changed = true
            }
            if !custom.contains(path) && !currentOrder.contains(path) {
                custom.append(path)
                changed = true
            }
            if let existingIdx = currentOrder.firstIndex(of: path) {
                currentOrder.remove(at: existingIdx)
                let adjusted = min(insertBase + offset, currentOrder.count)
                currentOrder.insert(path, at: adjusted)
                changed = true
            } else {
                currentOrder.insert(path, at: min(insertBase + offset, currentOrder.count))
                changed = true
            }
            offset += 1
        }

        if changed {
            AppStorage.defaults.set(custom, forKey: Self.customBookmarksKey)
            AppStorage.defaults.set(Array(hidden), forKey: Self.hiddenFavoritesKey)
            AppStorage.defaults.set(currentOrder, forKey: Self.favoriteOrderKey)
            reloadLocations()
        }
        return changed
    }

    private func confirmTransfer(_ request: FileTransferRequest) {
        let alert = NSAlert()
        alert.icon = NSApp.applicationIconImage
        alert.messageText = request.copy
            ? L("您想要复制项目到此处吗？", "Do you want to copy the items here?")
            : L("您想要移动项目到此处吗？", "Do you want to move the items here?")
        alert.informativeText = request.destination.path
        alert.addButton(withTitle: L("好的", "OK"))
        alert.addButton(withTitle: L("取消", "Cancel"))

        let performTransfer: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.onTransfer?(request)
        }

        if let window = view.window {
            alert.beginSheetModal(for: window, completionHandler: performTransfer)
        } else {
            performTransfer(alert.runModal())
        }
    }

    private func confirmMoveToTrash(_ urls: [URL]) {
        let messageText = urls.count == 1
            ? L("确定要将“\(urls[0].lastPathComponent)”移到废纸篓吗？", "Move “\(urls[0].lastPathComponent)” to Trash?")
            : L("确定要将这 \(urls.count) 个项目移到废纸篓吗？", "Move \(urls.count) items to Trash?")
        AlertPresenter.confirmTrash(
            messageText: messageText,
            informativeText: L("文件将移入系统废纸篓，可在废纸篓中还原。", "You can restore moved items from the Trash."),
            in: view.window
        ) { [weak self] in
            do {
                try FileOperations.moveToTrash(urls: urls)
            } catch {
                AlertPresenter.showError(title: L("移到废纸篓失败", "Couldn’t Move to Trash"), error: error, in: self?.view.window)
            }
        }
    }

    private func isNavigableFolder(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return (values?.isDirectory == true) && (values?.isPackage != true)
    }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        rows.count
    }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .header = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        tableView.reusableRowView(GlassSelectionRowView())
    }

    func tableView(_ tableView: NSTableView, didRemove rowView: NSTableRowView, forRow row: Int) {
        if hoverDropHighlightView === rowView { clearHoverDropState() }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .header = rows[row] { return false }
        return true
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if hoverDropArmed {
            selectionCapsule?.setSuppressed(hoverDropHighlightView != nil && hoverDropRow == tableView.selectedRow)
        }
        selectionCapsule?.sync(toRow: tableView.selectedRow, animated: true)
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        switch rows[row] {
        case .header: return 30
        case .location(_, _, _, _, _, _, _, let capacity) where capacity != nil: return 38
        default: return tableView.rowHeight
        }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .header(let section, let isCollapsed):
            let id = NSUserInterfaceItemIdentifier("SidebarHeader")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                let v = NSTableCellView()
                v.identifier = id
                let btn = NSButton()
                btn.identifier = NSUserInterfaceItemIdentifier("HeaderToggleBtn")
                btn.isBordered = false
                btn.bezelStyle = .inline
                btn.alignment = .left
                btn.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
                btn.contentTintColor = LiquidGlassTokens.readableSecondaryText
                btn.imagePosition = .imageTrailing
                btn.translatesAutoresizingMaskIntoConstraints = false
                v.addSubview(btn)
                NSLayoutConstraint.activate([
                    btn.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: FileSidebarMetrics.headerInset),
                    btn.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -FileSidebarMetrics.headerInset),
                    btn.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -3)
                ])
                return v
            }()
            if let btn = cell.subviews.first(where: { $0 is NSButton }) as? NSButton {
                btn.identifier = NSUserInterfaceItemIdentifier(section.rawValue)
                btn.title = section.title
                let chevron = isCollapsed ? "chevron.right" : "chevron.down"
                btn.image = NSImage(systemSymbolName: chevron, accessibilityDescription: section.title)
                btn.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold)
                btn.target = self
                btn.action = #selector(headerToggleClicked(_:))
            }
            return cell

        case .recents:
            let cell = makeStandardCell(in: tableView)
            cell.textField?.stringValue = L("最近使用", "Recents")
            cell.imageView?.image = NSImage(systemSymbolName: "clock", accessibilityDescription: "Recents")
            cell.imageView?.contentTintColor = .controlAccentColor
            return cell

        case .airDrop:
            let cell = makeStandardCell(in: tableView)
            cell.textField?.stringValue = L("隔空投送", "AirDrop")
            cell.imageView?.image = NSImage(systemSymbolName: "airplay.audio", accessibilityDescription: "AirDrop")
            cell.imageView?.contentTintColor = .controlAccentColor
            let airDropTip = Self.airDropTooltip
            cell.toolTip = airDropTip
            cell.textField?.toolTip = airDropTip
            cell.imageView?.toolTip = airDropTip
            return cell

        case .trash:
            let cell = makeStandardCell(in: tableView)
            cell.textField?.stringValue = L("废纸篓", "Trash")
            cell.imageView?.image = NSImage(named: NSImage.trashEmptyName)
            cell.imageView?.contentTintColor = nil
            return cell

        case .tag(let tag):
            let cell = makeStandardCell(in: tableView)
            cell.textField?.stringValue = tag.name
            cell.imageView?.image = tag.dotImage(size: 13)
            cell.imageView?.contentTintColor = nil
            return cell

        case .location(let title, let url, _, _, let symbolFallback, let usesItemIcon, let isEjectable, let capacity):
            if let capacity {
                let cell = makeVolumeCell(in: tableView, showEject: isEjectable, capacity: capacity)
                cell.textField?.stringValue = title
                if usesItemIcon, let icon = locationIcon(for: url) {
                    cell.imageView?.image = icon
                    cell.imageView?.contentTintColor = nil
                } else {
                    let symbol = symbolFallback ?? "externaldrive"
                    cell.imageView?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
                    cell.imageView?.contentTintColor = .controlAccentColor
                }
                cell.toolTip = "\(title) · \(capacity.summaryText)"
                return cell
            }
            let cell = makeStandardCell(in: tableView, showEject: isEjectable)
            cell.textField?.stringValue = title
            let applicationFolder = ["/Applications", "/System/Applications"].contains(url.path)
            if applicationFolder, let store = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.AppStore") {
                cell.imageView?.image = FileIconCache.shared.icon(forPath: store.path, pointSize: 16)
                cell.imageView?.contentTintColor = nil
            } else if usesItemIcon, let icon = locationIcon(for: url) {
                cell.imageView?.image = icon
                cell.imageView?.contentTintColor = nil
            } else {
                let symbol = symbolFallback ?? sidebarSymbol(for: url)
                cell.imageView?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
                cell.imageView?.contentTintColor = .controlAccentColor
            }
            return cell
        }
    }

    private func locationIcon(for url: URL) -> NSImage? {
        let workspace = NSWorkspace.shared
        if url.path.contains("/Library/CloudStorage/") {
            let provider = url.lastPathComponent.lowercased()
            let applications = [
                ("googledrive", "com.google.drivefs"), ("dropbox", "com.getdropbox.dropbox"),
                ("onedrive", "com.microsoft.OneDrive"), ("box", "com.box.desktop")
            ]
            if let bundleID = applications.first(where: { provider.hasPrefix($0.0) })?.1,
               let app = workspace.urlForApplication(withBundleIdentifier: bundleID) {
                return workspace.icon(forFile: app.path)
            }
        }

        if FileManager.default.fileExists(atPath: url.path) {
            return workspace.icon(forFile: url.path)
        }
        return nil
    }

    private func sidebarSymbol(for url: URL) -> String {
        let homePath = FileManager.default.homeDirectoryForCurrentUser.path
        switch url.path {
        case "/Applications", "/System/Applications": return "app.badge"
        case homePath: return "house"
        case "\(homePath)/Desktop": return "menubar.dock.rectangle"
        case "\(homePath)/Documents": return "doc"
        case "\(homePath)/Downloads": return "arrow.down.circle"
        case "\(homePath)/Movies": return "film"
        case "\(homePath)/Music": return "music.note"
        case "\(homePath)/Pictures": return "photo"
        default: return url.path.hasPrefix("\(homePath)/Library/CloudStorage/") ? "cloud" : "folder"
        }
    }

    private func makeStandardCell(in tableView: NSTableView, showEject: Bool = false) -> NSTableCellView {
        let id = NSUserInterfaceItemIdentifier("SidebarItem")
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
            let v = NSTableCellView()
            v.identifier = id
            let iv = NSImageView()
            iv.imageScaling = .scaleProportionallyUpOrDown
            iv.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
            iv.translatesAutoresizingMaskIntoConstraints = false
            let tf = NSTextField(labelWithString: "")
            tf.font = .systemFont(ofSize: NSFont.systemFontSize)
            tf.lineBreakMode = .byTruncatingTail
            tf.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            tf.translatesAutoresizingMaskIntoConstraints = false

            let ejectBtn = NSButton()
            ejectBtn.identifier = NSUserInterfaceItemIdentifier("SidebarEjectButton")
            ejectBtn.isBordered = false
            ejectBtn.bezelStyle = .inline
            ejectBtn.imagePosition = .imageOnly
            ejectBtn.image = NSImage(systemSymbolName: "eject.fill", accessibilityDescription: L("推出", "Eject"))
            ejectBtn.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
            ejectBtn.contentTintColor = .secondaryLabelColor
            ejectBtn.toolTip = L("推出", "Eject")
            ejectBtn.target = self
            ejectBtn.action = #selector(ejectButtonClicked(_:))
            ejectBtn.translatesAutoresizingMaskIntoConstraints = false

            v.addSubview(iv)
            v.addSubview(tf)
            v.addSubview(ejectBtn)
            v.imageView = iv
            v.textField = tf
            let ejectWidth = ejectBtn.widthAnchor.constraint(equalToConstant: 0)
            ejectWidth.identifier = "SidebarStandardEjectWidth"
            NSLayoutConstraint.activate([
                iv.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: FileSidebarMetrics.iconInset),
                iv.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                iv.widthAnchor.constraint(equalToConstant: FileSidebarMetrics.iconWidth),
                iv.heightAnchor.constraint(equalToConstant: 18),
                ejectBtn.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -FileSidebarMetrics.trailingInset),
                ejectBtn.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                ejectWidth,
                ejectBtn.heightAnchor.constraint(equalToConstant: 20),
                tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: FileSidebarMetrics.iconTextGap),
                tf.trailingAnchor.constraint(equalTo: ejectBtn.leadingAnchor, constant: -4),
                tf.centerYAnchor.constraint(equalTo: v.centerYAnchor)
            ])
            return v
        }()
        if let ejectBtn = cell.subviews.first(where: { $0.identifier?.rawValue == "SidebarEjectButton" }) as? NSButton {
            ejectBtn.isHidden = !showEject
            ejectBtn.constraints.first(where: { $0.identifier == "SidebarStandardEjectWidth" })?.constant = showEject ? 20 : 0
            ejectBtn.toolTip = L("推出", "Eject")
        }
        return cell
    }

    private func makeVolumeCell(in tableView: NSTableView, showEject: Bool, capacity: VolumeCapacityInfo) -> NSTableCellView {
        let id = NSUserInterfaceItemIdentifier("SidebarVolumeItem")
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? SidebarVolumeCellView) ?? {
            let v = SidebarVolumeCellView()
            v.identifier = id
            v.ejectButton.target = self
            v.ejectButton.action = #selector(ejectButtonClicked(_:))
            return v
        }()
        cell.configure(showEject: showEject, capacity: capacity)
        return cell
    }
}

private final class SidebarVolumeCellView: NSTableCellView {
    let freeLabel = NSTextField(labelWithString: "")
    let bar = VolumeCapacityBar()
    let ejectButton = NSButton()
    private var ejectWidthConstraint: NSLayoutConstraint?
    private var trailingGapConstraint: NSLayoutConstraint?

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { updateContrast() }
    }

    init() {
        super.init(frame: .zero)
        let iv = NSImageView()
        iv.imageScaling = .scaleProportionallyUpOrDown
        iv.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        iv.translatesAutoresizingMaskIntoConstraints = false

        let tf = NSTextField(labelWithString: "")
        tf.font = .systemFont(ofSize: NSFont.systemFontSize)
        tf.lineBreakMode = .byTruncatingTail
        tf.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tf.translatesAutoresizingMaskIntoConstraints = false

        freeLabel.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular)
        freeLabel.textColor = .secondaryLabelColor
        freeLabel.alignment = .right
        freeLabel.setContentHuggingPriority(.required, for: .horizontal)
        freeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        freeLabel.translatesAutoresizingMaskIntoConstraints = false

        bar.translatesAutoresizingMaskIntoConstraints = false

        ejectButton.identifier = NSUserInterfaceItemIdentifier("SidebarEjectButton")
        ejectButton.isBordered = false
        ejectButton.bezelStyle = .inline
        ejectButton.imagePosition = .imageOnly
        ejectButton.image = NSImage(systemSymbolName: "eject.fill", accessibilityDescription: L("推出", "Eject"))
        ejectButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        ejectButton.contentTintColor = .secondaryLabelColor
        ejectButton.toolTip = L("推出", "Eject")
        ejectButton.translatesAutoresizingMaskIntoConstraints = false

        addSubview(iv)
        addSubview(tf)
        addSubview(freeLabel)
        addSubview(bar)
        addSubview(ejectButton)
        self.imageView = iv
        self.textField = tf

        let ejectWidth = ejectButton.widthAnchor.constraint(equalToConstant: 0)
        let trailingGap = freeLabel.trailingAnchor.constraint(equalTo: ejectButton.leadingAnchor, constant: -2)
        self.ejectWidthConstraint = ejectWidth
        self.trailingGapConstraint = trailingGap

        NSLayoutConstraint.activate([
            iv.leadingAnchor.constraint(equalTo: leadingAnchor, constant: FileSidebarMetrics.iconInset),
            iv.centerYAnchor.constraint(equalTo: centerYAnchor),
            iv.widthAnchor.constraint(equalToConstant: FileSidebarMetrics.iconWidth),
            iv.heightAnchor.constraint(equalToConstant: 18),

            ejectButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -FileSidebarMetrics.trailingInset),
            ejectButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            ejectWidth,
            ejectButton.heightAnchor.constraint(equalToConstant: 18),

            tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: FileSidebarMetrics.iconTextGap),
            tf.topAnchor.constraint(equalTo: topAnchor, constant: 5),
            tf.trailingAnchor.constraint(lessThanOrEqualTo: freeLabel.leadingAnchor, constant: -4),

            trailingGap,
            freeLabel.centerYAnchor.constraint(equalTo: tf.centerYAnchor),

            bar.leadingAnchor.constraint(equalTo: tf.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: freeLabel.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            bar.heightAnchor.constraint(equalToConstant: 3)
        ])
    }

    required init?(coder: NSCoder) { nil }

    func configure(showEject: Bool, capacity: VolumeCapacityInfo) {
        ejectButton.isHidden = !showEject
        ejectButton.toolTip = L("推出", "Eject")
        ejectWidthConstraint?.constant = showEject ? 18 : 0
        trailingGapConstraint?.constant = showEject ? -4 : 0
        freeLabel.stringValue = FileItem.formattedSize(capacity.availableBytes)
        bar.fraction = capacity.usedFraction
        updateContrast()
    }

    private func updateContrast() {
        let emphasized = (backgroundStyle == .emphasized)
        freeLabel.textColor = emphasized ? NSColor.white.withAlphaComponent(0.9) : .secondaryLabelColor
        ejectButton.contentTintColor = emphasized ? NSColor.white.withAlphaComponent(0.9) : .secondaryLabelColor
        bar.isEmphasized = emphasized
    }
}

extension SidebarViewController: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let clicked = tableView.clickedRow
        guard clicked >= 0 && clicked < rows.count else { return }

        if case .header(.favorites, _) = rows[clicked] {
            let syncItem = NSMenuItem(
                title: L("同步原生访达收藏与顺序", "Sync Native Finder Favorites & Order"),
                action: #selector(contextResetFinderFavorites),
                keyEquivalent: ""
            )
            syncItem.target = self
            menu.addItem(syncItem)
            return
        }

        if case .header(.locations, _) = rows[clicked] {
            let connectItem = NSMenuItem(
                title: L("连接服务器…", "Connect to Server…"),
                action: #selector(contextConnectToServer),
                keyEquivalent: ""
            )
            connectItem.target = self
            menu.addItem(connectItem)
            appendHiddenLocationsRestoreItems(to: menu)
            return
        }

        if case .airDrop = rows[clicked] {
            let openItem = NSMenuItem(
                title: L("打开隔空投送", "Open AirDrop"),
                action: #selector(contextOpenAirDrop),
                keyEquivalent: ""
            )
            openItem.target = self
            menu.addItem(openItem)

            menu.addItem(.separator())
            let hideItem = NSMenuItem(
                title: L("从“位置”中隐藏", "Hide from Locations"),
                action: #selector(contextHideLocation(_:)),
                keyEquivalent: ""
            )
            hideItem.target = self
            hideItem.representedObject = Self.hiddenAirDropKey
            menu.addItem(hideItem)
            appendHiddenLocationsRestoreItems(to: menu)
            return
        }

        if case .trash = rows[clicked] {
            let openInPaneItem = NSMenuItem(
                title: L("在当前分区打开", "Open in Active Workspace"),
                action: #selector(contextOpenTrashInPane),
                keyEquivalent: ""
            )
            openInPaneItem.target = self
            menu.addItem(openInPaneItem)

            let openInFinderItem = NSMenuItem(
                title: L("在访达废纸篓中打开", "Open Finder Trash"),
                action: #selector(contextOpenFinderTrash),
                keyEquivalent: ""
            )
            openInFinderItem.target = self
            menu.addItem(openInFinderItem)

            menu.addItem(.separator())
            let hideItem = NSMenuItem(
                title: L("从“位置”中隐藏", "Hide from Locations"),
                action: #selector(contextHideLocation(_:)),
                keyEquivalent: ""
            )
            hideItem.target = self
            hideItem.representedObject = Self.hiddenTrashKey
            menu.addItem(hideItem)
            appendHiddenLocationsRestoreItems(to: menu)
            return
        }

        guard case .location(let title, let url, let isFavorite, _, _, _, let isEjectable, _) = rows[clicked] else {
            return
        }

        let openItem = NSMenuItem(title: L("在当前分区打开", "Open in Active Workspace"), action: #selector(contextOpen(_:)), keyEquivalent: "")
        openItem.target = self
        openItem.representedObject = url
        menu.addItem(openItem)

        if onShowSpace != nil {
            let usage = NSMenuItem(title: L("查看空间用量", "Show Space Usage"), action: #selector(contextShowSpace(_:)), keyEquivalent: "")
            usage.target = self
            usage.representedObject = url
            menu.addItem(usage)
        }

        let copyPathItem = NSMenuItem(title: L("复制路径 (Copy Path)", "Copy Path"), action: #selector(contextCopyPath(_:)), keyEquivalent: "")
        copyPathItem.target = self
        copyPathItem.representedObject = url
        menu.addItem(copyPathItem)

        let termItem = NSMenuItem(title: L("在终端中打开", "Open in Terminal"), action: #selector(contextOpenTerminal(_:)), keyEquivalent: "")
        termItem.target = self
        termItem.representedObject = url
        menu.addItem(termItem)

        let finderItem = NSMenuItem(title: L("在访达中显示", "Reveal in Finder"), action: #selector(contextRevealFinder(_:)), keyEquivalent: "")
        finderItem.target = self
        finderItem.representedObject = url
        menu.addItem(finderItem)

        if isEjectable {
            menu.addItem(.separator())
            let ejectItem = NSMenuItem(
                title: L("推出“\(title)”", "Eject “\(title)”"),
                action: #selector(contextEjectVolume(_:)),
                keyEquivalent: ""
            )
            ejectItem.target = self
            ejectItem.representedObject = (url, title)
            menu.addItem(ejectItem)

            let inspectLockItem = NSMenuItem(
                title: L("查看占用进程 / 解锁推出…", "Inspect Locks / Unlock & Eject…"),
                action: #selector(contextInspectVolumeLocks(_:)),
                keyEquivalent: ""
            )
            inspectLockItem.target = self
            inspectLockItem.representedObject = (url, title)
            menu.addItem(inspectLockItem)
        }

        if isFavorite {
            menu.addItem(.separator())
            let removeItem = NSMenuItem(
                title: L("从个人收藏中移除", "Remove from Favorites"),
                action: #selector(contextRemoveFavorite(_:)),
                keyEquivalent: ""
            )
            removeItem.target = self
            removeItem.representedObject = url
            menu.addItem(removeItem)

            let syncItem = NSMenuItem(
                title: L("恢复原生访达收藏与顺序", "Reset to Native Finder Favorites"),
                action: #selector(contextResetFinderFavorites),
                keyEquivalent: ""
            )
            syncItem.target = self
            menu.addItem(syncItem)
        } else {
            menu.addItem(.separator())
            let hideItem = NSMenuItem(
                title: L("从“位置”中隐藏", "Hide from Locations"),
                action: #selector(contextHideLocation(_:)),
                keyEquivalent: ""
            )
            hideItem.target = self
            hideItem.representedObject = Self.locationVisibilityKey(for: url)
            menu.addItem(hideItem)
            appendHiddenLocationsRestoreItems(to: menu)
        }
    }

    private func titleForHiddenLocationKey(_ key: String) -> String {
        if key == Self.hiddenAirDropKey { return L("隔空投送", "AirDrop") }
        if key == Self.hiddenTrashKey { return L("废纸篓", "Trash") }
        for row in locationSnapshot {
            if case .location(let title, let url, _, _, _, _, _, _) = row,
               Self.locationVisibilityKey(for: url) == key {
                return title
            }
        }
        return URL(fileURLWithPath: key).lastPathComponent
    }

    private func appendHiddenLocationsRestoreItems(to menu: NSMenu) {
        let hiddenKeys = Self.hiddenLocationKeys().sorted()
        guard !hiddenKeys.isEmpty else { return }

        menu.addItem(.separator())
        let restoreRoot = NSMenuItem(
            title: L("恢复已隐藏的位置 (\(hiddenKeys.count))", "Restore Hidden Locations (\(hiddenKeys.count))"),
            action: nil,
            keyEquivalent: ""
        )
        let submenu = NSMenu()
        for key in hiddenKeys {
            let item = NSMenuItem(
                title: titleForHiddenLocationKey(key),
                action: #selector(contextUnhideLocation(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = key
            submenu.addItem(item)
        }
        submenu.addItem(.separator())
        let restoreAll = NSMenuItem(
            title: L("恢复全部隐藏的位置", "Restore All Hidden Locations"),
            action: #selector(contextRestoreAllHiddenLocations),
            keyEquivalent: ""
        )
        restoreAll.target = self
        submenu.addItem(restoreAll)
        restoreRoot.submenu = submenu
        menu.addItem(restoreRoot)
    }

    @objc private func contextOpenAirDrop() {
        if let onOpenAirDropWindow {
            onOpenAirDropWindow()
        } else {
            onOpenAirDrop?()
        }
    }

    @objc private func contextOpenTrashInPane() {
        onOpenTrash?()
    }

    @objc private func contextOpenFinderTrash() {
        FileActions.openFinderTrash()
    }

    @objc private func contextHideLocation(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        Self.hideLocation(key: key)
        publishLocations()
    }

    @objc private func contextUnhideLocation(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        Self.unhideLocation(key: key)
        publishLocations()
    }

    @objc private func contextRestoreAllHiddenLocations() {
        Self.restoreAllHiddenLocations()
        publishLocations()
    }

    @objc private func contextShowSpace(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        onShowSpace?(url)
    }

    @objc private func contextOpen(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        onSelectURL?(url)
    }

    @objc private func contextCopyPath(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        FileOperations.copyPathsToPasteboard([url], namesOnly: false)
    }

    @objc private func contextOpenTerminal(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        FileOperations.openInTerminal(directory: url)
    }

    @objc private func contextRevealFinder(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func contextRemoveFavorite(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        Self.removeFavorite(url)
    }

    @objc private func contextEjectVolume(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? (URL, String) else { return }
        ejectVolume(at: payload.0, name: payload.1)
    }

    @objc private func contextInspectVolumeLocks(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? (URL, String) else { return }
        openVolumeLockInspector(url: payload.0, name: payload.1)
    }

    private func openVolumeLockInspector(url: URL, name: String) {
        FileLockInspectorWindowController.present(
            for: .volume(url: url, name: name),
            relativeTo: view.window,
            onWillEjectVolume: onWillEjectVolume,
            onDidEjectVolume: { [weak self] in
                self?.reloadLocations()
            }
        )
    }

    @objc private func contextResetFinderFavorites() {
        AppStorage.defaults.removeObject(forKey: Self.favoriteOrderKey)
        AppStorage.defaults.removeObject(forKey: Self.hiddenFavoritesKey)
        reloadLocations()
    }

    @objc private func contextConnectToServer() {
        AppDelegate.shared?.menuConnectToServer()
    }
}

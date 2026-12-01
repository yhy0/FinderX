import AppKit
import Foundation

final class SidebarViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    var onSelectURL: ((URL) -> Void)?
    var onSelectRecents: (() -> Void)?
    var onSelectTag: ((FinderTag) -> Void)?
    var onOpenAirDrop: (() -> Void)?
    var onOpenTrash: (() -> Void)?

    private static let customBookmarksKey = "FinderX.CustomSidebarBookmarks"
    private static let collapsedSectionsKey = "FinderX.CollapsedSidebarSections"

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

    private enum Row {
        case header(SectionID, isCollapsed: Bool)
        case recents
        case airDrop
        case trash
        case location(title: String, url: URL, isCustom: Bool, symbolFallback: String?)
        case tag(FinderTag)
    }

    private var collapsedSections: Set<String> = []
    private var rows: [Row] = []
    private let glassView = GlassSurfaceView(cornerRadius: 0, isSidebar: true)
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()

    override func loadView() {
        self.view = glassView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        if let saved = UserDefaults.standard.stringArray(forKey: Self.collapsedSectionsKey) {
            collapsedSections = Set(saved)
        }
        setupTable()
        reloadLocations()

        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(self, selector: #selector(volumesChanged), name: NSWorkspace.didMountNotification, object: nil)
        nc.addObserver(self, selector: #selector(volumesChanged), name: NSWorkspace.didUnmountNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(settingsDidChange), name: .appSettingsDidChange, object: nil)
    }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func settingsDidChange() {
        glassView.applyCurrentSettings()
        reloadLocations()
    }

    private func setupTable() {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("SidebarCol"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.style = .sourceList
        tableView.backgroundColor = .clear
        tableView.rowHeight = 26
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(rowClicked)
        tableView.registerForDraggedTypes([.fileURL])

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
            scrollView.topAnchor.constraint(equalTo: view.topAnchor, constant: 4),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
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
        UserDefaults.standard.set(Array(collapsedSections), forKey: Self.collapsedSectionsKey)
        reloadLocations()
    }

    // MARK: - Mirror Native macOS Finder Sidebar (Collapsible Sections)

    func reloadLocations() {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser

        var items: [Row] = []

        // Top section: Recents
        items.append(.recents)

        // 1. 个人收藏 (Collapsible)
        let favCollapsed = collapsedSections.contains(SectionID.favorites.rawValue)
        items.append(.header(.favorites, isCollapsed: favCollapsed))
        if !favCollapsed {
            let finderFavorites = loadFinderFavoriteURLs()
            var addedFavPaths = Set<String>()

            if !finderFavorites.isEmpty {
                for url in finderFavorites {
                    let std = url.standardizedFileURL
                    guard fm.fileExists(atPath: std.path), !addedFavPaths.contains(std.path) else { continue }
                    addedFavPaths.insert(std.path)
                    items.append(.location(title: displayName(for: std), url: std, isCustom: false, symbolFallback: nil))
                }
            } else {
                let defaults: [(String, URL, String?)] = [
                    ("应用程序", URL(fileURLWithPath: "/Applications"), "app.badge"),
                    ("桌面", home.appendingPathComponent("Desktop"), "menubar.dock.rectangle"),
                    ("文稿", home.appendingPathComponent("Documents"), "doc"),
                    ("Downloads", home.appendingPathComponent("Downloads"), "arrow.down.circle"),
                    ("影片", home.appendingPathComponent("Movies"), "film"),
                    ("音乐", home.appendingPathComponent("Music"), "music.note"),
                    ("图片", home.appendingPathComponent("Pictures"), "photo")
                ]
                for (title, url, sym) in defaults where fm.fileExists(atPath: url.path) {
                    let std = url.standardizedFileURL
                    addedFavPaths.insert(std.path)
                    items.append(.location(title: title, url: std, isCustom: false, symbolFallback: sym))
                }
            }

            let customPaths = UserDefaults.standard.stringArray(forKey: Self.customBookmarksKey) ?? []
            for path in customPaths {
                let url = URL(fileURLWithPath: path).standardizedFileURL
                guard fm.fileExists(atPath: url.path), !addedFavPaths.contains(url.path) else { continue }
                addedFavPaths.insert(url.path)
                items.append(.location(title: displayName(for: url), url: url, isCustom: true, symbolFallback: nil))
            }
        }

        // 2. 位置 (Collapsible)
        let locCollapsed = collapsedSections.contains(SectionID.locations.rawValue)
        items.append(.header(.locations, isCollapsed: locCollapsed))
        if !locCollapsed {
            var addedLocationPaths = Set<String>()

            let icloudURL = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs").standardizedFileURL
            if fm.fileExists(atPath: icloudURL.path) {
                addedLocationPaths.insert(icloudURL.path)
                items.append(.location(title: "iCloud 云盘", url: icloudURL, isCustom: false, symbolFallback: "icloud"))
            }

            let cloudStorageDir = home.appendingPathComponent("Library/CloudStorage")
            if let providers = try? fm.contentsOfDirectory(
                at: cloudStorageDir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) {
                for provider in providers.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                    let std = provider.standardizedFileURL
                    guard !addedLocationPaths.contains(std.path) else { continue }
                    addedLocationPaths.insert(std.path)
                    let rawName = provider.lastPathComponent
                    let cleanName: String
                    if let dashIdx = rawName.firstIndex(of: "-") {
                        cleanName = String(rawName[..<dashIdx])
                    } else {
                        cleanName = rawName
                    }
                    items.append(.location(title: cleanName, url: std, isCustom: false, symbolFallback: nil))
                }
            }

            let homeStd = home.standardizedFileURL
            addedLocationPaths.insert(homeStd.path)
            items.append(.location(title: homeStd.lastPathComponent, url: homeStd, isCustom: false, symbolFallback: "house"))

            addedLocationPaths.insert("/")
            items.append(.location(title: "Macintosh HD", url: URL(fileURLWithPath: "/"), isCustom: false, symbolFallback: "internaldrive"))

            if let mounted = fm.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeNameKey], options: [.skipHiddenVolumes]) {
                for vol in mounted {
                    let std = vol.standardizedFileURL
                    guard !addedLocationPaths.contains(std.path) else { continue }
                    addedLocationPaths.insert(std.path)
                    let name = (try? std.resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? std.lastPathComponent
                    items.append(.location(title: name, url: std, isCustom: false, symbolFallback: "externaldrive"))
                }
            }

            items.append(.airDrop)
            items.append(.trash)
        }

        // 3. 标签 (Collapsible)
        let tags = FinderTagStore.allTags(forceReload: true)
        if !tags.isEmpty {
            let tagCollapsed = collapsedSections.contains(SectionID.tags.rawValue)
            items.append(.header(.tags, isCollapsed: tagCollapsed))
            if !tagCollapsed {
                for tag in tags {
                    items.append(.tag(tag))
                }
            }
        }

        self.rows = items
        tableView.reloadData()
    }

    private func loadFinderFavoriteURLs() -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let baseDir = home.appendingPathComponent("Library/Application Support/com.apple.sharedfilelist")
        let candidates = [
            "com.apple.LSSharedFileList.FavoriteItems.sfl4",
            "com.apple.LSSharedFileList.FavoriteItems.sfl3",
            "com.apple.LSSharedFileList.FavoriteItems.sfl2"
        ]

        for filename in candidates {
            let fileURL = baseDir.appendingPathComponent(filename)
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

    private func displayName(for url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        let std = url.standardizedFileURL
        if std == home { return home.lastPathComponent }
        if std.path == "/Applications" { return "应用程序" }
        if std == home.appendingPathComponent(".Trash").standardizedFileURL { return "废纸篓" }
        if std.deletingLastPathComponent().standardizedFileURL == home {
            switch std.lastPathComponent {
            case "Desktop": return "桌面"
            case "Documents": return "文稿"
            case "Downloads": return "Downloads"
            case "Movies": return "影片"
            case "Music": return "音乐"
            case "Pictures": return "图片"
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
        case .location(_, let url, _, _):
            onSelectURL?(url)
        case .tag(let tag):
            onSelectTag?(tag)
        }
    }

    @objc private func headerToggleClicked(_ sender: NSButton) {
        if let raw = sender.identifier?.rawValue, let section = SectionID(rawValue: raw) {
            toggleSection(section)
        }
    }

    // MARK: - Drag folder onto Sidebar to pin bookmark

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
              urls.contains(where: { isDirectory($0) }) else {
            return []
        }
        return .link
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] else {
            return false
        }
        var custom = UserDefaults.standard.stringArray(forKey: Self.customBookmarksKey) ?? []
        var changed = false
        for url in urls where isDirectory(url) {
            let path = url.standardizedFileURL.path
            if !custom.contains(path) {
                custom.append(path)
                changed = true
            }
        }
        if changed {
            UserDefaults.standard.set(custom, forKey: Self.customBookmarksKey)
            reloadLocations()
        }
        return changed
    }

    private func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        rows.count
    }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .header = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .header = rows[row] { return false }
        return true
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if case .header = rows[row] { return 24 }
        return max(26, AppSettings.shared.listRowHeight + 2)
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
                btn.font = .systemFont(ofSize: 11, weight: .semibold)
                btn.contentTintColor = .secondaryLabelColor
                btn.imagePosition = .imageTrailing
                btn.translatesAutoresizingMaskIntoConstraints = false
                v.addSubview(btn)
                NSLayoutConstraint.activate([
                    btn.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 4),
                    btn.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -6),
                    btn.centerYAnchor.constraint(equalTo: v.centerYAnchor)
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
            cell.imageView?.image = NSImage(systemSymbolName: "dot.radiowaves.left.and.right", accessibilityDescription: "AirDrop")
            cell.imageView?.contentTintColor = .secondaryLabelColor
            return cell

        case .trash:
            let cell = makeStandardCell(in: tableView)
            cell.textField?.stringValue = L("废纸篓", "Trash")
            cell.imageView?.image = NSImage(systemSymbolName: "trash", accessibilityDescription: "Trash")
            cell.imageView?.contentTintColor = .secondaryLabelColor
            return cell

        case .tag(let tag):
            let cell = makeStandardCell(in: tableView)
            cell.textField?.stringValue = tag.name
            cell.imageView?.image = tag.dotImage(size: 13)
            cell.imageView?.contentTintColor = nil
            return cell

        case .location(let title, let url, _, let symbolFallback):
            let cell = makeStandardCell(in: tableView)
            cell.textField?.stringValue = title
            let (icon, tint) = resolveSidebarIcon(for: url, title: title, symbolFallback: symbolFallback)
            cell.imageView?.image = icon
            cell.imageView?.contentTintColor = tint
            return cell
        }
    }

    private func resolveSidebarIcon(for url: URL, title: String, symbolFallback: String?) -> (NSImage?, NSColor?) {
        let lowerTitle = title.lowercased()
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL

        if url.path.contains("/Library/CloudStorage/") {
            let appCandidates: [(String, [String])] = [
                ("google", ["/Applications/Google Drive.app", "\(home.path)/Applications/Google Drive.app"]),
                ("onedrive", ["/Applications/OneDrive.app"]),
                ("dropbox", ["/Applications/Dropbox.app"]),
                ("box", ["/Applications/Box.app"])
            ]
            for (needle, paths) in appCandidates where lowerTitle.contains(needle) {
                for appPath in paths where FileManager.default.fileExists(atPath: appPath) {
                    let img = NSWorkspace.shared.icon(forFile: appPath)
                    img.size = NSSize(width: 18, height: 18)
                    return (img, nil)
                }
            }
        }

        if let sym = symbolFallback, (
            title == "iCloud 云盘" ||
            title == "废纸篓" ||
            title == "Macintosh HD" ||
            url.standardizedFileURL == home
        ) {
            return (NSImage(systemSymbolName: sym, accessibilityDescription: title), .secondaryLabelColor)
        }

        if let sym = symbolFallback {
            return (NSImage(systemSymbolName: sym, accessibilityDescription: title), .controlAccentColor)
        }

        if let vals = try? url.resourceValues(forKeys: [.effectiveIconKey]),
           let effIcon = vals.effectiveIcon as? NSImage {
            effIcon.size = NSSize(width: 18, height: 18)
            return (effIcon, nil)
        }

        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 18, height: 18)
        return (icon, nil)
    }

    private func makeStandardCell(in tableView: NSTableView) -> NSTableCellView {
        let id = NSUserInterfaceItemIdentifier("SidebarItem")
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
            let v = NSTableCellView()
            v.identifier = id
            let iv = NSImageView()
            iv.translatesAutoresizingMaskIntoConstraints = false
            let tf = NSTextField(labelWithString: "")
            tf.font = AppSettings.shared.listFont()
            tf.lineBreakMode = .byTruncatingTail
            tf.translatesAutoresizingMaskIntoConstraints = false
            v.addSubview(iv)
            v.addSubview(tf)
            v.imageView = iv
            v.textField = tf
            NSLayoutConstraint.activate([
                iv.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 4),
                iv.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                iv.widthAnchor.constraint(equalToConstant: 18),
                iv.heightAnchor.constraint(equalToConstant: 18),
                tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 6),
                tf.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -4),
                tf.centerYAnchor.constraint(equalTo: v.centerYAnchor)
            ])
            return v
        }()
        cell.textField?.font = AppSettings.shared.listFont()
        return cell
    }
}

extension SidebarViewController: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let clicked = tableView.clickedRow
        guard clicked >= 0 && clicked < rows.count,
              case .location(_, let url, let isCustom, _) = rows[clicked] else {
            return
        }

        let openItem = NSMenuItem(title: "在当前分区打开", action: #selector(contextOpen(_:)), keyEquivalent: "")
        openItem.target = self
        openItem.representedObject = url
        menu.addItem(openItem)

        let copyPathItem = NSMenuItem(title: "复制路径 (Copy Path)", action: #selector(contextCopyPath(_:)), keyEquivalent: "")
        copyPathItem.target = self
        copyPathItem.representedObject = url
        menu.addItem(copyPathItem)

        let termItem = NSMenuItem(title: "在终端中打开", action: #selector(contextOpenTerminal(_:)), keyEquivalent: "")
        termItem.target = self
        termItem.representedObject = url
        menu.addItem(termItem)

        let finderItem = NSMenuItem(title: "在访达中显示", action: #selector(contextRevealFinder(_:)), keyEquivalent: "")
        finderItem.target = self
        finderItem.representedObject = url
        menu.addItem(finderItem)

        if isCustom {
            menu.addItem(.separator())
            let removeItem = NSMenuItem(title: "从个人收藏中移除", action: #selector(contextRemoveBookmark(_:)), keyEquivalent: "")
            removeItem.target = self
            removeItem.representedObject = url
            menu.addItem(removeItem)
        }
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

    @objc private func contextRemoveBookmark(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        var custom = UserDefaults.standard.stringArray(forKey: Self.customBookmarksKey) ?? []
        custom.removeAll { $0 == url.standardizedFileURL.path }
        UserDefaults.standard.set(custom, forKey: Self.customBookmarksKey)
        reloadLocations()
    }
}

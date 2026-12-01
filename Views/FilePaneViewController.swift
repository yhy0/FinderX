import AppKit
import Foundation
import QuickLookUI

final class FileNode: NSObject {
    let item: FileItem
    var children: [FileNode]?

    init(item: FileItem) {
        self.item = item
    }
}

final class FileOutlineView: NSOutlineView {
    var onActivate: (() -> Void)?
    var contextMenuProvider: ((_ clickedRow: Int) -> NSMenu?)?
    var keyDownHandler: ((_ event: NSEvent) -> Bool)?

    override func mouseDown(with event: NSEvent) {
        onActivate?()
        super.mouseDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        onActivate?()
        super.rightMouseDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onActivate?()
        let point = convert(event.locationInWindow, from: nil)
        let row = self.row(at: point)
        if row >= 0 {
            if !selectedRowIndexes.contains(row) {
                selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            }
        } else {
            deselectAll(nil)
        }
        return contextMenuProvider?(row)
    }

    override func keyDown(with event: NSEvent) {
        if keyDownHandler?(event) == true {
            return
        }
        super.keyDown(with: event)
    }
}

final class FilePaneViewController: NSViewController,
                                    NSOutlineViewDataSource,
                                    NSOutlineViewDelegate,
                                    NSSearchFieldDelegate,
                                    ContextMenuActionHandler,
                                    QLPreviewPanelDataSource,
                                    QLPreviewPanelDelegate {

    enum PaneMode: Equatable {
        case directory(URL)
        case recents
        case tag(String)

        var displayTitle: String {
            switch self {
            case .directory(let url): return url.lastPathComponent
            case .recents: return "最近使用"
            case .tag(let name): return "标签：\(name)"
            }
        }
    }

    let paneIndex: Int
    var onActivate: ((FilePaneViewController) -> Void)?
    var onDirectoryChanged: ((FilePaneViewController, URL) -> Void)?
    var onCycleNextPane: ((FilePaneViewController) -> Void)?

    private(set) var paneMode: PaneMode
    private(set) var currentDirectory: URL
    private(set) var sortColumn: FileSortColumn = .name
    private(set) var sortAscending: Bool = true
    private(set) var showHiddenFiles: Bool = AppSettings.shared.showHiddenFilesGlobal

    private var allItems: [FileItem] = []
    private var rootNodes: [FileNode] = []
    private var filterText: String = ""

    private var backHistory: [URL] = []
    private var forwardHistory: [URL] = []
    private var directoryWatcher: DirectoryWatcher?
    private var virtualQuery: NSMetadataQuery?
    private var quickLookURLs: [URL] = []
    private var statusToastTimer: Timer?

    var canGoBack: Bool { !backHistory.isEmpty }
    var canGoForward: Bool { !forwardHistory.isEmpty }

    var isActivePane: Bool = false {
        didSet { updateActiveAppearance() }
    }

    // UI Components
    private let containerBox = NSView()
    private let glassBackground = GlassSurfaceView(cornerRadius: 10, isSidebar: false)
    private let navBar = NSView()
    private let backButton = NSButton()
    private let forwardButton = NSButton()
    private let breadcrumbBar = BreadcrumbBarView()
    private let filterToggleButton = NSButton()
    private let moreButton = NSButton()
    private let filterField = NSSearchField()
    private let navSeparator = NSBox()

    private let scrollView = NSScrollView()
    private let outlineView = FileOutlineView()

    private let statusSeparator = NSBox()
    private let statusBar = NSView()
    private let hiddenToggleButton = NSButton()
    private let statusLabel = NSTextField(labelWithString: "")

    init(paneIndex: Int, initialURL: URL) {
        self.paneIndex = paneIndex
        let std = initialURL.standardizedFileURL
        self.currentDirectory = std
        self.paneMode = .directory(std)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        self.view = NSView()
        self.view.wantsLayer = true
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupLayout()
        setupOutlineView()
        setupNotifications()
        loadDirectory(currentDirectory, pushHistory: false)
    }

    deinit {
        directoryWatcher?.stop()
        stopVirtualQuery()
        statusToastTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - UI Setup

    private func setupLayout() {
        containerBox.wantsLayer = true
        containerBox.layer?.cornerRadius = 10
        containerBox.layer?.masksToBounds = true
        containerBox.layer?.borderWidth = 1.5
        containerBox.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(containerBox)

        glassBackground.translatesAutoresizingMaskIntoConstraints = false
        containerBox.addSubview(glassBackground)
        NSLayoutConstraint.activate([
            glassBackground.topAnchor.constraint(equalTo: containerBox.topAnchor),
            glassBackground.bottomAnchor.constraint(equalTo: containerBox.bottomAnchor),
            glassBackground.leadingAnchor.constraint(equalTo: containerBox.leadingAnchor),
            glassBackground.trailingAnchor.constraint(equalTo: containerBox.trailingAnchor)
        ])

        NSLayoutConstraint.activate([
            containerBox.topAnchor.constraint(equalTo: view.topAnchor, constant: 1),
            containerBox.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -1),
            containerBox.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 1),
            containerBox.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -1)
        ])

        navBar.wantsLayer = true
        navBar.translatesAutoresizingMaskIntoConstraints = false
        configureIconButton(backButton, symbol: "chevron.left", tooltip: "后退 (⌘[)", action: #selector(goBack))
        configureIconButton(forwardButton, symbol: "chevron.right", tooltip: "前进 (⌘])", action: #selector(goForward))
        configureIconButton(filterToggleButton, symbol: "magnifyingglass", tooltip: "过滤当前目录 (⌘F)", action: #selector(toggleFilterField))
        configureIconButton(moreButton, symbol: "ellipsis", tooltip: "当前目录更多操作", action: #selector(showMoreMenu(_:)))

        breadcrumbBar.translatesAutoresizingMaskIntoConstraints = false
        breadcrumbBar.onNavigate = { [weak self] url in
            self?.navigate(to: url)
        }
        breadcrumbBar.onActivatePane = { [weak self] in
            guard let self = self else { return }
            self.onActivate?(self)
        }

        filterField.translatesAutoresizingMaskIntoConstraints = false
        filterField.controlSize = .small
        filterField.font = .systemFont(ofSize: 11)
        filterField.placeholderString = "过滤..."
        filterField.delegate = self
        filterField.isHidden = true

        navBar.addSubview(backButton)
        navBar.addSubview(forwardButton)
        navBar.addSubview(breadcrumbBar)
        navBar.addSubview(filterField)
        navBar.addSubview(filterToggleButton)
        navBar.addSubview(moreButton)

        navSeparator.boxType = .separator
        navSeparator.translatesAutoresizingMaskIntoConstraints = false

        scrollView.documentView = outlineView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        statusSeparator.boxType = .separator
        statusSeparator.translatesAutoresizingMaskIntoConstraints = false

        statusBar.translatesAutoresizingMaskIntoConstraints = false
        configureIconButton(hiddenToggleButton, symbol: "eye.slash", tooltip: "显示/隐藏隐藏文件 (⌘⇧.)", action: #selector(toggleHiddenButtonClicked))

        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.alignment = .right
        statusLabel.lineBreakMode = .byTruncatingMiddle
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        statusBar.addSubview(hiddenToggleButton)
        statusBar.addSubview(statusLabel)

        containerBox.addSubview(navBar)
        containerBox.addSubview(navSeparator)
        containerBox.addSubview(scrollView)
        containerBox.addSubview(statusSeparator)
        containerBox.addSubview(statusBar)

        NSLayoutConstraint.activate([
            navBar.topAnchor.constraint(equalTo: containerBox.topAnchor),
            navBar.leadingAnchor.constraint(equalTo: containerBox.leadingAnchor),
            navBar.trailingAnchor.constraint(equalTo: containerBox.trailingAnchor),
            navBar.heightAnchor.constraint(equalToConstant: 30),

            backButton.leadingAnchor.constraint(equalTo: navBar.leadingAnchor, constant: 6),
            backButton.centerYAnchor.constraint(equalTo: navBar.centerYAnchor),
            backButton.widthAnchor.constraint(equalToConstant: 20),

            forwardButton.leadingAnchor.constraint(equalTo: backButton.trailingAnchor, constant: 2),
            forwardButton.centerYAnchor.constraint(equalTo: navBar.centerYAnchor),
            forwardButton.widthAnchor.constraint(equalToConstant: 20),

            moreButton.trailingAnchor.constraint(equalTo: navBar.trailingAnchor, constant: -6),
            moreButton.centerYAnchor.constraint(equalTo: navBar.centerYAnchor),
            moreButton.widthAnchor.constraint(equalToConstant: 20),

            filterToggleButton.trailingAnchor.constraint(equalTo: moreButton.leadingAnchor, constant: -4),
            filterToggleButton.centerYAnchor.constraint(equalTo: navBar.centerYAnchor),
            filterToggleButton.widthAnchor.constraint(equalToConstant: 20),

            filterField.trailingAnchor.constraint(equalTo: filterToggleButton.leadingAnchor, constant: -4),
            filterField.centerYAnchor.constraint(equalTo: navBar.centerYAnchor),
            filterField.widthAnchor.constraint(equalToConstant: 120),

            breadcrumbBar.leadingAnchor.constraint(equalTo: forwardButton.trailingAnchor, constant: 6),
            breadcrumbBar.trailingAnchor.constraint(equalTo: filterToggleButton.leadingAnchor, constant: -6),
            breadcrumbBar.topAnchor.constraint(equalTo: navBar.topAnchor, constant: 2),
            breadcrumbBar.bottomAnchor.constraint(equalTo: navBar.bottomAnchor, constant: -2),

            navSeparator.topAnchor.constraint(equalTo: navBar.bottomAnchor),
            navSeparator.leadingAnchor.constraint(equalTo: containerBox.leadingAnchor),
            navSeparator.trailingAnchor.constraint(equalTo: containerBox.trailingAnchor),
            navSeparator.heightAnchor.constraint(equalToConstant: 1),

            scrollView.topAnchor.constraint(equalTo: navSeparator.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: containerBox.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: containerBox.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: statusSeparator.topAnchor),

            statusSeparator.leadingAnchor.constraint(equalTo: containerBox.leadingAnchor),
            statusSeparator.trailingAnchor.constraint(equalTo: containerBox.trailingAnchor),
            statusSeparator.bottomAnchor.constraint(equalTo: statusBar.topAnchor),
            statusSeparator.heightAnchor.constraint(equalToConstant: 1),

            statusBar.leadingAnchor.constraint(equalTo: containerBox.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: containerBox.trailingAnchor),
            statusBar.bottomAnchor.constraint(equalTo: containerBox.bottomAnchor),
            statusBar.heightAnchor.constraint(equalToConstant: 24),

            hiddenToggleButton.leadingAnchor.constraint(equalTo: statusBar.leadingAnchor, constant: 8),
            hiddenToggleButton.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),
            hiddenToggleButton.widthAnchor.constraint(equalToConstant: 20),

            statusLabel.leadingAnchor.constraint(equalTo: hiddenToggleButton.trailingAnchor, constant: 8),
            statusLabel.trailingAnchor.constraint(equalTo: statusBar.trailingAnchor, constant: -10),
            statusLabel.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor)
        ])

        updateActiveAppearance()
    }

    private func configureIconButton(_ button: NSButton, symbol: String, tooltip: String, action: Selector) {
        button.bezelStyle = .inline
        button.isBordered = false
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        button.imagePosition = .imageOnly
        button.contentTintColor = .secondaryLabelColor
        button.toolTip = tooltip
        button.target = self
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
    }

    private func setupOutlineView() {
        let columns: [(FileSortColumn, CGFloat, CGFloat)] = [
            (.name, 220, 120),
            (.dateModified, 125, 90),
            (.size, 75, 55),
            (.kind, 95, 65)
        ]

        var nameColumn: NSTableColumn?
        for (colType, width, minWidth) in columns {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(colType.rawValue))
            col.title = colType.title
            col.width = width
            col.minWidth = minWidth
            col.resizingMask = colType == .name ? [.autoresizingMask, .userResizingMask] : .userResizingMask
            col.sortDescriptorPrototype = NSSortDescriptor(key: colType.rawValue, ascending: true)
            outlineView.addTableColumn(col)
            if colType == .name { nameColumn = col }
        }

        outlineView.outlineTableColumn = nameColumn
        outlineView.indentationPerLevel = 14
        outlineView.style = .plain
        outlineView.backgroundColor = .clear
        outlineView.usesAlternatingRowBackgroundColors = false
        outlineView.allowsMultipleSelection = true
        outlineView.allowsColumnReordering = false
        outlineView.rowHeight = AppSettings.shared.listRowHeight
        outlineView.intercellSpacing = NSSize(width: 6, height: 2)
        outlineView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.target = self
        outlineView.doubleAction = #selector(handleDoubleClick)
        outlineView.registerForDraggedTypes([.fileURL])
        outlineView.setDraggingSourceOperationMask([.move, .copy], forLocal: true)
        outlineView.setDraggingSourceOperationMask([.copy, .move], forLocal: false)

        outlineView.onActivate = { [weak self] in
            guard let self = self else { return }
            self.onActivate?(self)
        }

        outlineView.contextMenuProvider = { [weak self] clickedRow in
            guard let self = self else { return nil }
            let items: [FileItem] = clickedRow >= 0 ? self.selectedFileItems() : []
            return ContextMenuBuilder.buildMenu(for: items, handler: self)
        }

        outlineView.keyDownHandler = { [weak self] event in
            self?.handleKeyDown(event) ?? false
        }
    }

    private func setupNotifications() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(clipboardChanged),
            name: .fileClipboardDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(externalDirectoryDidChange(_:)),
            name: .directoryContentsDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(settingsDidChange),
            name: .appSettingsDidChange,
            object: nil
        )
    }

    @objc private func settingsDidChange() {
        glassBackground.applyCurrentSettings()
        outlineView.rowHeight = AppSettings.shared.listRowHeight
        for col in outlineView.tableColumns {
            if let sortCol = FileSortColumn(rawValue: col.identifier.rawValue) {
                col.title = sortCol.title
            }
        }
        breadcrumbBar.refreshLocalization()
        updateStatusBar()
        outlineView.reloadData()
    }

    private func updateActiveAppearance() {
        guard let boxLayer = containerBox.layer, let navLayer = navBar.layer else { return }
        if isActivePane {
            boxLayer.borderColor = NSColor.controlAccentColor.cgColor
            boxLayer.borderWidth = 2.0
            navLayer.backgroundColor = NSColor.controlAccentColor.cgColor
            let tint = NSColor.white
            backButton.contentTintColor = tint
            forwardButton.contentTintColor = tint
            filterToggleButton.contentTintColor = tint
            moreButton.contentTintColor = tint
        } else {
            boxLayer.borderColor = NSColor.separatorColor.cgColor
            boxLayer.borderWidth = 1.0
            navLayer.backgroundColor = NSColor.clear.cgColor
            let tint = NSColor.secondaryLabelColor
            backButton.contentTintColor = tint
            forwardButton.contentTintColor = tint
            filterToggleButton.contentTintColor = tint
            moreButton.contentTintColor = tint
        }
        breadcrumbBar.setActive(isActivePane)
    }

    func focusTable() {
        view.window?.makeFirstResponder(outlineView)
    }

    // MARK: - Navigation & Virtual Spotlight Views (Recents / Finder Tags)

    func navigate(to url: URL) {
        let target = url.standardizedFileURL
        if case .directory(let cur) = paneMode, cur == target {
            refreshDirectory()
            return
        }
        loadDirectory(target, pushHistory: true)
    }

    func showRecents() {
        stopVirtualQuery()
        directoryWatcher?.stop()
        paneMode = .recents
        breadcrumbBar.updateVirtual(title: "最近使用")
        statusLabel.stringValue = "正在加载最近使用的文件..."

        let query = NSMetadataQuery()
        let thirtyDaysAgo = Date(timeIntervalSinceNow: -30 * 24 * 3600)
        query.predicate = NSPredicate(
            format: "kMDItemLastUsedDate >= %@ && kMDItemContentTypeTree != 'public.folder'",
            thirtyDaysAgo as NSDate
        )
        query.searchScopes = [NSMetadataQueryUserHomeScope]
        query.sortDescriptors = [NSSortDescriptor(key: "kMDItemLastUsedDate", ascending: false)]
        startVirtualQuery(query)
        onDirectoryChanged?(self, currentDirectory)
    }

    func showFinderTag(_ tag: FinderTag) {
        stopVirtualQuery()
        directoryWatcher?.stop()
        paneMode = .tag(tag.name)
        breadcrumbBar.updateVirtual(title: "标签：\(tag.name)")
        statusLabel.stringValue = "正在加载标签「\(tag.name)」的文件..."

        let query = NSMetadataQuery()
        query.predicate = NSPredicate(format: "kMDItemUserTags == %@", tag.name)
        query.searchScopes = [NSMetadataQueryLocalComputerScope]
        query.sortDescriptors = [NSSortDescriptor(key: NSMetadataItemFSContentChangeDateKey, ascending: false)]
        startVirtualQuery(query)
        onDirectoryChanged?(self, currentDirectory)
    }

    private func startVirtualQuery(_ query: NSMetadataQuery) {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(virtualQueryDidFinish(_:)),
            name: .NSMetadataQueryDidFinishGathering,
            object: query
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(virtualQueryDidFinish(_:)),
            name: .NSMetadataQueryDidUpdate,
            object: query
        )
        self.virtualQuery = query
        query.start()
    }

    private func stopVirtualQuery() {
        if let q = virtualQuery {
            NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidFinishGathering, object: q)
            NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidUpdate, object: q)
            q.stop()
            virtualQuery = nil
        }
    }

    @objc private func virtualQueryDidFinish(_ note: Notification) {
        guard let query = note.object as? NSMetadataQuery, query === virtualQuery else { return }
        query.disableUpdates()
        defer { query.enableUpdates() }

        let limit = min(query.resultCount, 200)
        var items: [FileItem] = []
        items.reserveCapacity(limit)
        for i in 0..<limit {
            guard let md = query.result(at: i) as? NSMetadataItem,
                  let path = md.value(forAttribute: NSMetadataItemPathKey) as? String else { continue }
            if let fileItem = FileItem(url: URL(fileURLWithPath: path)) {
                items.append(fileItem)
            }
        }
        self.allItems = items
        applyFilterAndSort()
    }

    private func loadDirectory(_ url: URL, pushHistory: Bool) {
        stopVirtualQuery()
        let target = url.standardizedFileURL
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: target.path, isDirectory: &isDir), isDir.boolValue else {
            return
        }

        if pushHistory && target != currentDirectory {
            backHistory.append(currentDirectory)
            forwardHistory.removeAll()
        }

        currentDirectory = target
        paneMode = .directory(target)
        filterText = ""
        filterField.stringValue = ""
        filterField.isHidden = true

        breadcrumbBar.update(url: target)
        updateNavButtons()
        startWatching(url: target)
        reloadFilesFromDisk()
        onDirectoryChanged?(self, target)
    }

    private func startWatching(url: URL) {
        directoryWatcher?.stop()
        directoryWatcher = DirectoryWatcher(url: url) { [weak self] in
            self?.reloadFilesFromDisk(preserveSelection: true)
        }
    }

    private func fetchItems(in directory: URL) -> [FileItem] {
        let options: FileManager.DirectoryEnumerationOptions = showHiddenFiles ? [] : [.skipsHiddenFiles]
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: Array(FileItem.resourceKeys),
            options: options
        )) ?? []
        return urls.compactMap { FileItem(url: $0) }
    }

    private func reloadFilesFromDisk(preserveSelection: Bool = false) {
        guard case .directory(let dir) = paneMode else {
            applyFilterAndSort()
            return
        }
        let previouslySelectedURLs = preserveSelection ? Set(selectedFileItems().map { $0.url }) : []

        self.allItems = fetchItems(in: dir)
        applyFilterAndSort()

        if preserveSelection && !previouslySelectedURLs.isEmpty {
            selectURLs(Array(previouslySelectedURLs))
        }
        updateStatusBar()
    }

    private func applyFilterAndSort() {
        let filtered: [FileItem]
        if filterText.isEmpty {
            filtered = allItems
        } else {
            let needle = filterText.lowercased()
            filtered = allItems.filter { $0.name.lowercased().contains(needle) }
        }
        let sorted = FileItem.sort(filtered, by: sortColumn, ascending: sortAscending, foldersFirst: true)
        rootNodes = sorted.map { FileNode(item: $0) }
        outlineView.reloadData()
        updateStatusBar()
    }

    private func updateNavButtons() {
        backButton.isEnabled = !backHistory.isEmpty
        forwardButton.isEnabled = !forwardHistory.isEmpty
    }

    private func updateStatusBar() {
        statusToastTimer?.invalidate()
        statusToastTimer = nil

        let selected = selectedFileItems()
        let total = rootNodes.count
        let freeSpace = FileOperations.availableDiskSpaceString(for: currentDirectory)

        if selected.isEmpty {
            statusLabel.stringValue = "\(total) 个项目，\(freeSpace)"
        } else {
            let selectedSize = selected.compactMap { $0.fileSize }.reduce(0, +)
            let sizePart = selectedSize > 0 ? " " + ByteCountFormatter.string(fromByteCount: selectedSize, countStyle: .file) : ""
            statusLabel.stringValue = "选择了 \(selected.count) 项\(sizePart) (共 \(total) 项)，\(freeSpace)"
        }
        statusLabel.textColor = .secondaryLabelColor

        let iconName = showHiddenFiles ? "eye" : "eye.slash"
        hiddenToggleButton.image = NSImage(systemSymbolName: iconName, accessibilityDescription: "隐藏文件")
        hiddenToggleButton.contentTintColor = showHiddenFiles ? .controlAccentColor : .secondaryLabelColor
    }

    private func showStatusToast(_ message: String) {
        statusToastTimer?.invalidate()
        statusLabel.stringValue = message
        statusLabel.textColor = .controlAccentColor
        statusToastTimer = Timer.scheduledTimer(withTimeInterval: 2.2, repeats: false) { [weak self] _ in
            self?.updateStatusBar()
        }
    }

    func selectedFileItems() -> [FileItem] {
        outlineView.selectedRowIndexes.compactMap { row in
            (outlineView.item(atRow: row) as? FileNode)?.item
        }
    }

    // MARK: - Actions

    @objc func goBack() {
        onActivate?(self)
        guard let prev = backHistory.popLast() else { return }
        forwardHistory.append(currentDirectory)
        loadDirectory(prev, pushHistory: false)
    }

    @objc func goForward() {
        onActivate?(self)
        guard let next = forwardHistory.popLast() else { return }
        backHistory.append(currentDirectory)
        loadDirectory(next, pushHistory: false)
    }

    @objc func goUp() {
        onActivate?(self)
        let parent = currentDirectory.deletingLastPathComponent()
        if parent.standardizedFileURL != currentDirectory {
            navigate(to: parent)
        }
    }

    @objc func toggleFilterField() {
        onActivate?(self)
        filterField.isHidden.toggle()
        if !filterField.isHidden {
            view.window?.makeFirstResponder(filterField)
        } else {
            filterField.stringValue = ""
            filterText = ""
            applyFilterAndSort()
            focusTable()
        }
    }

    @objc private func showMoreMenu(_ sender: NSButton) {
        onActivate?(self)
        let menu = ContextMenuBuilder.buildMenu(for: [], handler: self)
        let origin = NSPoint(x: 0, y: sender.bounds.height + 2)
        menu.popUp(positioning: nil, at: origin, in: sender)
    }

    @objc private func toggleHiddenButtonClicked() {
        onActivate?(self)
        toggleHiddenFiles()
    }

    func beginEditingPathBar() {
        breadcrumbBar.beginEditingPath()
    }

    @objc private func handleDoubleClick() {
        let clicked = outlineView.clickedRow
        guard clicked >= 0, let node = outlineView.item(atRow: clicked) as? FileNode else { return }
        openItems([node.item])
    }

    @objc private func clipboardChanged() {
        outlineView.reloadData()
    }

    @objc private func externalDirectoryDidChange(_ note: Notification) {
        guard let changedDir = note.object as? URL else { return }
        if case .directory(let dir) = paneMode, changedDir.standardizedFileURL == dir {
            reloadFilesFromDisk(preserveSelection: true)
        }
    }

    // MARK: - Keyboard Shortcuts

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let keyCode = event.keyCode
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        if keyCode == 48 && flags.isEmpty {
            onCycleNextPane?(self)
            return true
        }
        if keyCode == 49 && flags.isEmpty {
            let items = selectedFileItems()
            if !items.isEmpty {
                quickLookItems(items)
                return true
            }
        }
        if (keyCode == 36 || keyCode == 76) && flags.isEmpty {
            let items = selectedFileItems()
            if !items.isEmpty {
                switch AppSettings.shared.enterKeyAction {
                case .rename:
                    if let first = items.first { renameItem(first) }
                case .open:
                    openItems(items)
                }
                return true
            }
        }
        if keyCode == 120 && flags.isEmpty {
            if let first = selectedFileItems().first {
                renameItem(first)
                return true
            }
        }
        if keyCode == 96 && flags.isEmpty {
            refreshDirectory()
            return true
        }
        if keyCode == 51 && flags.isEmpty {
            switch AppSettings.shared.backspaceKeyAction {
            case .moveToTrash:
                let items = selectedFileItems()
                if !items.isEmpty { moveToTrashItems(items) }
                return true
            case .goUp:
                goUp()
                return true
            case .none:
                return true
            }
        }
        if keyCode == 51 && flags == .command {
            let items = selectedFileItems()
            if !items.isEmpty {
                moveToTrashItems(items)
                return true
            }
        }
        if keyCode == 51 && flags == [.command, .option] {
            let items = selectedFileItems()
            if !items.isEmpty {
                deletePermanentlyItems(items)
                return true
            }
        }
        if flags == [.command, .option] && chars == "c" {
            let items = selectedFileItems()
            let urls = items.isEmpty ? [currentDirectory] : items.map { $0.url }
            copyPaths(urls, namesOnly: false)
            return true
        }
        if keyCode == 126 && flags == .command {
            goUp()
            return true
        }
        if flags == .command && chars == "[" {
            goBack()
            return true
        }
        if flags == .command && chars == "]" {
            goForward()
            return true
        }
        if flags == .command {
            switch chars {
            case "x":
                let items = selectedFileItems()
                if !items.isEmpty { cutItems(items) }
                return true
            case "c":
                let items = selectedFileItems()
                if !items.isEmpty { copyItems(items) }
                return true
            case "v":
                pasteIntoDirectory(currentDirectory)
                return true
            case "r":
                refreshDirectory()
                return true
            case "f":
                toggleFilterField()
                return true
            case "l":
                beginEditingPathBar()
                return true
            case "n":
                createNewItem(template: .folder, in: currentDirectory)
                return true
            default:
                break
            }
        }
        if flags == [.command, .shift] && chars == "." {
            toggleHiddenFiles()
            return true
        }
        return false
    }

    // MARK: - ContextMenuActionHandler

    func openItems(_ items: [FileItem]) {
        guard !items.isEmpty else { return }
        if items.count == 1 && items[0].isNavigableFolder {
            navigate(to: items[0].url)
            return
        }
        for item in items {
            if item.isNavigableFolder {
                navigate(to: item.url)
            } else {
                NSWorkspace.shared.open(item.url)
            }
        }
    }

    func openItem(_ item: FileItem, withApplication appURL: URL) {
        let config = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.open([item.url], withApplicationAt: appURL, configuration: config, completionHandler: nil)
    }

    func quickLookItems(_ items: [FileItem]) {
        guard !items.isEmpty else { return }
        quickLookURLs = items.map { $0.url }
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible {
            panel.orderOut(nil)
        } else {
            panel.dataSource = self
            panel.delegate = self
            panel.reloadData()
            panel.makeKeyAndOrderFront(nil)
        }
    }

    func cutItems(_ items: [FileItem]) {
        FileClipboard.shared.cut(urls: items.map { $0.url })
        showStatusToast("已剪切 \(items.count) 项")
    }

    func copyItems(_ items: [FileItem]) {
        FileClipboard.shared.copy(urls: items.map { $0.url })
        showStatusToast("已复制 \(items.count) 项")
    }

    func copyPaths(_ urls: [URL], namesOnly: Bool) {
        FileOperations.copyPathsToPasteboard(urls, namesOnly: namesOnly)
        if urls.count == 1 {
            let label = namesOnly ? urls[0].lastPathComponent : urls[0].path
            showStatusToast("已复制：\(label)")
        } else {
            showStatusToast("已复制 \(urls.count) 个\(namesOnly ? "文件名" : "路径")")
        }
    }

    func pasteIntoDirectory(_ directory: URL) {
        do {
            let created = try FileOperations.paste(into: directory)
            if directory.standardizedFileURL == currentDirectory && !created.isEmpty {
                reloadFilesFromDisk()
                selectURLs(created)
            }
        } catch {
            showErrorAlert(title: "粘贴失败", error: error)
        }
    }

    func createNewItem(template: NewFileTemplate, in directory: URL) {
        let alert = NSAlert()
        alert.messageText = "新建\(template.menuTitle)"
        alert.informativeText = "请输入名称："
        alert.addButton(withTitle: "创建")
        alert.addButton(withTitle: "取消")

        let defaultURL = FileOperations.uniqueURL(in: directory, baseName: template.defaultBaseName, ext: template.fileExtension)
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        input.stringValue = defaultURL.lastPathComponent
        alert.accessoryView = input
        alert.window.initialFirstResponder = input

        if alert.runModal() == .alertFirstButtonReturn {
            do {
                let created = try FileOperations.createItem(template: template, in: directory, customName: input.stringValue)
                if directory.standardizedFileURL == currentDirectory {
                    reloadFilesFromDisk()
                    selectURLs([created])
                }
            } catch {
                showErrorAlert(title: "创建失败", error: error)
            }
        }
    }

    func renameItem(_ item: FileItem) {
        let alert = NSAlert()
        alert.messageText = "重命名"
        alert.informativeText = "输入新的名称："
        alert.addButton(withTitle: "确定")
        alert.addButton(withTitle: "取消")

        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        input.stringValue = item.name
        alert.accessoryView = input
        alert.window.initialFirstResponder = input

        if alert.runModal() == .alertFirstButtonReturn {
            do {
                let newURL = try FileOperations.rename(url: item.url, to: input.stringValue)
                reloadFilesFromDisk()
                selectURLs([newURL])
            } catch {
                showErrorAlert(title: "重命名失败", error: error)
            }
        }
    }

    func compressItems(_ items: [FileItem]) {
        FileOperations.compressToZip(urls: items.map { $0.url }, in: currentDirectory) { [weak self] result in
            switch result {
            case .success(let zipURL):
                self?.reloadFilesFromDisk()
                self?.selectURLs([zipURL])
            case .failure(let error):
                self?.showErrorAlert(title: "压缩失败", error: error)
            }
        }
    }

    func moveToTrashItems(_ items: [FileItem]) {
        guard !items.isEmpty else { return }
        if AppSettings.shared.confirmBeforeTrash {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = items.count == 1
                ? "确定要将“\(items[0].name)”移到废纸篓吗？"
                : "确定要将这 \(items.count) 个项目移到废纸篓吗？"
            alert.informativeText = "文件将移入系统废纸篓，可在废纸篓中还原。"
            alert.addButton(withTitle: "移到废纸篓")
            alert.addButton(withTitle: "取消")
            if alert.runModal() != .alertFirstButtonReturn {
                return
            }
        }
        do {
            try FileOperations.moveToTrash(urls: items.map { $0.url })
            reloadFilesFromDisk()
        } catch {
            showErrorAlert(title: "移到废纸篓失败", error: error)
        }
    }

    func deletePermanentlyItems(_ items: [FileItem]) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = items.count == 1
            ? "确定要彻底删除“\(items[0].name)”吗？"
            : "确定要彻底删除这 \(items.count) 个项目吗？"
        alert.informativeText = "此操作不可撤销，文件将不会进入废纸篓。"
        alert.addButton(withTitle: "彻底删除")
        alert.addButton(withTitle: "取消")

        if alert.runModal() == .alertFirstButtonReturn {
            do {
                try FileOperations.deletePermanently(urls: items.map { $0.url })
                reloadFilesFromDisk()
            } catch {
                showErrorAlert(title: "删除失败", error: error)
            }
        }
    }

    func toggleFinderTag(_ tagName: String, on items: [FileItem]) {
        do {
            try FinderTagStore.toggleTag(tagName, on: items.map { $0.url })
            reloadFilesFromDisk(preserveSelection: true)
            showStatusToast("已更新访达标签「\(tagName)」")
        } catch {
            showErrorAlert(title: "更新标签失败", error: error)
        }
    }

    func showProperties(for url: URL) {
        PropertiesPanel.show(for: url, relativeTo: view.window)
    }

    func refreshDirectory() {
        switch paneMode {
        case .directory:
            reloadFilesFromDisk(preserveSelection: true)
        case .recents:
            showRecents()
        case .tag(let name):
            let tag = FinderTagStore.allTags().first(where: { $0.name == name }) ?? FinderTag(name: name, colorIndex: 0)
            showFinderTag(tag)
        }
    }

    func setSort(column: FileSortColumn, ascending: Bool) {
        sortColumn = column
        sortAscending = ascending
        applyFilterAndSort()
    }

    func toggleHiddenFiles() {
        showHiddenFiles.toggle()
        reloadFilesFromDisk(preserveSelection: true)
    }

    func setShowHiddenFiles(_ show: Bool) {
        guard showHiddenFiles != show else { return }
        showHiddenFiles = show
        reloadFilesFromDisk(preserveSelection: true)
    }

    private func selectURLs(_ urls: [URL]) {
        let set = Set(urls.map { $0.standardizedFileURL })
        var indices = IndexSet()
        for row in 0..<outlineView.numberOfRows {
            if let node = outlineView.item(atRow: row) as? FileNode,
               set.contains(node.item.url.standardizedFileURL) {
                indices.insert(row)
            }
        }
        if !indices.isEmpty {
            outlineView.selectRowIndexes(indices, byExtendingSelection: false)
            if let first = indices.first {
                outlineView.scrollRowToVisible(first)
            }
        }
    }

    private func showErrorAlert(title: String, error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }

    // MARK: - NSSearchFieldDelegate

    func controlTextDidChange(_ obj: Notification) {
        filterText = filterField.stringValue
        applyFilterAndSort()
    }

    // MARK: - NSOutlineViewDataSource

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = item as? FileNode else {
            return rootNodes.count
        }
        if node.children == nil && node.item.isNavigableFolder {
            let childItems = FileItem.sort(fetchItems(in: node.item.url), by: sortColumn, ascending: sortAscending, foldersFirst: true)
            node.children = childItems.map { FileNode(item: $0) }
        }
        return node.children?.count ?? 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let node = item as? FileNode else {
            return rootNodes[index]
        }
        return node.children![index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let node = item as? FileNode else { return false }
        return node.item.isNavigableFolder
    }

    func outlineView(_ outlineView: NSOutlineView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard let desc = outlineView.sortDescriptors.first,
              let key = desc.key,
              let col = FileSortColumn(rawValue: key) else { return }
        setSort(column: col, ascending: desc.ascending)
    }

    // Drag & Drop Source
    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard let node = item as? FileNode else { return nil }
        return node.item.url as NSURL
    }

    // Drag & Drop Destination
    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        let isOptionHeld = NSEvent.modifierFlags.contains(.option)
        if let node = item as? FileNode, node.item.isNavigableFolder {
            outlineView.setDropItem(node, dropChildIndex: NSOutlineViewDropOnItemIndex)
            return isOptionHeld ? .copy : .move
        }
        outlineView.setDropItem(nil, dropChildIndex: NSOutlineViewDropOnItemIndex)
        return isOptionHeld ? .copy : .move
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
              !urls.isEmpty else {
            return false
        }

        let destination: URL
        if let node = item as? FileNode, node.item.isNavigableFolder {
            destination = node.item.url
        } else {
            destination = currentDirectory
        }

        let isCopy = NSEvent.modifierFlags.contains(.option)
        do {
            let moved = try FileOperations.transfer(urls: urls, to: destination, copy: isCopy)
            if destination.standardizedFileURL == currentDirectory {
                reloadFilesFromDisk()
                selectURLs(moved)
            } else {
                reloadFilesFromDisk(preserveSelection: true)
            }
            return true
        } catch {
            showErrorAlert(title: isCopy ? "复制失败" : "移动失败", error: error)
            return false
        }
    }

    // MARK: - NSOutlineViewDelegate

    func outlineViewSelectionDidChange(_ notification: Notification) {
        updateStatusBar()
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let colID = tableColumn?.identifier.rawValue,
              let colType = FileSortColumn(rawValue: colID),
              let node = item as? FileNode else {
            return nil
        }

        let fileItem = node.item
        let isCut = FileClipboard.shared.isCut(fileItem.url)
        let alpha: CGFloat = isCut ? 0.45 : (fileItem.isHidden ? 0.65 : 1.0)

        if colType == .name {
            let id = NSUserInterfaceItemIdentifier("NameCell")
            let cell = (outlineView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                let v = NSTableCellView()
                v.identifier = id
                let iv = NSImageView()
                iv.translatesAutoresizingMaskIntoConstraints = false
                let tf = NSTextField(labelWithString: "")
                tf.font = .systemFont(ofSize: 13)
                tf.lineBreakMode = .byTruncatingMiddle
                tf.translatesAutoresizingMaskIntoConstraints = false
                let tagStack = NSStackView()
                tagStack.identifier = NSUserInterfaceItemIdentifier("TagDotStack")
                tagStack.orientation = .horizontal
                tagStack.spacing = 3
                tagStack.translatesAutoresizingMaskIntoConstraints = false
                v.addSubview(iv)
                v.addSubview(tf)
                v.addSubview(tagStack)
                v.imageView = iv
                v.textField = tf
                NSLayoutConstraint.activate([
                    iv.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 2),
                    iv.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                    iv.widthAnchor.constraint(equalToConstant: 16),
                    iv.heightAnchor.constraint(equalToConstant: 16),
                    tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 6),
                    tf.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                    tagStack.leadingAnchor.constraint(greaterThanOrEqualTo: tf.trailingAnchor, constant: 6),
                    tagStack.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -4),
                    tagStack.centerYAnchor.constraint(equalTo: v.centerYAnchor)
                ])
                tf.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                tagStack.setContentHuggingPriority(.required, for: .horizontal)
                return v
            }()
            cell.imageView?.image = fileItem.icon
            cell.textField?.font = AppSettings.shared.listFont()
            cell.textField?.stringValue = fileItem.name
            cell.alphaValue = alpha

            if let tagStack = cell.subviews.first(where: { $0.identifier?.rawValue == "TagDotStack" }) as? NSStackView {
                tagStack.arrangedSubviews.forEach {
                    tagStack.removeArrangedSubview($0)
                    $0.removeFromSuperview()
                }
                for tagName in fileItem.tagNames.prefix(3) {
                    if let color = FinderTagStore.color(forTagName: tagName) {
                        let dot = NSView()
                        dot.wantsLayer = true
                        dot.layer?.backgroundColor = color.cgColor
                        dot.layer?.cornerRadius = 4
                        dot.translatesAutoresizingMaskIntoConstraints = false
                        dot.widthAnchor.constraint(equalToConstant: 8).isActive = true
                        dot.heightAnchor.constraint(equalToConstant: 8).isActive = true
                        dot.toolTip = tagName
                        tagStack.addArrangedSubview(dot)
                    }
                }
            }
            return cell
        } else {
            let id = NSUserInterfaceItemIdentifier("TextCell_\(colID)")
            let cell = (outlineView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                let v = NSTableCellView()
                v.identifier = id
                let tf = NSTextField(labelWithString: "")
                tf.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
                tf.textColor = .secondaryLabelColor
                tf.lineBreakMode = .byTruncatingTail
                tf.alignment = (colType == .size) ? .right : .left
                tf.translatesAutoresizingMaskIntoConstraints = false
                v.addSubview(tf)
                v.textField = tf
                NSLayoutConstraint.activate([
                    tf.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 2),
                    tf.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -4),
                    tf.centerYAnchor.constraint(equalTo: v.centerYAnchor)
                ])
                return v
            }()

            cell.textField?.font = AppSettings.shared.listFont(sizeDelta: -1, monospacedDigits: true)
            switch colType {
            case .dateModified:
                cell.textField?.stringValue = FileItem.formattedDate(fileItem.modificationDate)
            case .size:
                if fileItem.isNavigableFolder && AppSettings.shared.calculateFolderSizes {
                    if let cached = FolderSizeCalculator.shared.cachedSize(for: fileItem.url) {
                        cell.textField?.stringValue = FileItem.formattedSize(cached)
                    } else {
                        cell.textField?.stringValue = "计算中..."
                        let targetURL = fileItem.url
                        FolderSizeCalculator.shared.calculateSize(for: targetURL) { [weak self] url, _ in
                            guard let self = self else { return }
                            for r in 0..<self.outlineView.numberOfRows {
                                if let n = self.outlineView.item(atRow: r) as? FileNode,
                                   n.item.url.standardizedFileURL == url {
                                    let sizeColIdx = self.outlineView.column(withIdentifier: NSUserInterfaceItemIdentifier(FileSortColumn.size.rawValue))
                                    if sizeColIdx >= 0 {
                                        self.outlineView.reloadData(forRowIndexes: IndexSet(integer: r), columnIndexes: IndexSet(integer: sizeColIdx))
                                    }
                                    break
                                }
                            }
                        }
                    }
                } else {
                    cell.textField?.stringValue = FileItem.formattedSize(fileItem.fileSize)
                }
            case .kind:
                cell.textField?.stringValue = fileItem.kindDescription
            case .name:
                break
            }
            cell.alphaValue = alpha
            return cell
        }
    }

    // MARK: - QuickLook

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        true
    }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = self
        panel.delegate = self
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        quickLookURLs.count
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        quickLookURLs[index] as NSURL
    }
}

import AppKit
import Foundation

@MainActor
func fileDropOperation(_ info: NSDraggingInfo) -> NSDragOperation {
    let allowed = info.draggingSourceOperationMask
    // External sources receive the final drag operation before a queued transfer completes.
    if info.draggingSource != nil, !NSEvent.modifierFlags.contains(.option), allowed.contains(.move) {
        return .move
    }
    return allowed.contains(.copy) ? .copy : []
}

final class FileNode: NSObject {
    let item: FileItem
    let lowercaseName: String
    var children: [FileNode]?
    var childrenError: Error?

    init(item: FileItem) {
        self.item = item
        lowercaseName = item.name.lowercased()
    }
}

final class FileOutlineView: NSOutlineView {
    var onActivate: (() -> Void)?
    var onDoubleClickEmpty: (() -> Void)?
    var contextMenuProvider: ((_ clickedRow: Int) -> NSMenu?)?
    var keyDownHandler: ((_ event: NSEvent) -> Bool)?

    enum FileCommand { case cut, copy, paste, information }
    var onFileCommand: ((FileCommand) -> Void)?

    @objc func cut(_ sender: Any?) { onFileCommand?(.cut) }
    @objc func copy(_ sender: Any?) { onFileCommand?(.copy) }
    @objc func paste(_ sender: Any?) { onFileCommand?(.paste) }
    @objc func showInformation(_ sender: Any?) { onFileCommand?(.information) }

    override func mouseDown(with event: NSEvent) {
        onActivate?()
        let point = convert(event.locationInWindow, from: nil)
        if event.clickCount == 2, row(at: point) < 0 {
            onDoubleClickEmpty?()
            return
        }
        super.mouseDown(with: event)
    }

    override func drawBackground(inClipRect clipRect: NSRect) {
        super.drawBackground(inClipRect: clipRect)
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let isLiquidGlass = AppSettings.shared.backgroundMaterial == .liquidGlass
        let zebraColor: NSColor = isDark
            ? NSColor.white.withAlphaComponent(isLiquidGlass ? 0.052 : 0.042)
            : NSColor.black.withAlphaComponent(isLiquidGlass ? 0.038 : 0.046)
        let horizontalInset: CGFloat = 8
        let verticalInset: CGFloat = 1
        let cornerRadius: CGFloat = 6

        let step = rowHeight + intercellSpacing.height
        guard step > 0 else { return }

        let existingRows = numberOfRows
        let firstRow = max(0, Int(floor(clipRect.minY / step)))
        let lastRow = max(firstRow, Int(ceil(clipRect.maxY / step)))

        for row in firstRow...lastRow {
            let rowRect: NSRect
            if row < existingRows {
                if selectedRowIndexes.contains(row) { continue }
                rowRect = rect(ofRow: row)
            } else {
                let y = CGFloat(row) * step
                rowRect = NSRect(x: 0, y: y, width: bounds.width, height: rowHeight)
            }
            guard rowRect.intersects(clipRect) else { continue }

            let pillRect = rowRect.insetBy(dx: horizontalInset, dy: verticalInset)
            guard pillRect.width > 0, pillRect.height > 0 else { continue }

            if row < existingRows,
               let node = item(atRow: row) as? FileNode,
               let tagColor = FinderTagStore.primaryColor(for: node.item.tagNames) {
                tagColor.withAlphaComponent(isDark ? 0.14 : 0.10).setFill()
                NSBezierPath(roundedRect: pillRect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            } else if !row.isMultiple(of: 2) {
                zebraColor.setFill()
                NSBezierPath(roundedRect: pillRect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            }
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onActivate?()
        super.rightMouseDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onActivate?()
        window?.makeFirstResponder(self)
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

private final class PaneFocusBorder: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let frame = bounds.insetBy(dx: 0.75, dy: 0.75)
        let outline = NSBezierPath(roundedRect: frame, xRadius: 6, yRadius: 6)
        outline.lineWidth = 1.5
        NSColor.controlAccentColor.setStroke()
        outline.stroke()
    }
}

final class FilePaneViewController: NSViewController,
                                    NSOutlineViewDataSource,
                                    NSOutlineViewDelegate,
                                    NSSearchFieldDelegate,
                                    ContextMenuActionHandler {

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

    private static let columns: [(type: FileSortColumn, width: CGFloat, minimumWidth: CGFloat)] = [
        (.name, 220, 120),
        (.dateModified, 125, 90),
        (.size, 75, 55),
        (.kind, 95, 65)
    ]
    private static let tableSpacing = NSSize(width: 6, height: 2)

    static var preferredListWidth: CGFloat {
        columns.reduce(0) { $0 + $1.width + tableSpacing.width }
            + NSScroller.scrollerWidth(for: .regular, scrollerStyle: NSScroller.preferredScrollerStyle)
    }

    let paneIndex: Int
    var onActivate: ((FilePaneViewController) -> Void)?
    var onDirectoryChanged: ((FilePaneViewController, URL) -> Void)?
    var onCycleNextPane: ((FilePaneViewController) -> Void)?

    private(set) var paneMode: PaneMode
    private(set) var currentDirectory: URL
    private(set) var sortColumn: FileSortColumn = .dateModified
    private(set) var sortAscending: Bool = false
    private(set) var showHiddenFiles: Bool = AppSettings.shared.showHiddenFilesGlobal {
        didSet { if oldValue != showHiddenFiles { sortedNodes = nil } }
    }

    private var allItems: [FileItem] = [] {
        didSet { sortedNodes = nil }
    }
    private var sortedNodes: [FileNode]?
    private var rootNodes: [FileNode] = []
    private var filterText: String = ""
    private var filterClickMonitor: Any?

    private var backHistory: [URL] = []
    private var forwardHistory: [URL] = []
    private var directoryObservation: (url: URL, token: UUID)?
    private var updatesPaused = false
    private var directoryError: Error?
    private var isLoadingDirectory = false
    private var pendingSelection: [URL]?
    private var pendingExpansion: [URL] = []
    private var virtualQuery: NSMetadataQuery?
    private var statusToastTimer: Timer?
    private var transferActivities: [(id: UUID, message: String)] = []
    private var renameEditor: (item: FileItem, field: NSTextField, ancestors: [URL])?
    private var refreshAfterEditing = false
    private var sharingPicker: NSSharingServicePicker?
    private var archiveSheet: ArchiveOperationSheet?

    var canGoBack: Bool { !backHistory.isEmpty }
    var canGoForward: Bool { !forwardHistory.isEmpty }

    var showsFocusBorder: Bool = true {
        didSet {
            guard oldValue != showsFocusBorder else { return }
            updateActiveAppearance()
        }
    }

    var isActivePane: Bool = false {
        didSet {
            guard oldValue != isActivePane else { return }
            if !isActivePane { hideFilterField() }
            updateActiveAppearance()
        }
    }

    // UI Components
    private let navBar = NSBox()
    private let focusBorder = PaneFocusBorder()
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
    private let chooseFolderButton = NSButton()

    private let initialSelection: [URL]

    init(paneIndex: Int, initialURL: URL, initialSelection: [URL] = []) {
        self.paneIndex = paneIndex
        let std = initialURL.standardizedFileURL
        self.currentDirectory = std
        self.paneMode = .directory(std)
        self.initialSelection = initialSelection.map(\.standardizedFileURL)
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
        if Self.containsHiddenURL(initialSelection) {
            showHiddenFiles = true
        }
        loadDirectory(currentDirectory, pushHistory: false, selecting: initialSelection)
    }

    deinit {
        if let observation = directoryObservation {
            Task { @MainActor in DirectoryContents.shared.removeObserver(observation.token, from: observation.url) }
        }
        stopVirtualQuery()
        if let filterClickMonitor { NSEvent.removeMonitor(filterClickMonitor) }
        statusToastTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - UI Setup

    private func setupLayout() {
        navBar.boxType = .custom
        navBar.borderWidth = 0
        navBar.translatesAutoresizingMaskIntoConstraints = false
        focusBorder.translatesAutoresizingMaskIntoConstraints = false
        focusBorder.setAccessibilityElement(false)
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
        filterField.placeholderString = L("筛选文件名", "Filter by Name")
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
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        chooseFolderButton.title = L("选择文件夹…", "Choose Folder…")
        chooseFolderButton.bezelStyle = .rounded
        chooseFolderButton.controlSize = .mini
        chooseFolderButton.target = self
        chooseFolderButton.action = #selector(chooseDirectory)
        chooseFolderButton.isHidden = true
        let statusContent = NSStackView(views: [statusLabel, chooseFolderButton])
        statusContent.alignment = .centerY
        statusContent.translatesAutoresizingMaskIntoConstraints = false

        statusBar.addSubview(hiddenToggleButton)
        statusBar.addSubview(statusContent)

        view.addSubview(navBar)
        view.addSubview(navSeparator)
        view.addSubview(scrollView)
        view.addSubview(statusSeparator)
        view.addSubview(statusBar)
        view.addSubview(focusBorder)

        NSLayoutConstraint.activate([
            navBar.topAnchor.constraint(equalTo: view.topAnchor),
            navBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            navBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            navBar.heightAnchor.constraint(equalToConstant: 32),

            focusBorder.topAnchor.constraint(equalTo: view.topAnchor),
            focusBorder.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            focusBorder.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            focusBorder.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            backButton.leadingAnchor.constraint(equalTo: navBar.leadingAnchor, constant: 9),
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

            filterField.leadingAnchor.constraint(equalTo: breadcrumbBar.leadingAnchor),
            filterField.trailingAnchor.constraint(equalTo: breadcrumbBar.trailingAnchor),
            filterField.centerYAnchor.constraint(equalTo: navBar.centerYAnchor),

            breadcrumbBar.leadingAnchor.constraint(equalTo: forwardButton.trailingAnchor, constant: 6),
            breadcrumbBar.trailingAnchor.constraint(equalTo: filterToggleButton.leadingAnchor, constant: -6),
            breadcrumbBar.topAnchor.constraint(equalTo: navBar.topAnchor, constant: 2),
            breadcrumbBar.bottomAnchor.constraint(equalTo: navBar.bottomAnchor, constant: -2),

            navSeparator.topAnchor.constraint(equalTo: navBar.bottomAnchor),
            navSeparator.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            navSeparator.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            navSeparator.heightAnchor.constraint(equalToConstant: 1),

            scrollView.topAnchor.constraint(equalTo: navSeparator.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: statusSeparator.topAnchor),

            statusSeparator.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            statusSeparator.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            statusSeparator.bottomAnchor.constraint(equalTo: statusBar.topAnchor),
            statusSeparator.heightAnchor.constraint(equalToConstant: 1),

            statusBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            statusBar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            statusBar.heightAnchor.constraint(equalToConstant: 24),

            hiddenToggleButton.leadingAnchor.constraint(equalTo: statusBar.leadingAnchor, constant: 8),
            hiddenToggleButton.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),
            hiddenToggleButton.widthAnchor.constraint(equalToConstant: 20),

            statusContent.leadingAnchor.constraint(equalTo: hiddenToggleButton.trailingAnchor, constant: 8),
            statusContent.trailingAnchor.constraint(equalTo: statusBar.trailingAnchor, constant: -10),
            statusContent.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor)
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
        var nameColumn: NSTableColumn?
        for (colType, width, minWidth) in Self.columns {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(colType.rawValue))
            col.title = colType.title
            col.width = width
            col.minWidth = minWidth
            col.resizingMask = colType == .name ? [.autoresizingMask, .userResizingMask] : .userResizingMask
            let defaultAscending = (colType != .dateModified && colType != .size)
            col.sortDescriptorPrototype = NSSortDescriptor(key: colType.rawValue, ascending: defaultAscending)
            outlineView.addTableColumn(col)
            if colType == .name { nameColumn = col }
        }

        outlineView.outlineTableColumn = nameColumn
        outlineView.sortDescriptors = [NSSortDescriptor(key: sortColumn.rawValue, ascending: sortAscending)]
        outlineView.indentationPerLevel = 14
        outlineView.style = .plain
        outlineView.backgroundColor = .clear
        outlineView.cornerView = NSView()
        outlineView.usesAlternatingRowBackgroundColors = false
        outlineView.allowsMultipleSelection = true
        outlineView.allowsColumnReordering = false
        outlineView.rowHeight = AppSettings.shared.listRowHeight
        outlineView.intercellSpacing = Self.tableSpacing
        outlineView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.target = self
        outlineView.doubleAction = #selector(handleDoubleClick)
        outlineView.registerForDraggedTypes([.fileURL])
        outlineView.setDraggingSourceOperationMask([.move, .copy, .link, .generic], forLocal: true)
        outlineView.setDraggingSourceOperationMask([.copy, .move, .link, .generic], forLocal: false)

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
        outlineView.onDoubleClickEmpty = { [weak self] in
            guard let self, case .directory = self.paneMode else { return }
            self.goUp()
            self.focusTable()
        }
        outlineView.onFileCommand = { [weak self] command in
            guard let self else { return }
            let selected = self.selectedFileItems()
            switch command {
            case .cut:
                if !selected.isEmpty { self.cutItems(selected) }
            case .copy:
                if !selected.isEmpty { self.copyItems(selected) }
            case .paste: self.pasteIntoDirectory(self.currentDirectory)
            case .information: self.showProperties(for: selected.isEmpty ? [self.currentDirectory] : selected.map(\.url))
            }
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
            selector: #selector(settingsDidChange),
            name: .appSettingsDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(filterWindowDidResignKey(_:)), name: NSWindow.didResignKeyNotification, object: nil
        )
    }

    @objc private func settingsDidChange() {
        outlineView.rowHeight = AppSettings.shared.listRowHeight
        for col in outlineView.tableColumns {
            if let sortCol = FileSortColumn(rawValue: col.identifier.rawValue) {
                col.title = sortCol.title
            }
        }
        breadcrumbBar.refreshLocalization()
        filterField.placeholderString = L("筛选文件名", "Filter by Name")
        updateFilterButton()
        updateStatusBar()
        outlineView.reloadData()
        outlineView.needsDisplay = true
    }

    private static func containsHiddenURL(_ urls: [URL]) -> Bool {
        urls.contains { url in
            if url.lastPathComponent.hasPrefix(".") { return true }
            return (try? url.resourceValues(forKeys: [.isHiddenKey]).isHidden) == true
        }
    }

    private func updateActiveAppearance() {
        navBar.fillColor = (isActivePane && showsFocusBorder) ? NSColor.controlAccentColor.withAlphaComponent(0.10) : .clear
        focusBorder.isHidden = !isActivePane || !showsFocusBorder
        let opacity: CGFloat = isActivePane ? 1.0 : 0.80
        navBar.alphaValue = opacity
        scrollView.alphaValue = opacity
        statusBar.alphaValue = opacity
        breadcrumbBar.setActive(isActivePane)
    }

    func focusTable() {
        view.window?.makeFirstResponder(outlineView)
    }

    // MARK: - Navigation & Virtual Spotlight Views (Recents / Finder Tags)

    func navigate(to url: URL) {
        navigate(to: url, selecting: [])
    }

    func navigate(to url: URL, selecting selection: [URL]) {
        let target = url.standardizedFileURL
        let normalizedSelection = selection.map(\.standardizedFileURL)
        if !normalizedSelection.isEmpty, Self.containsHiddenURL(normalizedSelection) {
            showHiddenFiles = true
        }
        if case .directory(let cur) = paneMode, cur == target {
            if normalizedSelection.isEmpty {
                refreshDirectory()
            } else {
                let filter = filterText.lowercased()
                if !filter.isEmpty, normalizedSelection.contains(where: { !$0.lastPathComponent.lowercased().contains(filter) }) {
                    clearFilterField()
                }
                reloadFilesFromDisk(selecting: normalizedSelection)
            }
            return
        }
        loadDirectory(target, pushHistory: true, selecting: normalizedSelection)
    }

    func showRecents() {
        hideFilterField()
        stopVirtualQuery()
        stopWatching()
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
        hideFilterField()
        stopVirtualQuery()
        stopWatching()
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
        guard !updatesPaused else { return }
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

    private func loadDirectory(_ url: URL, pushHistory: Bool, selecting selection: [URL] = []) {
        stopVirtualQuery()
        let target = url.standardizedFileURL
        if pushHistory && target != currentDirectory {
            backHistory.append(currentDirectory)
            forwardHistory.removeAll()
        }

        currentDirectory = target
        paneMode = .directory(target)
        clearFilterField()

        breadcrumbBar.update(url: target)
        updateNavButtons()
        stopWatching()
        if !selection.isEmpty {
            pendingSelection = selection
        }
        directoryError = nil
        isLoadingDirectory = true
        allItems = []
        applyFilterAndSort(preserveSelection: false)
        startWatching(url: target)
        onDirectoryChanged?(self, target)
    }

    private func startWatching(url: URL) {
        guard !updatesPaused else { return }
        let token = DirectoryContents.shared.observe(url) { [weak self] snapshot in
            guard let self, self.paneMode == .directory(url) else { return }
            self.applyDirectorySnapshot(snapshot)
        }
        directoryObservation = (url, token)
    }

    private func removeDirectoryObservation() {
        if let observation = directoryObservation {
            DirectoryContents.shared.removeObserver(observation.token, from: observation.url)
            directoryObservation = nil
        }
    }

    func setUpdatesPaused(_ paused: Bool) {
        guard updatesPaused != paused else { return }
        updatesPaused = paused
        guard isViewLoaded else { return }
        if paused {
            hideFilterField()
            removeDirectoryObservation()
            stopVirtualQuery()
        } else if case .directory(let url) = paneMode {
            startWatching(url: url)
        } else {
            refreshDirectory()
        }
    }

    private func stopWatching() {
        removeDirectoryObservation()
        pendingSelection = nil
        pendingExpansion = []
        directoryError = nil
        isLoadingDirectory = false
        chooseFolderButton.isHidden = true
        statusToastTimer?.invalidate()
        statusToastTimer = nil
    }

    private func reloadFilesFromDisk(selecting urls: [URL]? = nil, expanding ancestors: [URL] = []) {
        guard case .directory(let directory) = paneMode else {
            applyFilterAndSort()
            return
        }
        if let urls { pendingSelection = urls }
        if !ancestors.isEmpty { pendingExpansion = ancestors }
        guard !updatesPaused else { return }
        if renameEditor != nil {
            refreshAfterEditing = true
            return
        }
        DirectoryContents.shared.refresh(directory)
    }

    private func applyDirectorySnapshot(_ snapshot: DirectoryContents.Snapshot) {
        if renameEditor != nil {
            refreshAfterEditing = true
            return
        }
        isLoadingDirectory = false
        switch snapshot {
        case .success(let items):
            directoryError = nil
            allItems = items
        case .failure(let error):
            directoryError = error
            allItems = []
        }
        chooseFolderButton.isHidden = directoryError == nil
        let selection = pendingSelection
        let expansion = pendingExpansion
        pendingSelection = nil
        pendingExpansion = []
        applyFilterAndSort(selecting: selection, expanding: expansion)
    }

    private func applyFilterAndSort(preserveSelection: Bool = true, selecting selection: [URL]? = nil, expanding expansion: [URL] = []) {
        let sorted: [FileNode]
        if let sortedNodes {
            sorted = sortedNodes
        } else {
            let items = showHiddenFiles ? allItems : allItems.filter { !$0.isHidden }
            sorted = FileItem.sort(items, by: sortColumn, ascending: sortAscending).map(FileNode.init(item:))
            sortedNodes = sorted
        }
        let filter = filterText.lowercased()
        let visible = filter.isEmpty ? sorted : sorted.filter { $0.lowercaseName.contains(filter) }
        if preserveSelection, selection == nil, expansion.isEmpty,
           visible.elementsEqual(rootNodes, by: { $0 === $1 }) {
            updateStatusBar()
            return
        }
        let selected = selection ?? (preserveSelection ? selectedFileItems().map(\.url) : [])
        let expanded: [URL] = preserveSelection ? (0..<outlineView.numberOfRows).compactMap { row in
            guard let node = outlineView.item(atRow: row) as? FileNode,
                  outlineView.isItemExpanded(node) else { return nil }
            return node.item.url
        } : []
        rootNodes = visible
        outlineView.reloadData()
        for folder in expanded + expansion {
            if let node = (0..<outlineView.numberOfRows).lazy
                .compactMap({ self.outlineView.item(atRow: $0) as? FileNode })
                .first(where: { $0.item.url == folder }) {
                outlineView.expandItem(node)
            }
        }
        selectURLs(selected, scroll: selection != nil)
        updateStatusBar()
    }

    @objc private func chooseDirectory() {
        guard let window = view.window, window.attachedSheet == nil else { return }
        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.directoryURL = currentDirectory.deletingLastPathComponent()
        picker.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = picker.url else { return }
            self?.navigate(to: url)
            self?.focusTable()
        }
    }

    private func updateNavButtons() {
        backButton.isEnabled = !backHistory.isEmpty
        forwardButton.isEnabled = !forwardHistory.isEmpty
    }

    private func updateStatusBar() {
        let iconName = showHiddenFiles ? "eye" : "eye.slash"
        hiddenToggleButton.image = NSImage(systemSymbolName: iconName, accessibilityDescription: "隐藏文件")
        hiddenToggleButton.contentTintColor = showHiddenFiles ? .controlAccentColor : .secondaryLabelColor
        if let activity = transferActivities.first {
            statusLabel.stringValue = activity.message
            statusLabel.toolTip = activity.message
            statusLabel.textColor = .controlAccentColor
            return
        }
        if let directoryError {
            statusToastTimer?.invalidate()
            statusToastTimer = nil
            statusLabel.stringValue = L("无法读取此文件夹 · \(directoryError.localizedDescription)",
                                        "Can’t read this folder · \(directoryError.localizedDescription)")
            statusLabel.toolTip = directoryError.localizedDescription
            statusLabel.textColor = .systemRed
            return
        }
        statusLabel.toolTip = nil
        if isLoadingDirectory {
            statusLabel.stringValue = L("正在读取文件夹…", "Reading folder…")
            statusLabel.textColor = .secondaryLabelColor
            return
        }

        guard statusToastTimer == nil else { return }
        let selected = selectedFileItems()
        let total = rootNodes.count
        let freeSpace = FileOperations.availableDiskSpaceString(for: currentDirectory)

        if selected.isEmpty {
            statusLabel.stringValue = "\(total) 个项目，\(freeSpace)"
        } else {
            let selectedSize = selected.compactMap { $0.fileSize ?? FolderSizeCalculator.shared.cachedSize(for: $0.url) }.reduce(0, +)
            let sizePart = selectedSize > 0 ? " " + ByteCountFormatter.string(fromByteCount: selectedSize, countStyle: .file) : ""
            statusLabel.stringValue = "选择了 \(selected.count) 项\(sizePart) (共 \(total) 项)，\(freeSpace)"
        }
        statusLabel.textColor = .secondaryLabelColor

    }

    private func showStatusToast(_ message: String) {
        guard transferActivities.isEmpty else {
            updateStatusBar()
            return
        }
        statusToastTimer?.invalidate()
        statusLabel.stringValue = message
        statusLabel.toolTip = nil
        statusLabel.textColor = .controlAccentColor
        statusToastTimer = Timer.scheduledTimer(withTimeInterval: 2.2, repeats: false) { [weak self] _ in
            self?.statusToastTimer = nil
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
        guard filterField.isHidden else {
            cancelFilter()
            return
        }

        breadcrumbBar.isHidden = true
        filterField.isHidden = false
        view.window?.makeFirstResponder(filterField)
        filterClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            guard let self else { return event }
            if event.window === self.view.window,
               [self.filterField, self.filterToggleButton].contains(where: {
                   $0.bounds.contains($0.convert(event.locationInWindow, from: nil))
               }) {
                return event
            }
            self.hideFilterField()
            return event
        }
    }

    @objc private func filterWindowDidResignKey(_ notification: Notification) {
        if notification.object as? NSWindow === view.window { hideFilterField() }
    }

    private func hideFilterField() {
        guard !filterField.isHidden else { return }
        if let filterClickMonitor {
            NSEvent.removeMonitor(filterClickMonitor)
            self.filterClickMonitor = nil
        }
        if let editor = filterField.currentEditor(), view.window?.firstResponder === editor {
            focusTable()
        }
        filterField.isHidden = true
        breadcrumbBar.isHidden = false
        updateFilterButton()
    }

    private func clearFilterField() {
        filterText = ""
        filterField.stringValue = ""
        hideFilterField()
        updateFilterButton()
    }

    private func cancelFilter() {
        let hadFilter = !filterText.isEmpty
        clearFilterField()
        if hadFilter { applyFilterAndSort() }
    }

    private func updateFilterButton() {
        filterToggleButton.contentTintColor = filterText.isEmpty ? .secondaryLabelColor : .controlAccentColor
        filterToggleButton.toolTip = filterText.isEmpty
            ? L("筛选当前工作区 (⌘F)", "Filter Current Workspace (⌘F)")
            : L("已筛选：\(filterText)", "Filtered by: \(filterText)")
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
        guard renameEditor == nil, !updatesPaused else { return }
        let visible = outlineView.rows(in: outlineView.visibleRect)
        guard visible.location != NSNotFound, visible.length > 0 else { return }
        outlineView.reloadData(
            forRowIndexes: IndexSet(integersIn: visible.location..<(visible.location + visible.length)),
            columnIndexes: IndexSet(integersIn: 0..<outlineView.numberOfColumns)
        )
    }

    // MARK: - Keyboard Shortcuts

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])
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
        FileActions.open(items, navigate: navigate(to:))
    }

    func openItem(_ item: FileItem, withApplication appURL: URL) {
        let config = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.open([item.url], withApplicationAt: appURL, configuration: config, completionHandler: nil)
    }

    func quickLookItems(_ items: [FileItem]) {
        FilePreviewController.shared.toggle(items.map(\.url), relativeTo: view.window)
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
        if let message = FileActions.copyPaths(urls, namesOnly: namesOnly) { showStatusToast(message) }
    }

    func pasteIntoDirectory(_ directory: URL) {
        guard let request = FileOperations.pasteRequest(into: directory, clipboard: .shared) else { return }
        startTransfer(request, errorTitle: L("粘贴失败", "Paste Failed"))
    }

    @discardableResult
    func startTransfer(_ request: FileTransferRequest, errorTitle: String? = nil) -> Bool {
        let id = UUID()
        let count = request.urls.count
        let copy = request.copy
        let destination = request.destination
        let started = FileOperations.runTransfer(request, onProgress: { [weak self] processed in
            guard let self, let index = self.transferActivities.firstIndex(where: { $0.id == id }) else { return }
            self.transferActivities[index].message = copy
                ? L("正在复制 \(processed)/\(count) 项…", "Copying \(processed)/\(count) items…")
                : L("正在移动 \(processed)/\(count) 项…", "Moving \(processed)/\(count) items…")
            self.updateStatusBar()
        }, completion: { result in
            self.transferActivities.removeAll { $0.id == id }
            self.updateStatusBar()
            switch result {
            case .success(let urls):
                self.refreshAfterTransfer(urls, in: destination)
                if !urls.isEmpty {
                    self.showStatusToast(copy
                        ? L("已复制 \(urls.count) 项", "Copied \(urls.count) item(s)")
                        : L("已移动 \(urls.count) 项", "Moved \(urls.count) item(s)"))
                }
            case .failure(let error):
                self.refreshAfterTransfer((error as? FileTransferFailure)?.completedURLs ?? [], in: destination)
                let title = errorTitle ?? (copy ? L("复制失败", "Copy Failed") : L("移动失败", "Move Failed"))
                self.showErrorAlert(title: title, error: error)
            }
        })
        if started {
            statusToastTimer?.invalidate()
            statusToastTimer = nil
            transferActivities.append((id, copy ? L("等待复制…", "Copy queued…") : L("等待移动…", "Move queued…")))
            updateStatusBar()
        }
        return started
    }

    private func refreshAfterTransfer(_ urls: [URL], in directory: URL) {
        guard !urls.isEmpty else { return }
        let path = directory.standardizedFileURL.path
        let currentPath = currentDirectory.path
        if path == currentPath {
            reloadFilesFromDisk(selecting: urls)
        } else if path.hasPrefix(currentPath.hasSuffix("/") ? currentPath : currentPath + "/") {
            reloadFilesFromDisk()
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

        while alert.runModal() == .alertFirstButtonReturn {
            do {
                let created = try FileOperations.createItem(template: template, in: directory, customName: input.stringValue)
                if directory.standardizedFileURL == currentDirectory {
                    reloadFilesFromDisk(selecting: [created])
                }
                return
            } catch {
                alert.informativeText = error.localizedDescription
            }
        }
    }

    func renameItem(_ item: FileItem) {
        guard renameEditor == nil,
              let row = (0..<outlineView.numberOfRows).first(where: {
                  (outlineView.item(atRow: $0) as? FileNode)?.item.url == item.url
              }),
              let nameColumn = outlineView.outlineTableColumn else { return }

        outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        outlineView.scrollRowToVisible(row)
        let column = outlineView.column(withIdentifier: nameColumn.identifier)
        guard column >= 0,
              let cell = outlineView.view(atColumn: column, row: row, makeIfNecessary: true) as? NSTableCellView,
              let field = cell.textField else { return }

        let filename = item.url.lastPathComponent
        var ancestors: [URL] = []
        var current = outlineView.item(atRow: row)
        while let node = current, let parent = outlineView.parent(forItem: node) as? FileNode {
            ancestors.insert(parent.item.url, at: 0)
            current = parent
        }
        renameEditor = (item, field, ancestors)
        field.stringValue = filename
        field.delegate = self
        field.isEditable = true
        field.isSelectable = true
        field.isBordered = true
        field.drawsBackground = true
        field.backgroundColor = .textBackgroundColor
        field.selectText(nil)
        if let editor = field.currentEditor() as? NSTextView {
            let stem = item.isDirectory ? filename : (filename as NSString).deletingPathExtension
            editor.setSelectedRange(NSRange(location: 0, length: (stem as NSString).length))
        }
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField, renameEditor?.field === field else { return }
        let movement = notification.userInfo?[NSText.movementUserInfoKey] as? Int
        finishRename(commit: movement == NSTextMovement.return.rawValue, focusList: false)
    }

    private func finishRename(commit: Bool, focusList: Bool) {
        guard let state = renameEditor else { return }
        let field = state.field
        let proposed = field.currentEditor()?.string ?? field.stringValue
        let refresh = refreshAfterEditing
        renameEditor = nil
        refreshAfterEditing = false
        field.delegate = nil
        if focusList { focusTable() }
        field.isEditable = false
        field.isSelectable = false
        field.isBordered = false
        field.drawsBackground = false
        field.stringValue = state.item.name
        guard commit, proposed != state.item.url.lastPathComponent else {
            if refresh { reloadFilesFromDisk() }
            return
        }
        do {
            let renamed = try FileOperations.rename(url: state.item.url, to: proposed)
            if case .directory = paneMode {
                reloadFilesFromDisk(selecting: [renamed], expanding: state.ancestors)
            } else {
                refreshDirectory()
            }
        } catch {
            if refresh { reloadFilesFromDisk() }
            showErrorAlert(title: L("重命名失败", "Couldn’t Rename"), error: error)
        }
    }

    func compressItems(_ items: [FileItem], immediately: Bool) {
        presentArchiveSheet(for: .compress, items: items, immediately: immediately)
    }

    func extractItems(_ items: [FileItem]) {
        presentArchiveSheet(for: .extract, items: items)
    }

    private func presentArchiveSheet(for action: ArchiveAction, items: [FileItem], immediately: Bool = false) {
        guard let first = items.first, let window = view.window,
              window.attachedSheet == nil, archiveSheet == nil else { return }
        let sourceParent = first.url.deletingLastPathComponent()
        let sameParent = items.allSatisfy { $0.url.deletingLastPathComponent() == sourceParent }
        let directory = sameParent && paneMode != .directory(currentDirectory) ? sourceParent : currentDirectory
        let sheet = ArchiveOperationSheet(action: action, items: items, directory: directory)
        archiveSheet = sheet
        sheet.begin(in: window, immediately: immediately) { [weak self] request, urls in
            guard let self, let first = urls.first else { return }
            let flags = request.settings.flags
            if flags.includes(.trashSource) {
                self.moveToTrashItems(items)
            }
            if request.action == .extract && flags.includes(.openResult) {
                self.navigate(to: urls.count == 1 ? first : request.directory)
                if urls.count > 1 { self.reloadFilesFromDisk(selecting: urls) }
                self.focusTable()
            } else if request.action == .compress, flags.includes(.selectResult),
                      self.paneMode == .directory(request.directory.standardizedFileURL) {
                self.reloadFilesFromDisk(selecting: urls)
            }
            let name = urls.count == 1 ? first.lastPathComponent : L("\(urls.count) 个结果", "\(urls.count) results")
            self.showStatusToast(request.action == .compress ? L("已创建 \(name)", "Created \(name)")
                                                            : L("已解压到 \(name)", "Extracted to \(name)"))
        } didClose: { [weak self] in
            self?.archiveSheet = nil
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
            reloadFilesFromDisk()
            showStatusToast("已更新访达标签「\(tagName)」")
        } catch {
            showErrorAlert(title: "更新标签失败", error: error)
        }
    }

    func showProperties(for urls: [URL]) {
        PropertiesPanel.show(for: urls, relativeTo: view.window)
    }

    func shareItems(_ items: [FileItem]) {
        guard !items.isEmpty else { return }
        let picker = NSSharingServicePicker(items: items.map(\.url))
        sharingPicker = picker
        DispatchQueue.main.async { [weak self] in
            guard let self, self.outlineView.window != nil else { return }
            let list = self.outlineView
            let row = list.selectedRow
            let visible = list.visibleRect
            let y = row < 0 ? visible.midY : list.rect(ofRow: row).midY
            let anchor = NSRect(x: visible.minX + min(160, visible.width / 2), y: y, width: 1, height: 1)
            picker.show(relativeTo: anchor, of: list, preferredEdge: .maxY)
        }
    }

    func editFinderTags(on items: [FileItem]) {
        guard let window = view.window, window.attachedSheet == nil else { return }
        FinderTagEditor.present(for: items.map(\.url), in: window) { [weak self] error in
            if let error { self?.showErrorAlert(title: L("更新标签失败", "Couldn’t Update Tags"), error: error) }
        }
    }

    func refreshDirectory() {
        guard !updatesPaused else { return }
        switch paneMode {
        case .directory:
            reloadFilesFromDisk()
        case .recents:
            showRecents()
        case .tag(let name):
            let tag = FinderTagStore.allTags().first(where: { $0.name == name }) ?? FinderTag(name: name, colorIndex: 0)
            showFinderTag(tag)
        }
    }

    func setSort(column: FileSortColumn, ascending: Bool) {
        if sortColumn != column || sortAscending != ascending { sortedNodes = nil }
        sortColumn = column
        sortAscending = ascending
        let desired = NSSortDescriptor(key: column.rawValue, ascending: ascending)
        if outlineView.sortDescriptors.first != desired {
            outlineView.sortDescriptors = [desired]
            return
        }
        applyFilterAndSort()
    }

    func toggleHiddenFiles() {
        showHiddenFiles.toggle()
        reloadFilesFromDisk()
    }

    func setShowHiddenFiles(_ show: Bool) {
        guard showHiddenFiles != show else { return }
        showHiddenFiles = show
        reloadFilesFromDisk()
    }

    private func selectURLs(_ urls: [URL], scroll: Bool) {
        guard !urls.isEmpty else { return }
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
            if scroll, let first = indices.first {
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
        guard obj.object as? NSSearchField === filterField else { return }
        filterText = filterField.stringValue
        updateFilterButton()
        applyFilterAndSort()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if renameEditor?.field === control {
            switch commandSelector {
            case #selector(NSResponder.cancelOperation(_:)):
                finishRename(commit: false, focusList: true)
            case #selector(NSResponder.insertNewline(_:)):
                finishRename(commit: true, focusList: true)
            default:
                return false
            }
            return true
        }

        guard control === filterField else { return false }
        switch commandSelector {
        case #selector(NSResponder.cancelOperation(_:)):
            cancelFilter()
        case #selector(NSResponder.insertNewline(_:)):
            hideFilterField()
        default:
            return false
        }
        return true
    }

    // MARK: - NSOutlineViewDataSource

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = item as? FileNode else {
            return rootNodes.count
        }
        if node.children == nil && node.item.isNavigableFolder {
            do {
                let items = try DirectoryReader.items(at: node.item.url).filter { showHiddenFiles || !$0.isHidden }
                let children = FileItem.sort(items, by: sortColumn, ascending: sortAscending, foldersFirst: true)
                node.children = children.map { FileNode(item: $0) }
            } catch {
                node.children = []
                node.childrenError = error
            }
        }
        return node.children?.count ?? 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let node = item as? FileNode else {
            guard index >= 0 && index < rootNodes.count else { return NSNull() }
            return rootNodes[index]
        }
        guard let children = node.children, index >= 0 && index < children.count else { return NSNull() }
        return children[index]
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

    // Drag & Drop Source (Full Cross-App Compatibility: SSH clients, Terminals, Browsers, Finder)
    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard let node = item as? FileNode else { return nil }
        return node.item.url.standardizedFileURL as NSURL
    }

    func outlineView(_ outlineView: NSOutlineView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forItems draggedItems: [Any]) {
        let paths = draggedItems.compactMap { ($0 as? FileNode)?.item.url.standardizedFileURL.path }
        guard !paths.isEmpty else { return }
        let legacyFilenamesType = NSPasteboard.PasteboardType("NSFilenamesPboardType")
        session.draggingPasteboard.addTypes([legacyFilenamesType, .string], owner: nil)
        session.draggingPasteboard.setPropertyList(paths, forType: legacyFilenamesType)
        session.draggingPasteboard.setString(paths.joined(separator: "\n"), forType: .string)
    }

    // Drag & Drop Destination
    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        if let node = item as? FileNode, node.item.isNavigableFolder {
            outlineView.setDropItem(node, dropChildIndex: NSOutlineViewDropOnItemIndex)
        } else {
            outlineView.setDropItem(nil, dropChildIndex: NSOutlineViewDropOnItemIndex)
        }
        return fileDropOperation(info)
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

        let operation = fileDropOperation(info)
        guard !operation.isEmpty else { return false }
        return startTransfer(FileTransferRequest(urls: urls, destination: destination, copy: operation == .copy))
    }

    // MARK: - NSOutlineViewDelegate

    func outlineViewSelectionDidChange(_ notification: Notification) {
        updateStatusBar()
    }

    func outlineViewItemDidExpand(_ notification: Notification) {
        if let node = notification.userInfo?["NSObject"] as? FileNode, let error = node.childrenError {
            showStatusToast(error.localizedDescription)
        }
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
                tagStack.spacing = -3
                tagStack.translatesAutoresizingMaskIntoConstraints = false
                v.addSubview(iv)
                v.addSubview(tf)
                v.addSubview(tagStack)
                v.imageView = iv
                v.textField = tf
                NSLayoutConstraint.activate([
                    iv.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 6),
                    iv.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                    iv.widthAnchor.constraint(equalToConstant: 16),
                    iv.heightAnchor.constraint(equalToConstant: 16),
                    tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 6),
                    tf.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                    tagStack.leadingAnchor.constraint(greaterThanOrEqualTo: tf.trailingAnchor, constant: 6),
                    tagStack.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -8),
                    tagStack.centerYAnchor.constraint(equalTo: v.centerYAnchor)
                ])
                tf.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                tagStack.setContentHuggingPriority(.required, for: .horizontal)
                return v
            }()
            if fileItem.isNavigableFolder, let primaryTagColor = FinderTagStore.primaryColor(for: fileItem.tagNames) {
                cell.imageView?.image = FinderTagStore.tintedFolderIcon(color: primaryTagColor)
            } else {
                cell.imageView?.image = fileItem.icon
            }
            cell.textField?.font = AppSettings.shared.listFont()
            cell.textField?.stringValue = fileItem.name
            cell.alphaValue = alpha

            if let tagStack = cell.subviews.first(where: { $0.identifier?.rawValue == "TagDotStack" }) as? NSStackView {
                tagStack.arrangedSubviews.forEach {
                    tagStack.removeArrangedSubview($0)
                    $0.removeFromSuperview()
                }
                let isDark = outlineView.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let ringColor = isDark
                    ? NSColor.black.withAlphaComponent(0.45)
                    : NSColor.white.withAlphaComponent(0.85)
                for tagName in fileItem.tagNames.prefix(3) {
                    if let color = FinderTagStore.color(forTagName: tagName) {
                        let dot = NSView()
                        dot.wantsLayer = true
                        dot.layer?.backgroundColor = color.cgColor
                        dot.layer?.cornerRadius = 5.5
                        dot.layer?.borderWidth = 1.0
                        dot.layer?.borderColor = ringColor.cgColor
                        dot.translatesAutoresizingMaskIntoConstraints = false
                        dot.widthAnchor.constraint(equalToConstant: 11).isActive = true
                        dot.heightAnchor.constraint(equalToConstant: 11).isActive = true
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
                let shouldCalculateDirectorySize = (fileItem.isNavigableFolder && AppSettings.shared.calculateFolderSizes)
                    || (fileItem.isDirectory && fileItem.isPackage)
                if shouldCalculateDirectorySize {
                    if let cached = FolderSizeCalculator.shared.cachedSize(for: fileItem.url) {
                        cell.textField?.stringValue = FileItem.formattedSize(cached)
                    } else {
                        cell.textField?.stringValue = L("计算中…", "Calculating…")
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
}

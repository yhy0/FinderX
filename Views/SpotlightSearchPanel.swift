import AppKit
import Foundation

struct SearchScopeOption {
    let title: String
    let subtitle: String
    let scopeURL: URL? // nil = global Spotlight search
}

private final class SpotlightResultsTableView: NSTableView {
    var tagColorForRow: ((Int) -> NSColor?)?

    override func drawBackground(inClipRect clipRect: NSRect) {
        super.drawBackground(inClipRect: clipRect)
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let isLiquidGlass = AppSettings.shared.backgroundMaterial == .liquidGlass
        let zebraColor: NSColor = isDark
            ? NSColor.white.withAlphaComponent(isLiquidGlass ? 0.052 : 0.042)
            : NSColor.black.withAlphaComponent(isLiquidGlass ? 0.038 : 0.046)
        let visibleRows = rows(in: clipRect)
        guard visibleRows.location != NSNotFound else { return }
        for row in visibleRows.location..<NSMaxRange(visibleRows) {
            if selectedRowIndexes.contains(row) { continue }
            let pillRect = rect(ofRow: row).insetBy(dx: 8, dy: 1)
            guard pillRect.intersects(clipRect), pillRect.width > 0, pillRect.height > 0 else { continue }
            if let tagColor = tagColorForRow?(row) {
                tagColor.withAlphaComponent(isDark ? 0.14 : 0.10).setFill()
                NSBezierPath(roundedRect: pillRect, xRadius: 6, yRadius: 6).fill()
            } else if !row.isMultiple(of: 2) {
                zebraColor.setFill()
                NSBezierPath(roundedRect: pillRect, xRadius: 6, yRadius: 6).fill()
            }
        }
    }
}

final class SpotlightSearchPanel: NSPanel,
                                  NSSearchFieldDelegate,
                                  NSTableViewDataSource,
                                  NSTableViewDelegate,
                                  NSMenuDelegate {

    var onNavigateToURL: ((URL, Bool) -> Void)? // (url, isDirectory)

    private var scopes: [SearchScopeOption] = []
    private var selectedScopeIndex: Int = 0
    private var metadataQuery: NSMetadataQuery?
    private var results: [FileItem] = []
    private var isGatheringResults = false
    private var debounceTimer: Timer?
    private var outsideClickMonitor: Any?

    private let backdrop = GlassSurfaceView()
    private let searchField = NSSearchField()
    private let scopePopup = NSPopUpButton()
    private let nameCheck = NSButton(checkboxWithTitle: "名称", target: nil, action: nil)
    private let contentCheck = NSButton(checkboxWithTitle: "内容", target: nil, action: nil)
    private let kindLabel = NSTextField(labelWithString: "种类：")
    private let kindPopup = NSPopUpButton()
    private let statusLabel = NSTextField(labelWithString: "")
    private let emptyLabel = NSTextField(labelWithString: "")
    private let scrollView = NSScrollView()
    private let tableView = SpotlightResultsTableView()

    private enum KindFilter: Int, CaseIterable {
        case all = 0
        case folder
        case document
        case image
        case code
        case archive
        case application

        var title: String {
            switch self {
            case .all: return L("全部", "All")
            case .folder: return L("文件夹", "Folders")
            case .document: return L("文稿 / PDF", "Documents / PDFs")
            case .image: return L("图片", "Images")
            case .code: return L("代码 / 纯文本", "Code / Plain Text")
            case .archive: return L("压缩包", "Archives")
            case .application: return L("应用程序", "Applications")
            }
        }

        var predicateFormat: String? {
            switch self {
            case .all: return nil
            case .folder: return "kMDItemContentTypeTree == 'public.folder'"
            case .document: return "(kMDItemContentTypeTree == 'com.adobe.pdf' || kMDItemContentTypeTree == 'public.composite-content' || kMDItemContentTypeTree == 'org.openxmlformats.wordprocessingml.document')"
            case .image: return "kMDItemContentTypeTree == 'public.image'"
            case .code: return "(kMDItemContentTypeTree == 'public.source-code' || kMDItemContentTypeTree == 'public.plain-text')"
            case .archive: return "kMDItemContentTypeTree == 'public.archive'"
            case .application: return "kMDItemContentTypeTree == 'com.apple.application'"
            }
        }
    }

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 460),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isFloatingPanel = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        minSize = NSSize(width: 580, height: 310)

        setupUI()
        NotificationCenter.default.addObserver(
            self, selector: #selector(applicationDidResignActive), name: NSApplication.didResignActiveNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleAppSettingsDidChange), name: .appSettingsDidChange, object: nil
        )
    }

    deinit {
        stopQuery()
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        NotificationCenter.default.removeObserver(self)
    }

    func present(relativeTo parentWindow: NSWindow?, scopes: [SearchScopeOption], defaultScopeIndex: Int = 0) {
        self.scopes = scopes
        self.selectedScopeIndex = min(defaultScopeIndex, max(0, scopes.count - 1))

        updatePresentationStyle()
        scopePopup.removeAllItems()
        for scope in scopes {
            scopePopup.addItem(withTitle: scope.title)
        }
        if !scopes.isEmpty { scopePopup.selectItem(at: selectedScopeIndex) }

        if let parent = parentWindow {
            let visibleFrame = parent.screen?.visibleFrame ?? parent.frame
            let x = min(max(parent.frame.midX - frame.width / 2, visibleFrame.minX), visibleFrame.maxX - frame.width)
            let top = min(parent.frame.maxY - 56, visibleFrame.maxY)
            setFrameOrigin(NSPoint(x: x, y: max(top - frame.height, visibleFrame.minY)))
        } else {
            center()
        }

        makeKeyAndOrderFront(nil)
        makeFirstResponder(searchField)
        searchField.selectText(nil)
        monitorOutsideClicks()
        runSearch()
    }

    private func monitorOutsideClicks() {
        guard outsideClickMonitor == nil else { return }
        outsideClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            if let self, let window = event.window, window !== self,
               !FilePreviewController.shared.isPreviewWindow(window, openedFrom: self) {
                self.orderOut(nil)
            }
            return event
        }
    }

    private func endPresentation() {
        stopQuery()
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
            self.outsideClickMonitor = nil
        }
    }

    override func orderOut(_ sender: Any?) {
        endPresentation()
        super.orderOut(sender)
    }

    override func close() {
        endPresentation()
        super.close()
    }

    override func resignKey() {
        super.resignKey()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isVisible, !self.isKeyWindow,
                  !FilePreviewController.shared.isPreviewWindow(NSApp.keyWindow, openedFrom: self) else { return }
            self.orderOut(nil)
        }
    }

    @objc private func applicationDidResignActive() {
        if isVisible { orderOut(nil) }
    }

    override func cancelOperation(_ sender: Any?) {
        orderOut(nil)
    }

    // MARK: - UI

    private func setupUI() {
        contentView = backdrop
        searchField.delegate = self
        searchField.controlSize = .large
        searchField.font = .systemFont(ofSize: 16)

        scopePopup.target = self
        scopePopup.action = #selector(filterOptionsChanged)
        scopePopup.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        for checkbox in [nameCheck, contentCheck] {
            checkbox.controlSize = .small
            checkbox.state = .on
            checkbox.target = self
            checkbox.action = #selector(filterOptionsChanged)
        }

        kindLabel.font = .systemFont(ofSize: 12)
        kindLabel.textColor = .secondaryLabelColor

        kindPopup.controlSize = .small
        for kind in KindFilter.allCases {
            kindPopup.addItem(withTitle: kind.title)
        }
        kindPopup.target = self
        kindPopup.action = #selector(filterOptionsChanged)

        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.alignment = .right
        statusLabel.lineBreakMode = .byTruncatingMiddle
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        emptyLabel.font = .systemFont(ofSize: 13)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center

        let topDivider = NSBox()
        topDivider.boxType = .separator

        // Results Table
        let cols: [(String, CGFloat, CGFloat)] = [
            ("name", 500, 260),
            ("size", 95, 70),
            ("date", 150, 110)
        ]
        for (id, width, minW) in cols {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            col.width = width
            col.minWidth = minW
            col.resizingMask = id == "name" ? [.autoresizingMask, .userResizingMask] : .userResizingMask
            tableView.addTableColumn(col)
        }

        tableView.style = .plain
        tableView.backgroundColor = .clear
        tableView.cornerView = NSView()
        tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        tableView.intercellSpacing = NSSize(width: 6, height: 2)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(handleDoubleClick)
        tableView.allowsMultipleSelection = true
        tableView.tagColorForRow = { [weak self] row in
            guard let self, row >= 0, row < self.results.count else { return nil }
            return FinderTagStore.primaryColor(for: self.results[row].tagNames)
        }

        let ctxMenu = NSMenu()
        ctxMenu.delegate = self
        tableView.menu = ctxMenu

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        let filters = NSStackView(views: [nameCheck, contentCheck, kindLabel, kindPopup])
        filters.alignment = .centerY
        filters.spacing = 8
        filters.setCustomSpacing(16, after: contentCheck)
        for view in [searchField, scopePopup, filters, statusLabel, topDivider, scrollView, emptyLabel] {
            view.translatesAutoresizingMaskIntoConstraints = false
            backdrop.addSubview(view)
        }
        let titlebarGuide = contentLayoutGuide as? NSLayoutGuide

        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: titlebarGuide?.topAnchor ?? backdrop.safeAreaLayoutGuide.topAnchor, constant: 12),
            searchField.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor, constant: 20),
            searchField.trailingAnchor.constraint(equalTo: scopePopup.leadingAnchor, constant: -10),

            scopePopup.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            scopePopup.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor, constant: -20),
            scopePopup.widthAnchor.constraint(lessThanOrEqualToConstant: 220),

            filters.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 10),
            filters.leadingAnchor.constraint(equalTo: searchField.leadingAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: filters.centerYAnchor),
            statusLabel.leadingAnchor.constraint(greaterThanOrEqualTo: filters.trailingAnchor, constant: 12),
            statusLabel.trailingAnchor.constraint(equalTo: scopePopup.trailingAnchor),

            topDivider.topAnchor.constraint(equalTo: filters.bottomAnchor, constant: 10),
            topDivider.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor),
            topDivider.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor),
            topDivider.heightAnchor.constraint(equalToConstant: 1),

            scrollView.topAnchor.constraint(equalTo: topDivider.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor)
        ])
    }

    @objc private func handleAppSettingsDidChange() {
        updatePresentationStyle()
        tableView.reloadData()
        updateScopeSubtitle()
    }

    private func updatePresentationStyle() {
        backdrop.applyCurrentSettings()
        title = L("聚焦搜索", "Spotlight Search")
        searchField.placeholderString = title
        searchField.setAccessibilityLabel(title)
        scopePopup.setAccessibilityLabel(L("搜索范围", "Search Scope"))
        nameCheck.title = L("名称", "Name")
        contentCheck.title = L("内容", "Contents")
        kindLabel.stringValue = L("种类", "Kind")
        kindPopup.setAccessibilityLabel(kindLabel.stringValue)
        for kind in KindFilter.allCases {
            kindPopup.item(at: kind.rawValue)?.title = kind.title
        }
        tableView.rowHeight = AppSettings.shared.listRowHeight
        for (column, label) in zip(tableView.tableColumns, [L("名称", "Name"), L("大小", "Size"), L("修改日期", "Modified")]) {
            column.title = label
        }
    }

    // MARK: - Spotlight NSMetadataQuery

    private func updateScopeSubtitle() {
        let subtitle = scopes.indices.contains(selectedScopeIndex) ? scopes[selectedScopeIndex].subtitle : ""
        if results.isEmpty {
            statusLabel.stringValue = subtitle
        } else {
            let count = isGatheringResults
                ? L("正在搜索…（已找到 \(results.count) 项）", "Searching… (\(results.count) found)")
                : L("找到 \(results.count) 项", "\(results.count) found")
            statusLabel.stringValue = subtitle.isEmpty ? count : "\(count) · \(subtitle)"
        }
    }

    private func showResults(_ items: [FileItem], emptyMessage: String) {
        results = items
        emptyLabel.stringValue = emptyMessage
        emptyLabel.isHidden = !items.isEmpty
        tableView.reloadData()
        updateScopeSubtitle()
    }

    @objc private func filterOptionsChanged() {
        selectedScopeIndex = max(0, scopePopup.indexOfSelectedItem)
        runSearch()
    }

    func controlTextDidChange(_ obj: Notification) {
        debounceTimer?.invalidate()
        debounceTimer = Timer.scheduledTimer(withTimeInterval: 0.18, repeats: false) { [weak self] _ in
            self?.runSearch()
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            if !results.isEmpty {
                let row = tableView.selectedRow >= 0 ? tableView.selectedRow : 0
                openResult(at: row)
            } else {
                runSearch()
            }
            return true
        } else if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            cancelOperation(nil)
            return true
        } else if commandSelector == #selector(NSResponder.moveDown(_:)) {
            if !results.isEmpty {
                makeFirstResponder(tableView)
                tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            }
            return true
        }
        return false
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            cancelOperation(nil)
            return
        }
        if event.keyCode == 49 { // Space -> QuickLook
            let items = selectedResults()
            if !items.isEmpty {
                quickLook(items)
                return
            }
        }
        if event.keyCode == 36 || event.keyCode == 76 { // Return
            if tableView.selectedRow >= 0 {
                openResult(at: tableView.selectedRow)
                return
            }
        }
        super.keyDown(with: event)
    }

    private func stopQuery() {
        debounceTimer?.invalidate()
        debounceTimer = nil
        isGatheringResults = false
        if let q = metadataQuery {
            NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryGatheringProgress, object: q)
            NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidFinishGathering, object: q)
            NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidUpdate, object: q)
            q.stop()
            metadataQuery = nil
        }
    }

    static func textPredicate(keyword: String, searchName: Bool, searchContents: Bool) -> NSPredicate? {
        var predicates: [NSPredicate] = []
        if searchName {
            predicates.append(NSPredicate(format: "kMDItemFSName CONTAINS[cd] %@", keyword))
        }
        if searchContents {
            predicates.append(NSPredicate(format: "kMDItemTextContent CONTAINS[cd] %@", keyword))
        }
        // NSMetadataQuery rejects a compound OR with only one condition.
        return predicates.count > 1 ? NSCompoundPredicate(orPredicateWithSubpredicates: predicates) : predicates.first
    }

    private func runSearch() {
        stopQuery()
        let keyword = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else {
            showResults([], emptyMessage: L("输入关键词搜索文件", "Enter a keyword to search for files"))
            return
        }

        guard let textPredicate = Self.textPredicate(
            keyword: keyword, searchName: nameCheck.state == .on, searchContents: contentCheck.state == .on
        ) else {
            showResults([], emptyMessage: L("请至少勾选「名称」或「内容」", "Select Name or Contents to search"))
            return
        }

        let query = NSMetadataQuery()

        let kindFilter = KindFilter(rawValue: kindPopup.indexOfSelectedItem) ?? .all
        if let kindFmt = kindFilter.predicateFormat {
            let kindPred = NSPredicate(format: kindFmt)
            query.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [textPredicate, kindPred])
        } else {
            query.predicate = textPredicate
        }

        if selectedScopeIndex >= 0 && selectedScopeIndex < scopes.count,
           let scopeURL = scopes[selectedScopeIndex].scopeURL {
            query.searchScopes = [scopeURL]
        } else {
            query.searchScopes = [NSMetadataQueryLocalComputerScope]
        }

        query.sortDescriptors = [
            NSSortDescriptor(key: NSMetadataItemFSContentChangeDateKey, ascending: false)
        ]

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(queryDidGatherProgress(_:)),
            name: .NSMetadataQueryGatheringProgress,
            object: query
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(queryDidFinish(_:)),
            name: .NSMetadataQueryDidFinishGathering,
            object: query
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(queryDidFinish(_:)),
            name: .NSMetadataQueryDidUpdate,
            object: query
        )

        self.metadataQuery = query
        self.isGatheringResults = true
        showResults([], emptyMessage: L("正在搜索…", "Searching…"))
        if !query.start() {
            stopQuery()
            showResults([], emptyMessage: L("无法启动聚焦搜索", "Couldn’t start Spotlight Search"))
        }
    }

    @objc private func queryDidGatherProgress(_ note: Notification) {
        guard let query = note.object as? NSMetadataQuery, query === metadataQuery else { return }
        collectResults(from: query, emptyMessage: L("正在搜索…", "Searching…"))
    }

    @objc private func queryDidFinish(_ note: Notification) {
        guard let query = note.object as? NSMetadataQuery, query === metadataQuery else { return }
        isGatheringResults = false
        collectResults(from: query, emptyMessage: L("未找到匹配的文件", "No matching files"))
    }

    private func collectResults(from query: NSMetadataQuery, emptyMessage: String) {
        query.disableUpdates()
        defer { query.enableUpdates() }

        var items: [FileItem] = []
        let limit = min(query.resultCount, 200)
        items.reserveCapacity(limit)

        for i in 0..<limit {
            guard let mdItem = query.result(at: i) as? NSMetadataItem,
                  let path = mdItem.value(forAttribute: NSMetadataItemPathKey) as? String else {
                continue
            }
            let url = URL(fileURLWithPath: path)
            if let fileItem = FileItem(url: url) {
                items.append(fileItem)
            }
        }

        showResults(items, emptyMessage: emptyMessage)
    }

    private func selectedResults() -> [FileItem] {
        tableView.selectedRowIndexes.compactMap { row in
            guard row >= 0 && row < results.count else { return nil }
            return results[row]
        }
    }

    @objc private func handleDoubleClick() {
        let row = tableView.clickedRow
        guard row >= 0 && row < results.count else { return }
        openResult(at: row)
    }

    private func openResult(at row: Int) {
        guard row >= 0 && row < results.count else { return }
        let item = results[row]
        orderOut(nil)
        onNavigateToURL?(item.url, item.isNavigableFolder)
    }

    private func quickLook(_ items: [FileItem]) {
        FilePreviewController.shared.toggle(items.map(\.url), relativeTo: self)
    }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        results.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0 && row < results.count, let colID = tableColumn?.identifier.rawValue else { return nil }
        let item = results[row]

        if colID == "name" {
            let id = NSUserInterfaceItemIdentifier("SearchNameCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                let v = NSTableCellView()
                v.identifier = id
                let iv = NSImageView()
                iv.translatesAutoresizingMaskIntoConstraints = false
                let tf = NSTextField(labelWithString: "")
                tf.lineBreakMode = .byTruncatingMiddle
                tf.translatesAutoresizingMaskIntoConstraints = false
                let pathLabel = NSTextField(labelWithString: "")
                pathLabel.tag = 99
                pathLabel.textColor = .secondaryLabelColor
                pathLabel.lineBreakMode = .byTruncatingMiddle
                pathLabel.translatesAutoresizingMaskIntoConstraints = false
                v.addSubview(iv)
                v.addSubview(tf)
                v.addSubview(pathLabel)
                v.imageView = iv
                v.textField = tf
                NSLayoutConstraint.activate([
                    iv.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 6),
                    iv.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                    iv.widthAnchor.constraint(equalToConstant: 18),
                    iv.heightAnchor.constraint(equalToConstant: 18),
                    tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 8),
                    tf.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                    pathLabel.leadingAnchor.constraint(equalTo: tf.trailingAnchor, constant: 8),
                    pathLabel.trailingAnchor.constraint(lessThanOrEqualTo: v.trailingAnchor, constant: -6),
                    pathLabel.centerYAnchor.constraint(equalTo: v.centerYAnchor)
                ])
                tf.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
                pathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                return v
            }()
            if item.isNavigableFolder, let primaryTagColor = FinderTagStore.primaryColor(for: item.tagNames) {
                cell.imageView?.image = FinderTagStore.tintedFolderIcon(color: primaryTagColor, size: 18)
            } else {
                cell.imageView?.image = item.icon
            }
            cell.textField?.font = AppSettings.shared.listFont()
            cell.textField?.stringValue = item.name
            if let pathLabel = cell.viewWithTag(99) as? NSTextField {
                pathLabel.font = AppSettings.shared.listFont(sizeDelta: -2)
                let homePath = FileManager.default.homeDirectoryForCurrentUser.path
                let dirPath = item.url.deletingLastPathComponent().path
                pathLabel.stringValue = dirPath.hasPrefix(homePath)
                    ? "~" + dirPath.dropFirst(homePath.count)
                    : dirPath
            }
            return cell
        } else {
            let id = NSUserInterfaceItemIdentifier("SearchText_\(colID)")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                let v = NSTableCellView()
                v.identifier = id
                let tf = NSTextField(labelWithString: "")
                tf.textColor = .secondaryLabelColor
                tf.alignment = (colID == "size") ? .right : .left
                tf.translatesAutoresizingMaskIntoConstraints = false
                v.addSubview(tf)
                v.textField = tf
                NSLayoutConstraint.activate([
                    tf.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 4),
                    tf.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -6),
                    tf.centerYAnchor.constraint(equalTo: v.centerYAnchor)
                ])
                return v
            }()
            cell.textField?.font = AppSettings.shared.listFont(sizeDelta: -1, monospacedDigits: true)
            cell.textField?.stringValue = (colID == "size")
                ? FileItem.formattedSize(item.fileSize)
                : FileItem.formattedDate(item.modificationDate)
            return cell
        }
    }

    // MARK: - Context Menu on Search Results

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = tableView.clickedRow
        guard row >= 0 && row < results.count else { return }
        if !tableView.selectedRowIndexes.contains(row) {
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        let items = selectedResults()
        guard let first = items.first else { return }

        let locate = NSMenuItem(title: L("在当前分区定位", "Reveal in Active Workspace"), action: #selector(ctxLocate), keyEquivalent: "")
        locate.target = self
        menu.addItem(locate)

        let open = NSMenuItem(title: L("打开", "Open"), action: #selector(ctxOpen), keyEquivalent: "")
        open.target = self
        menu.addItem(open)

        let copyPath = NSMenuItem(title: L("复制路径 (Copy Path)", "Copy Path"), action: #selector(ctxCopyPath), keyEquivalent: "")
        copyPath.target = self
        menu.addItem(copyPath)

        let term = NSMenuItem(title: L("在终端中打开所在目录", "Open Enclosing Folder in Terminal"), action: #selector(ctxOpenTerminal), keyEquivalent: "")
        term.target = self
        menu.addItem(term)

        let finder = NSMenuItem(title: L("在访达中显示", "Reveal in Finder"), action: #selector(ctxRevealFinder), keyEquivalent: "")
        finder.target = self
        menu.addItem(finder)

        let ql = NSMenuItem(title: L("快速查看 (Space)", "Quick Look (Space)"), action: #selector(ctxQuickLook), keyEquivalent: "")
        ql.target = self
        menu.addItem(ql)

        _ = first
    }

    @objc private func ctxLocate() {
        if let row = tableView.selectedRowIndexes.first {
            openResult(at: row)
        }
    }

    @objc private func ctxOpen() {
        FileActions.open(selectedResults()) { url in
            orderOut(nil)
            onNavigateToURL?(url, true)
        }
    }

    @objc private func ctxCopyPath() {
        if let message = FileActions.copyPaths(selectedResults().map(\.url)) { statusLabel.stringValue = message }
    }

    @objc private func ctxOpenTerminal() {
        guard let first = selectedResults().first else { return }
        FileActions.openTerminal(for: first, fallback: first.url.deletingLastPathComponent())
    }

    @objc private func ctxRevealFinder() {
        FileActions.revealInFinder(selectedResults().map(\.url))
    }

    @objc private func ctxQuickLook() {
        let items = selectedResults()
        if !items.isEmpty { quickLook(items) }
    }
}

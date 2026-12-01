import AppKit
import Foundation
import QuickLookUI

struct SearchScopeOption {
    let title: String
    let subtitle: String
    let scopeURL: URL? // nil = global Spotlight search
}

final class SpotlightSearchPanel: NSPanel,
                                  NSTextFieldDelegate,
                                  NSTableViewDataSource,
                                  NSTableViewDelegate,
                                  NSMenuDelegate,
                                  QLPreviewPanelDataSource,
                                  QLPreviewPanelDelegate {

    var onNavigateToURL: ((URL, Bool) -> Void)? // (url, isDirectory)

    private var scopes: [SearchScopeOption] = []
    private var selectedScopeIndex: Int = 0
    private var metadataQuery: NSMetadataQuery?
    private var results: [FileItem] = []
    private var debounceTimer: Timer?
    private var quickLookURLs: [URL] = []

    // UI
    private let searchIcon = NSImageView()
    private let searchField = NSTextField()
    private let scopePopup = NSPopUpButton()
    private let nameCheck = NSButton(checkboxWithTitle: "名称", target: nil, action: nil)
    private let contentCheck = NSButton(checkboxWithTitle: "内容", target: nil, action: nil)
    private let kindLabel = NSTextField(labelWithString: "种类：")
    private let kindPopup = NSPopUpButton()
    private let statusLabel = NSTextField(labelWithString: "输入关键词进行原生聚焦搜索 (Spotlight)")
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()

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
            case .all: return "全部"
            case .folder: return "文件夹"
            case .document: return "文稿 / PDF"
            case .image: return "图片"
            case .code: return "代码 / 纯文本"
            case .archive: return "压缩包"
            case .application: return "应用程序"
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
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 540),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        self.title = "聚焦搜索"
        self.titleVisibility = .hidden
        self.titlebarAppearsTransparent = true
        self.isFloatingPanel = true
        self.level = .floating
        self.isReleasedWhenClosed = false
        self.minSize = NSSize(width: 640, height: 360)

        setupUI()
    }

    deinit {
        stopQuery()
        NotificationCenter.default.removeObserver(self)
    }

    func present(relativeTo parentWindow: NSWindow?, scopes: [SearchScopeOption], defaultScopeIndex: Int = 0) {
        self.scopes = scopes
        self.selectedScopeIndex = min(defaultScopeIndex, max(0, scopes.count - 1))

        scopePopup.removeAllItems()
        for scope in scopes {
            scopePopup.addItem(withTitle: scope.title)
        }
        scopePopup.selectItem(at: selectedScopeIndex)
        updateScopeSubtitle()

        if let parent = parentWindow {
            let pf = parent.frame
            let x = pf.midX - frame.width / 2
            let y = pf.maxY - frame.height - 68
            setFrameOrigin(NSPoint(x: x, y: max(80, y)))
        } else {
            center()
        }

        makeKeyAndOrderFront(nil)
        makeFirstResponder(searchField)
        searchField.selectText(nil)

        if !searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            runSearch()
        }
    }

    override func cancelOperation(_ sender: Any?) {
        stopQuery()
        orderOut(nil)
    }

    // MARK: - UI

    private func setupUI() {
        let visual = NSVisualEffectView()
        visual.material = .hudWindow
        visual.blendingMode = .behindWindow
        visual.state = .active
        visual.translatesAutoresizingMaskIntoConstraints = false
        self.contentView = visual

        // Top Search Input Row
        searchIcon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "搜索")
        searchIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 20, weight: .regular)
        searchIcon.contentTintColor = .secondaryLabelColor
        searchIcon.translatesAutoresizingMaskIntoConstraints = false

        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = .systemFont(ofSize: 22, weight: .light)
        searchField.placeholderString = "聚焦搜索"
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false

        scopePopup.controlSize = .regular
        scopePopup.isBordered = false
        scopePopup.font = .systemFont(ofSize: 13, weight: .medium)
        scopePopup.target = self
        scopePopup.action = #selector(filterOptionsChanged)
        scopePopup.translatesAutoresizingMaskIntoConstraints = false

        // Filter Options Row
        nameCheck.state = .on
        nameCheck.target = self
        nameCheck.action = #selector(filterOptionsChanged)
        nameCheck.translatesAutoresizingMaskIntoConstraints = false

        contentCheck.state = .on
        contentCheck.target = self
        contentCheck.action = #selector(filterOptionsChanged)
        contentCheck.translatesAutoresizingMaskIntoConstraints = false

        kindLabel.font = .systemFont(ofSize: 12)
        kindLabel.textColor = .secondaryLabelColor
        kindLabel.translatesAutoresizingMaskIntoConstraints = false

        kindPopup.controlSize = .small
        kindPopup.isBordered = false
        kindPopup.font = .systemFont(ofSize: 12)
        for kind in KindFilter.allCases {
            kindPopup.addItem(withTitle: kind.title)
        }
        kindPopup.target = self
        kindPopup.action = #selector(filterOptionsChanged)
        kindPopup.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.alignment = .right
        statusLabel.lineBreakMode = .byTruncatingMiddle
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        let topDivider = NSBox()
        topDivider.boxType = .separator
        topDivider.translatesAutoresizingMaskIntoConstraints = false

        // Results Table
        let cols: [(String, String, CGFloat, CGFloat)] = [
            ("name", "名称", 560, 260),
            ("size", "大小", 95, 70),
            ("date", "修改日期", 150, 110)
        ]
        for (id, title, width, minW) in cols {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            col.title = title
            col.width = width
            col.minWidth = minW
            col.resizingMask = id == "name" ? [.autoresizingMask, .userResizingMask] : .userResizingMask
            tableView.addTableColumn(col)
        }

        tableView.style = .plain
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.rowHeight = 28
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(handleDoubleClick)
        tableView.allowsMultipleSelection = true

        let ctxMenu = NSMenu()
        ctxMenu.delegate = self
        tableView.menu = ctxMenu

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        visual.addSubview(searchIcon)
        visual.addSubview(searchField)
        visual.addSubview(scopePopup)
        visual.addSubview(nameCheck)
        visual.addSubview(contentCheck)
        visual.addSubview(kindLabel)
        visual.addSubview(kindPopup)
        visual.addSubview(statusLabel)
        visual.addSubview(topDivider)
        visual.addSubview(scrollView)

        NSLayoutConstraint.activate([
            searchIcon.topAnchor.constraint(equalTo: visual.topAnchor, constant: 18),
            searchIcon.leadingAnchor.constraint(equalTo: visual.leadingAnchor, constant: 20),
            searchIcon.widthAnchor.constraint(equalToConstant: 24),
            searchIcon.heightAnchor.constraint(equalToConstant: 24),

            scopePopup.centerYAnchor.constraint(equalTo: searchIcon.centerYAnchor),
            scopePopup.trailingAnchor.constraint(equalTo: visual.trailingAnchor, constant: -16),

            searchField.centerYAnchor.constraint(equalTo: searchIcon.centerYAnchor),
            searchField.leadingAnchor.constraint(equalTo: searchIcon.trailingAnchor, constant: 10),
            searchField.trailingAnchor.constraint(equalTo: scopePopup.leadingAnchor, constant: -12),

            nameCheck.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 10),
            nameCheck.leadingAnchor.constraint(equalTo: searchField.leadingAnchor),

            contentCheck.centerYAnchor.constraint(equalTo: nameCheck.centerYAnchor),
            contentCheck.leadingAnchor.constraint(equalTo: nameCheck.trailingAnchor, constant: 12),

            kindLabel.centerYAnchor.constraint(equalTo: nameCheck.centerYAnchor),
            kindLabel.leadingAnchor.constraint(equalTo: contentCheck.trailingAnchor, constant: 18),

            kindPopup.centerYAnchor.constraint(equalTo: nameCheck.centerYAnchor),
            kindPopup.leadingAnchor.constraint(equalTo: kindLabel.trailingAnchor, constant: 2),

            statusLabel.centerYAnchor.constraint(equalTo: nameCheck.centerYAnchor),
            statusLabel.leadingAnchor.constraint(greaterThanOrEqualTo: kindPopup.trailingAnchor, constant: 12),
            statusLabel.trailingAnchor.constraint(equalTo: visual.trailingAnchor, constant: -16),

            topDivider.topAnchor.constraint(equalTo: nameCheck.bottomAnchor, constant: 10),
            topDivider.leadingAnchor.constraint(equalTo: visual.leadingAnchor),
            topDivider.trailingAnchor.constraint(equalTo: visual.trailingAnchor),
            topDivider.heightAnchor.constraint(equalToConstant: 1),

            scrollView.topAnchor.constraint(equalTo: topDivider.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: visual.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: visual.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: visual.bottomAnchor)
        ])
    }

    // MARK: - Spotlight NSMetadataQuery

    private func updateScopeSubtitle() {
        guard selectedScopeIndex >= 0 && selectedScopeIndex < scopes.count else { return }
        let scope = scopes[selectedScopeIndex]
        if results.isEmpty {
            statusLabel.stringValue = scope.subtitle
        } else {
            statusLabel.stringValue = "找到 \(results.count) 项 · \(scope.subtitle)"
        }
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
        if let q = metadataQuery {
            NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidFinishGathering, object: q)
            NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidUpdate, object: q)
            q.stop()
            metadataQuery = nil
        }
    }

    private func runSearch() {
        stopQuery()
        let keyword = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else {
            results = []
            tableView.reloadData()
            updateScopeSubtitle()
            return
        }

        let searchName = (nameCheck.state == .on)
        let searchContent = (contentCheck.state == .on)
        guard searchName || searchContent else {
            results = []
            tableView.reloadData()
            statusLabel.stringValue = "请至少勾选「名称」或「内容」"
            return
        }

        let query = NSMetadataQuery()
        var subpredicates: [NSPredicate] = []
        if searchName {
            subpredicates.append(NSPredicate(format: "kMDItemFSName CONTAINS[cd] %@", keyword))
        }
        if searchContent {
            subpredicates.append(NSPredicate(format: "kMDItemTextContent CONTAINS[cd] %@", keyword))
        }

        let textPredicate = NSCompoundPredicate(orPredicateWithSubpredicates: subpredicates)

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
        statusLabel.stringValue = "正在聚焦搜索..."
        query.start()
    }

    @objc private func queryDidFinish(_ note: Notification) {
        guard let query = note.object as? NSMetadataQuery, query === metadataQuery else { return }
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

        self.results = items
        tableView.reloadData()
        updateScopeSubtitle()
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
        onNavigateToURL?(item.url, item.isNavigableFolder)
        stopQuery()
        orderOut(nil)
    }

    private func quickLook(_ items: [FileItem]) {
        quickLookURLs = items.map { $0.url }
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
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
                tf.font = .systemFont(ofSize: 13)
                tf.lineBreakMode = .byTruncatingMiddle
                tf.translatesAutoresizingMaskIntoConstraints = false
                let pathLabel = NSTextField(labelWithString: "")
                pathLabel.tag = 99
                pathLabel.font = .systemFont(ofSize: 11)
                pathLabel.textColor = .tertiaryLabelColor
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
            cell.imageView?.image = item.icon
            cell.textField?.stringValue = item.name
            if let pathLabel = cell.viewWithTag(99) as? NSTextField {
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
                tf.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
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

        let locate = NSMenuItem(title: "在当前分区定位", action: #selector(ctxLocate), keyEquivalent: "")
        locate.target = self
        menu.addItem(locate)

        let open = NSMenuItem(title: "打开", action: #selector(ctxOpen), keyEquivalent: "")
        open.target = self
        menu.addItem(open)

        let copyPath = NSMenuItem(title: "复制路径 (Copy Path)", action: #selector(ctxCopyPath), keyEquivalent: "")
        copyPath.target = self
        menu.addItem(copyPath)

        let term = NSMenuItem(title: "在终端中打开所在目录", action: #selector(ctxOpenTerminal), keyEquivalent: "")
        term.target = self
        menu.addItem(term)

        let finder = NSMenuItem(title: "在访达中显示", action: #selector(ctxRevealFinder), keyEquivalent: "")
        finder.target = self
        menu.addItem(finder)

        let ql = NSMenuItem(title: "快速查看 (Space)", action: #selector(ctxQuickLook), keyEquivalent: "")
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
        for item in selectedResults() {
            if item.isNavigableFolder {
                onNavigateToURL?(item.url, true)
                orderOut(nil)
            } else {
                NSWorkspace.shared.open(item.url)
            }
        }
    }

    @objc private func ctxCopyPath() {
        let urls = selectedResults().map { $0.url }
        FileOperations.copyPathsToPasteboard(urls, namesOnly: false)
        statusLabel.stringValue = "已复制路径"
    }

    @objc private func ctxOpenTerminal() {
        guard let first = selectedResults().first else { return }
        let dir = first.isNavigableFolder ? first.url : first.url.deletingLastPathComponent()
        FileOperations.openInTerminal(directory: dir)
    }

    @objc private func ctxRevealFinder() {
        NSWorkspace.shared.activateFileViewerSelecting(selectedResults().map { $0.url })
    }

    @objc private func ctxQuickLook() {
        let items = selectedResults()
        if !items.isEmpty { quickLook(items) }
    }

    // MARK: - QuickLook

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        quickLookURLs.count
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        quickLookURLs[index] as NSURL
    }
}

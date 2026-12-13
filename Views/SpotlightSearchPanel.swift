import AppKit
import Foundation
import UniformTypeIdentifiers

struct SearchScopeOption {
    let title: String
    let subtitle: String
    let scopeURL: URL? // nil = global Spotlight search
}

private final class SpotlightResultsTableView: NSTableView {
    var tagColorForRow: ((Int) -> NSColor?)?

    private var hoveredRow: Int = -1 {
        didSet {
            guard oldValue != hoveredRow else { return }
            if oldValue >= 0, oldValue < numberOfRows { setNeedsDisplay(rect(ofRow: oldValue)) }
            if hoveredRow >= 0, hoveredRow < numberOfRows { setNeedsDisplay(rect(ofRow: hoveredRow)) }
        }
    }
    private var hoverTrackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = hoverTrackingArea { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let r = row(at: pt)
        hoveredRow = (r >= 0 && r < numberOfRows) ? r : -1
    }

    override func mouseExited(with event: NSEvent) {
        hoveredRow = -1
    }

    override func reloadData() {
        hoveredRow = -1
        super.reloadData()
    }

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
            let pillRect = rect(ofRow: row).insetBy(dx: 4, dy: 1)
            guard pillRect.intersects(clipRect), pillRect.width > 0, pillRect.height > 0 else { continue }
            let path = NSBezierPath(roundedRect: pillRect, xRadius: 6, yRadius: 6)
            if let tagColor = tagColorForRow?(row) {
                let alpha: CGFloat = (row == hoveredRow) ? (isDark ? 0.22 : 0.16) : (isDark ? 0.14 : 0.10)
                tagColor.withAlphaComponent(alpha).setFill()
                path.fill()
            } else if row == hoveredRow {
                let hoverFill = isDark
                    ? NSColor.white.withAlphaComponent(isLiquidGlass ? 0.10 : 0.085)
                    : NSColor.black.withAlphaComponent(isLiquidGlass ? 0.055 : 0.06)
                hoverFill.setFill()
                path.fill()
            } else if !row.isMultiple(of: 2) {
                zebraColor.setFill()
                path.fill()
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
    private var diskSearch: FileOperationCancellation?
    private var diskMode = false
    private var spotlightOptions = (name: NSControl.StateValue.on, contents: NSControl.StateValue.on)
    private let pageSize = 200
    private var visibleLimit = 200
    private var totalMatches: Int?
    private var hasMoreResults = false
    private var unreadableFolders = 0

    private let backdrop = GlassSurfaceView(role: .floatingPanel, cornerRadius: 0)
    private let searchField = FinderSearchField(style: .hero)
    private let scopePopup = NSPopUpButton()
    private let nameCheck = NSButton(checkboxWithTitle: "名称", target: nil, action: nil)
    private let contentCheck = NSButton(checkboxWithTitle: "内容", target: nil, action: nil)
    private let kindLabel = NSTextField(labelWithString: "种类：")
    private let kindPopup = NSPopUpButton()
    private let statusLabel = NSTextField(labelWithString: "")
    private let emptyLabel = NSTextField(labelWithString: "")
    private let scanButton = NSButton()
    private let moreButton = NSButton()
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

        var contentTypes: [UTType] {
            switch self {
            case .all: return []
            case .folder: return [.folder]
            case .document: return [.pdf, .compositeContent, UTType("org.openxmlformats.wordprocessingml.document")].compactMap { $0 }
            case .image: return [.image]
            case .code: return [.sourceCode, .plainText]
            case .archive: return [.archive]
            case .application: return [.application]
            }
        }

        var predicate: NSPredicate? {
            let predicates = contentTypes.map { NSPredicate(format: "kMDItemContentTypeTree == %@", $0.identifier) }
            return predicates.count > 1 ? NSCompoundPredicate(orPredicateWithSubpredicates: predicates) : predicates.first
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
        setDiskMode(false)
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
        FinderMotion.presentPanelSpring(backdrop, scaleFrom: 0.97, yOffset: 6)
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

        let topDivider = SoftSeparatorView(axis: .horizontal)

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
        scanButton.bezelStyle = .rounded
        scanButton.controlSize = .small
        scanButton.target = self
        scanButton.action = #selector(toggleDiskSearch)
        moreButton.bezelStyle = .rounded
        moreButton.controlSize = .small
        moreButton.target = self
        moreButton.action = #selector(loadMoreResults)
        moreButton.isHidden = true
        let footer = NSStackView(views: [scanButton, moreButton])
        footer.spacing = 8
        let content = backdrop.contentContainer
        for view in [searchField, scopePopup, filters, statusLabel, topDivider, scrollView, emptyLabel, footer] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        let titlebarGuide = contentLayoutGuide as? NSLayoutGuide

        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: titlebarGuide?.topAnchor ?? content.safeAreaLayoutGuide.topAnchor, constant: 12),
            searchField.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            searchField.trailingAnchor.constraint(equalTo: scopePopup.leadingAnchor, constant: -10),

            scopePopup.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            scopePopup.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            scopePopup.widthAnchor.constraint(lessThanOrEqualToConstant: 220),

            filters.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 10),
            filters.leadingAnchor.constraint(equalTo: searchField.leadingAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: filters.centerYAnchor),
            statusLabel.leadingAnchor.constraint(greaterThanOrEqualTo: filters.trailingAnchor, constant: 12),
            statusLabel.trailingAnchor.constraint(equalTo: scopePopup.trailingAnchor),

            topDivider.topAnchor.constraint(equalTo: filters.bottomAnchor, constant: 10),
            topDivider.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            topDivider.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            topDivider.heightAnchor.constraint(equalToConstant: 1),

            scrollView.topAnchor.constraint(equalTo: topDivider.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -6),
            footer.leadingAnchor.constraint(equalTo: searchField.leadingAnchor),
            footer.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8),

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
        updateSearchControls()
        moreButton.title = L("显示更多", "Show More")
        for kind in KindFilter.allCases {
            kindPopup.item(at: kind.rawValue)?.title = kind.title
        }
        tableView.rowHeight = AppSettings.shared.listRowHeight
        for (column, label) in zip(tableView.tableColumns, [L("名称", "Name"), L("大小", "Size"), L("修改日期", "Modified")]) {
            column.title = label
        }
    }

    // MARK: - Spotlight NSMetadataQuery

    private func updateSearchControls() {
        scanButton.title = diskMode ? L("使用 Spotlight", "Use Spotlight") : L("递归扫描文件名", "Scan Filenames")
        scanButton.toolTip = diskMode
            ? L("返回按 Spotlight 索引搜索", "Return to Spotlight index search")
            : L("扫描选定的文件夹。全局范围会切换到当前文件夹。", "Scan the selected folder. Global scope switches to the current folder.")
        nameCheck.isEnabled = !diskMode
        contentCheck.isEnabled = !diskMode
    }

    private func setDiskMode(_ enabled: Bool) {
        guard diskMode != enabled else { return }
        diskMode = enabled
        if enabled {
            spotlightOptions = (nameCheck.state, contentCheck.state)
            nameCheck.state = .on
            contentCheck.state = .off
        } else {
            nameCheck.state = spotlightOptions.name
            contentCheck.state = spotlightOptions.contents
        }
        updateSearchControls()
    }

    @objc private func toggleDiskSearch() {
        if !diskMode, scopes.indices.contains(selectedScopeIndex), scopes[selectedScopeIndex].scopeURL == nil,
           let folderIndex = scopes.firstIndex(where: { $0.scopeURL != nil }) {
            selectedScopeIndex = folderIndex
            scopePopup.selectItem(at: folderIndex)
        }
        setDiskMode(!diskMode)
        runSearch()
    }

    @objc private func loadMoreResults() {
        visibleLimit += pageSize
        if diskMode {
            runSearch(resetLimit: false)
        } else if let query = metadataQuery {
            collectResults(from: query, emptyMessage: L("未找到匹配的文件", "No matching files"))
        }
    }

    private func updateScopeSubtitle() {
        let subtitle = scopes.indices.contains(selectedScopeIndex) ? scopes[selectedScopeIndex].subtitle : ""
        var parts: [String] = []
        if !results.isEmpty {
            let count = results.count
            if isGatheringResults {
                parts.append(L("正在搜索…（已找到 \(count) 项）", "Searching… (\(count) found)"))
            } else if hasMoreResults, let totalMatches {
                parts.append(L("显示 \(count) / \(totalMatches) 项", "Showing \(count) of \(totalMatches)"))
            } else if hasMoreResults {
                parts.append(L("显示前 \(count) 项，还有更多", "Showing the first \(count), more available"))
            } else {
                parts.append(L("找到 \(count) 项", "\(count) found"))
            }
        }
        if unreadableFolders > 0 {
            parts.append(L("\(unreadableFolders) 个目录无法读取", "\(unreadableFolders) unreadable folders"))
        }
        if !subtitle.isEmpty { parts.append(subtitle) }
        statusLabel.stringValue = parts.joined(separator: " · ")
        statusLabel.toolTip = statusLabel.stringValue
        moreButton.isHidden = !hasMoreResults || isGatheringResults
    }

    private func showResults(_ items: [FileItem], emptyMessage: String) {
        let selected = Set(selectedResults().map(\.url))
        results = items
        emptyLabel.stringValue = emptyMessage
        emptyLabel.isHidden = !items.isEmpty
        tableView.reloadData()
        let retained = results.indices.filter { selected.contains(results[$0].url) }
        tableView.selectRowIndexes(IndexSet(retained), byExtendingSelection: false)
        updateScopeSubtitle()
    }

    @objc private func filterOptionsChanged() {
        selectedScopeIndex = max(0, scopePopup.indexOfSelectedItem)
        if scopes.indices.contains(selectedScopeIndex), scopes[selectedScopeIndex].scopeURL == nil { setDiskMode(false) }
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
        diskSearch?.cancel()
        diskSearch = nil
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

    private func runSearch(resetLimit: Bool = true) {
        stopQuery()
        if resetLimit { visibleLimit = pageSize }
        totalMatches = nil
        hasMoreResults = false
        unreadableFolders = 0
        let keyword = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else {
            showResults([], emptyMessage: L("输入关键词搜索文件", "Enter a keyword to search for files"))
            return
        }

        let kindFilter = KindFilter(rawValue: kindPopup.indexOfSelectedItem) ?? .all
        if diskMode, scopes.indices.contains(selectedScopeIndex), let folder = scopes[selectedScopeIndex].scopeURL {
            runDiskSearch(in: folder, keyword: keyword, types: kindFilter.contentTypes, keepingResults: !resetLimit)
            return
        }

        guard let textPredicate = Self.textPredicate(
            keyword: keyword, searchName: nameCheck.state == .on, searchContents: contentCheck.state == .on
        ) else {
            showResults([], emptyMessage: L("请至少勾选「名称」或「内容」", "Select Name or Contents to search"))
            return
        }

        let query = NSMetadataQuery()

        if let kindPred = kindFilter.predicate {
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

    private func runDiskSearch(in folder: URL, keyword: String, types: [UTType], keepingResults: Bool) {
        let control = FileOperationCancellation()
        diskSearch = control
        isGatheringResults = true
        if keepingResults {
            updateScopeSubtitle()
        } else {
            showResults([], emptyMessage: L("正在扫描文件名…", "Scanning filenames…"))
        }
        DirectoryNameSearch.start(
            in: folder,
            keyword: keyword,
            types: types,
            limit: visibleLimit,
            control: control,
            onProgress: { [weak self] partial in
                guard let self, self.diskSearch === control else { return }
                self.unreadableFolders = partial.unreadable
                let items = partial.matches.compactMap { FileItem(url: $0) }
                self.showResults(items, emptyMessage: L("正在扫描文件名…", "Scanning filenames…"))
            },
            completion: { [weak self] result in
                guard let self, self.diskSearch === control else { return }
                self.isGatheringResults = false
                self.hasMoreResults = result.hasMore
                self.unreadableFolders = result.unreadable
                let items = result.matches.compactMap { FileItem(url: $0) }
                let empty = result.unreadable > 0
                    ? L("已扫描的目录中未找到匹配文件。部分目录无法读取。", "No matches in scanned folders. Some folders could not be read.")
                    : L("未找到匹配的文件名", "No matching filenames")
                self.showResults(items, emptyMessage: empty)
            }
        )
    }

    @objc private func queryDidGatherProgress(_ note: Notification) {
        guard let query = note.object as? NSMetadataQuery, query === metadataQuery else { return }
        collectResults(from: query, emptyMessage: L("正在搜索…", "Searching…"))
    }

    @objc private func queryDidFinish(_ note: Notification) {
        guard let query = note.object as? NSMetadataQuery, query === metadataQuery else { return }
        isGatheringResults = false
        collectResults(from: query, emptyMessage: L("Spotlight 未找到匹配项。可按文件名扫描文件夹。", "Spotlight found no matches. Try scanning a folder by filename."))
    }

    private func collectResults(from query: NSMetadataQuery, emptyMessage: String) {
        query.disableUpdates()
        defer { query.enableUpdates() }

        var items: [FileItem] = []
        totalMatches = query.resultCount
        hasMoreResults = query.resultCount > visibleLimit
        let limit = min(query.resultCount, visibleLimit)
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

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        GlassListRowView()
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

        _ = first
    }

    @objc private func ctxLocate() {
        if let row = tableView.selectedRowIndexes.first {
            openResult(at: row)
        }
    }

    @objc private func ctxOpen() {
        FileActions.open(
            selectedResults(),
            navigate: { url in
                orderOut(nil)
                onNavigateToURL?(url, true)
            },
            previewArchive: { archive in
                ArchivePreviewPanel.shared.present(archiveURL: archive.url, relativeTo: self)
            }
        )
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


}

import AppKit
import Foundation
import UniformTypeIdentifiers

private final class ArchiveTreeNode: NSObject {
    let path: String
    let name: String
    var isDirectory: Bool
    var size: Int64
    var modificationDate: Date?
    var isEncrypted: Bool
    var children: [ArchiveTreeNode] = []

    init(path: String, name: String, isDirectory: Bool, size: Int64, modificationDate: Date?, isEncrypted: Bool) {
        self.path = path
        self.name = name
        self.isDirectory = isDirectory
        self.size = size
        self.modificationDate = modificationDate
        self.isEncrypted = isEncrypted
    }

    func deepCopy() -> ArchiveTreeNode {
        let copy = ArchiveTreeNode(
            path: path, name: name, isDirectory: isDirectory,
            size: size, modificationDate: modificationDate, isEncrypted: isEncrypted
        )
        copy.children = children.map { $0.deepCopy() }
        return copy
    }
}

private struct ArchiveDragPayload: Sendable {
    let archiveURL: URL
    let entryPath: String
    let name: String
    let isDirectory: Bool
    let password: String?
}

@MainActor
final class ArchivePreviewPanel: NSPanel,
                                 NSOutlineViewDataSource,
                                 NSOutlineViewDelegate,
                                 NSSearchFieldDelegate,
                                 NSFilePromiseProviderDelegate {
    static let shared = ArchivePreviewPanel()

    private(set) var currentArchiveURL: URL?
    private var currentPassword: String?
    private var inspectionGeneration: UInt64 = 0
    private var inspectionProgress: Progress?
    private var extractionProgress: Progress?
    private var quickLookGeneration: UInt64 = 0
    private var tempPreviewRoot: URL?
    private var cachedPreviewFiles: [String: URL] = [:]
    private var allRootNodes: [ArchiveTreeNode] = []
    private var visibleRootNodes: [ArchiveTreeNode] = []

    private var onExtractAll: ((URL, String?) -> Void)?
    private var onExtractSelected: ((URL, Set<String>, String?) -> Void)?

    nonisolated private static let dragExtractionQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "FinderX.ArchiveDragExtraction"
        queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .userInitiated
        return queue
    }()

    private let titleLabel = NSTextField(labelWithString: "")
    private let summaryLabel = NSTextField(labelWithString: "")
    private let searchField = FinderSearchField(style: .compact)
    private let expandAllButton = NSButton()
    private let collapseAllButton = NSButton()
    private let unlockButton = NSButton()
    private let outlineView = NSOutlineView()
    private let scrollView = GlassScrollView()
    private let spinner = NSProgressIndicator()
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let extractSelectedButton = NSButton()
    private let extractAllButton = NSButton()

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 500),
            styleMask: [.titled, .closable, .resizable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        self.isFloatingPanel = false
        self.becomesKeyOnlyIfNeeded = false
        self.isReleasedWhenClosed = false
        self.titlebarAppearsTransparent = true
        self.minSize = NSSize(width: 520, height: 360)
        setupUI()
        applyLocalization()
    }

    func present(
        archiveURL: URL,
        relativeTo parentWindow: NSWindow? = nil,
        onExtractAll: ((URL, String?) -> Void)? = nil,
        onExtractSelected: ((URL, Set<String>, String?) -> Void)? = nil
    ) {
        cleanupTempPreviewDirectory()
        self.currentArchiveURL = archiveURL
        self.currentPassword = nil
        self.onExtractAll = onExtractAll
        self.onExtractSelected = onExtractSelected
        self.searchField.stringValue = ""
        applyLocalization()
        titleLabel.stringValue = archiveURL.lastPathComponent
        titleLabel.toolTip = archiveURL.lastPathComponent
        summaryLabel.stringValue = L("正在读取归档目录…", "Reading archive contents…")
        unlockButton.isHidden = true
        allRootNodes = []
        visibleRootNodes = []
        outlineView.rowHeight = AppSettings.shared.listRowHeight
        outlineView.reloadData()
        updateFooterButtons()

        if !isVisible {
            if let parentWindow {
                let x = parentWindow.frame.midX - frame.width / 2
                let y = parentWindow.frame.midY - frame.height / 2
                setFrameOrigin(NSPoint(x: x, y: y))
            } else {
                center()
            }
        }
        makeKeyAndOrderFront(nil)
        makeFirstResponder(outlineView)
        NSApp.activate(ignoringOtherApps: true)
        startInspection(for: archiveURL, explicitPassword: nil)
    }

    private func cleanupTempPreviewDirectory() {
        inspectionGeneration &+= 1
        inspectionProgress?.cancel()
        inspectionProgress = nil
        extractionProgress?.cancel()
        extractionProgress = nil
        quickLookGeneration &+= 1
        spinner.stopAnimation(nil)
        allRootNodes = []
        visibleRootNodes = []
        outlineView.reloadData()
        currentArchiveURL = nil
        currentPassword = nil
        onExtractAll = nil
        onExtractSelected = nil
        FilePreviewController.shared.closeEntryPreviewIfOwned(by: self)
        cachedPreviewFiles.removeAll()
        if let root = tempPreviewRoot {
            tempPreviewRoot = nil
            DispatchQueue.global(qos: .utility).async {
                try? FileManager.default.removeItem(at: root)
            }
        }
    }

    override func orderOut(_ sender: Any?) {
        cleanupTempPreviewDirectory()
        super.orderOut(sender)
    }

    override func close() {
        cleanupTempPreviewDirectory()
        super.close()
    }

    override func cancelOperation(_ sender: Any?) {
        orderOut(nil)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown,
           event.modifierFlags.intersection([.command, .option, .shift, .control]).isEmpty {
            if event.keyCode == 53 {
                if FilePreviewController.shared.hasVisibleEntryPreview(ownedBy: self) {
                    FilePreviewController.shared.closeEntryPreviewIfOwned(by: self)
                } else {
                    orderOut(nil)
                }
                return
            }
            if event.keyCode == 49 {
                let isEditingText = (firstResponder is NSTextView) || (firstResponder === searchField)
                if !isEditingText {
                    handleSpaceKey()
                    return
                }
            }
        }
        super.sendEvent(event)
    }

    private func handleSpaceKey() {
        let row = outlineView.selectedRow
        guard row >= 0, let node = outlineView.item(atRow: row) as? ArchiveTreeNode else {
            orderOut(nil)
            return
        }
        if node.isDirectory {
            if outlineView.isItemExpanded(node) {
                outlineView.collapseItem(node)
            } else {
                outlineView.expandItem(node)
            }
            return
        }
        quickLookEntry(node)
    }

    private func setupUI() {
        let root = GlassSurfaceView()
        contentView = root

        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        summaryLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        summaryLabel.textColor = .secondaryLabelColor
        summaryLabel.lineBreakMode = .byTruncatingMiddle
        summaryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let titleStack = NSStackView(views: [titleLabel, summaryLabel])
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 2

        unlockButton.bezelStyle = .rounded
        unlockButton.image = NSImage(systemSymbolName: "lock.open", accessibilityDescription: nil)
        unlockButton.imagePosition = .imageLeading
        unlockButton.target = self
        unlockButton.action = #selector(unlockClicked)
        unlockButton.isHidden = true

        let headerRow = NSStackView(views: [titleStack, NSView(), unlockButton])
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 10

        searchField.delegate = self
        searchField.sendsSearchStringImmediately = true

        expandAllButton.bezelStyle = .rounded
        expandAllButton.controlSize = .small
        expandAllButton.target = self
        expandAllButton.action = #selector(expandAllClicked)

        collapseAllButton.bezelStyle = .rounded
        collapseAllButton.controlSize = .small
        collapseAllButton.target = self
        collapseAllButton.action = #selector(collapseAllClicked)

        let toolbarRow = NSStackView(views: [searchField, expandAllButton, collapseAllButton])
        toolbarRow.orientation = .horizontal
        toolbarRow.alignment = .centerY
        toolbarRow.spacing = 8

        let nameCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        nameCol.width = 360
        nameCol.minWidth = 180
        nameCol.resizingMask = [.autoresizingMask, .userResizingMask]

        let sizeCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("size"))
        sizeCol.width = 96
        sizeCol.minWidth = 70
        sizeCol.resizingMask = .userResizingMask

        let dateCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("date"))
        dateCol.width = 140
        dateCol.minWidth = 100
        dateCol.resizingMask = .userResizingMask

        outlineView.addTableColumn(nameCol)
        outlineView.addTableColumn(sizeCol)
        outlineView.addTableColumn(dateCol)
        outlineView.outlineTableColumn = nameCol
        outlineView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.target = self
        outlineView.doubleAction = #selector(handleDoubleClick)
        outlineView.rowHeight = AppSettings.shared.listRowHeight
        outlineView.backgroundColor = .clear
        outlineView.allowsMultipleSelection = true
        outlineView.usesAlternatingRowBackgroundColors = false
        outlineView.setDraggingSourceOperationMask(.copy, forLocal: true)
        outlineView.setDraggingSourceOperationMask(.copy, forLocal: false)

        scrollView.documentView = outlineView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.borderType = .bezelBorder

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        statusLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        SettingsUI.configureWrappingLabel(statusLabel)

        extractSelectedButton.bezelStyle = .rounded
        extractSelectedButton.target = self
        extractSelectedButton.action = #selector(extractSelectedClicked)

        extractAllButton.bezelStyle = .rounded
        extractAllButton.keyEquivalent = "\r"
        extractAllButton.target = self
        extractAllButton.action = #selector(extractAllClicked)

        // The assistance text is longer than the actions in English. Keep the
        // actions in their own row and allow the text to wrap at minimum width.
        let statusRow = NSStackView(views: [spinner, statusLabel])
        statusRow.spacing = 8
        statusRow.alignment = .centerY
        let footerRow = NSStackView(views: [NSView(), extractSelectedButton, extractAllButton])
        footerRow.orientation = .horizontal
        footerRow.alignment = .centerY
        footerRow.spacing = 8

        let stack = NSStackView(views: [headerRow, toolbarRow, scrollView, statusRow, footerRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14),
            headerRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            toolbarRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scrollView.widthAnchor.constraint(equalTo: stack.widthAnchor),
            statusRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            footerRow.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
    }

    private func applyLocalization() {
        self.title = L("归档预览", "Archive Preview")
        searchField.placeholderString = L("搜索归档内文件…", "Filter archive entries…")
        expandAllButton.title = L("全部展开", "Expand All")
        collapseAllButton.title = L("全部折叠", "Collapse All")
        unlockButton.title = L("输入密码解锁…", "Unlock…")
        extractSelectedButton.title = L("解压选中…", "Extract Selected…")
        extractAllButton.title = L("全部解压…", "Extract All…")
        for col in outlineView.tableColumns {
            switch col.identifier.rawValue {
            case "name": col.title = L("名称", "Name")
            case "size": col.title = L("大小", "Size")
            case "date": col.title = L("修改日期", "Date Modified")
            default: break
            }
        }
    }

    #if DEBUG
    /// Isolated native layout state; never presents a window or opens a keychain.
    func configureLayoutAudit(title: String, encrypted: Bool) {
        titleLabel.stringValue = title
        titleLabel.toolTip = title
        summaryLabel.stringValue = encrypted
            ? L("此归档已加密，需要密码才能查看内容", "This archive is encrypted and requires a password")
            : "ZIP · 10 " + L("项", "items") + " · 3.4 MB"
        unlockButton.isHidden = !encrypted
        summaryLabel.toolTip = summaryLabel.stringValue
        if encrypted {
            allRootNodes = []
            statusLabel.stringValue = L("密码不正确，请输入正确的密码后重试", "Could not unlock the archive; enter the correct password and try again.")
        } else {
            allRootNodes = Self.buildTree(from: [
                ArchiveEntryInfo(path: "synthetic/long-descriptive-测试文件.txt", isDirectory: false, size: 1234, modificationDate: nil, isEncrypted: false),
                ArchiveEntryInfo(path: "README.txt", isDirectory: false, size: 42, modificationDate: nil, isEncrypted: false)
            ])
            summaryLabel.stringValue = "ZIP · 2 " + L("项", "items") + " · 1.2 KB"
            statusLabel.stringValue = L("选中文件按空格或双击可快速预览，Esc 关闭，或直接拖拽按需提取", "Press Space or double-click a file to preview, Esc to close, or drag out to extract")
        }
        summaryLabel.toolTip = summaryLabel.stringValue
        applyFilterAndReload()
        outlineView.expandItem(nil, expandChildren: true)
    }
    #endif

    private func startInspection(for url: URL, explicitPassword: String?) {
        guard currentArchiveURL == url, isVisible else { return }
        inspectionProgress?.cancel()
        let progress = Progress(totalUnitCount: -1)
        inspectionProgress = progress
        inspectionGeneration &+= 1
        let generation = inspectionGeneration
        spinner.startAnimation(nil)
        statusLabel.stringValue = L("正在扫描归档条目…", "Scanning archive entries…")

        let autoTry = ArchivePasswords.autoTryPasswordBook
        let book = autoTry ? ((try? ArchivePasswords.readBook(.decryption)) ?? []) : []
        let candidates = ArchivePasswords.candidatePasswords(prioritized: explicitPassword, book: book, autoTryBook: autoTry)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try LibArchiveEngine.inspect(archiveURL: url, candidatePasswords: candidates, progress: progress) }
            guard !progress.isCancelled else { return }
            DispatchQueue.main.async {
                guard let self, !progress.isCancelled, self.isVisible, self.inspectionGeneration == generation else { return }
                self.inspectionProgress = nil
                self.spinner.stopAnimation(nil)
                switch result {
                case .success(let inspection):
                    self.currentPassword = inspection.matchedPassword ?? explicitPassword
                    if let matched = inspection.matchedPassword, !matched.isEmpty,
                       explicitPassword == matched,
                       ArchivePasswords.autoSaveDecryptionPassword {
                        try? ArchivePasswords.addToBook(matched, for: .decryption)
                    }
                    self.allRootNodes = Self.buildTree(from: inspection.entries)
                    self.applyFilterAndReload()
                    self.outlineView.expandItem(nil, expandChildren: self.allRootNodes.count <= 40)
                    let sizeText = FileItem.formattedSize(inspection.totalUncompressedSize)
                    let encSuffix = inspection.hasEncryptedEntries
                        ? (self.currentPassword != nil ? L(" · 已解锁加密归档", " · Encrypted (Unlocked)") : L(" · 加密归档", " · Encrypted"))
                        : ""
                    self.summaryLabel.stringValue = "\(inspection.formatName) · \(inspection.entries.count) \(L("项", "items")) · \(sizeText)\(encSuffix)"
                    self.unlockButton.isHidden = !(inspection.hasEncryptedEntries && self.currentPassword == nil)
                    self.statusLabel.stringValue = self.allRootNodes.isEmpty
                        ? ""
                        : L("选中文件按空格或双击可快速预览，Esc 关闭，或直接拖拽按需提取", "Press Space or double-click a file to preview, Esc to close, or drag out to extract")
                    self.updateFooterButtons()

                case .failure(let error):
                    if LibArchiveEngine.isPasswordError(error) {
                        self.unlockButton.isHidden = false
                        self.summaryLabel.stringValue = L("此归档已加密，需要密码才能查看内容", "This archive is encrypted and requires a password")
                        self.statusLabel.stringValue = error.localizedDescription
                        self.promptForPassword(retryMessage: explicitPassword != nil ? error.localizedDescription : nil)
                    } else {
                        self.summaryLabel.stringValue = L("无法读取归档", "Couldn’t Read Archive")
                        self.statusLabel.stringValue = error.localizedDescription
                    }
                    self.updateFooterButtons()
                }
                self.summaryLabel.toolTip = self.summaryLabel.stringValue
            }
        }
    }

    private func promptForPassword(retryMessage: String?) {
        guard let url = currentArchiveURL else { return }
        let alert = NSAlert()
        alert.messageText = L("输入归档密码", "Enter Archive Password")
        alert.informativeText = retryMessage ?? L("请输入“\(url.lastPathComponent)”的解压密码：", "Enter the password for “\(url.lastPathComponent)”:")
        alert.addButton(withTitle: L("解锁", "Unlock"))
        alert.addButton(withTitle: L("取消", "Cancel"))
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        alert.accessoryView = field
        alert.window.initialFirstResponder = field

        let generation = inspectionGeneration
        alert.beginSheetModal(for: self) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn, self.isVisible,
                  self.inspectionGeneration == generation, self.currentArchiveURL == url else { return }
            let pw = field.stringValue
            guard !pw.isEmpty else { return }
            self.startInspection(for: url, explicitPassword: pw)
        }
    }

    // MARK: - Tree Building & Filtering

    private static func buildTree(from entries: [ArchiveEntryInfo]) -> [ArchiveTreeNode] {
        let root = ArchiveTreeNode(path: "", name: "", isDirectory: true, size: 0, modificationDate: nil, isEncrypted: false)
        var map: [String: ArchiveTreeNode] = ["": root]

        for entry in entries {
            let comps = entry.path.split(separator: "/").map(String.init)
            guard !comps.isEmpty else { continue }
            var currentPath = ""
            var parent = root
            for (idx, comp) in comps.enumerated() {
                currentPath = currentPath.isEmpty ? comp : "\(currentPath)/\(comp)"
                let isLast = (idx == comps.count - 1)
                if let existing = map[currentPath] {
                    if isLast {
                        existing.size = entry.size
                        existing.modificationDate = entry.modificationDate
                        existing.isEncrypted = existing.isEncrypted || entry.isEncrypted
                        if entry.isDirectory { existing.isDirectory = true }
                    }
                    parent = existing
                } else {
                    let node = ArchiveTreeNode(
                        path: currentPath,
                        name: comp,
                        isDirectory: isLast ? entry.isDirectory : true,
                        size: isLast ? entry.size : 0,
                        modificationDate: isLast ? entry.modificationDate : nil,
                        isEncrypted: entry.isEncrypted
                    )
                    map[currentPath] = node
                    parent.children.append(node)
                    parent = node
                }
            }
        }

        func sortAndAggregate(_ node: ArchiveTreeNode) -> Int64 {
            guard node.isDirectory else { return node.size }
            var total: Int64 = 0
            for child in node.children {
                total += sortAndAggregate(child)
            }
            node.children.sort { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            if node.size == 0 { node.size = total }
            return node.size
        }

        _ = sortAndAggregate(root)
        return root.children
    }

    private func filterNodes(_ nodes: [ArchiveTreeNode], query: String) -> [ArchiveTreeNode] {
        let lower = query.lowercased()
        var result: [ArchiveTreeNode] = []
        for node in nodes {
            if node.name.lowercased().contains(lower) {
                result.append(node.deepCopy())
            } else if node.isDirectory {
                let matchedChildren = filterNodes(node.children, query: query)
                if !matchedChildren.isEmpty {
                    let copy = ArchiveTreeNode(
                        path: node.path, name: node.name, isDirectory: true,
                        size: node.size, modificationDate: node.modificationDate, isEncrypted: node.isEncrypted
                    )
                    copy.children = matchedChildren
                    result.append(copy)
                }
            }
        }
        return result
    }

    private func applyFilterAndReload() {
        let q = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        visibleRootNodes = q.isEmpty ? allRootNodes : filterNodes(allRootNodes, query: q)
        outlineView.reloadData()
        if !q.isEmpty {
            outlineView.expandItem(nil, expandChildren: true)
        }
        updateFooterButtons()
    }

    private func updateFooterButtons() {
        let hasEntries = !allRootNodes.isEmpty
        extractAllButton.isEnabled = hasEntries
        extractSelectedButton.isEnabled = hasEntries && !outlineView.selectedRowIndexes.isEmpty
    }

    // MARK: - Actions

    func controlTextDidChange(_ obj: Notification) {
        applyFilterAndReload()
    }

    @objc private func expandAllClicked() {
        outlineView.expandItem(nil, expandChildren: true)
    }

    @objc private func collapseAllClicked() {
        outlineView.collapseItem(nil, collapseChildren: true)
    }

    @objc private func unlockClicked() {
        promptForPassword(retryMessage: nil)
    }

    @objc private func handleDoubleClick() {
        let row = outlineView.clickedRow
        guard row >= 0, let node = outlineView.item(atRow: row) as? ArchiveTreeNode else { return }
        if node.isDirectory {
            if outlineView.isItemExpanded(node) {
                outlineView.collapseItem(node)
            } else {
                outlineView.expandItem(node)
            }
            return
        }
        quickLookEntry(node)
    }

    private func quickLookEntry(_ node: ArchiveTreeNode) {
        guard let archiveURL = currentArchiveURL else { return }
        if let cached = cachedPreviewFiles[node.path],
           FileManager.default.fileExists(atPath: cached.path) {
            extractionProgress?.cancel()
            extractionProgress = nil
            quickLookGeneration &+= 1
            spinner.stopAnimation(nil)
            FilePreviewController.shared.toggle([cached], relativeTo: self)
            return
        }

        let root: URL
        if let existing = tempPreviewRoot {
            root = existing
        } else {
            let created = FileManager.default.temporaryDirectory
                .appendingPathComponent("FinderX-ArchivePreview-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: created, withIntermediateDirectories: true)
            tempPreviewRoot = created
            root = created
        }

        let itemDir = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let destinationURL = itemDir.appendingPathComponent(node.name)
        extractionProgress?.cancel()
        let progress = Progress(totalUnitCount: -1)
        extractionProgress = progress
        quickLookGeneration &+= 1
        let generation = quickLookGeneration
        let password = currentPassword
        let entryPath = node.path
        let entryName = node.name

        spinner.startAnimation(nil)
        statusLabel.stringValue = L("正在提取以预览：\(entryName)…", "Extracting to preview: \(entryName)…")

        let autoTry = ArchivePasswords.autoTryPasswordBook
        let book = autoTry ? ((try? ArchivePasswords.readBook(.decryption)) ?? []) : []
        let candidates = ArchivePasswords.candidatePasswords(prioritized: password, book: book, autoTryBook: autoTry)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result {
                try LibArchiveEngine.extractItem(
                    archiveURL: archiveURL,
                    entryPath: entryPath,
                    isDirectory: false,
                    to: destinationURL,
                    candidatePasswords: candidates,
                    progress: progress
                )
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, !progress.isCancelled, self.isVisible, self.quickLookGeneration == generation else {
                    let oldRootIsInactive = self?.tempPreviewRoot != root
                    DispatchQueue.global(qos: .utility).async {
                        try? FileManager.default.removeItem(at: itemDir)
                        if oldRootIsInactive { try? FileManager.default.removeItem(at: root) }
                    }
                    return
                }
                self.extractionProgress = nil
                self.spinner.stopAnimation(nil)
                switch result {
                case .success(let extracted):
                    if let matched = extracted.matchedPassword, !matched.isEmpty {
                        self.currentPassword = matched
                        self.unlockButton.isHidden = true
                    }
                    self.cachedPreviewFiles[entryPath] = destinationURL
                    self.statusLabel.stringValue = L("正在预览：\(entryName)", "Previewing: \(entryName)")
                    FilePreviewController.shared.toggle([destinationURL], relativeTo: self)
                case .failure(let error):
                    try? FileManager.default.removeItem(at: itemDir)
                    if LibArchiveEngine.isPasswordError(error) {
                        self.unlockButton.isHidden = false
                        self.statusLabel.stringValue = error.localizedDescription
                        self.promptForPassword(retryMessage: error.localizedDescription)
                    } else {
                        self.statusLabel.stringValue = L("无法预览 \(entryName)：\(error.localizedDescription)", "Couldn’t preview \(entryName): \(error.localizedDescription)")
                    }
                }
            }
        }
    }

    @objc private func extractAllClicked() {
        guard let url = currentArchiveURL else { return }
        let pw = currentPassword
        if let onExtractAll {
            orderOut(nil)
            onExtractAll(url, pw)
        } else {
            runFallbackExtract(archiveURL: url, selectedPaths: nil, password: pw)
        }
    }

    @objc private func extractSelectedClicked() {
        guard let url = currentArchiveURL else { return }
        var paths = Set<String>()
        for row in outlineView.selectedRowIndexes {
            if let node = outlineView.item(atRow: row) as? ArchiveTreeNode {
                paths.insert(node.path)
            }
        }
        guard !paths.isEmpty else { return }
        let pw = currentPassword
        if let onExtractSelected {
            orderOut(nil)
            onExtractSelected(url, paths, pw)
        } else {
            runFallbackExtract(archiveURL: url, selectedPaths: paths, password: pw)
        }
    }

    private func runFallbackExtract(archiveURL: URL, selectedPaths: Set<String>?, password: String?) {
        let picker = NSOpenPanel()
        picker.title = L("选择解压目标文件夹", "Choose Extraction Folder")
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.canCreateDirectories = true
        picker.directoryURL = archiveURL.deletingLastPathComponent()
        picker.beginSheetModal(for: self) { [weak self] response in
            guard let self, response == .OK, let destination = picker.url else { return }
            let settings = ArchiveSettings.load(.extract)
            let request = ArchiveRequest(
                action: .extract,
                sources: [archiveURL],
                directory: destination,
                settings: settings,
                archiveName: ArchiveFormat.extractedFolderName(for: archiveURL),
                password: password,
                selectedEntryPaths: selectedPaths
            )
            self.spinner.startAnimation(nil)
            self.statusLabel.stringValue = L("正在解压…", "Extracting…")
            FileOperations.runArchive(request, onActivity: { _ in }) { [weak self] result in
                guard let self else { return }
                self.spinner.stopAnimation(nil)
                switch result {
                case .success(let urls):
                    if let first = urls.first {
                        self.statusLabel.stringValue = L("已解压到：\(first.lastPathComponent)", "Extracted to: \(first.lastPathComponent)")
                        if settings.flags.includes(.openResult) {
                            NSWorkspace.shared.activateFileViewerSelecting(urls)
                        }
                    }
                case .failure(let error):
                    self.statusLabel.stringValue = error.localizedDescription
                }
            }
        }
    }

    // MARK: - NSFilePromiseProviderDelegate (On-Demand Drag Out)

    nonisolated func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue {
        Self.dragExtractionQueue
    }

    nonisolated func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        guard let payload = filePromiseProvider.userInfo as? ArchiveDragPayload else { return "extracted" }
        return payload.name
    }

    nonisolated func filePromiseProvider(
        _ filePromiseProvider: NSFilePromiseProvider,
        writePromiseTo url: URL,
        completionHandler: @escaping (Error?) -> Void
    ) {
        guard let payload = filePromiseProvider.userInfo as? ArchiveDragPayload else {
            completionHandler(CocoaError(.fileNoSuchFile))
            return
        }
        let autoTry = ArchivePasswords.autoTryPasswordBook
        let book = autoTry ? ((try? ArchivePasswords.readBook(.decryption)) ?? []) : []
        let candidates = ArchivePasswords.candidatePasswords(prioritized: payload.password, book: book, autoTryBook: autoTry)

        do {
            _ = try LibArchiveEngine.extractItem(
                archiveURL: payload.archiveURL,
                entryPath: payload.entryPath,
                isDirectory: payload.isDirectory,
                to: url,
                candidatePasswords: candidates
            )
            DispatchQueue.main.async { [weak self] in
                self?.statusLabel.stringValue = L("已提取：\(payload.name)", "Extracted: \(payload.name)")
            }
            completionHandler(nil)
        } catch {
            DispatchQueue.main.async { [weak self] in
                self?.statusLabel.stringValue = error.localizedDescription
            }
            completionHandler(error)
        }
    }

    // MARK: - NSOutlineViewDataSource & Delegate

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if let node = item as? ArchiveTreeNode {
            return node.children.count
        }
        return visibleRootNodes.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if let node = item as? ArchiveTreeNode {
            return node.children[index]
        }
        return visibleRootNodes[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let node = item as? ArchiveTreeNode else { return false }
        return node.isDirectory && !node.children.isEmpty
    }

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard let node = item as? ArchiveTreeNode, let archiveURL = currentArchiveURL else { return nil }
        let fileType: UTType
        if node.isDirectory {
            fileType = .folder
        } else {
            let ext = (node.name as NSString).pathExtension
            fileType = (!ext.isEmpty ? UTType(filenameExtension: ext) : nil) ?? .data
        }
        let provider = NSFilePromiseProvider(fileType: fileType.identifier, delegate: self)
        provider.userInfo = ArchiveDragPayload(
            archiveURL: archiveURL,
            entryPath: node.path,
            name: node.name,
            isDirectory: node.isDirectory,
            password: currentPassword
        )
        return provider
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        updateFooterButtons()
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? ArchiveTreeNode, let id = tableColumn?.identifier else { return nil }
        let cell = (outlineView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
            let v = NSTableCellView()
            v.identifier = id
            let tf = NSTextField(labelWithString: "")
            tf.lineBreakMode = .byTruncatingMiddle
            tf.translatesAutoresizingMaskIntoConstraints = false
            v.addSubview(tf)
            v.textField = tf
            if id.rawValue == "name" {
                let iv = NSImageView()
                iv.translatesAutoresizingMaskIntoConstraints = false
                v.addSubview(iv)
                v.imageView = iv
                NSLayoutConstraint.activate([
                    iv.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 2),
                    iv.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                    iv.widthAnchor.constraint(equalToConstant: 16),
                    iv.heightAnchor.constraint(equalToConstant: 16),
                    tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 6),
                    tf.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -4),
                    tf.centerYAnchor.constraint(equalTo: v.centerYAnchor)
                ])
            } else {
                NSLayoutConstraint.activate([
                    tf.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 4),
                    tf.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -4),
                    tf.centerYAnchor.constraint(equalTo: v.centerYAnchor)
                ])
            }
            return v
        }()

        switch id.rawValue {
        case "name":
            let prefix = node.isEncrypted ? "🔒 " : ""
            cell.textField?.stringValue = prefix + node.name
            cell.textField?.font = .systemFont(ofSize: 12)
            if node.isDirectory {
                cell.imageView?.image = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: nil)
                cell.imageView?.contentTintColor = .controlAccentColor
            } else {
                let ext = (node.name as NSString).pathExtension
                let type = (!ext.isEmpty ? UTType(filenameExtension: ext) : nil) ?? .data
                let icon = FileIconCache.shared.icon(for: type, pointSize: 16)
                cell.imageView?.image = icon
                cell.imageView?.contentTintColor = nil
            }
        case "size":
            cell.textField?.stringValue = FileItem.formattedSize(node.size)
            cell.textField?.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular)
            cell.textField?.textColor = .secondaryLabelColor
            cell.textField?.alignment = .right
        case "date":
            cell.textField?.stringValue = FileItem.formattedDate(node.modificationDate)
            cell.textField?.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular)
            cell.textField?.textColor = .secondaryLabelColor
        default:
            break
        }
        return cell
    }
}

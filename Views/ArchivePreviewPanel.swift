import AppKit
import Foundation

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

@MainActor
final class ArchivePreviewPanel: NSPanel, NSOutlineViewDataSource, NSOutlineViewDelegate, NSSearchFieldDelegate {
    static let shared = ArchivePreviewPanel()

    private var currentArchiveURL: URL?
    private var currentPassword: String?
    private var inspectionGeneration: UInt64 = 0
    private var allRootNodes: [ArchiveTreeNode] = []
    private var visibleRootNodes: [ArchiveTreeNode] = []

    private var onExtractAll: ((URL, String?) -> Void)?
    private var onExtractSelected: ((URL, Set<String>, String?) -> Void)?

    private let titleLabel = NSTextField(labelWithString: "")
    private let summaryLabel = NSTextField(labelWithString: "")
    private let searchField = NSSearchField()
    private let expandAllButton = NSButton()
    private let collapseAllButton = NSButton()
    private let unlockButton = NSButton()
    private let outlineView = NSOutlineView()
    private let scrollView = NSScrollView()
    private let spinner = NSProgressIndicator()
    private let statusLabel = NSTextField(labelWithString: "")
    private let extractSelectedButton = NSButton()
    private let extractAllButton = NSButton()

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy/MM/dd HH:mm"
        return f
    }()

    private init() {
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
        onExtractAll: @escaping (URL, String?) -> Void,
        onExtractSelected: @escaping (URL, Set<String>, String?) -> Void
    ) {
        self.currentArchiveURL = archiveURL
        self.currentPassword = nil
        self.onExtractAll = onExtractAll
        self.onExtractSelected = onExtractSelected
        self.searchField.stringValue = ""
        applyLocalization()
        titleLabel.stringValue = archiveURL.lastPathComponent
        summaryLabel.stringValue = L("正在读取归档目录…", "Reading archive contents…")
        unlockButton.isHidden = true
        allRootNodes = []
        visibleRootNodes = []
        outlineView.rowHeight = AppSettings.shared.listRowHeight
        outlineView.reloadData()
        updateFooterButtons()

        center()
        makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        startInspection(for: archiveURL, explicitPassword: nil)
    }

    override func cancelOperation(_ sender: Any?) {
        close()
    }

    private func setupUI() {
        let root = GlassSurfaceView()
        contentView = root

        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingMiddle

        summaryLabel.font = .systemFont(ofSize: 11)
        summaryLabel.textColor = .secondaryLabelColor
        summaryLabel.lineBreakMode = .byTruncatingMiddle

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

        let dateCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("date"))
        dateCol.width = 140
        dateCol.minWidth = 100

        outlineView.addTableColumn(nameCol)
        outlineView.addTableColumn(sizeCol)
        outlineView.addTableColumn(dateCol)
        outlineView.outlineTableColumn = nameCol
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.rowHeight = AppSettings.shared.listRowHeight
        outlineView.backgroundColor = .clear
        outlineView.allowsMultipleSelection = true
        outlineView.usesAlternatingRowBackgroundColors = false

        scrollView.documentView = outlineView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.borderType = .bezelBorder

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingMiddle

        extractSelectedButton.bezelStyle = .rounded
        extractSelectedButton.target = self
        extractSelectedButton.action = #selector(extractSelectedClicked)

        extractAllButton.bezelStyle = .rounded
        extractAllButton.keyEquivalent = "\r"
        extractAllButton.target = self
        extractAllButton.action = #selector(extractAllClicked)

        let footerRow = NSStackView(views: [spinner, statusLabel, NSView(), extractSelectedButton, extractAllButton])
        footerRow.orientation = .horizontal
        footerRow.alignment = .centerY
        footerRow.spacing = 8

        let stack = NSStackView(views: [headerRow, toolbarRow, scrollView, footerRow])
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

    private func startInspection(for url: URL, explicitPassword: String?) {
        inspectionGeneration &+= 1
        let generation = inspectionGeneration
        spinner.startAnimation(nil)
        statusLabel.stringValue = L("正在扫描归档条目…", "Scanning archive entries…")

        let autoTry = ArchivePasswordPreferences.shared.autoTryPasswordBook
        let book = autoTry ? ((try? ArchivePasswords.readBook(.decryption)) ?? []) : []
        let candidates = ArchivePasswords.candidatePasswords(prioritized: explicitPassword, book: book, autoTryBook: autoTry)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try LibArchiveEngine.inspect(archiveURL: url, candidatePasswords: candidates) }
            DispatchQueue.main.async {
                guard let self, self.inspectionGeneration == generation else { return }
                self.spinner.stopAnimation(nil)
                switch result {
                case .success(let inspection):
                    self.currentPassword = inspection.matchedPassword ?? explicitPassword
                    if let matched = inspection.matchedPassword, !matched.isEmpty,
                       explicitPassword == matched,
                       ArchivePasswordPreferences.shared.autoSaveDecryptionPassword {
                        try? ArchivePasswords.addToBook(matched, for: .decryption)
                    }
                    self.allRootNodes = Self.buildTree(from: inspection.entries)
                    self.applyFilterAndReload()
                    self.outlineView.expandItem(nil, expandChildren: self.allRootNodes.count <= 40)
                    let sizeText = ByteCountFormatter.string(fromByteCount: inspection.totalUncompressedSize, countStyle: .file)
                    let encSuffix = inspection.hasEncryptedEntries
                        ? (self.currentPassword != nil ? L(" · 已解锁加密归档", " · Encrypted (Unlocked)") : L(" · 加密归档", " · Encrypted"))
                        : ""
                    self.summaryLabel.stringValue = "\(inspection.formatName) · \(inspection.entries.count) \(L("项", "items")) · \(sizeText)\(encSuffix)"
                    self.unlockButton.isHidden = !(inspection.hasEncryptedEntries && self.currentPassword == nil)
                    self.statusLabel.stringValue = ""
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

        alert.beginSheetModal(for: self) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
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

    @objc private func extractAllClicked() {
        guard let url = currentArchiveURL else { return }
        let pw = currentPassword
        close()
        onExtractAll?(url, pw)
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
        close()
        onExtractSelected?(url, paths, pw)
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
            let symbol = node.isDirectory ? "folder.fill" : "doc"
            cell.imageView?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            cell.imageView?.contentTintColor = node.isDirectory ? .controlAccentColor : .secondaryLabelColor
        case "size":
            cell.textField?.stringValue = ByteCountFormatter.string(fromByteCount: node.size, countStyle: .file)
            cell.textField?.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            cell.textField?.textColor = .secondaryLabelColor
            cell.textField?.alignment = .right
        case "date":
            cell.textField?.stringValue = node.modificationDate.map { Self.dateFormatter.string(from: $0) } ?? "--"
            cell.textField?.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            cell.textField?.textColor = .secondaryLabelColor
        default:
            break
        }
        return cell
    }
}

import AppKit
import Foundation

/// Native Beyond Compare-style Folder Diff & Incremental Sync tab hosted inside WorkspaceTabHostViewController.
@MainActor
final class DirectoryDiffTabViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private(set) var leftURL: URL
    private(set) var rightURL: URL

    var onDirectoriesChanged: ((URL, URL) -> Void)?
    var onRevealInFinderX: ((URL, [URL]) -> Void)?
    var openWorkspaceDirectoriesProvider: (() -> [URL])?

    private enum FilterMode: Int, CaseIterable {
        case allDiffs = 0
        case leftOnly = 1
        case rightOnly = 2
        case modified = 3
        case allIncludingSame = 4

        var title: String {
            switch self {
            case .allDiffs: return L("全部差异", "All Diffs")
            case .leftOnly: return L("仅左侧", "Left Only")
            case .rightOnly: return L("仅右侧", "Right Only")
            case .modified: return L("不同/较新", "Changed")
            case .allIncludingSame: return L("全部", "All")
            }
        }
    }

    private enum ColID {
        static let path = NSUserInterfaceItemIdentifier("diffPath")
        static let leftMeta = NSUserInterfaceItemIdentifier("diffLeftMeta")
        static let status = NSUserInterfaceItemIdentifier("diffStatus")
        static let rightMeta = NSUserInterfaceItemIdentifier("diffRightMeta")
        static let actions = NSUserInterfaceItemIdentifier("diffActions")
    }

    private let leftPathButton = SpacePillButton(title: "", symbol: "folder.fill", tone: .subtle)
    private let swapButton = SpacePillButton(title: "", symbol: "arrow.left.arrow.right", tone: .subtle)
    private let rightPathButton = SpacePillButton(title: "", symbol: "folder.fill", tone: .subtle)
    private let compareButton = SpacePillButton(title: L("重新对比", "Compare"), symbol: "arrow.clockwise", tone: .accent)

    private let filterSegmented = NSSegmentedControl()
    private let hashCheckbox = NSButton(checkboxWithTitle: L("内容校验 (SHA-256)", "Content Hash"), target: nil, action: nil)
    private let noiseCheckbox = NSButton(checkboxWithTitle: L("忽略 .git / node_modules", "Ignore .git / node_modules"), target: nil, action: nil)
    private let hiddenCheckbox = NSButton(checkboxWithTitle: L("含隐藏文件", "Hidden Files"), target: nil, action: nil)
    private let searchField = FinderSearchField(style: .compact)

    private let summaryLabel = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()

    private let tableCard = SpaceRoundedCardView(cornerRadius: 10, showsBorder: true)
    private let scrollView = NSScrollView()
    private let tableView = ContextMenuTableView()
    private let emptyStateLabel = NSTextField(labelWithString: "")
    private let pathFooter = SpacePathFooterBar()

    private let syncModePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let syncHintLabel = NSTextField(labelWithString: "")
    private let syncExecuteButton = SpacePillButton(title: L("预览并同步…", "Preview & Sync…"), symbol: "arrow.triangle.2.circlepath", tone: .accent)

    private var options = DirectoryDiffOptions()
    private var filterMode: FilterMode = .allDiffs
    private var searchQuery: String = ""
    private var summary: DirectoryDiffSummary?
    private var filteredEntries: [DirectoryDiffEntry] = []
    private var scanTask: Task<Void, Never>?
    private var isSyncing = false

    private static let byteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .short
        return f
    }()

    init(leftURL: URL, rightURL: URL) {
        self.leftURL = leftURL.standardizedFileURL
        self.rightURL = rightURL.standardizedFileURL
        super.init(nibName: nil, bundle: nil)
        self.options.includeHiddenFiles = AppSettings.shared.showHiddenFilesGlobal
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        scanTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        self.view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
        updatePathButtons()
        updateSyncModeHint()
        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsDidChange), name: .appSettingsDidChange, object: nil
        )
        runComparison()
    }

    func updateFolders(left: URL, right: URL) {
        self.leftURL = left.standardizedFileURL
        self.rightURL = right.standardizedFileURL
        if isViewLoaded {
            updatePathButtons()
            runComparison()
        }
        onDirectoriesChanged?(leftURL, rightURL)
    }

    func stopComparison() {
        scanTask?.cancel()
        scanTask = nil
    }

    // MARK: - UI Setup

    private func setupUI() {
        // 1. Top Folder Pickers Row
        leftPathButton.target = self
        leftPathButton.action = #selector(leftFolderMenuAction(_:))
        leftPathButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        swapButton.target = self
        swapButton.action = #selector(swapFoldersAction)
        swapButton.toolTip = L("互换左右目录", "Swap Left & Right Folders")

        rightPathButton.target = self
        rightPathButton.action = #selector(rightFolderMenuAction(_:))
        rightPathButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        compareButton.target = self
        compareButton.action = #selector(compareAction)

        let pathRow = NSStackView(views: [leftPathButton, swapButton, rightPathButton, compareButton])
        pathRow.orientation = .horizontal
        pathRow.alignment = .centerY
        pathRow.spacing = 8
        pathRow.translatesAutoresizingMaskIntoConstraints = false

        // 2. Filter & Options Row
        filterSegmented.segmentStyle = .rounded
        filterSegmented.segmentCount = FilterMode.allCases.count
        for mode in FilterMode.allCases {
            filterSegmented.setLabel(mode.title, forSegment: mode.rawValue)
        }
        filterSegmented.selectedSegment = FilterMode.allDiffs.rawValue
        filterSegmented.target = self
        filterSegmented.action = #selector(filterSegmentChanged)
        filterSegmented.controlSize = .small

        hashCheckbox.font = .systemFont(ofSize: 11.5)
        hashCheckbox.state = options.compareContentHash ? .on : .off
        hashCheckbox.target = self
        hashCheckbox.action = #selector(optionChanged)

        noiseCheckbox.font = .systemFont(ofSize: 11.5)
        noiseCheckbox.state = options.ignoreCommonNoise ? .on : .off
        noiseCheckbox.target = self
        noiseCheckbox.action = #selector(optionChanged)

        hiddenCheckbox.font = .systemFont(ofSize: 11.5)
        hiddenCheckbox.state = options.includeHiddenFiles ? .on : .off
        hiddenCheckbox.target = self
        hiddenCheckbox.action = #selector(optionChanged)

        searchField.placeholderString = L("过滤路径或文件名…", "Filter path or name…")
        searchField.delegate = self
        searchField.widthAnchor.constraint(equalToConstant: 200).isActive = true

        let filterSpacer = NSView()
        filterSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let filterRow = NSStackView(views: [filterSegmented, hashCheckbox, noiseCheckbox, hiddenCheckbox, filterSpacer, searchField])
        filterRow.orientation = .horizontal
        filterRow.alignment = .centerY
        filterRow.spacing = 10
        filterRow.translatesAutoresizingMaskIntoConstraints = false

        // 3. Summary Row
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isHidden = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.widthAnchor.constraint(equalToConstant: 14).isActive = true
        spinner.heightAnchor.constraint(equalToConstant: 14).isActive = true

        summaryLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        summaryLabel.textColor = .secondaryLabelColor
        summaryLabel.stringValue = L("准备对比…", "Ready to compare…")

        let summaryRow = NSStackView(views: [spinner, summaryLabel])
        summaryRow.orientation = .horizontal
        summaryRow.alignment = .centerY
        summaryRow.spacing = 6
        summaryRow.translatesAutoresizingMaskIntoConstraints = false

        // 4. Main Comparison Table inside Rounded Card
        tableCard.translatesAutoresizingMaskIntoConstraints = false

        let pathCol = NSTableColumn(identifier: ColID.path)
        pathCol.title = L("相对路径", "Relative Path")
        pathCol.width = 320
        pathCol.minWidth = 180
        pathCol.resizingMask = .autoresizingMask

        let leftCol = NSTableColumn(identifier: ColID.leftMeta)
        leftCol.title = L("左侧", "Left")
        leftCol.width = 165
        leftCol.minWidth = 120

        let statusCol = NSTableColumn(identifier: ColID.status)
        statusCol.title = L("状态", "Status")
        statusCol.width = 96
        statusCol.minWidth = 84

        let rightCol = NSTableColumn(identifier: ColID.rightMeta)
        rightCol.title = L("右侧", "Right")
        rightCol.width = 165
        rightCol.minWidth = 120

        let actCol = NSTableColumn(identifier: ColID.actions)
        actCol.title = L("快捷同步", "Quick Action")
        actCol.width = 120
        actCol.minWidth = 104

        tableView.addTableColumn(pathCol)
        tableView.addTableColumn(leftCol)
        tableView.addTableColumn(statusCol)
        tableView.addTableColumn(rightCol)
        tableView.addTableColumn(actCol)
        tableView.rowHeight = 28
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.backgroundColor = .clear
        tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        tableView.dataSource = self
        tableView.delegate = self
        tableView.doubleAction = #selector(tableDoubleClicked)
        tableView.target = self
        tableView.menuProvider = { [weak self] row in
            self?.buildContextMenu(forRow: row)
        }

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        emptyStateLabel.font = .systemFont(ofSize: 13, weight: .medium)
        emptyStateLabel.textColor = .tertiaryLabelColor
        emptyStateLabel.alignment = .center
        emptyStateLabel.isHidden = true
        emptyStateLabel.translatesAutoresizingMaskIntoConstraints = false

        tableCard.addSubview(scrollView)
        tableCard.addSubview(emptyStateLabel)
        tableCard.addSubview(pathFooter)

        // 5. Bottom Sync Bar
        syncModePopup.controlSize = .small
        syncModePopup.font = .systemFont(ofSize: 11.5)
        for mode in DirectorySyncMode.allCases {
            syncModePopup.addItem(withTitle: mode.title)
        }
        syncModePopup.target = self
        syncModePopup.action = #selector(syncModeChanged)

        syncHintLabel.font = .systemFont(ofSize: 11)
        syncHintLabel.textColor = .secondaryLabelColor
        syncHintLabel.lineBreakMode = .byTruncatingTail
        syncHintLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        syncExecuteButton.target = self
        syncExecuteButton.action = #selector(previewAndSyncAction)

        let syncSpacer = NSView()
        syncSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let syncBar = NSStackView(views: [syncModePopup, syncHintLabel, syncSpacer, syncExecuteButton])
        syncBar.orientation = .horizontal
        syncBar.alignment = .centerY
        syncBar.spacing = 10
        syncBar.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(pathRow)
        view.addSubview(filterRow)
        view.addSubview(summaryRow)
        view.addSubview(tableCard)
        view.addSubview(syncBar)

        NSLayoutConstraint.activate([
            pathRow.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            pathRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            pathRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            leftPathButton.widthAnchor.constraint(equalTo: rightPathButton.widthAnchor),

            filterRow.topAnchor.constraint(equalTo: pathRow.bottomAnchor, constant: 10),
            filterRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            filterRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),

            summaryRow.topAnchor.constraint(equalTo: filterRow.bottomAnchor, constant: 8),
            summaryRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            summaryRow.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -16),

            tableCard.topAnchor.constraint(equalTo: summaryRow.bottomAnchor, constant: 8),
            tableCard.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            tableCard.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            tableCard.bottomAnchor.constraint(equalTo: syncBar.topAnchor, constant: -10),

            scrollView.topAnchor.constraint(equalTo: tableCard.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: tableCard.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: tableCard.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: pathFooter.topAnchor),

            emptyStateLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyStateLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),

            pathFooter.leadingAnchor.constraint(equalTo: tableCard.leadingAnchor),
            pathFooter.trailingAnchor.constraint(equalTo: tableCard.trailingAnchor),
            pathFooter.bottomAnchor.constraint(equalTo: tableCard.bottomAnchor),

            syncBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            syncBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            syncBar.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12)
        ])
    }

    private func updatePathButtons() {
        leftPathButton.title = L("左：", "L: ") + leftURL.lastPathComponent
        leftPathButton.toolTip = leftURL.path
        rightPathButton.title = L("右：", "R: ") + rightURL.lastPathComponent
        rightPathButton.toolTip = rightURL.path
    }

    private func updateSyncModeHint() {
        let mode = DirectorySyncMode(rawValue: syncModePopup.indexOfSelectedItem) ?? .leftToRightUpdate
        syncHintLabel.stringValue = mode.detailDescription
    }

    // MARK: - Comparison & Filtering

    func runComparison() {
        scanTask?.cancel()
        spinner.isHidden = false
        spinner.startAnimation(nil)
        compareButton.isEnabled = false
        syncExecuteButton.isEnabled = false
        summaryLabel.stringValue = L("正在扫描并对比目录…", "Scanning & comparing directories…")

        let l = leftURL
        let r = rightURL
        let opts = options

        scanTask = Task { [weak self] in
            let result = await DirectoryDiffService.compare(leftRoot: l, rightRoot: r, options: opts)
            guard !Task.isCancelled, let self else { return }
            self.summary = result
            self.spinner.stopAnimation(nil)
            self.spinner.isHidden = true
            self.compareButton.isEnabled = true
            self.syncExecuteButton.isEnabled = result.totalDiffCount > 0 && !self.isSyncing

            let ms = String(format: "%.2fs", result.elapsedSeconds)
            if result.totalDiffCount == 0 {
                self.summaryLabel.stringValue = L(
                    "两个目录完全一致（共 \(result.sameCount) 项 · \(ms)）",
                    "Directories are identical (\(result.sameCount) items · \(ms))"
                )
                self.summaryLabel.textColor = .systemGreen
            } else {
                self.summaryLabel.stringValue = L(
                    "共 \(result.totalDiffCount) 处差异：仅左侧 \(result.leftOnlyCount) · 仅右侧 \(result.rightOnlyCount) · 不同/较新 \(result.differentCount) · 一致 \(result.sameCount)（\(ms)）",
                    "\(result.totalDiffCount) diffs: Left only \(result.leftOnlyCount) · Right only \(result.rightOnlyCount) · Changed \(result.differentCount) · Identical \(result.sameCount) (\(ms))"
                )
                self.summaryLabel.textColor = .secondaryLabelColor
            }
            self.applyFilterAndReload()
        }
    }

    private func applyFilterAndReload() {
        guard let summary else {
            filteredEntries = []
            tableView.reloadData()
            return
        }

        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        filteredEntries = summary.entries.filter { entry in
            switch filterMode {
            case .allDiffs:
                guard entry.status.isDifference else { return false }
            case .leftOnly:
                guard entry.status == .leftOnly else { return false }
            case .rightOnly:
                guard entry.status == .rightOnly else { return false }
            case .modified:
                guard entry.status == .leftNewer || entry.status == .rightNewer || entry.status == .different else { return false }
            case .allIncludingSame:
                break
            }
            if !query.isEmpty {
                return entry.relativePath.lowercased().contains(query)
            }
            return true
        }

        emptyStateLabel.isHidden = !filteredEntries.isEmpty
        if filteredEntries.isEmpty {
            if summary.totalDiffCount == 0 && filterMode != .allIncludingSame {
                emptyStateLabel.stringValue = L("两个目录没有任何差异，已完全一致", "No differences found — folders are identical")
            } else {
                emptyStateLabel.stringValue = L("当前筛选条件下无匹配项", "No matching items for the current filter")
            }
        }
        tableView.reloadData()
        pathFooter.setURL(nil)
    }

    // MARK: - Actions

    @objc private func compareAction() {
        runComparison()
    }

    @objc private func swapFoldersAction() {
        let oldLeft = leftURL
        leftURL = rightURL
        rightURL = oldLeft
        updatePathButtons()
        onDirectoriesChanged?(leftURL, rightURL)
        runComparison()
    }

    @objc private func leftFolderMenuAction(_ sender: NSButton) {
        presentFolderPickerMenu(forLeft: true, anchor: sender)
    }

    @objc private func rightFolderMenuAction(_ sender: NSButton) {
        presentFolderPickerMenu(forLeft: false, anchor: sender)
    }

    private func presentFolderPickerMenu(forLeft: Bool, anchor: NSView) {
        let menu = NSMenu()
        let browse = NSMenuItem(
            title: L("选择其他文件夹…", "Choose Folder…"),
            action: forLeft ? #selector(browseLeftFolder) : #selector(browseRightFolder),
            keyEquivalent: ""
        )
        browse.target = self
        browse.image = NSImage(systemSymbolName: "folder.badge.plus", accessibilityDescription: nil)
        menu.addItem(browse)

        let openDirs = openWorkspaceDirectoriesProvider?() ?? []
        if !openDirs.isEmpty {
            menu.addItem(.separator())
            let header = NSMenuItem(title: L("工作区已打开的目录", "Open Workspace Folders"), action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            for dir in openDirs {
                let item = NSMenuItem(
                    title: "\(dir.lastPathComponent) — \(dir.path)",
                    action: forLeft ? #selector(pickLeftOpenDir(_:)) : #selector(pickRightOpenDir(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = dir
                item.state = (forLeft ? leftURL : rightURL) == dir ? .on : .off
                menu.addItem(item)
            }
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.maxY + 4), in: anchor)
    }

    @objc private func browseLeftFolder() { chooseFolder(isLeft: true) }
    @objc private func browseRightFolder() { chooseFolder(isLeft: false) }

    @objc private func pickLeftOpenDir(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        leftURL = url.standardizedFileURL
        updatePathButtons()
        onDirectoriesChanged?(leftURL, rightURL)
        runComparison()
    }

    @objc private func pickRightOpenDir(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        rightURL = url.standardizedFileURL
        updatePathButtons()
        onDirectoriesChanged?(leftURL, rightURL)
        runComparison()
    }

    private func chooseFolder(isLeft: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = isLeft ? leftURL : rightURL
        panel.prompt = L("选择", "Choose")
        let handler: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard resp == .OK, let url = panel.url, let self else { return }
            if isLeft {
                self.leftURL = url.standardizedFileURL
            } else {
                self.rightURL = url.standardizedFileURL
            }
            self.updatePathButtons()
            self.onDirectoriesChanged?(self.leftURL, self.rightURL)
            self.runComparison()
        }
        if let win = view.window {
            panel.beginSheetModal(for: win, completionHandler: handler)
        } else {
            handler(panel.runModal())
        }
    }

    @objc private func filterSegmentChanged() {
        filterMode = FilterMode(rawValue: filterSegmented.selectedSegment) ?? .allDiffs
        applyFilterAndReload()
    }

    @objc private func optionChanged() {
        options.compareContentHash = (hashCheckbox.state == .on)
        options.ignoreCommonNoise = (noiseCheckbox.state == .on)
        options.includeHiddenFiles = (hiddenCheckbox.state == .on)
        runComparison()
    }

    @objc private func syncModeChanged() {
        updateSyncModeHint()
    }

    func controlTextDidChange(_ obj: Notification) {
        guard (obj.object as? NSSearchField) === searchField else { return }
        searchQuery = searchField.stringValue
        applyFilterAndReload()
    }

    @objc private func previewAndSyncAction() {
        guard let summary, !isSyncing else { return }
        let mode = DirectorySyncMode(rawValue: syncModePopup.indexOfSelectedItem) ?? .leftToRightUpdate
        let plan = DirectoryDiffService.buildSyncPlan(
            entries: summary.entries,
            leftRoot: leftURL,
            rightRoot: rightURL,
            mode: mode
        )

        let alert = NSAlert()
        if plan.operations.isEmpty {
            alert.alertStyle = plan.skippedConflictCount > 0 ? .warning : .informational
            if plan.skippedConflictCount > 0 {
                alert.messageText = L("存在 \(plan.skippedConflictCount) 项冲突需手动处理", "\(plan.skippedConflictCount) Conflict(s) Require Manual Review")
                alert.informativeText = L(
                    "「\(mode.title)」无法自动判断修改时间相近但内容不同的 \(plan.skippedConflictCount) 个文件，请直接在列表中查看差异并手动选择同步方向。",
                    "“\(mode.title)” skipped \(plan.skippedConflictCount) item(s) with different content and similar timestamps. Review them in the list and copy manually."
                )
            } else {
                alert.messageText = L("当前模式下无需同步", "Nothing to Sync")
                alert.informativeText = L("「\(mode.title)」下没有需要复制或更新的项目。", "No items need copying or updating under “\(mode.title)”.")
            }
            alert.addButton(withTitle: L("好的", "OK"))
            if let win = view.window { alert.beginSheetModal(for: win) } else { alert.runModal() }
            return
        }

        alert.alertStyle = (plan.trashCount > 0 || plan.skippedConflictCount > 0) ? .warning : .informational
        alert.messageText = L("确认执行「\(mode.title)」？", "Confirm “\(mode.title)”?")

        var lines: [String] = []
        if plan.copyToRightCount > 0 {
            lines.append(L("• 复制到右侧：\(plan.copyToRightCount) 项", "• Copy to Right: \(plan.copyToRightCount) item(s)"))
        }
        if plan.copyToLeftCount > 0 {
            lines.append(L("• 复制到左侧：\(plan.copyToLeftCount) 项", "• Copy to Left: \(plan.copyToLeftCount) item(s)"))
        }
        if plan.overwriteCount > 0 {
            lines.append(L("• 其中覆盖同名旧文件：\(plan.overwriteCount) 项", "• Including overwrites: \(plan.overwriteCount) item(s)"))
        }
        if plan.trashCount > 0 {
            lines.append(L("• 移入废纸篓（右侧多余项）：\(plan.trashCount) 项", "• Move to Trash (extra on Right): \(plan.trashCount) item(s)"))
        }
        if plan.skippedConflictCount > 0 {
            lines.append(L("• 跳过冲突项（需手动决定方向）：\(plan.skippedConflictCount) 项", "• Skipped conflicts (manual review): \(plan.skippedConflictCount) item(s)"))
        }
        let sizeStr = Self.byteFormatter.string(fromByteCount: plan.totalTransferBytes)
        lines.append(L("• 预计传输体积：\(sizeStr)", "• Estimated transfer: \(sizeStr)"))

        alert.informativeText = lines.joined(separator: "\n")
        alert.addButton(withTitle: L("开始同步", "Start Sync"))
        alert.addButton(withTitle: L("取消", "Cancel"))

        let runSync: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard resp == .alertFirstButtonReturn, let self else { return }
            self.executeSync(plan)
        }
        if let win = view.window {
            alert.beginSheetModal(for: win, completionHandler: runSync)
        } else {
            runSync(alert.runModal())
        }
    }

    private func executeSync(_ plan: SyncActionPlan) {
        isSyncing = true
        syncExecuteButton.isEnabled = false
        compareButton.isEnabled = false
        spinner.isHidden = false
        spinner.startAnimation(nil)
        summaryLabel.stringValue = L("正在同步 \(plan.operations.count) 项…", "Syncing \(plan.operations.count) item(s)…")

        Task { [weak self] in
            let res = await DirectoryDiffService.executeSyncPlan(plan)
            guard let self else { return }
            self.isSyncing = false
            self.runComparison()
            if res.failedCount > 0 {
                let errAlert = NSAlert()
                errAlert.alertStyle = .warning
                errAlert.messageText = L("同步完成，但有 \(res.failedCount) 项失败", "Sync finished with \(res.failedCount) error(s)")
                errAlert.informativeText = res.firstError ?? ""
                errAlert.addButton(withTitle: L("好的", "OK"))
                if let win = self.view.window {
                    errAlert.beginSheetModal(for: win, completionHandler: nil)
                } else {
                    errAlert.runModal()
                }
            }
        }
    }

    @objc private func tableDoubleClicked() {
        let row = tableView.clickedRow
        guard filteredEntries.indices.contains(row) else { return }
        let entry = filteredEntries[row]
        openFileDiffIfPossible(entry)
    }

    private func openFileDiffIfPossible(_ entry: DirectoryDiffEntry) {
        guard !entry.isDirectory, let l = entry.leftURL, let r = entry.rightURL else { return }
        FileDiffWindowController.present(leftURL: l, rightURL: r) { [weak self] in
            self?.runComparison()
        }
    }

    @objc private func inlineCopyToRightClicked(_ sender: NSButton) {
        let row = tableView.row(for: sender)
        guard filteredEntries.indices.contains(row) else { return }
        copySingleEntry(filteredEntries[row], toRight: true)
    }

    @objc private func inlineCopyToLeftClicked(_ sender: NSButton) {
        let row = tableView.row(for: sender)
        guard filteredEntries.indices.contains(row) else { return }
        copySingleEntry(filteredEntries[row], toRight: false)
    }

    @objc private func inlineDiffClicked(_ sender: NSButton) {
        let row = tableView.row(for: sender)
        guard filteredEntries.indices.contains(row) else { return }
        openFileDiffIfPossible(filteredEntries[row])
    }

    private func copySingleEntry(_ entry: DirectoryDiffEntry, toRight: Bool) {
        let lRoot = leftURL
        let rRoot = rightURL
        Task { [weak self] in
            do {
                try await DirectoryDiffService.copySingleEntry(entry, toRight: toRight, leftRoot: lRoot, rightRoot: rRoot)
                self?.runComparison()
            } catch {
                NSSound.beep()
            }
        }
    }

    private func buildContextMenu(forRow row: Int) -> NSMenu? {
        guard filteredEntries.indices.contains(row) else { return nil }
        let entry = filteredEntries[row]
        let menu = NSMenu()
        menu.autoenablesItems = false

        if !entry.isDirectory, entry.leftURL != nil, entry.rightURL != nil {
            let diffItem = NSMenuItem(title: L("并排查看文件差异…", "Compare Files Side-by-Side…"), action: #selector(ctxDiff(_:)), keyEquivalent: "")
            diffItem.target = self
            diffItem.representedObject = entry
            menu.addItem(diffItem)
            menu.addItem(.separator())
        }

        if entry.leftURL != nil {
            let copyR = NSMenuItem(title: L("复制到右侧 (→)", "Copy to Right (→)"), action: #selector(ctxCopyRight(_:)), keyEquivalent: "")
            copyR.target = self
            copyR.representedObject = entry
            menu.addItem(copyR)
        }
        if entry.rightURL != nil {
            let copyL = NSMenuItem(title: L("复制到左侧 (←)", "Copy to Left (←)"), action: #selector(ctxCopyLeft(_:)), keyEquivalent: "")
            copyL.target = self
            copyL.representedObject = entry
            menu.addItem(copyL)
        }

        menu.addItem(.separator())

        if let l = entry.leftURL {
            let revealL = NSMenuItem(title: L("在 Finder X 中定位左侧项", "Reveal Left Item in Finder X"), action: #selector(ctxReveal(_:)), keyEquivalent: "")
            revealL.target = self
            revealL.representedObject = l
            menu.addItem(revealL)
        }
        if let r = entry.rightURL {
            let revealR = NSMenuItem(title: L("在 Finder X 中定位右侧项", "Reveal Right Item in Finder X"), action: #selector(ctxReveal(_:)), keyEquivalent: "")
            revealR.target = self
            revealR.representedObject = r
            menu.addItem(revealR)
        }

        return menu
    }

    @objc private func ctxDiff(_ sender: NSMenuItem) {
        guard let entry = sender.representedObject as? DirectoryDiffEntry else { return }
        openFileDiffIfPossible(entry)
    }

    @objc private func ctxCopyRight(_ sender: NSMenuItem) {
        guard let entry = sender.representedObject as? DirectoryDiffEntry else { return }
        copySingleEntry(entry, toRight: true)
    }

    @objc private func ctxCopyLeft(_ sender: NSMenuItem) {
        guard let entry = sender.representedObject as? DirectoryDiffEntry else { return }
        copySingleEntry(entry, toRight: false)
    }

    @objc private func ctxReveal(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        if let onRevealInFinderX {
            onRevealInFinderX(url.deletingLastPathComponent(), [url])
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    @objc private func settingsDidChange() {
        compareButton.title = L("重新对比", "Compare")
        hashCheckbox.title = L("内容校验 (SHA-256)", "Content Hash")
        noiseCheckbox.title = L("忽略 .git / node_modules", "Ignore .git / node_modules")
        hiddenCheckbox.title = L("含隐藏文件", "Hidden Files")
        searchField.placeholderString = L("过滤路径或文件名…", "Filter path or name…")
        syncExecuteButton.title = L("预览并同步…", "Preview & Sync…")
        for mode in FilterMode.allCases {
            filterSegmented.setLabel(mode.title, forSegment: mode.rawValue)
        }
        updatePathButtons()
        updateSyncModeHint()
        tableView.reloadData()
    }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        filteredEntries.count
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = tableView.selectedRow
        guard filteredEntries.indices.contains(row) else {
            pathFooter.setURL(nil)
            return
        }
        let entry = filteredEntries[row]
        pathFooter.setURL(entry.leftURL ?? entry.rightURL)
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard filteredEntries.indices.contains(row), let id = tableColumn?.identifier else { return nil }
        let entry = filteredEntries[row]

        switch id {
        case ColID.path:
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? DiffPathCellView) ?? {
                let v = DiffPathCellView()
                v.identifier = id
                return v
            }()
            let symbol = entry.isDirectory ? "folder.fill" : "doc.text"
            cell.iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            cell.iconView.contentTintColor = entry.isDirectory ? .controlAccentColor : .secondaryLabelColor
            cell.pathLabel.stringValue = entry.relativePath
            cell.toolTip = entry.relativePath
            return cell

        case ColID.leftMeta:
            return makeMetaCell(tableView: tableView, id: id, size: entry.leftSize, date: entry.leftModified, isDir: entry.isDirectory, exists: entry.leftURL != nil)

        case ColID.rightMeta:
            return makeMetaCell(tableView: tableView, id: id, size: entry.rightSize, date: entry.rightModified, isDir: entry.isDirectory, exists: entry.rightURL != nil)

        case ColID.status:
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? SpaceStatusBadgeCell) ?? {
                let v = SpaceStatusBadgeCell()
                v.identifier = id
                return v
            }()
            cell.configure(text: entry.status.badgeText, color: badgeColor(for: entry.status), tooltip: nil)
            return cell

        case ColID.actions:
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? DiffQuickActionsCellView) ?? {
                let v = DiffQuickActionsCellView()
                v.identifier = id
                v.toRightButton.target = self
                v.toRightButton.action = #selector(inlineCopyToRightClicked(_:))
                v.toLeftButton.target = self
                v.toLeftButton.action = #selector(inlineCopyToLeftClicked(_:))
                v.diffButton.target = self
                v.diffButton.action = #selector(inlineDiffClicked(_:))
                return v
            }()
            cell.toRightButton.isHidden = (entry.leftURL == nil || entry.status == .same)
            cell.toLeftButton.isHidden = (entry.rightURL == nil || entry.status == .same)
            cell.diffButton.isHidden = (entry.isDirectory || entry.leftURL == nil || entry.rightURL == nil)
            return cell

        default:
            return nil
        }
    }

    private func makeMetaCell(tableView: NSTableView, id: NSUserInterfaceItemIdentifier, size: Int64?, date: Date?, isDir: Bool, exists: Bool) -> NSView {
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
            let v = NSTableCellView()
            v.identifier = id
            let tf = NSTextField(labelWithString: "")
            tf.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            tf.lineBreakMode = .byTruncatingTail
            tf.translatesAutoresizingMaskIntoConstraints = false
            v.textField = tf
            v.addSubview(tf)
            NSLayoutConstraint.activate([
                tf.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 4),
                tf.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -4),
                tf.centerYAnchor.constraint(equalTo: v.centerYAnchor)
            ])
            return v
        }()

        if !exists {
            cell.textField?.stringValue = "—"
            cell.textField?.textColor = .tertiaryLabelColor
        } else {
            let sizePart = isDir ? L("文件夹", "Folder") : Self.byteFormatter.string(fromByteCount: size ?? 0)
            let datePart = date.map { Self.dateFormatter.string(from: $0) } ?? ""
            cell.textField?.stringValue = datePart.isEmpty ? sizePart : "\(sizePart) · \(datePart)"
            cell.textField?.textColor = .secondaryLabelColor
        }
        return cell
    }

    private func badgeColor(for status: DiffEntryStatus) -> NSColor {
        switch status {
        case .leftOnly: return .systemBlue
        case .rightOnly: return .systemPurple
        case .leftNewer: return .systemTeal
        case .rightNewer: return .systemOrange
        case .different: return .systemRed
        case .same: return .secondaryLabelColor
        }
    }
}

// MARK: - Table Cell Subviews

@MainActor
private final class DiffPathCellView: NSTableCellView {
    let iconView = NSImageView()
    let pathLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 14).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 14).isActive = true

        pathLabel.font = .systemFont(ofSize: 12, weight: .regular)
        pathLabel.textColor = .labelColor
        pathLabel.lineBreakMode = .byTruncatingMiddle

        let row = NSStackView(views: [iconView, pathLabel])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            row.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }
}

@MainActor
private final class DiffQuickActionsCellView: NSTableCellView {
    let toRightButton = NSButton()
    let toLeftButton = NSButton()
    let diffButton = NSButton()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)

        toRightButton.image = NSImage(systemSymbolName: "arrow.right.circle", accessibilityDescription: L("复制到右侧", "Copy to Right"))?.withSymbolConfiguration(cfg)
        toRightButton.bezelStyle = .inline
        toRightButton.isBordered = false
        toRightButton.contentTintColor = .controlAccentColor
        toRightButton.toolTip = L("复制到右侧 (→)", "Copy to Right (→)")

        toLeftButton.image = NSImage(systemSymbolName: "arrow.left.circle", accessibilityDescription: L("复制到左侧", "Copy to Left"))?.withSymbolConfiguration(cfg)
        toLeftButton.bezelStyle = .inline
        toLeftButton.isBordered = false
        toLeftButton.contentTintColor = .systemOrange
        toLeftButton.toolTip = L("复制到左侧 (←)", "Copy to Left (←)")

        diffButton.image = NSImage(systemSymbolName: "doc.text.magnifyingglass", accessibilityDescription: L("查看差异", "Diff"))?.withSymbolConfiguration(cfg)
        diffButton.bezelStyle = .inline
        diffButton.isBordered = false
        diffButton.contentTintColor = .secondaryLabelColor
        diffButton.toolTip = L("并排查看文件内容差异", "Compare File Contents Side-by-Side")

        let row = NSStackView(views: [toRightButton, toLeftButton, diffButton])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            row.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }
}

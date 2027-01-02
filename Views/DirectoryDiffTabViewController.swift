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

    private enum FilterMode: Int, CaseIterable, Sendable {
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
        static let leftSide = NSUserInterfaceItemIdentifier("diffLeftSide")
        static let centerStatus = NSUserInterfaceItemIdentifier("diffCenterStatus")
        static let rightSide = NSUserInterfaceItemIdentifier("diffRightSide")
    }

    private let leftSideLabel = NSTextField(labelWithString: L("左", "L"))
    private let leftBreadcrumbBar = BreadcrumbBarView()
    private let leftPickerButton = SpacePillButton(title: "", symbol: "chevron.down", tone: .subtle)
    private let leftPathContainer = NSView()
    private let swapButton = SpacePillButton(title: "", symbol: "arrow.left.arrow.right", tone: .subtle)
    private let rightSideLabel = NSTextField(labelWithString: L("右", "R"))
    private let rightBreadcrumbBar = BreadcrumbBarView()
    private let rightPickerButton = SpacePillButton(title: "", symbol: "chevron.down", tone: .subtle)
    private let rightPathContainer = NSView()
    private let compareButton = SpacePillButton(title: L("开始对比", "Start Compare"), symbol: "play.fill", tone: .accent)

    private let filterSegmented = NSSegmentedControl()
    private let hashCheckbox = NSButton(checkboxWithTitle: L("内容校验 (SHA-256)", "Content Hash"), target: nil, action: nil)
    private let noiseCheckbox = NSButton(checkboxWithTitle: L("忽略 .git / node_modules", "Ignore .git / node_modules"), target: nil, action: nil)
    private let hiddenCheckbox = NSButton(checkboxWithTitle: L("含隐藏文件", "Hidden Files"), target: nil, action: nil)
    private let searchField = FinderSearchField(style: .compact)

    private let summaryLabel = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()
    private let scanMotion = ScanMotionController()

    private let tableCard = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true)
    private let scrollView = ColumnFittingScrollView()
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
    private var scanGeneration = 0
    private var hasCompleteSummary = false
    private var presentationActive = true
    private var latestProgress: DirectoryDiffProgress?
    private var filterTask: Task<Void, Never>?
    private var filterGeneration = 0

    // Provisional rows are informative only; writing/mirroring requires a completed
    // comparison of both trees, not a left-only or partial progress snapshot.
    private var canWriteDiff: Bool { hasCompleteSummary && !isScanning && !isSyncing }

    private var isScanning = false
    private var isSyncing = false
    private var syncTask: Task<Void, Never>?
    private var syncGeneration = 0

    private static var byteFormatter: ByteCountFormatter { DisplayFormatters.fileByteFormatter }
    private static var dateFormatter: DateFormatter { DisplayFormatters.shortDateTimeFormatter }

    init(leftURL: URL, rightURL: URL) {
        self.leftURL = leftURL.standardizedFileURL
        self.rightURL = rightURL.standardizedFileURL
        super.init(nibName: nil, bundle: nil)
        self.options.includeHiddenFiles = AppSettings.shared.showHiddenFilesGlobal
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        scanTask?.cancel()
        syncTask?.cancel()
        filterTask?.cancel()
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
        enterIdleState(message: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsDidChange(_:)), name: .appSettingsDidChange, object: nil
        )
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        resizeSplitColumns()
    }

    func updateFolders(left: URL, right: URL) {
        guard !isSyncing else { return }
        self.leftURL = left.standardizedFileURL
        self.rightURL = right.standardizedFileURL
        if isViewLoaded {
            stopComparison(silent: true)
            updatePathButtons()
            enterIdleState(message: L("目录已更新，点击「开始对比」开始扫描差异", "Folders updated — click Start Compare to scan"))
        }
        onDirectoriesChanged?(leftURL, rightURL)
    }

    func stopComparison(silent: Bool = false) {
        let wasScanning = isScanning
        if isSyncing {
            syncTask?.cancel()
            hasCompleteSummary = false
        }
        scanGeneration &+= 1
        if wasScanning { hasCompleteSummary = false }
        latestProgress = nil
        scanTask?.cancel()
        scanTask = nil
        isScanning = false
        if isViewLoaded {
            scanMotion.cancelScan()
            updateCompareButtonState()
            syncExecuteButton.isEnabled = canWriteDiff && (summary?.totalDiffCount ?? 0) > 0
            if wasScanning { tableView.reloadData() }
            if !silent && wasScanning {
                summaryLabel.textColor = .secondaryLabelColor
                summaryLabel.stringValue = L("已停止对比，点击「开始对比」可重新扫描", "Comparison stopped — click Start Compare to rescan")
                if filteredEntries.isEmpty {
                    emptyStateLabel.stringValue = L("已停止对比，点击上方「开始对比」开始扫描差异", "Comparison stopped — click Start Compare above")
                    emptyStateLabel.isHidden = false
                }
            }
        }
    }

    // MARK: - UI Setup

    private func configurePathContainer(
        container: NSView,
        badgeLabel: NSTextField,
        breadcrumb: BreadcrumbBarView,
        pickerButton: SpacePillButton,
        pickerAction: Selector,
        onNavigate: @escaping (URL) -> Void
    ) {
        container.translatesAutoresizingMaskIntoConstraints = false
        container.setContentHuggingPriority(.defaultLow, for: .horizontal)
        container.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        badgeLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
        badgeLabel.textColor = .secondaryLabelColor
        badgeLabel.alignment = .center
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.setContentHuggingPriority(.required, for: .horizontal)
        badgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        breadcrumb.setActive(true)
        breadcrumb.onNavigate = onNavigate
        breadcrumb.translatesAutoresizingMaskIntoConstraints = false
        breadcrumb.setContentHuggingPriority(.defaultLow, for: .horizontal)
        breadcrumb.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        pickerButton.target = self
        pickerButton.action = pickerAction
        pickerButton.toolTip = L("选择文件夹或工作区已打开的目录", "Choose Folder or Open Workspace Folder")
        pickerButton.translatesAutoresizingMaskIntoConstraints = false
        pickerButton.setContentHuggingPriority(.required, for: .horizontal)
        pickerButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        container.addSubview(badgeLabel)
        container.addSubview(breadcrumb)
        container.addSubview(pickerButton)

        NSLayoutConstraint.activate([
            container.heightAnchor.constraint(equalToConstant: 28),
            badgeLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 2),
            badgeLabel.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            badgeLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 16),

            breadcrumb.leadingAnchor.constraint(equalTo: badgeLabel.trailingAnchor, constant: 5),
            breadcrumb.trailingAnchor.constraint(equalTo: pickerButton.leadingAnchor, constant: -5),
            breadcrumb.topAnchor.constraint(equalTo: container.topAnchor),
            breadcrumb.bottomAnchor.constraint(equalTo: container.bottomAnchor),

            pickerButton.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            pickerButton.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            pickerButton.widthAnchor.constraint(equalToConstant: 28),
            pickerButton.heightAnchor.constraint(equalToConstant: 26)
        ])
    }

    private func setupUI() {
        // 1. Top Folder Pickers Row (Editable Workspace-Style Left / Swap / Right / Start Compare)
        configurePathContainer(
            container: leftPathContainer,
            badgeLabel: leftSideLabel,
            breadcrumb: leftBreadcrumbBar,
            pickerButton: leftPickerButton,
            pickerAction: #selector(leftFolderMenuAction(_:))
        ) { [weak self] url in
            self?.setLeftFolder(url)
        }

        swapButton.target = self
        swapButton.action = #selector(swapFoldersAction)
        swapButton.toolTip = L("互换左右目录", "Swap Left & Right Folders")
        swapButton.translatesAutoresizingMaskIntoConstraints = false
        swapButton.setContentHuggingPriority(.required, for: .horizontal)
        swapButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        configurePathContainer(
            container: rightPathContainer,
            badgeLabel: rightSideLabel,
            breadcrumb: rightBreadcrumbBar,
            pickerButton: rightPickerButton,
            pickerAction: #selector(rightFolderMenuAction(_:))
        ) { [weak self] url in
            self?.setRightFolder(url)
        }

        compareButton.target = self
        compareButton.action = #selector(compareAction)
        compareButton.translatesAutoresizingMaskIntoConstraints = false
        compareButton.setContentHuggingPriority(.required, for: .horizontal)
        compareButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        let pathRow = NSStackView(views: [leftPathContainer, swapButton, rightPathContainer, compareButton])
        pathRow.orientation = .horizontal
        pathRow.alignment = .centerY
        pathRow.distribution = .fill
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

        hashCheckbox.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        hashCheckbox.state = options.compareContentHash ? .on : .off
        hashCheckbox.target = self
        hashCheckbox.action = #selector(optionChanged)

        noiseCheckbox.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        noiseCheckbox.state = options.ignoreCommonNoise ? .on : .off
        noiseCheckbox.target = self
        noiseCheckbox.action = #selector(optionChanged)

        hiddenCheckbox.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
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

        summaryLabel.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        summaryLabel.textColor = .secondaryLabelColor
        summaryLabel.lineBreakMode = .byTruncatingMiddle
        summaryLabel.stringValue = L("准备对比…", "Ready to compare…")

        let summaryRow = NSStackView(views: [spinner, summaryLabel])
        summaryRow.orientation = .horizontal
        summaryRow.alignment = .centerY
        summaryRow.spacing = 6
        summaryRow.translatesAutoresizingMaskIntoConstraints = false

        // 4. Main Split Comparison Table inside Rounded Card (Left | Center Status & Actions | Right)
        tableCard.translatesAutoresizingMaskIntoConstraints = false

        let leftCol = NSTableColumn(identifier: ColID.leftSide)
        leftCol.title = L("左侧目录", "Left Folder")
        leftCol.width = 360
        leftCol.minWidth = 120
        leftCol.resizingMask = .userResizingMask

        let centerCol = NSTableColumn(identifier: ColID.centerStatus)
        centerCol.title = L("差异状态 & 快捷操作", "Status & Sync")
        centerCol.width = 166
        centerCol.minWidth = 152
        centerCol.maxWidth = 190
        centerCol.resizingMask = .userResizingMask

        let rightCol = NSTableColumn(identifier: ColID.rightSide)
        rightCol.title = L("右侧目录", "Right Folder")
        rightCol.width = 360
        rightCol.minWidth = 120
        rightCol.resizingMask = .userResizingMask

        tableView.addTableColumn(leftCol)
        tableView.addTableColumn(centerCol)
        tableView.addTableColumn(rightCol)
        tableView.rowHeight = 38
        tableView.usesAlternatingRowBackgroundColors = false
        tableView.gridStyleMask = [.solidVerticalGridLineMask, .solidHorizontalGridLineMask]
        tableView.gridColor = NSColor.separatorColor.withAlphaComponent(0.28)
        tableView.backgroundColor = .clear
        tableView.columnAutoresizingStyle = .noColumnAutoresizing
        tableView.dataSource = self
        tableView.delegate = self
        tableView.doubleAction = #selector(tableDoubleClicked)
        tableView.target = self
        tableView.menuProvider = { [weak self] row in
            self?.buildContextMenu(forRow: row)
        }

        scrollView.documentView = tableView
        scrollView.onViewportWidthChange = { [weak self] in self?.resizeSplitColumns() }
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        emptyStateLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .medium)
        emptyStateLabel.textColor = LiquidGlassTokens.readableSecondaryText
        emptyStateLabel.alignment = .center
        emptyStateLabel.isHidden = true
        emptyStateLabel.translatesAutoresizingMaskIntoConstraints = false

        tableCard.addSubview(scrollView)
        tableCard.addSubview(emptyStateLabel)
        tableCard.addSubview(pathFooter)
        scanMotion.bindSpinner(spinner)
        scanMotion.attachProgressBar(to: tableCard, edge: .top, height: 3)
        scanMotion.attachAura(to: tableCard, height: 42)

        // 5. Bottom Sync Bar
        syncModePopup.controlSize = .small
        syncModePopup.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        for mode in DirectorySyncMode.allCases {
            syncModePopup.addItem(withTitle: mode.title)
        }
        syncModePopup.target = self
        syncModePopup.action = #selector(syncModeChanged)

        syncHintLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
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
            swapButton.widthAnchor.constraint(equalToConstant: 32),
            swapButton.heightAnchor.constraint(equalToConstant: 28),
            compareButton.heightAnchor.constraint(equalToConstant: 28),
            leftPathContainer.widthAnchor.constraint(equalTo: rightPathContainer.widthAnchor),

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

    private func resizeSplitColumns() {
        let totalWidth = scrollView.contentView.bounds.width
        guard totalWidth > 360 else { return }
        let centerWidth: CGFloat = 166
        let spacing = MaintenanceTableColumnFit.nativeOverhead(of: tableView)
        let sideWidth = max(120, floor((totalWidth - centerWidth - spacing) * 0.5))
        tableView.tableColumn(withIdentifier: ColID.leftSide)?.width = sideWidth
        tableView.tableColumn(withIdentifier: ColID.centerStatus)?.width = centerWidth
        tableView.tableColumn(withIdentifier: ColID.rightSide)?.width = sideWidth
    }

    private func updatePathButtons() {
        leftBreadcrumbBar.update(url: leftURL)
        rightBreadcrumbBar.update(url: rightURL)
        tableView.tableColumn(withIdentifier: ColID.leftSide)?.title = L("左侧：", "Left: ") + leftURL.lastPathComponent
        tableView.tableColumn(withIdentifier: ColID.rightSide)?.title = L("右侧：", "Right: ") + rightURL.lastPathComponent
    }

    private func updateCompareButtonState() {
        if isSyncing {
            compareButton.title = L("取消同步", "Cancel Sync")
            compareButton.setSymbol("stop.fill")
            compareButton.tone = .subtle
            compareButton.isEnabled = true
        } else if isScanning {
            compareButton.title = L("停止对比", "Stop")
            compareButton.setSymbol("stop.fill")
            compareButton.tone = .subtle
            compareButton.isEnabled = true
        } else if summary != nil {
            compareButton.title = L("重新对比", "Recompare")
            compareButton.setSymbol("arrow.clockwise")
            compareButton.tone = .accent
            compareButton.isEnabled = !isSyncing
        } else {
            compareButton.title = L("开始对比", "Start Compare")
            compareButton.setSymbol("play.fill")
            compareButton.tone = .accent
            compareButton.isEnabled = !isSyncing
        }
    }

    private func enterIdleState(message: String?) {
        hasCompleteSummary = false
        filterGeneration &+= 1
        filterTask?.cancel()
        filterTask = nil
        summary = nil
        filteredEntries = []
        tableView.reloadData()
        pathFooter.setURL(nil)
        scanMotion.cancelScan()
        syncExecuteButton.isEnabled = false
        summaryLabel.textColor = .secondaryLabelColor
        summaryLabel.stringValue = message ?? L("已就绪：确认左右目录路径后，点击「开始对比」", "Ready: confirm Left & Right paths, then click Start Compare")
        emptyStateLabel.stringValue = L("确认上方左右目录路径（可点击路径空白处直接输入）后，点击「开始对比」开始扫描差异", "Confirm Left & Right paths above (click path bar to type), then click Start Compare")
        emptyStateLabel.isHidden = false
        updateCompareButtonState()
    }

    private func updateSyncModeHint() {
        let mode = DirectorySyncMode(rawValue: syncModePopup.indexOfSelectedItem) ?? .leftToRightUpdate
        syncHintLabel.stringValue = mode.detailDescription
    }

    // MARK: - Comparison & Real-Time Streaming

    func runComparison() {
        guard !isSyncing else { return }
        scanTask?.cancel()
        scanGeneration &+= 1
        let generation = scanGeneration
        hasCompleteSummary = false
        isScanning = true
        latestProgress = nil
        filterGeneration &+= 1
        filterTask?.cancel()
        filterTask = nil
        if presentationActive {
            tableView.reloadData() // disable old row write affordances immediately
            scanMotion.beginScan(indeterminate: true)
            updateCompareButtonState()
            syncExecuteButton.isEnabled = false
            emptyStateLabel.isHidden = true
            summaryLabel.textColor = .secondaryLabelColor
            summaryLabel.stringValue = L("正在扫描左侧目录…", "Scanning left folder…")
        }

        let l = leftURL
        let r = rightURL
        let opts = options
        let onProgress: @Sendable (DirectoryDiffProgress) -> Void = { [weak self] progress in
            guard let self else { return }
            Task { @MainActor in
                guard self.isScanning, self.scanGeneration == generation else { return }
                self.handleLiveProgress(progress)
            }
        }

        scanTask = Task { [weak self] in
            let result = await DirectoryDiffService.compare(leftRoot: l, rightRoot: r, options: opts) { progress in
                onProgress(progress)
            }
            guard !Task.isCancelled, let self, self.scanGeneration == generation else { return }
            self.scanTask = nil
            self.isScanning = false
            self.hasCompleteSummary = result.canSynchronize
            self.summary = result
            self.latestProgress = nil
            if self.presentationActive { self.presentCompletedSummary(result, animate: true) }
        }
    }

    /// Hidden/minimized tabs keep their intentional scan/sync worker, but no longer
    /// redraw tables or run progress animations until presentation resumes.
    func setPresentationActive(_ active: Bool) {
        guard presentationActive != active else { return }
        presentationActive = active
        guard isViewLoaded else { return }
        if !active {
            filterGeneration &+= 1
            filterTask?.cancel()
            filterTask = nil
            scanMotion.cancelScan()
            return
        }
        updateCompareButtonState()
        syncExecuteButton.isEnabled = canWriteDiff && (summary?.totalDiffCount ?? 0) > 0
        if isScanning {
            scanMotion.beginScan(indeterminate: true)
            if let latestProgress { handleLiveProgress(latestProgress) }
            else {
                summaryLabel.stringValue = L("正在扫描目录…", "Scanning folders…")
                tableView.reloadData()
            }
        } else if isSyncing {
            scanMotion.beginScan(indeterminate: true)
        } else if hasCompleteSummary, let summary {
            presentCompletedSummary(summary, animate: false)
        } else {
            applyFilterAndReload(preserveScroll: true)
        }
    }

    private func presentCompletedSummary(_ result: DirectoryDiffSummary, animate: Bool) {
        if animate { scanMotion.finishScan() } else { scanMotion.cancelScan() }
        updateCompareButtonState()
        syncExecuteButton.isEnabled = canWriteDiff && result.totalDiffCount > 0
        let ms = String(format: "%.2fs", result.elapsedSeconds)
        if !result.canSynchronize {
            summaryLabel.stringValue = L("扫描不完整、根目录重叠或已变化，已禁止同步。请重新对比。", "Incomplete comparison, overlapping or changed roots; sync blocked. Compare again.")
            summaryLabel.textColor = .systemOrange
        } else if result.totalDiffCount == 0 {
            summaryLabel.stringValue = L(
                "两个目录完全一致（共 \(result.sameCount) 项 · \(ms)）",
                "Directories are identical (\(result.sameCount) items · \(ms))"
            )
            summaryLabel.textColor = .systemGreen
        } else {
            summaryLabel.stringValue = L(
                "共 \(result.totalDiffCount) 处差异：仅左侧 \(result.leftOnlyCount) · 仅右侧 \(result.rightOnlyCount) · 不同/较新 \(result.differentCount) · 一致 \(result.sameCount)（\(ms)）",
                "\(result.totalDiffCount) diffs: Left only \(result.leftOnlyCount) · Right only \(result.rightOnlyCount) · Changed \(result.differentCount) · Identical \(result.sameCount) (\(ms))"
            )
            summaryLabel.textColor = .secondaryLabelColor
        }
        applyFilterAndReload()
    }

    private func handleLiveProgress(_ progress: DirectoryDiffProgress) {
        latestProgress = progress
        if let partial = progress.partialSummary { summary = partial }
        guard presentationActive else { return }
        let tail = progress.currentPath.map { " · \($0)" } ?? ""
        switch progress.phase {
        case .scanningLeft:
            scanMotion.updateProgress(fraction: nil)
            summaryLabel.stringValue = L(
                "正在扫描左侧（已发现 \(progress.leftScannedCount) 项）\(tail)",
                "Scanning Left (\(progress.leftScannedCount) items)\(tail)"
            )
        case .scanningRight:
            scanMotion.updateProgress(fraction: nil)
            summaryLabel.stringValue = L(
                "正在扫描右侧并实时比对（左 \(progress.leftScannedCount) · 右 \(progress.rightScannedCount)）\(tail)",
                "Scanning Right & diffing live (L \(progress.leftScannedCount) · R \(progress.rightScannedCount))\(tail)"
            )
        case .comparing:
            if progress.totalToCompare > 0 {
                let frac = min(0.98, max(0.05, Double(progress.comparedCount) / Double(progress.totalToCompare)))
                scanMotion.updateProgress(fraction: frac)
            }
            summaryLabel.stringValue = L(
                "正在逐项比对差异（\(progress.comparedCount) / \(progress.totalToCompare)）\(tail)",
                "Comparing items (\(progress.comparedCount) / \(progress.totalToCompare))\(tail)"
            )
        }
        if progress.partialSummary != nil { applyFilterAndReload(preserveScroll: true) }
    }

    private func applyFilterAndReload(preserveScroll: Bool = false) {
        guard presentationActive else { return }
        filterGeneration &+= 1
        let generation = filterGeneration
        filterTask?.cancel()
        filterTask = nil
        guard let summary else {
            filteredEntries = []
            tableView.reloadData()
            return
        }
        let mode = filterMode
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filter: @Sendable () -> [DirectoryDiffEntry] = {
            var output: [DirectoryDiffEntry] = []
            for entry in summary.entries {
                if Task.isCancelled { return [] }
                switch mode {
                case .allDiffs:
                    guard entry.status.isDifference else { continue }
                case .leftOnly:
                    guard entry.status == .leftOnly else { continue }
                case .rightOnly:
                    guard entry.status == .rightOnly else { continue }
                case .modified:
                    guard entry.status == .leftNewer || entry.status == .rightNewer || entry.status == .different else { continue }
                case .allIncludingSame:
                    break
                }
                if !query.isEmpty && !entry.relativePath.lowercased().contains(query) { continue }
                output.append(entry)
            }
            return output
        }

        if summary.entries.count > 2000 {
            // Large completed scans filter off-main. Cancelling a previous request
            // stops the worker, and a generation prevents late result publication.
            let worker = Task.detached(priority: .userInitiated, operation: filter)
            filterTask = Task { [weak self] in
                let entries = await withTaskCancellationHandler(operation: {
                    await worker.value
                }, onCancel: { worker.cancel() })
                guard !Task.isCancelled, let self, self.filterGeneration == generation else { return }
                self.filterTask = nil
                self.installFilteredEntries(entries, summary: summary, preserveScroll: preserveScroll)
            }
        } else {
            installFilteredEntries(filter(), summary: summary, preserveScroll: preserveScroll)
        }
    }

    private func installFilteredEntries(_ entries: [DirectoryDiffEntry], summary: DirectoryDiffSummary, preserveScroll: Bool) {
        let prevScrollOrigin = scrollView.contentView.bounds.origin
        let selectedPath = filteredEntries.indices.contains(tableView.selectedRow)
            ? filteredEntries[tableView.selectedRow].relativePath : nil
        filteredEntries = entries
        emptyStateLabel.isHidden = !entries.isEmpty || isScanning
        if entries.isEmpty && !isScanning {
            if summary.totalDiffCount == 0 && filterMode != .allIncludingSame {
                emptyStateLabel.stringValue = L("两个目录没有任何差异，已完全一致", "No differences found — folders are identical")
            } else {
                emptyStateLabel.stringValue = L("当前筛选条件下无匹配项", "No matching items for the current filter")
            }
        }
        tableView.reloadData()
        if let selectedPath, let row = entries.firstIndex(where: { $0.relativePath == selectedPath }) {
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        } else {
            tableView.deselectAll(nil)
            pathFooter.setURL(nil)
        }
        // Restore the previous offset when asked; otherwise keep the current one.
        // Either way clamp it, since a shorter filtered/rescanned list can leave the
        // clip below the new document end and show a blank viewport.
        tableView.layoutSubtreeIfNeeded()
        scrollView.layoutSubtreeIfNeeded()
        let clip = scrollView.contentView
        let target = preserveScroll ? prevScrollOrigin : clip.bounds.origin
        let clamped = clip.constrainBoundsRect(NSRect(origin: target, size: clip.bounds.size)).origin
        if abs(clamped.x - clip.bounds.minX) > 0.5 || abs(clamped.y - clip.bounds.minY) > 0.5 {
            clip.scroll(to: clamped)
            scrollView.reflectScrolledClipView(clip)
        }
    }

    // MARK: - Actions

    @objc private func compareAction() {
        if isSyncing {
            syncTask?.cancel()
            compareButton.isEnabled = false
            summaryLabel.stringValue = L("正在取消同步…", "Cancelling sync…")
        } else if isScanning {
            stopComparison()
        } else {
            runComparison()
        }
    }

    private func setLeftFolder(_ url: URL) {
        guard !isSyncing else { return }
        let target = url.standardizedFileURL
        guard target != leftURL else { return }
        leftURL = target
        stopComparison(silent: true)
        updatePathButtons()
        onDirectoriesChanged?(leftURL, rightURL)
        enterIdleState(message: L("左侧目录已更新，点击「开始对比」开始扫描差异", "Left folder updated — click Start Compare to scan"))
    }

    private func setRightFolder(_ url: URL) {
        guard !isSyncing else { return }
        let target = url.standardizedFileURL
        guard target != rightURL else { return }
        rightURL = target
        stopComparison(silent: true)
        updatePathButtons()
        onDirectoriesChanged?(leftURL, rightURL)
        enterIdleState(message: L("右侧目录已更新，点击「开始对比」开始扫描差异", "Right folder updated — click Start Compare to scan"))
    }

    @objc private func swapFoldersAction() {
        let oldLeft = leftURL
        leftURL = rightURL
        rightURL = oldLeft
        stopComparison(silent: true)
        updatePathButtons()
        onDirectoriesChanged?(leftURL, rightURL)
        enterIdleState(message: L("已互换左右目录，点击「开始对比」开始扫描差异", "Swapped Left & Right folders — click Start Compare to scan"))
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
        setLeftFolder(url)
    }

    @objc private func pickRightOpenDir(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        setRightFolder(url)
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
                self.setLeftFolder(url)
            } else {
                self.setRightFolder(url)
            }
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
        if summary != nil || isScanning {
            stopComparison(silent: true)
            enterIdleState(message: L("对比选项已变更，点击「开始对比」按新选项扫描", "Options changed — click Start Compare to rescan"))
        }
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
        guard canWriteDiff, let summary else { return }
        let generation = scanGeneration
        let mode = DirectorySyncMode(rawValue: syncModePopup.indexOfSelectedItem) ?? .leftToRightUpdate
        let plan = DirectoryDiffService.buildSyncPlan(
            entries: summary.entries,
            leftRoot: leftURL,
            rightRoot: rightURL,
            mode: mode,
            leftSnapshot: summary.leftRootSnapshot,
            rightSnapshot: summary.rightRootSnapshot
        )

        let alert = Self.syncPlanAlert(plan)
        if plan.operations.isEmpty {
            if let win = view.window { alert.beginSheetModal(for: win) } else { alert.runModal() }
            return
        }

        let runSync: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard resp == .alertFirstButtonReturn, let self,
                  self.canWriteDiff, self.scanGeneration == generation else { return }
            self.executeSync(plan)
        }
        if let win = view.window {
            alert.beginSheetModal(for: win, completionHandler: runSync)
        } else {
            runSync(alert.runModal())
        }
    }

    @MainActor
    static func syncPlanAlert(_ plan: SyncActionPlan) -> NSAlert {
        let mode = plan.mode
        let alert = NSAlert()
        if plan.operations.isEmpty {
            alert.alertStyle = (plan.skippedConflictCount + plan.skippedSafetyCount) > 0 ? .warning : .informational
            if plan.skippedSafetyCount > 0 {
                alert.messageText = L("部分项目已被安全保护", "Items Protected by Safety Checks")
                alert.informativeText = L("目录或项目身份无法确认，已跳过 \(plan.skippedSafetyCount) 项。请重新对比后处理。", "Could not verify items; \(plan.skippedSafetyCount) skipped. Compare again.")
            } else if plan.skippedConflictCount > 0 {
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
            return alert
        }

        // Replacing or removing existing files needs explicit confirmation;
        // preserve Return as the normal shortcut for copy-only plans.
        let style: NSAlert.Style = (plan.trashCount > 0 || plan.overwriteCount > 0) ? .critical
            : (plan.skippedConflictCount > 0 || plan.skippedSafetyCount > 0) ? .warning : .informational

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
        if plan.skippedSafetyCount > 0 {
            lines.append(L("• 安全保护跳过：\(plan.skippedSafetyCount) 项", "• Protected items skipped: \(plan.skippedSafetyCount)"))
        }
        let sizeStr = Self.byteFormatter.string(fromByteCount: plan.totalTransferBytes)
        lines.append(L("• 预计传输体积：\(sizeStr)", "• Estimated transfer: \(sizeStr)"))

        return AlertPresenter.confirmationAlert(
            title: L("确认执行「\(mode.title)」？", "Confirm “\(mode.title)”?"),
            message: lines.joined(separator: "\n"),
            confirmTitle: L("开始同步", "Start Sync"), style: style)

    }

    private func executeSync(_ plan: SyncActionPlan) {
        guard canWriteDiff else { return }
        isSyncing = true
        syncGeneration &+= 1
        let syncID = syncGeneration
        tableView.reloadData()
        syncExecuteButton.isEnabled = false
        updateCompareButtonState()
        scanMotion.beginScan(indeterminate: true)
        summaryLabel.stringValue = L("正在同步 \(plan.operations.count) 项…", "Syncing \(plan.operations.count) item(s)…")

        syncTask = Task { [weak self] in
            let res = await DirectoryDiffService.executeSyncPlan(plan)
            guard let self, self.syncGeneration == syncID else { return }
            self.syncTask = nil
            self.isSyncing = false
            self.hasCompleteSummary = false
            if self.view.window != nil { self.runComparison() }
            if let window = self.view.window, (res.failedCount > 0 || res.cancelled || res.skippedSafetyCount > 0) {
                AlertPresenter.showWarning(
                    title: res.cancelled ? L("同步已取消", "Sync Cancelled") : L("同步有未完成项目", "Sync Has Uncompleted Items"),
                    message: L("成功：\(res.succeededCount) · 失败：\(res.failedCount) · 取消：\(res.cancelledCount) · 安全跳过：\(res.skippedSafetyCount)\n\(res.firstError ?? "")",
                               "Succeeded: \(res.succeededCount) · Failed: \(res.failedCount) · Cancelled: \(res.cancelledCount) · Protected: \(res.skippedSafetyCount)\n\(res.firstError ?? "")"),
                    in: window
                )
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
        // A menu can outlive a scan or a path change. Use only an entry verified
        // against the current completed summary, and serialize write operations.
        guard canWriteDiff, let current = summary?.entries.first(where: {
            $0.relativePath == entry.relativePath && $0.leftURL == entry.leftURL && $0.rightURL == entry.rightURL
        }), current.status.isDifference, (toRight ? current.leftURL : current.rightURL) != nil else { return }
        guard let snapshot = summary else { return }
        let lRoot = leftURL
        let rRoot = rightURL
        isSyncing = true
        syncGeneration &+= 1
        let syncID = syncGeneration
        syncExecuteButton.isEnabled = false
        updateCompareButtonState()
        tableView.reloadData()
        syncTask = Task { [weak self] in
            do {
                try await DirectoryDiffService.copySingleEntry(current, toRight: toRight, leftRoot: lRoot, rightRoot: rRoot,
                                                               comparedEntries: snapshot.entries, leftSnapshot: snapshot.leftRootSnapshot,
                                                               rightSnapshot: snapshot.rightRootSnapshot)
                guard let self, self.syncGeneration == syncID else { return }
                self.syncTask = nil
                self.isSyncing = false
                self.hasCompleteSummary = false
                if self.view.window != nil { self.runComparison() }
            } catch {
                guard let self, self.syncGeneration == syncID else { return }
                self.syncTask = nil
                self.isSyncing = false
                self.hasCompleteSummary = false
                self.updateCompareButtonState()
                self.syncExecuteButton.isEnabled = false
                self.tableView.reloadData()
                if self.view.window != nil {
                    AlertPresenter.showWarning(title: L("复制未完成，请重新对比", "Copy Uncompleted — Compare Again"),
                                               message: error.localizedDescription, in: self.view.window)
                }
            }
        }
    }

    private func buildContextMenu(forRow row: Int) -> NSMenu? {
        guard filteredEntries.indices.contains(row) else { return nil }
        let entry = filteredEntries[row]
        let menu = NSMenu()
        menu.autoenablesItems = false

        if !entry.isDirectory, entry.leftURL != nil, entry.rightURL != nil {
            let diffItem = NSMenuItem(title: L("查看文件 Git Diff / 并排差异…", "Compare Files (Git Diff / Side-by-Side)…"), action: #selector(ctxDiff(_:)), keyEquivalent: "")
            diffItem.target = self
            diffItem.representedObject = entry
            menu.addItem(diffItem)
            menu.addItem(.separator())
        }

        if canWriteDiff, entry.status.isDifference, entry.leftURL != nil {
            let copyR = NSMenuItem(title: L("复制到右侧 (→)", "Copy to Right (→)"), action: #selector(ctxCopyRight(_:)), keyEquivalent: "")
            copyR.target = self
            copyR.representedObject = entry
            menu.addItem(copyR)
        }
        if canWriteDiff, entry.status.isDifference, entry.rightURL != nil {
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

    @objc private func settingsDidChange(_ note: Notification) {
        guard note.affectsSettingsDomain(.appearance, .language, .typography, .fileBrowser) else { return }
        leftSideLabel.stringValue = L("左", "L")
        rightSideLabel.stringValue = L("右", "R")
        leftPickerButton.toolTip = L("选择文件夹或工作区已打开的目录", "Choose Folder or Open Workspace Folder")
        rightPickerButton.toolTip = L("选择文件夹或工作区已打开的目录", "Choose Folder or Open Workspace Folder")
        leftBreadcrumbBar.refreshLocalization()
        rightBreadcrumbBar.refreshLocalization()
        updateCompareButtonState()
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

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let rv = tableView.reusableRowView(SplitDiffRowView())
        rv.status = filteredEntries.indices.contains(row) ? filteredEntries[row].status : .same
        rv.needsDisplay = true
        return rv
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
        case ColID.leftSide:
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? DiffSplitSideCellView) ?? {
                let v = DiffSplitSideCellView()
                v.identifier = id
                return v
            }()
            cell.configure(
                exists: entry.leftURL != nil,
                relativePath: entry.relativePath,
                isDirectory: entry.leftIsDirectory,
                size: entry.leftSize,
                date: entry.leftModified,
                highlightColor: sideTintColor(for: entry.status, isLeft: true),
                byteFormatter: Self.byteFormatter,
                dateFormatter: Self.dateFormatter
            )
            cell.toolTip = entry.leftURL?.path ?? L("左侧不存在此项", "Missing on Left")
            return cell

        case ColID.centerStatus:
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? DiffCenterStatusCellView) ?? {
                let v = DiffCenterStatusCellView()
                v.identifier = id
                v.toRightButton.target = self
                v.toRightButton.action = #selector(inlineCopyToRightClicked(_:))
                v.toLeftButton.target = self
                v.toLeftButton.action = #selector(inlineCopyToLeftClicked(_:))
                v.diffButton.target = self
                v.diffButton.action = #selector(inlineDiffClicked(_:))
                return v
            }()
            cell.configure(
                badgeText: entry.status.badgeText,
                badgeColor: badgeColor(for: entry.status),
                canCopyToRight: canWriteDiff && entry.leftURL != nil && entry.status != .same,
                canCopyToLeft: canWriteDiff && entry.rightURL != nil && entry.status != .same,
                canDiff: !entry.isDirectory && entry.leftURL != nil && entry.rightURL != nil
            )
            return cell

        case ColID.rightSide:
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? DiffSplitSideCellView) ?? {
                let v = DiffSplitSideCellView()
                v.identifier = id
                return v
            }()
            cell.configure(
                exists: entry.rightURL != nil,
                relativePath: entry.relativePath,
                isDirectory: entry.rightIsDirectory,
                size: entry.rightSize,
                date: entry.rightModified,
                highlightColor: sideTintColor(for: entry.status, isLeft: false),
                byteFormatter: Self.byteFormatter,
                dateFormatter: Self.dateFormatter
            )
            cell.toolTip = entry.rightURL?.path ?? L("右侧不存在此项", "Missing on Right")
            return cell

        default:
            return nil
        }
    }

    private func sideTintColor(for status: DiffEntryStatus, isLeft: Bool) -> NSColor? {
        switch status {
        case .leftOnly:
            return isLeft ? NSColor.systemBlue.withAlphaComponent(0.08) : nil
        case .rightOnly:
            return isLeft ? nil : NSColor.systemPurple.withAlphaComponent(0.08)
        case .leftNewer:
            return isLeft ? NSColor.systemGreen.withAlphaComponent(0.09) : NSColor.systemOrange.withAlphaComponent(0.06)
        case .rightNewer:
            return isLeft ? NSColor.systemOrange.withAlphaComponent(0.06) : NSColor.systemGreen.withAlphaComponent(0.09)
        case .different:
            return NSColor.systemRed.withAlphaComponent(0.07)
        case .same:
            return nil
        }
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

// MARK: - Split Table Row & Cell Subviews

private final class SplitDiffRowView: NSTableRowView {
    var status: DiffEntryStatus = .same

    override func drawBackground(in dirtyRect: NSRect) {
        if isSelected {
            super.drawBackground(in: dirtyRect)
            return
        }
        // Subtle zebra tint for identical rows; differences get side-specific cell tints
        if status == .same {
            NSColor.clear.setFill()
            bounds.fill()
        }
    }
}

@MainActor
private final class DiffSplitSideCellView: NSTableCellView {
    private let iconView = NSImageView()
    private let pathLabel = NSTextField(labelWithString: "")
    private let metaLabel = NSTextField(labelWithString: "")
    private let missingLabel = NSTextField(labelWithString: "—")
    private let contentStack = NSStackView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 16).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 16).isActive = true

        pathLabel.font = .systemFont(ofSize: 12, weight: .medium)
        pathLabel.textColor = .labelColor
        pathLabel.lineBreakMode = .byTruncatingMiddle

        metaLabel.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular)
        metaLabel.textColor = .secondaryLabelColor
        metaLabel.lineBreakMode = .byTruncatingTail

        let textStack = NSStackView(views: [pathLabel, metaLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1
        textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        contentStack.orientation = .horizontal
        contentStack.alignment = .centerY
        contentStack.spacing = 7
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(iconView)
        contentStack.addArrangedSubview(textStack)
        addSubview(contentStack)

        missingLabel.font = .systemFont(ofSize: 12, weight: .regular)
        missingLabel.textColor = LiquidGlassTokens.readableSecondaryText
        missingLabel.alignment = .center
        missingLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(missingLabel)

        NSLayoutConstraint.activate([
            contentStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            contentStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            contentStack.centerYAnchor.constraint(equalTo: centerYAnchor),

            missingLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            missingLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }

    func configure(
        exists: Bool,
        relativePath: String,
        isDirectory: Bool,
        size: Int64?,
        date: Date?,
        highlightColor: NSColor?,
        byteFormatter: ByteCountFormatter,
        dateFormatter: DateFormatter
    ) {
        layer?.backgroundColor = highlightColor?.cgColor ?? NSColor.clear.cgColor
        contentStack.isHidden = !exists
        missingLabel.isHidden = exists
        guard exists else { return }

        let symbol = isDirectory ? "folder.fill" : "doc.text"
        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        iconView.contentTintColor = isDirectory ? .controlAccentColor : .secondaryLabelColor
        pathLabel.stringValue = relativePath
        let sizePart = isDirectory ? L("文件夹", "Folder") : byteFormatter.string(fromByteCount: size ?? 0)
        let datePart = date.map { dateFormatter.string(from: $0) } ?? ""
        metaLabel.stringValue = datePart.isEmpty ? sizePart : "\(sizePart) · \(datePart)"
    }
}

@MainActor
private final class DiffCenterStatusCellView: NSTableCellView {
    private let badgePill = NSView()
    private let badgeLabel = NSTextField(labelWithString: "")
    let toRightButton = NSButton()
    let toLeftButton = NSButton()
    let diffButton = NSButton()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        badgePill.wantsLayer = true
        badgePill.layer?.cornerRadius = 5
        badgePill.layer?.cornerCurve = .continuous
        badgePill.translatesAutoresizingMaskIntoConstraints = false

        badgeLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
        badgeLabel.alignment = .center
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgePill.addSubview(badgeLabel)

        let cfg = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)

        toRightButton.image = NSImage(systemSymbolName: "arrow.right.circle.fill", accessibilityDescription: L("复制到右侧", "Copy to Right"))?.withSymbolConfiguration(cfg)
        toRightButton.bezelStyle = .inline
        toRightButton.isBordered = false
        toRightButton.contentTintColor = .controlAccentColor
        toRightButton.toolTip = L("复制到右侧 (→)", "Copy to Right (→)")

        toLeftButton.image = NSImage(systemSymbolName: "arrow.left.circle.fill", accessibilityDescription: L("复制到左侧", "Copy to Left"))?.withSymbolConfiguration(cfg)
        toLeftButton.bezelStyle = .inline
        toLeftButton.isBordered = false
        toLeftButton.contentTintColor = .systemOrange
        toLeftButton.toolTip = L("复制到左侧 (←)", "Copy to Left (←)")

        diffButton.image = NSImage(systemSymbolName: "doc.text.magnifyingglass", accessibilityDescription: L("查看 Git Diff", "Git Diff"))?.withSymbolConfiguration(cfg)
        diffButton.bezelStyle = .inline
        diffButton.isBordered = false
        diffButton.contentTintColor = .secondaryLabelColor
        diffButton.toolTip = L("查看文件 Git Diff / 并排差异", "Compare File Contents (Git Diff)")

        let actionsStack = NSStackView(views: [toRightButton, diffButton, toLeftButton])
        actionsStack.orientation = .horizontal
        actionsStack.alignment = .centerY
        actionsStack.spacing = 6

        let stack = NSStackView(views: [badgePill, actionsStack])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            badgeLabel.topAnchor.constraint(equalTo: badgePill.topAnchor, constant: 1.5),
            badgeLabel.bottomAnchor.constraint(equalTo: badgePill.bottomAnchor, constant: -1.5),
            badgeLabel.leadingAnchor.constraint(equalTo: badgePill.leadingAnchor, constant: 6),
            badgeLabel.trailingAnchor.constraint(equalTo: badgePill.trailingAnchor, constant: -6),

            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }

    func configure(badgeText: String, badgeColor: NSColor, canCopyToRight: Bool, canCopyToLeft: Bool, canDiff: Bool) {
        badgeLabel.stringValue = badgeText
        badgeLabel.textColor = badgeColor
        badgePill.layer?.backgroundColor = badgeColor.withAlphaComponent(0.14).cgColor
        toRightButton.isHidden = !canCopyToRight
        toLeftButton.isHidden = !canCopyToLeft
        diffButton.isHidden = !canDiff
    }
}

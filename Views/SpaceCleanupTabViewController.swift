import AppKit
import Foundation
import QuartzCore

// MARK: - Stat Card View (Spacedrive HeroStats Inspired)

private final class SpaceStatCardView: NSView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let valueLabel = NSTextField(labelWithString: "—")
    private let subtitleLabel = NSTextField(labelWithString: "")

    init(title: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.borderWidth = 1

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 11, weight: .medium)
        titleLabel.textColor = .secondaryLabelColor
        titleLabel.lineBreakMode = .byTruncatingTail

        valueLabel.font = .monospacedDigitSystemFont(ofSize: 18, weight: .semibold)
        valueLabel.textColor = .labelColor
        valueLabel.lineBreakMode = .byTruncatingTail

        subtitleLabel.font = .systemFont(ofSize: 10.5)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.lineBreakMode = .byTruncatingTail

        let stack = NSStackView(views: [titleLabel, valueLabel, subtitleLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 3
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12)
        ])
        updateColors()
    }

    required init?(coder: NSCoder) { nil }

    func update(title: String? = nil, value: String, subtitle: String, accentColor: NSColor? = nil) {
        if let title { titleLabel.stringValue = title }
        valueLabel.stringValue = value
        valueLabel.textColor = accentColor ?? .labelColor
        subtitleLabel.stringValue = subtitle
        subtitleLabel.toolTip = subtitle
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(isDark ? 0.42 : 0.65).cgColor
            layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.6).cgColor
        }
    }
}

// MARK: - Custom Table for Keyboard & Context Menu

private final class SpaceCleanupTableView: NSTableView {
    var onKeyDown: ((NSEvent) -> Bool)?
    var menuProvider: ((Int) -> NSMenu?)?

    override func keyDown(with event: NSEvent) {
        if onKeyDown?(event) != true { super.keyDown(with: event) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        window?.makeFirstResponder(self)
        let row = row(at: convert(event.locationInWindow, from: nil))
        if row >= 0, !selectedRowIndexes.contains(row) {
            selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        return menuProvider?(row)
    }
}

// MARK: - Full-Width Space & Cleanup Tab ViewController

@MainActor
final class SpaceCleanupTabViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    let spaceAnalysis = PaneSpaceAnalysis()
    private(set) var currentDirectory: URL
    private var backHistory: [URL] = []
    private var forwardHistory: [URL] = []

    var onOpenInWorkspace: ((URL, [URL]) -> Void)?
    var onSelectionChanged: (() -> Void)?
    var onDirectoryChanged: ((URL) -> Void)?

    private enum PrimarySection: Int {
        case systemStatus = 0
        case junkCleanup = 1
        case spaceAnalysis = 2
        case appUninstaller = 3
        case orphanLeftovers = 4
        case menuBar = 5
    }

    // Header controls (used in Space Analysis section)
    private let headerBar = NSStackView()
    private let backButton = NSButton()
    private let forwardButton = NSButton()
    private let upButton = NSButton()
    private let breadcrumbBar = BreadcrumbBarView()
    private let volumePopup = NSPopUpButton()
    private let openInWorkspaceButton = SpacePillButton(tone: .subtle)
    private let scanButton = SpacePillButton(tone: .accent)
    private let spinner = NSProgressIndicator()
    private var mountedVolumes: [(name: String, url: URL)] = []

    // Overview strip
    private let volumeLabel = NSTextField(labelWithString: "")
    private let volumeBar = VolumeCapacityBar()
    private let cardsStack = NSStackView()
    private let dirSizeCard = SpaceStatCardView(title: L("当前目录占用", "Folder Size"))
    private let filesCard = SpaceStatCardView(title: L("扫描状态与文件数", "Files & Status"))
    private let cleanableCard = SpaceStatCardView(title: L("可清理候选估算", "Cleanup Candidates"))
    private let freeSpaceCard = SpaceStatCardView(title: L("当前卷可用空间", "Volume Available"))

    private static var primarySectionTitles: [String] {
        [
            L("系统状态", "System Status"),
            L("垃圾清理", "Junk Cleanup"),
            L("空间分析", "Space Analysis"),
            L("应用卸载", "Uninstall Apps"),
            L("已删应用残留", "Orphan Leftovers"),
            L("菜单栏", "Menu Bar")
        ]
    }

    private static var spaceSubCategoryTitles: [String] {
        DirectorySpaceReport.Category.allCases.map(\.title)
    }

    // Primary section bar + Space Analysis sub-category bar + filter
    private let primaryModeBar = SpaceCategoryPillBar(titles: SpaceCleanupTabViewController.primarySectionTitles)
    private let categoryBar = SpaceCategoryPillBar(titles: SpaceCleanupTabViewController.spaceSubCategoryTitles)
    private let subModeRow = NSStackView()
    private let filterField = NSSearchField()
    private let reasonBanner = NSTextField(wrappingLabelWithString: "")

    // Space Analysis idle landing card (no auto-scan on entry)
    private let analysisIdleCard = SpaceRoundedCardView(cornerRadius: 12, showsBorder: true)
    private let analysisIdlePathLabel = NSTextField(labelWithString: "")
    private let analysisStartButton = SpacePillButton(title: L("开始分析空间", "Start Space Analysis"), symbol: "chart.pie.fill", tone: .accent)

    // Content area (lazily instantiated per section to keep launch/idle memory minimal)
    private let topSection = NSStackView()
    private var junkCleanupView: JunkCleanupView?
    private let contentSplit = NSSplitView()
    private let treemapView = SpaceTreemapView()
    private let tableCard = SpaceRoundedCardView(cornerRadius: 10, showsBorder: true)
    private let tableScroll = NSScrollView()
    private let tableView = SpaceCleanupTableView()
    private let buildPreviewView = SpaceBuildContentsPreviewView()
    private var appUninstallerView: AppUninstallerView?
    private var orphanLeftoversView: OrphanLeftoversView?
    private var systemStatusView: SystemStatusDashboardView?
    private var menuBarManagerView: MenuBarManagerView?

    // Contextual action toolbar (positioned above table)
    private let cleanupBar = SpaceRoundedCardView(cornerRadius: 10, showsBorder: true)
    private let cleanupSummaryLabel = NSTextField(labelWithString: "")
    private let selectRecommendedButton = SpacePillButton(tone: .accent)
    private let clearChecksButton = SpacePillButton(tone: .subtle)
    private let revealButton = SpacePillButton(tone: .subtle)
    private let trashCheckedButton = SpacePillButton(tone: .destructive)

    private enum BuildStatusFilter {
        case all, idleOnly, activeOnly
    }

    private enum TableSortMode {
        case sizeDesc, sizeAsc, ageDesc, ageAsc, nameAsc
    }

    private var entries: [DirectorySpaceReport.Entry] = []
    private var checkedURLs: Set<URL> = []
    private var maximumBytes: Int64 = 1
    private var filterText = ""
    private var buildStatusFilter: BuildStatusFilter = .all
    private var tableSortMode: TableSortMode = .sizeDesc

    private var activeSection: PrimarySection {
        PrimarySection(rawValue: primaryModeBar.selectedIndex) ?? .systemStatus
    }

    private var isJunkCleanupTab: Bool { activeSection == .junkCleanup }
    private var isSpaceAnalysisTab: Bool { activeSection == .spaceAnalysis }
    private var isAppUninstallerTab: Bool { activeSection == .appUninstaller }
    private var isOrphanLeftoversTab: Bool { activeSection == .orphanLeftovers }
    private var isSystemStatusTab: Bool { activeSection == .systemStatus }
    private var isMenuBarTab: Bool { activeSection == .menuBar }

    private var category: DirectorySpaceReport.Category {
        let idx = max(0, min(categoryBar.selectedIndex, DirectorySpaceReport.Category.allCases.count - 1))
        return DirectorySpaceReport.Category.allCases[idx]
    }

    private var isCleanupCategory: Bool {
        switch category {
        case .oldDownloads, .installers, .buildProducts: return true
        case .children, .largeFiles: return false
        }
    }

    var selectedSpaceEntries: [DirectorySpaceReport.Entry] {
        guard isSpaceAnalysisTab else { return [] }
        return tableView.selectedRowIndexes.compactMap { entries.indices.contains($0) ? entries[$0] : nil }
    }

    var selectedFileItems: [FileItem] {
        selectedSpaceEntries.compactMap(\.availableItem)
    }

    func openAppUninstaller(selecting appURL: URL? = nil) {
        primaryModeBar.select(index: PrimarySection.appUninstaller.rawValue, animated: true)
        primarySectionChanged()
        if let appURL {
            ensureAppUninstallerView().focusApp(at: appURL)
        }
    }

    private var isTabActive = false
    private var idleReclaimTask: Task<Void, Never>?

    func setTabActive(_ active: Bool) {
        guard isTabActive != active else { return }
        isTabActive = active
        if active {
            idleReclaimTask?.cancel()
            idleReclaimTask = nil
            if isSystemStatusTab { ensureSystemStatusView().startMonitoring() }
            if isMenuBarTab { ensureMenuBarManagerView().startMonitoring() }
        } else {
            systemStatusView?.stopMonitoring()
            menuBarManagerView?.stopMonitoring()
            scheduleIdleMemoryReclaim()
        }
    }

    /// Releases inactive heavy subviews and cached space scan trees 30s after leaving the tab
    /// so long-running memory footprint drops back to baseline without interrupting active scans.
    private func scheduleIdleMemoryReclaim() {
        idleReclaimTask?.cancel()
        idleReclaimTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            guard let self, !self.isTabActive else { return }
            if !self.spaceAnalysis.isScanning {
                self.spaceAnalysis.leave(self.currentDirectory, discard: true)
            }
            if let v = self.junkCleanupView, !v.isScanning {
                v.removeFromSuperview()
                self.junkCleanupView = nil
            }
            if let v = self.appUninstallerView, !v.isScanning {
                v.removeFromSuperview()
                self.appUninstallerView = nil
            }
            if let v = self.orphanLeftoversView, !v.isScanning {
                v.removeFromSuperview()
                self.orphanLeftoversView = nil
            }
            if let v = self.menuBarManagerView {
                v.stopMonitoring()
                v.removeFromSuperview()
                self.menuBarManagerView = nil
            }
        }
    }

    func stopAllScans() {
        spaceAnalysis.stop()
        junkCleanupView?.stopScan()
        appUninstallerView?.stopScan()
        orphanLeftoversView?.stopScan()
        systemStatusView?.stopMonitoring()
        menuBarManagerView?.stopMonitoring()
    }

    init(initialURL: URL) {
        self.currentDirectory = initialURL.standardizedFileURL
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        self.view = NSView()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
        populateVolumes()
        spaceAnalysis.onChange = { [weak self] in
            self?.refreshUI()
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsDidChange), name: .appSettingsDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(directoryContentsChanged(_:)), name: .directoryContentsDidChange, object: nil
        )
        openDirectory(currentDirectory, pushHistory: false)
        if isTabActive && isSystemStatusTab {
            ensureSystemStatusView().startMonitoring()
        }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        DispatchQueue.main.async { [weak self] in
            self?.ensureBalancedSplitIfNeeded()
        }
    }

    private func ensureBalancedSplitIfNeeded() {
        let totalWidth = contentSplit.bounds.width
        guard totalWidth > 260 else { return }
        if !treemapView.isHidden {
            let leftWidth = treemapView.frame.width
            if leftWidth < 120 || leftWidth > totalWidth - 200 {
                contentSplit.setPosition(round(totalWidth * 0.46), ofDividerAt: 0)
            }
        } else if !buildPreviewView.isHidden {
            let rightWidth = buildPreviewView.frame.width
            if rightWidth < 180 || rightWidth > totalWidth - 260 {
                contentSplit.setPosition(round(totalWidth * 0.62), ofDividerAt: 1)
            }
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func openDirectory(_ url: URL, pushHistory: Bool = true) {
        let target = url.standardizedFileURL
        if pushHistory && target != currentDirectory {
            backHistory.append(currentDirectory)
            forwardHistory.removeAll()
        }
        currentDirectory = target
        checkedURLs.removeAll()
        breadcrumbBar.update(url: target)
        backButton.isEnabled = !backHistory.isEmpty
        forwardButton.isEnabled = !forwardHistory.isEmpty
        upButton.isEnabled = target.deletingLastPathComponent().standardizedFileURL != target
        syncVolumeSelection()
        onDirectoryChanged?(target)
        spaceAnalysis.open(target, forceRescan: false)
        refreshUI()
    }

    func focusEntry(_ entry: DirectorySpaceReport.Entry) {
        guard entry.availableItem != nil else {
            NSSound.beep()
            return
        }
        primaryModeBar.select(index: PrimarySection.spaceAnalysis.rawValue, animated: true)
        systemStatusView?.stopMonitoring()
        categoryBar.select(index: 0, animated: true)
        if !filterText.isEmpty {
            filterText = ""
            filterField.stringValue = ""
        }
        refreshUI()
        let target = entry.url.standardizedFileURL
        if let row = entries.firstIndex(where: { $0.url.standardizedFileURL == target }) {
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            tableView.scrollRowToVisible(row)
            treemapView.updateSelection([target])
            onSelectionChanged?()
        }
    }

    func previewSelected() {
        let urls = selectedFileItems.map(\.url)
        guard !urls.isEmpty else { return }
        FilePreviewController.shared.toggle(urls, relativeTo: view.window)
    }

    func revealSelectedInWorkspace() {
        guard let url = selectedFileItems.first?.url else { return }
        onOpenInWorkspace?(url.deletingLastPathComponent(), [url])
    }

    // MARK: - UI Construction

    private func setupUI() {
        // 1. Primary section switcher + search filter
        primaryModeBar.onSelect = { [weak self] _ in
            self?.primarySectionChanged()
        }

        filterField.controlSize = .small
        filterField.placeholderString = L("筛选路径或名称…", "Filter path or name…")
        filterField.delegate = self
        filterField.target = self
        filterField.action = #selector(filterChanged)
        filterField.sendsSearchStringImmediately = true
        filterField.widthAnchor.constraint(equalToConstant: 210).isActive = true

        let primarySpacer = NSView()
        primarySpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let primaryRow = NSStackView(views: [primaryModeBar, primarySpacer, filterField])
        primaryRow.orientation = .horizontal
        primaryRow.alignment = .centerY
        primaryRow.spacing = 10

        // 2. Volume bar
        volumeLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        volumeLabel.textColor = .secondaryLabelColor
        volumeBar.translatesAutoresizingMaskIntoConstraints = false
        volumeBar.heightAnchor.constraint(equalToConstant: 6).isActive = true

        let volumeStack = NSStackView(views: [volumeLabel, volumeBar])
        volumeStack.orientation = .vertical
        volumeStack.alignment = .leading
        volumeStack.spacing = 4
        volumeLabel.widthAnchor.constraint(equalTo: volumeStack.widthAnchor).isActive = true
        volumeBar.widthAnchor.constraint(equalTo: volumeStack.widthAnchor).isActive = true

        // 3. Space Analysis directory header bar
        configureIconBtn(backButton, symbol: "chevron.left", tooltip: L("后退 (⌘[)", "Back (⌘[)"), action: #selector(goBack))
        configureIconBtn(forwardButton, symbol: "chevron.right", tooltip: L("前进 (⌘])", "Forward (⌘])"), action: #selector(goForward))
        configureIconBtn(upButton, symbol: "chevron.up", tooltip: L("上级目录 (⌘↑)", "Parent Folder (⌘↑)"), action: #selector(goUp))
        breadcrumbBar.onNavigate = { [weak self] url in self?.openDirectory(url) }
        breadcrumbBar.translatesAutoresizingMaskIntoConstraints = false

        volumePopup.controlSize = .small
        volumePopup.target = self
        volumePopup.action = #selector(volumeSelected)

        openInWorkspaceButton.title = L("新标签页打开", "Open in New Tab")
        openInWorkspaceButton.setSymbol("plus.rectangle.on.folder")
        openInWorkspaceButton.toolTip = L("在新的单工作区标签页中打开当前目录", "Open current folder in a new single-pane tab")
        openInWorkspaceButton.tone = .subtle
        openInWorkspaceButton.target = self
        openInWorkspaceButton.action = #selector(openCurrentInWorkspace)

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        scanButton.title = L("开始分析", "Start Analysis")
        scanButton.setSymbol("chart.pie")
        scanButton.tone = .accent
        scanButton.target = self
        scanButton.action = #selector(scanAction)

        for v in [backButton, forwardButton, upButton, breadcrumbBar, volumePopup, openInWorkspaceButton, spinner, scanButton] {
            headerBar.addArrangedSubview(v)
        }
        headerBar.orientation = .horizontal
        headerBar.alignment = .centerY
        headerBar.spacing = 6
        breadcrumbBar.setContentHuggingPriority(.defaultLow, for: .horizontal)
        breadcrumbBar.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        // 4. 4 Hero Stat Cards (shown when Space Analysis is active/completed)
        for v in [dirSizeCard, filesCard, cleanableCard, freeSpaceCard] {
            cardsStack.addArrangedSubview(v)
        }
        cardsStack.orientation = .horizontal
        cardsStack.distribution = .fillEqually
        cardsStack.spacing = 10

        // 5. Space Analysis secondary category bar
        categoryBar.onSelect = { [weak self] _ in
            self?.categoryChanged()
        }
        let subSpacer = NSView()
        subSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        subModeRow.addArrangedSubview(categoryBar)
        subModeRow.addArrangedSubview(subSpacer)
        subModeRow.orientation = .horizontal
        subModeRow.alignment = .centerY
        subModeRow.spacing = 10

        reasonBanner.font = .systemFont(ofSize: 11)
        reasonBanner.textColor = .secondaryLabelColor
        reasonBanner.maximumNumberOfLines = 2
        reasonBanner.setContentCompressionResistancePriority(.required, for: .vertical)
        reasonBanner.setContentHuggingPriority(.required, for: .vertical)

        // 6. Space Analysis idle landing card (active scan button)
        setupAnalysisIdleCard()

        // 7. Split view: Left Treemap + Right Table
        treemapView.onSelect = { [weak self] selected in
            guard let self else { return }
            let urls = Set(selected.map { $0.url.standardizedFileURL })
            let rows = self.entries.indices.filter { urls.contains(self.entries[$0].url.standardizedFileURL) }
            self.tableView.selectRowIndexes(IndexSet(rows), byExtendingSelection: false)
            if let first = rows.first { self.tableView.scrollRowToVisible(first) }
            self.onSelectionChanged?()
        }
        treemapView.onDoubleClick = { [weak self] entry in
            self?.handleEntryDoubleClick(entry)
        }
        treemapView.onContextMenu = { [weak self] entry in
            self?.buildContextMenu(for: [entry])
        }

        setupTable()
        tableScroll.translatesAutoresizingMaskIntoConstraints = false
        tableCard.addSubview(tableScroll)
        NSLayoutConstraint.activate([
            tableScroll.topAnchor.constraint(equalTo: tableCard.topAnchor),
            tableScroll.bottomAnchor.constraint(equalTo: tableCard.bottomAnchor),
            tableScroll.leadingAnchor.constraint(equalTo: tableCard.leadingAnchor),
            tableScroll.trailingAnchor.constraint(equalTo: tableCard.trailingAnchor)
        ])
        buildPreviewView.isHidden = true
        buildPreviewView.onDrillDown = { [weak self] url in
            guard let self else { return }
            self.categoryBar.select(index: 0, animated: true)
            self.openDirectory(url)
        }
        buildPreviewView.onRevealFile = { [weak self] url in
            self?.onOpenInWorkspace?(url.deletingLastPathComponent(), [url])
        }

        contentSplit.isVertical = true
        contentSplit.dividerStyle = .thin
        contentSplit.addArrangedSubview(treemapView)
        contentSplit.addArrangedSubview(tableCard)
        contentSplit.addArrangedSubview(buildPreviewView)
        contentSplit.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        contentSplit.setHoldingPriority(.defaultLow, forSubviewAt: 1)
        contentSplit.setHoldingPriority(.defaultLow, forSubviewAt: 2)
        contentSplit.setContentHuggingPriority(.defaultLow, for: .vertical)
        contentSplit.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        // 8. Contextual Action Bar (positioned directly above the table/treemap split)
        setupCleanupBar()

        for v in [primaryRow, volumeStack, headerBar, cardsStack, subModeRow, reasonBanner] {
            topSection.addArrangedSubview(v)
        }
        topSection.orientation = .vertical
        topSection.alignment = .leading
        topSection.spacing = 8
        topSection.setContentHuggingPriority(.required, for: .vertical)
        topSection.setContentCompressionResistancePriority(.required, for: .vertical)
        for v in [primaryRow, volumeStack, headerBar, cardsStack, subModeRow, reasonBanner] {
            v.widthAnchor.constraint(equalTo: topSection.widthAnchor).isActive = true
        }

        for v in [topSection, analysisIdleCard, cleanupBar, contentSplit] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }

        NSLayoutConstraint.activate([
            topSection.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            topSection.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            topSection.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

            analysisIdleCard.topAnchor.constraint(equalTo: topSection.bottomAnchor, constant: 8),
            analysisIdleCard.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            analysisIdleCard.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            analysisIdleCard.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12),

            cleanupBar.topAnchor.constraint(equalTo: topSection.bottomAnchor, constant: 8),
            cleanupBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            cleanupBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            cleanupBar.heightAnchor.constraint(equalToConstant: 38),

            contentSplit.topAnchor.constraint(equalTo: cleanupBar.bottomAnchor, constant: 8),
            contentSplit.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            contentSplit.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            contentSplit.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12)
        ])

        // 恢复上次选择的功能分区，仅按需实例化当前激活的那个子视图
        let savedIdx = AppStorage.spaceCleanupSectionIndex
        if savedIdx >= 0 && savedIdx < Self.primarySectionTitles.count {
            primaryModeBar.select(index: savedIdx, animated: false)
        }
        switch activeSection {
        case .systemStatus: _ = ensureSystemStatusView()
        case .junkCleanup: _ = ensureJunkCleanupView()
        case .appUninstaller: _ = ensureAppUninstallerView()
        case .orphanLeftovers: _ = ensureOrphanLeftoversView()
        case .menuBar: _ = ensureMenuBarManagerView()
        case .spaceAnalysis: break
        }
    }

    private func pinSectionView(_ sectionView: NSView) {
        sectionView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(sectionView)
        NSLayoutConstraint.activate([
            sectionView.topAnchor.constraint(equalTo: topSection.bottomAnchor, constant: 8),
            sectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            sectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            sectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12)
        ])
    }

    @discardableResult
    private func ensureJunkCleanupView() -> JunkCleanupView {
        if let existing = junkCleanupView { return existing }
        let v = JunkCleanupView()
        v.isHidden = !isJunkCleanupTab
        v.onOpenInNewTab = { [weak self] dir, sel in self?.onOpenInWorkspace?(dir, sel) }
        v.onCleanupCompleted = { [weak self] msg in
            self?.spaceAnalysis.recordTrashFeedback(msg)
            self?.refreshUI()
        }
        v.onStateChanged = { [weak self] in self?.refreshUI() }
        pinSectionView(v)
        junkCleanupView = v
        return v
    }

    @discardableResult
    private func ensureAppUninstallerView() -> AppUninstallerView {
        if let existing = appUninstallerView { return existing }
        let v = AppUninstallerView()
        v.isHidden = !isAppUninstallerTab
        v.onOpenInNewTab = { [weak self] dir, sel in self?.onOpenInWorkspace?(dir, sel) }
        v.onTrashCompleted = { [weak self] msg in
            self?.spaceAnalysis.recordTrashFeedback(msg)
            self?.refreshUI()
        }
        pinSectionView(v)
        appUninstallerView = v
        return v
    }

    @discardableResult
    private func ensureOrphanLeftoversView() -> OrphanLeftoversView {
        if let existing = orphanLeftoversView { return existing }
        let v = OrphanLeftoversView()
        v.isHidden = !isOrphanLeftoversTab
        v.onOpenInNewTab = { [weak self] dir, sel in self?.onOpenInWorkspace?(dir, sel) }
        v.onTrashCompleted = { [weak self] msg in
            self?.spaceAnalysis.recordTrashFeedback(msg)
            self?.refreshUI()
        }
        pinSectionView(v)
        orphanLeftoversView = v
        return v
    }

    @discardableResult
    private func ensureSystemStatusView() -> SystemStatusDashboardView {
        if let existing = systemStatusView { return existing }
        let v = SystemStatusDashboardView()
        v.isHidden = !isSystemStatusTab
        v.onOpenInNewTab = { [weak self] dir, sel in self?.onOpenInWorkspace?(dir, sel) }
        pinSectionView(v)
        systemStatusView = v
        return v
    }

    @discardableResult
    private func ensureMenuBarManagerView() -> MenuBarManagerView {
        if let existing = menuBarManagerView { return existing }
        let v = MenuBarManagerView()
        v.isHidden = !isMenuBarTab
        pinSectionView(v)
        menuBarManagerView = v
        return v
    }

    private func setupAnalysisIdleCard() {
        let icon = NSImageView()
        let cfg = NSImage.SymbolConfiguration(pointSize: 34, weight: .regular)
        icon.image = NSImage(systemSymbolName: "chart.pie", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        icon.contentTintColor = .controlAccentColor

        let titleLbl = NSTextField(labelWithString: L("主动分析目录空间占用", "On-Demand Disk Space Analysis"))
        titleLbl.font = .systemFont(ofSize: 18, weight: .semibold)
        titleLbl.alignment = .center

        let descLbl = NSTextField(wrappingLabelWithString: L(
            "选择需要分析的目录或磁盘卷，点击下方按钮开始多核扫描。扫描完成后可查看 Treemap 占比图、大文件、旧下载与闲置构建产物，并支持秒级下钻。",
            "Choose a folder or volume and click Start to analyze disk usage across CPU cores. View Treemap, large files, old downloads, and idle build folders."
        ))
        descLbl.font = .systemFont(ofSize: 12.5)
        descLbl.textColor = .secondaryLabelColor
        descLbl.alignment = .center
        descLbl.maximumNumberOfLines = 3

        analysisIdlePathLabel.font = .monospacedSystemFont(ofSize: 11.5, weight: .medium)
        analysisIdlePathLabel.textColor = .labelColor
        analysisIdlePathLabel.lineBreakMode = .byTruncatingMiddle
        analysisIdlePathLabel.alignment = .center

        let homeBtn = SpacePillButton(title: L("用户目录 (~)", "Home (~)"), symbol: "house", tone: .subtle)
        homeBtn.target = self
        homeBtn.action = #selector(selectQuickTargetHome)

        let rootBtn = SpacePillButton(title: "Macintosh HD (/)", symbol: "internaldrive", tone: .subtle)
        rootBtn.target = self
        rootBtn.action = #selector(selectQuickTargetRoot)

        let dlBtn = SpacePillButton(title: L("下载", "Downloads"), symbol: "arrow.down.circle", tone: .subtle)
        dlBtn.target = self
        dlBtn.action = #selector(selectQuickTargetDownloads)

        let desktopBtn = SpacePillButton(title: L("桌面", "Desktop"), symbol: "menubar.dock.rectangle", tone: .subtle)
        desktopBtn.target = self
        desktopBtn.action = #selector(selectQuickTargetDesktop)

        let quickRow = NSStackView(views: [homeBtn, rootBtn, dlBtn, desktopBtn])
        quickRow.orientation = .horizontal
        quickRow.alignment = .centerY
        quickRow.spacing = 8

        analysisStartButton.target = self
        analysisStartButton.action = #selector(startSpaceAnalysisClicked)

        let stack = NSStackView(views: [icon, titleLbl, descLbl, analysisIdlePathLabel, quickRow, analysisStartButton])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12
        stack.setCustomSpacing(6, after: titleLbl)
        stack.setCustomSpacing(14, after: descLbl)
        stack.setCustomSpacing(14, after: quickRow)
        stack.translatesAutoresizingMaskIntoConstraints = false

        analysisIdleCard.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: analysisIdleCard.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: analysisIdleCard.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: analysisIdleCard.leadingAnchor, constant: 32),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: analysisIdleCard.trailingAnchor, constant: -32),
            descLbl.widthAnchor.constraint(lessThanOrEqualToConstant: 560)
        ])
    }

    private func setupTable() {
        let checkCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("check"))
        checkCol.title = ""
        checkCol.width = 28
        checkCol.minWidth = 28
        checkCol.maxWidth = 28

        let nameCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        nameCol.title = L("项目", "Item")
        nameCol.minWidth = 170
        nameCol.width = 240
        nameCol.resizingMask = [.autoresizingMask, .userResizingMask]

        let metaCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("meta"))
        metaCol.title = L("状态 / 距今 ▾", "Status / Age ▾")
        metaCol.minWidth = 125
        metaCol.width = 165
        metaCol.resizingMask = .userResizingMask

        let sizeCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("size"))
        sizeCol.title = L("占用估算 ↓", "Estimated Size ↓")
        sizeCol.minWidth = 100
        sizeCol.width = 128
        sizeCol.resizingMask = .userResizingMask

        tableView.addTableColumn(checkCol)
        tableView.addTableColumn(nameCol)
        tableView.addTableColumn(metaCol)
        tableView.addTableColumn(sizeCol)
        tableView.allowsColumnResizing = true
        tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        tableView.style = .plain
        tableView.rowHeight = max(28, AppSettings.shared.listRowHeight + 2)
        tableView.backgroundColor = .clear
        tableView.cornerView = NSView()
        tableView.allowsMultipleSelection = true
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(tableDoubleClicked)
        tableView.onKeyDown = { [weak self] event in
            self?.handleSpaceKeyDown(event) ?? false
        }
        tableView.menuProvider = { [weak self] row in
            guard let self, row >= 0 else { return nil }
            let items = self.selectedSpaceEntries
            return items.isEmpty ? nil : self.buildContextMenu(for: items)
        }

        tableScroll.documentView = tableView
        tableScroll.drawsBackground = false
        tableScroll.hasVerticalScroller = true
        tableScroll.autohidesScrollers = true
        tableScroll.borderType = .noBorder
    }

    private func handleSpaceKeyDown(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])
        let keyCode = event.keyCode
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        if keyCode == 49 && flags.isEmpty {
            previewSelected()
            return true
        }
        if keyCode == 51 && flags == .command {
            trashSelectedEntries()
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
        if flags == .command && chars == "r" {
            spaceAnalysis.scan(currentDirectory)
            return true
        }
        if flags == .command && chars == "f" {
            view.window?.makeFirstResponder(filterField)
            return true
        }
        if flags == [.command, .option] && chars == "c" {
            let urls = selectedSpaceEntries.isEmpty ? [currentDirectory] : selectedSpaceEntries.map(\.url)
            FileOperations.copyPathsToPasteboard(urls, namesOnly: false)
            return true
        }
        return false
    }

    private func setupCleanupBar() {
        cleanupBar.wantsLayer = true
        cleanupBar.layer?.cornerRadius = 10

        cleanupSummaryLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        cleanupSummaryLabel.textColor = .secondaryLabelColor
        cleanupSummaryLabel.lineBreakMode = .byTruncatingTail
        cleanupSummaryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        selectRecommendedButton.title = L("勾选建议项", "Select Recommended")
        selectRecommendedButton.setSymbol("checkmark.circle")
        selectRecommendedButton.tone = .accent
        selectRecommendedButton.target = self
        selectRecommendedButton.action = #selector(selectRecommendedCleanup)

        clearChecksButton.title = L("清空勾选", "Clear")
        clearChecksButton.setSymbol("xmark.circle")
        clearChecksButton.tone = .subtle
        clearChecksButton.target = self
        clearChecksButton.action = #selector(clearChecks)

        revealButton.title = L("新标签页定位", "Reveal in New Tab")
        revealButton.setSymbol("plus.rectangle.on.folder")
        revealButton.toolTip = L("在新的单工作区标签页中打开并定位选中项", "Open and reveal selection in a new single-pane tab")
        revealButton.tone = .subtle
        revealButton.target = self
        revealButton.action = #selector(revealButtonClicked)

        trashCheckedButton.title = L("移到废纸篓", "Move to Trash")
        trashCheckedButton.setSymbol("trash")
        trashCheckedButton.tone = .destructive
        trashCheckedButton.target = self
        trashCheckedButton.action = #selector(trashCheckedAction)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let barStack = NSStackView(views: [
            cleanupSummaryLabel, spacer, selectRecommendedButton, clearChecksButton, revealButton, trashCheckedButton
        ])
        barStack.orientation = .horizontal
        barStack.alignment = .centerY
        barStack.spacing = 6
        barStack.translatesAutoresizingMaskIntoConstraints = false
        cleanupBar.addSubview(barStack)
        NSLayoutConstraint.activate([
            barStack.leadingAnchor.constraint(equalTo: cleanupBar.leadingAnchor, constant: 10),
            barStack.trailingAnchor.constraint(equalTo: cleanupBar.trailingAnchor, constant: -10),
            barStack.centerYAnchor.constraint(equalTo: cleanupBar.centerYAnchor)
        ])
    }

    private func configureIconBtn(_ btn: NSButton, symbol: String, tooltip: String, action: Selector) {
        btn.bezelStyle = .inline
        btn.isBordered = false
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        btn.imagePosition = .imageOnly
        btn.contentTintColor = .secondaryLabelColor
        btn.toolTip = tooltip
        btn.target = self
        btn.action = action
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.widthAnchor.constraint(equalToConstant: 22).isActive = true
        btn.heightAnchor.constraint(equalToConstant: 22).isActive = true
    }

    // MARK: - Volumes & Data Refresh

    private func populateVolumes() {
        mountedVolumes = [(name: "Macintosh HD", url: URL(fileURLWithPath: "/"))]
        let keys: [URLResourceKey] = [.volumeNameKey]
        if let mounted = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) {
            for vol in mounted {
                let std = vol.standardizedFileURL
                if std.path == "/" { continue }
                let name = (try? std.resourceValues(forKeys: Set(keys)).volumeName) ?? std.lastPathComponent
                mountedVolumes.append((name: name, url: std))
            }
        }
        volumePopup.removeAllItems()
        for vol in mountedVolumes {
            volumePopup.addItem(withTitle: vol.name)
        }
        syncVolumeSelection()
    }

    private func syncVolumeSelection() {
        let cur = currentDirectory.path
        if let idx = mountedVolumes.lastIndex(where: { cur == $0.url.path || cur.hasPrefix($0.url.path == "/" ? "/" : $0.url.path + "/") }) {
            volumePopup.selectItem(at: idx)
        }
    }

    private func refreshUI() {
        // Volume capacity strip
        let capacity = VolumeCapacityInfo.read(for: currentDirectory)
        if let capacity {
            volumeLabel.stringValue = capacity.summaryText
            volumeBar.fraction = capacity.usedFraction
            let pct = Int(round(capacity.usedFraction * 100))
            freeSpaceCard.update(
                value: FileItem.formattedSize(capacity.availableBytes),
                subtitle: L("已用 \(pct)% · 共 \(FileItem.formattedSize(capacity.totalBytes))", "\(pct)% used of \(FileItem.formattedSize(capacity.totalBytes))"),
                accentColor: capacity.usedFraction >= 0.90 ? .systemRed : (capacity.usedFraction >= 0.80 ? .systemOrange : nil)
            )
        } else {
            volumeLabel.stringValue = ""
            volumeBar.fraction = 0
            freeSpaceCard.update(value: "—", subtitle: L("无法读取卷容量", "Volume info unavailable"))
        }

        let liveCandidates: (bytes: Int64, count: Int) = {
            guard let report = spaceAnalysis.report else { return (0, 0) }
            let oldDl = report.ranking(.oldDownloads).entries
            let oldInst = report.ranking(.installers).entries
            let idleBuilds = report.ranking(.buildProducts).entries.filter { $0.projectActivity != .active }
            var seen = Set<URL>()
            var candidateBytes: Int64 = 0
            var candidateCount = 0
            for item in oldDl + oldInst + idleBuilds {
                if seen.insert(item.url.standardizedFileURL).inserted {
                    candidateBytes += max(0, item.bytes ?? 0)
                    candidateCount += 1
                }
            }
            return (candidateBytes, candidateCount)
        }()

        // Update Space Analysis idle card path label
        let displayTarget = currentDirectory.path == "/" ? "Macintosh HD (/)" : currentDirectory.path
        analysisIdlePathLabel.stringValue = L("当前目标：\(displayTarget)", "Target: \(displayTarget)")

        let hasSpaceDataOrScanning = (spaceAnalysis.report != nil || spaceAnalysis.isScanning)
        headerBar.isHidden = !isSpaceAnalysisTab
        cardsStack.isHidden = !(isSpaceAnalysisTab && hasSpaceDataOrScanning)
        subModeRow.isHidden = !(isSpaceAnalysisTab && hasSpaceDataOrScanning)

        // Scanning vs completed vs idle state for Space Analysis
        if let progress = spaceAnalysis.progress {
            spinner.startAnimation(nil)
            scanButton.title = L("取消", "Cancel")
            scanButton.setSymbol("xmark")
            scanButton.tone = .subtle
            let isViewingSubfolder = spaceAnalysis.scanRoot != nil && spaceAnalysis.scanRoot != currentDirectory
            let scanRootName = spaceAnalysis.scanRoot.map { $0.path == "/" ? "Macintosh HD" : $0.lastPathComponent } ?? ""
            let displayedBytes = isViewingSubfolder ? (spaceAnalysis.report?.bytes ?? 0) : progress.bytes
            let displayedFiles = isViewingSubfolder ? (spaceAnalysis.report?.files ?? 0) : progress.files
            dirSizeCard.update(
                value: FileItem.formattedSize(displayedBytes),
                subtitle: isViewingSubfolder
                    ? L("随 \(scanRootName) 扫描实时更新…", "Updating live with \(scanRootName) scan…")
                    : L("正在多核扫描…", "Scanning across cores…")
            )
            filesCard.update(
                value: "\(displayedFiles)",
                subtitle: isViewingSubfolder
                    ? L("本目录已读（总计 \(progress.files)）", "In folder (\(progress.files) total)")
                    : L("已读取文件数", "Files read so far")
            )
            if liveCandidates.count > 0 {
                cleanableCard.update(
                    value: FileItem.formattedSize(liveCandidates.bytes),
                    subtitle: L("扫描中 · 已发现 \(liveCandidates.count) 项", "Scanning · \(liveCandidates.count) found so far"),
                    accentColor: .controlAccentColor
                )
            } else {
                cleanableCard.update(value: "…", subtitle: L("扫描中实时汇总", "Updating as scan runs…"))
            }
            treemapView.scanningStatusText = isViewingSubfolder
                ? L("正在等待 \(scanRootName) 扫描进入此目录…\n总计已读取 \(progress.files) 个文件 · \(FileItem.formattedSize(progress.bytes))",
                    "Waiting for \(scanRootName) scan to reach this folder…\n\(progress.files) files read · \(FileItem.formattedSize(progress.bytes))")
                : L("正在多核扫描目录占用…\n已读取 \(progress.files) 个文件 · \(FileItem.formattedSize(progress.bytes))",
                    "Scanning folder space across CPU cores…\n\(progress.files) files read · \(FileItem.formattedSize(progress.bytes))")
        } else {
            treemapView.scanningStatusText = nil
            spinner.stopAnimation(nil)
            if let report = spaceAnalysis.report {
                scanButton.title = L("重新分析", "Rescan")
                scanButton.setSymbol("arrow.clockwise")
                scanButton.tone = .subtle
                let shareText: String
                if let capacity, capacity.usedBytes > 0 {
                    let pct = min(100, Int(round(Double(report.bytes) / Double(capacity.usedBytes) * 100)))
                    shareText = L("约占卷已用空间的 \(pct)%", "~\(pct)% of used volume space")
                } else {
                    shareText = currentDirectory.lastPathComponent
                }
                dirSizeCard.update(value: report.sizeText, subtitle: shareText)

                let stateText: String
                switch report.state {
                case .complete: stateText = L("完整测量", "Complete")
                case .partial: stateText = L("部分测量（\(report.errors) 项受限）", "Partial (\(report.errors) skipped)")
                case .unavailable: stateText = L("此目录无法读取", "Unreadable")
                }
                filesCard.update(value: "\(report.files)", subtitle: stateText)

                cleanableCard.update(
                    value: liveCandidates.count > 0 ? FileItem.formattedSize(liveCandidates.bytes) : L("0 B", "0 B"),
                    subtitle: liveCandidates.count > 0
                        ? L("共 \(liveCandidates.count) 项可评估清理", "\(liveCandidates.count) items to review")
                        : L("未发现明显旧文件或闲置构建产物", "No stale candidates found"),
                    accentColor: liveCandidates.count > 0 ? .controlAccentColor : nil
                )
            } else {
                scanButton.title = L("开始分析", "Start Analysis")
                scanButton.setSymbol("chart.pie")
                scanButton.tone = .accent
                dirSizeCard.update(value: "—", subtitle: L("点击「开始分析」后扫描", "Click Start Analysis to scan"))
                filesCard.update(value: "—", subtitle: "")
                cleanableCard.update(value: "—", subtitle: "")
            }
        }

        // Banner text
        if isJunkCleanupTab {
            if let feedback = spaceAnalysis.lastTrashFeedback {
                reasonBanner.stringValue = feedback
                reasonBanner.textColor = .controlAccentColor
            } else {
                reasonBanner.stringValue = L(
                    "按规则定向扫描应用缓存、浏览器缓存、日志、开发工具与 AI 缓存；右键任意项可加入白名单。",
                    "Rule-based targeted scan for app, browser, log, dev & AI caches; right-click any item to whitelist."
                )
                reasonBanner.textColor = .secondaryLabelColor
            }
        } else if isAppUninstallerTab {
            reasonBanner.stringValue = L(
                "选择已安装应用可查看其本体与 ~/Library 关联目录，勾选后统一移入废纸篓可还原。",
                "Select an installed app to inspect its bundle and ~/Library related files. Items move to Trash safely."
            )
            reasonBanner.textColor = .secondaryLabelColor
        } else if isOrphanLeftoversTab {
            reasonBanner.stringValue = L(
                "反向比对本机已安装应用，扫描已删除软件残留的 ~/Library 目录与 ~/ 隐藏目录（已自动保护系统与开发工具，右键可忽略）。",
                "Finds ~/Library and hidden ~/ leftovers from removed apps (system & dev tools protected; right-click to ignore)."
            )
            reasonBanner.textColor = .secondaryLabelColor
        } else if isSystemStatusTab {
            reasonBanner.stringValue = L(
                "实时监测 CPU 每核负载、GPU、内存压力、磁盘读写与硬盘健康、网络、电池健康、风扇转速与完整进程列表（点击磁盘卡片可查看 S.M.A.R.T. 详情）。",
                "Live per-core CPU, GPU, memory pressure, disk I/O & S.M.A.R.T. health, network, battery health, fan RPM & full process list."
            )
            reasonBanner.textColor = .secondaryLabelColor
        } else if isMenuBarTab {
            reasonBanner.stringValue = L(
                "管理顶部系统菜单栏图标分区（始终显示 / 隐藏 / 始终隐藏），支持拖拽排序、悬停展开与液态玻璃悬浮栏。",
                "Manage macOS menu bar icon sections with drag-and-drop layout, hover/click triggers, and Liquid Glass floating bar."
            )
            reasonBanner.textColor = .secondaryLabelColor
        } else if let feedback = spaceAnalysis.lastTrashFeedback {
            reasonBanner.stringValue = feedback
            reasonBanner.textColor = .controlAccentColor
        } else if spaceAnalysis.stale {
            reasonBanner.stringValue = L("目录已发生变化，点击「重新分析」可更新排行与候选列表。", "Folder changed. Click Rescan to update rankings.")
            reasonBanner.textColor = .systemOrange
        } else if !hasSpaceDataOrScanning {
            reasonBanner.stringValue = L("在上方选择目标目录或卷，点击「开始分析空间」启动多核扫描。", "Select a folder or volume above and click Start Space Analysis.")
            reasonBanner.textColor = .secondaryLabelColor
        } else {
            reasonBanner.stringValue = category.reason ?? L("按文件报告的磁盘占用估算（包含隐藏文件）。双击目录可继续下钻，单击联动右侧检查器。", "Estimated from reported file allocation (including hidden files). Double-click a folder to drill down.")
            reasonBanner.textColor = .secondaryLabelColor
        }

        junkCleanupView?.isHidden = !isJunkCleanupTab
        appUninstallerView?.isHidden = !isAppUninstallerTab
        orphanLeftoversView?.isHidden = !isOrphanLeftoversTab
        systemStatusView?.isHidden = !isSystemStatusTab
        menuBarManagerView?.isHidden = !isMenuBarTab

        let showSpaceIdle = isSpaceAnalysisTab && !hasSpaceDataOrScanning
        let showSpaceContent = isSpaceAnalysisTab && hasSpaceDataOrScanning
        analysisIdleCard.isHidden = !showSpaceIdle
        cleanupBar.isHidden = !showSpaceContent
        contentSplit.isHidden = !showSpaceContent
        if !showSpaceContent { return }

        // Entries & columns (preserve user selection across live streaming refreshes)
        let previousSelection = Set(selectedSpaceEntries.map { $0.url.standardizedFileURL })
        var ranked = spaceAnalysis.report?.ranking(category).entries ?? []
        if !filterText.isEmpty {
            ranked = ranked.filter { $0.url.path.localizedCaseInsensitiveContains(filterText) }
        }
        if category == .buildProducts {
            switch buildStatusFilter {
            case .all:
                break
            case .idleOnly:
                ranked = ranked.filter { $0.projectActivity != .active }
            case .activeOnly:
                ranked = ranked.filter { $0.projectActivity == .active }
            }
        }
        switch tableSortMode {
        case .sizeDesc:
            ranked.sort { ($0.bytes ?? -1) > ($1.bytes ?? -1) }
        case .sizeAsc:
            ranked.sort { ($0.bytes ?? Int64.max) < ($1.bytes ?? Int64.max) }
        case .ageDesc:
            ranked.sort { ($0.activityReferenceDate ?? .distantFuture) < ($1.activityReferenceDate ?? .distantFuture) }
        case .ageAsc:
            ranked.sort { ($0.activityReferenceDate ?? .distantPast) > ($1.activityReferenceDate ?? .distantPast) }
        case .nameAsc:
            ranked.sort { $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending }
        }
        entries = ranked
        maximumBytes = max(entries.compactMap(\.bytes).max() ?? 0, 1)

        // Update column header titles to reflect active filter & sort
        if let nameCol = tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("name")) {
            nameCol.title = tableSortMode == .nameAsc ? L("项目 ↑", "Item ↑") : L("项目", "Item")
        }
        if let sizeCol = tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("size")) {
            switch tableSortMode {
            case .sizeDesc: sizeCol.title = L("占用估算 ↓", "Estimated Size ↓")
            case .sizeAsc: sizeCol.title = L("占用估算 ↑", "Estimated Size ↑")
            default: sizeCol.title = L("占用估算", "Estimated Size")
            }
        }
        if let metaCol = tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("meta")) {
            metaCol.isHidden = (category == .children)
            if category == .buildProducts {
                switch buildStatusFilter {
                case .all: metaCol.title = L("状态 / 距今 ▾", "Status / Age ▾")
                case .idleOnly: metaCol.title = L("状态：仅闲置 ▾", "Status: Idle ▾")
                case .activeOnly: metaCol.title = L("状态：仅活跃 ▾", "Status: Active ▾")
                }
            } else {
                switch tableSortMode {
                case .ageDesc: metaCol.title = L("修改时间 ↑（最久）", "Modified (Oldest)")
                case .ageAsc: metaCol.title = L("修改时间 ↓（最近）", "Modified (Newest)")
                default: metaCol.title = L("修改时间 / 距今", "Modified / Age")
                }
            }
        }

        // Toggle Treemap (Directory Breakdown) vs Build Contents Preview (Build Candidates)
        let showTreemap = (category == .children)
        let showBuildPreview = (category == .buildProducts)
        treemapView.isHidden = !showTreemap
        buildPreviewView.isHidden = !showBuildPreview
        if showTreemap || showBuildPreview { ensureBalancedSplitIfNeeded() }
        if let checkCol = tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("check")) {
            checkCol.isHidden = !isCleanupCategory
        }

        tableView.reloadData()
        if !previousSelection.isEmpty {
            let restoredRows = entries.indices.filter { previousSelection.contains(entries[$0].url.standardizedFileURL) }
            if !restoredRows.isEmpty {
                tableView.selectRowIndexes(IndexSet(restoredRows), byExtendingSelection: false)
            }
        } else if showBuildPreview && !entries.isEmpty && tableView.selectedRowIndexes.isEmpty {
            // Auto-select first build candidate so right-side directory contents preview is immediately populated
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
        let selectedURLSet = Set(selectedSpaceEntries.map { $0.url.standardizedFileURL })
        if showTreemap {
            treemapView.update(entries: entries, selectedURLs: selectedURLSet)
        }
        if showBuildPreview {
            updateBuildPreview()
        }
        updateCleanupBar()
    }

    private func updateCleanupBar() {

        selectRecommendedButton.isHidden = !isCleanupCategory
        clearChecksButton.isHidden = !isCleanupCategory || checkedURLs.isEmpty

        let actionEntries: [DirectorySpaceReport.Entry]
        if isCleanupCategory && !checkedURLs.isEmpty {
            actionEntries = entries.filter { checkedURLs.contains($0.url.standardizedFileURL) }
        } else {
            actionEntries = selectedSpaceEntries
        }

        let totalBytes = actionEntries.compactMap(\.bytes).reduce(0, +)
        if isCleanupCategory {
            if checkedURLs.isEmpty {
                cleanupSummaryLabel.stringValue = L("勾选要清理的项目，或点「勾选建议项」自动跳过近期活跃项目", "Check items to clean, or click Select Recommended (skips active projects)")
            } else {
                cleanupSummaryLabel.stringValue = L(
                    "已勾选 \(actionEntries.count) 项 · 预计移入废纸篓 \(FileItem.formattedSize(totalBytes))",
                    "\(actionEntries.count) checked · ~\(FileItem.formattedSize(totalBytes)) to Trash"
                )
            }
        } else {
            if actionEntries.isEmpty {
                cleanupSummaryLabel.stringValue = L("共 \(entries.count) 项 · 单击选中可定位或移入废纸篓", "\(entries.count) items · Select to reveal or move to Trash")
            } else {
                cleanupSummaryLabel.stringValue = L(
                    "已选中 \(actionEntries.count) 项 · \(FileItem.formattedSize(totalBytes))",
                    "\(actionEntries.count) selected · \(FileItem.formattedSize(totalBytes))"
                )
            }
        }

        let hasSelection = !selectedSpaceEntries.isEmpty
        revealButton.isEnabled = hasSelection
        trashCheckedButton.isEnabled = !actionEntries.isEmpty
        trashCheckedButton.title = actionEntries.count > 1
            ? L("移到废纸篓 (\(actionEntries.count))", "Move to Trash (\(actionEntries.count))")
            : L("移到废纸篓", "Move to Trash")
    }

    // MARK: - Actions

    @objc private func goBack() {
        guard let prev = backHistory.popLast() else { return }
        forwardHistory.append(currentDirectory)
        openDirectory(prev, pushHistory: false)
    }

    @objc private func goForward() {
        guard let next = forwardHistory.popLast() else { return }
        backHistory.append(currentDirectory)
        openDirectory(next, pushHistory: false)
    }

    @objc private func goUp() {
        let parent = currentDirectory.deletingLastPathComponent().standardizedFileURL
        guard parent != currentDirectory else { return }
        openDirectory(parent)
    }

    @objc private func volumeSelected() {
        let idx = volumePopup.indexOfSelectedItem
        guard mountedVolumes.indices.contains(idx) else { return }
        openDirectory(mountedVolumes[idx].url)
    }

    @objc private func openCurrentInWorkspace() {
        onOpenInWorkspace?(currentDirectory, [])
    }

    @objc private func scanAction() {
        if isJunkCleanupTab {
            let v = ensureJunkCleanupView()
            if v.isScanning { v.stopScan() }
            else { v.startScan() }
            return
        }
        if isAppUninstallerTab {
            let v = ensureAppUninstallerView()
            if v.isScanning { v.stopScan() }
            else { v.rescan() }
            return
        }
        if isOrphanLeftoversTab {
            let v = ensureOrphanLeftoversView()
            if v.isScanning { v.stopScan() }
            else { v.rescan() }
            return
        }
        if spaceAnalysis.isScanning {
            spaceAnalysis.stop()
        } else {
            spaceAnalysis.scan(currentDirectory)
        }
    }

    @objc private func startSpaceAnalysisClicked() {
        spaceAnalysis.scan(currentDirectory)
    }

    @objc private func selectQuickTargetHome() {
        openDirectory(FileManager.default.homeDirectoryForCurrentUser)
    }

    @objc private func selectQuickTargetRoot() {
        openDirectory(URL(fileURLWithPath: "/"))
    }

    @objc private func selectQuickTargetDownloads() {
        let dl = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        openDirectory(dl)
    }

    @objc private func selectQuickTargetDesktop() {
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
        openDirectory(desktop)
    }

    @objc private func primarySectionChanged() {
        AppStorage.spaceCleanupSectionIndex = primaryModeBar.selectedIndex
        checkedURLs.removeAll()
        if isSystemStatusTab {
            let v = ensureSystemStatusView()
            v.startMonitoring()
            v.applySearchFilter(filterText)
        } else {
            systemStatusView?.stopMonitoring()
        }
        if isMenuBarTab {
            let v = ensureMenuBarManagerView()
            v.startMonitoring()
            v.applySearchFilter(filterText)
        } else {
            menuBarManagerView?.stopMonitoring()
        }
        if isJunkCleanupTab {
            ensureJunkCleanupView().applySearchFilter(filterText)
        } else if isAppUninstallerTab {
            let v = ensureAppUninstallerView()
            v.ensureLoaded()
            v.applySearchFilter(filterText)
        } else if isOrphanLeftoversTab {
            let v = ensureOrphanLeftoversView()
            v.ensureLoaded()
            v.applySearchFilter(filterText)
        }
        refreshUI()
        onSelectionChanged?()

        let activeView: NSView
        switch activeSection {
        case .junkCleanup:
            activeView = ensureJunkCleanupView()
        case .spaceAnalysis:
            activeView = (spaceAnalysis.report != nil || spaceAnalysis.isScanning) ? contentSplit : analysisIdleCard
        case .appUninstaller:
            activeView = ensureAppUninstallerView()
        case .orphanLeftovers:
            activeView = ensureOrphanLeftoversView()
        case .systemStatus:
            activeView = ensureSystemStatusView()
        case .menuBar:
            activeView = ensureMenuBarManagerView()
        }
        activeView.wantsLayer = true
        activeView.alphaValue = 0.0
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            activeView.animator().alphaValue = 1.0
        }
    }

    @objc private func categoryChanged() {
        checkedURLs.removeAll()
        refreshUI()
        onSelectionChanged?()
        contentSplit.wantsLayer = true
        contentSplit.alphaValue = 0.0
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            contentSplit.animator().alphaValue = 1.0
        }
    }

    @objc private func filterChanged() {
        filterText = filterField.stringValue
        if isJunkCleanupTab {
            junkCleanupView?.applySearchFilter(filterText)
        } else if isAppUninstallerTab {
            appUninstallerView?.applySearchFilter(filterText)
        } else if isOrphanLeftoversTab {
            orphanLeftoversView?.applySearchFilter(filterText)
        } else if isSystemStatusTab {
            systemStatusView?.applySearchFilter(filterText)
        } else if isMenuBarTab {
            menuBarManagerView?.applySearchFilter(filterText)
        } else {
            refreshUI()
        }
    }

    @objc private func selectRecommendedCleanup() {
        checkedURLs.removeAll()
        for entry in entries {
            // Never auto-check recently active build products (Mole purge safety rule)
            if category == .buildProducts && entry.projectActivity == .active { continue }
            checkedURLs.insert(entry.url.standardizedFileURL)
        }
        tableView.reloadData()
        updateCleanupBar()
    }

    @objc private func clearChecks() {
        checkedURLs.removeAll()
        tableView.reloadData()
        updateCleanupBar()
    }

    @objc private func revealButtonClicked() { revealSelectedInWorkspace() }

    @objc private func trashCheckedAction() {
        let targets: [DirectorySpaceReport.Entry]
        if isCleanupCategory && !checkedURLs.isEmpty {
            targets = entries.filter { checkedURLs.contains($0.url.standardizedFileURL) }
        } else {
            targets = selectedSpaceEntries
        }
        moveEntriesToTrash(targets)
    }

    private func trashSelectedEntries() {
        moveEntriesToTrash(selectedSpaceEntries)
    }

    private func moveEntriesToTrash(_ targetEntries: [DirectorySpaceReport.Entry]) {
        let items = targetEntries.compactMap(\.availableItem)
        guard !items.isEmpty else {
            NSSound.beep()
            return
        }
        let estimatedBytes = targetEntries.compactMap(\.bytes).reduce(0, +)
        let messageText = items.count == 1
            ? L("确定要将“\(items[0].name)”移到废纸篓吗？", "Move “\(items[0].name)” to Trash?")
            : L("确定要将这 \(items.count) 个项目移到废纸篓吗？", "Move \(items.count) items to Trash?")
        let sizeInfo = estimatedBytes > 0 ? L("（预计约 \(FileItem.formattedSize(estimatedBytes))）", " (~\(FileItem.formattedSize(estimatedBytes)))") : ""
        let informativeText = L("文件将移入系统废纸篓\(sizeInfo)，可在废纸篓中还原。", "Items will be moved to Trash\(sizeInfo) and can be restored from Trash.")

        AlertPresenter.confirmTrash(
            messageText: messageText,
            informativeText: informativeText,
            in: view.window
        ) { [weak self] in
            self?.performMoveEntriesToTrash(items: items, estimatedBytes: estimatedBytes)
        }
    }

    private func performMoveEntriesToTrash(items: [FileItem], estimatedBytes: Int64) {
        do {
            let urls = items.map(\.url)
            try FileOperations.moveToTrash(urls: urls)
            checkedURLs.subtract(urls.map(\.standardizedFileURL))
            let freeText = VolumeCapacityInfo.read(for: currentDirectory)?.shortFreeText
                ?? FileOperations.availableDiskSpaceString(for: currentDirectory)
            let sizePart = estimatedBytes > 0 ? L("（约 \(FileItem.formattedSize(estimatedBytes))）", " (~\(FileItem.formattedSize(estimatedBytes)))") : ""
            let feedback = L(
                "已移到废纸篓：\(items.count) 项\(sizePart) · 当前卷 \(freeText)",
                "Moved \(items.count) item(s) to Trash\(sizePart) · Volume \(freeText)"
            )
            spaceAnalysis.recordTrashFeedback(feedback, removedURLs: urls)
            refreshUI()
        } catch {
            AlertPresenter.showError(title: L("移到废纸篓失败", "Couldn’t Move to Trash"), error: error, in: view.window)
        }
    }

    @objc private func tableDoubleClicked() {
        let row = tableView.clickedRow
        guard entries.indices.contains(row) else { return }
        handleEntryDoubleClick(entries[row])
    }

    private func handleEntryDoubleClick(_ entry: DirectorySpaceReport.Entry) {
        let exists = entry.availableItem != nil || FileManager.default.fileExists(atPath: entry.url.path)
        guard exists else {
            NSSound.beep()
            return
        }
        if entry.isDirectory && !entry.isPackage {
            if category != .children {
                categoryBar.select(index: 0, animated: true)
            }
            openDirectory(entry.url)
        } else {
            onOpenInWorkspace?(entry.url.deletingLastPathComponent(), [entry.url])
        }
    }

    private func buildContextMenu(for targetEntries: [DirectorySpaceReport.Entry]) -> NSMenu {
        let menu = NSMenu()
        if let first = targetEntries.first {
            if first.isDirectory && !first.isPackage {
                let drill = NSMenuItem(title: L("进入此目录分析", "Analyze This Folder"), action: #selector(contextDrillDown(_:)), keyEquivalent: "")
                drill.target = self
                drill.representedObject = first.url
                menu.addItem(drill)
            }
            let reveal = NSMenuItem(title: L("在新标签页中定位", "Reveal in New Tab"), action: #selector(contextReveal(_:)), keyEquivalent: "")
            reveal.target = self
            reveal.representedObject = first.url
            menu.addItem(reveal)

            let copyPath = NSMenuItem(title: L("复制路径", "Copy Path"), action: #selector(contextCopyPath(_:)), keyEquivalent: "")
            copyPath.target = self
            copyPath.representedObject = targetEntries.map(\.url)
            menu.addItem(copyPath)

            menu.addItem(.separator())
            let trash = NSMenuItem(title: L("移到废纸篓", "Move to Trash"), action: #selector(contextTrash(_:)), keyEquivalent: "")
            trash.target = self
            trash.representedObject = targetEntries
            menu.addItem(trash)
        }
        return menu
    }

    @objc private func contextDrillDown(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        openDirectory(url)
    }

    @objc private func contextReveal(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        onOpenInWorkspace?(url.deletingLastPathComponent(), [url])
    }

    @objc private func contextCopyPath(_ sender: NSMenuItem) {
        guard let urls = sender.representedObject as? [URL] else { return }
        FileOperations.copyPathsToPasteboard(urls, namesOnly: false)
    }

    @objc private func contextTrash(_ sender: NSMenuItem) {
        guard let targetEntries = sender.representedObject as? [DirectorySpaceReport.Entry] else { return }
        moveEntriesToTrash(targetEntries)
    }

    @objc private func rowCheckToggled(_ sender: NSButton) {
        let row = tableView.row(for: sender)
        guard entries.indices.contains(row) else { return }
        let url = entries[row].url.standardizedFileURL
        if sender.state == .on {
            checkedURLs.insert(url)
        } else {
            checkedURLs.remove(url)
        }
        updateCleanupBar()
    }

    @objc private func settingsDidChange() {
        primaryModeBar.updateTitles(Self.primarySectionTitles)
        categoryBar.updateTitles(Self.spaceSubCategoryTitles)
        tableView.rowHeight = max(28, AppSettings.shared.listRowHeight + 2)
        buildPreviewView.syncRowHeight()
        junkCleanupView?.syncRowHeight()
        appUninstallerView?.syncRowHeight()
        orphanLeftoversView?.syncRowHeight()
        systemStatusView?.syncRowHeight()
        refreshUI()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === filterField else { return false }
        switch commandSelector {
        case #selector(NSResponder.cancelOperation(_:)):
            if !filterText.isEmpty || !filterField.stringValue.isEmpty {
                filterText = ""
                filterField.stringValue = ""
                refreshUI()
            }
            view.window?.makeFirstResponder(tableView)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            view.window?.makeFirstResponder(tableView)
            return true
        default:
            return false
        }
    }

    @objc private func directoryContentsChanged(_ note: Notification) {
        guard let changed = note.object as? URL else { return }
        spaceAnalysis.invalidate(containing: changed)
    }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let urls = Set(selectedSpaceEntries.map { $0.url.standardizedFileURL })
        treemapView.updateSelection(urls)
        updateBuildPreview()
        updateCleanupBar()
        onSelectionChanged?()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard entries.indices.contains(row), let id = tableColumn?.identifier else { return nil }
        let entry = entries[row]

        switch id.rawValue {
        case "check":
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                let v = NSTableCellView()
                v.identifier = id
                let cb = NSButton(checkboxWithTitle: "", target: self, action: #selector(rowCheckToggled(_:)))
                cb.translatesAutoresizingMaskIntoConstraints = false
                v.addSubview(cb)
                NSLayoutConstraint.activate([
                    cb.centerXAnchor.constraint(equalTo: v.centerXAnchor),
                    cb.centerYAnchor.constraint(equalTo: v.centerYAnchor)
                ])
                return v
            }()
            if let cb = cell.subviews.first as? NSButton {
                cb.state = checkedURLs.contains(entry.url.standardizedFileURL) ? .on : .off
            }
            return cell

        case "name":
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                let v = NSTableCellView()
                v.identifier = id
                let iv = NSImageView()
                iv.translatesAutoresizingMaskIntoConstraints = false
                let tf = NSTextField(labelWithString: "")
                tf.font = .systemFont(ofSize: 12.5, weight: .regular)
                tf.lineBreakMode = .byTruncatingMiddle
                tf.translatesAutoresizingMaskIntoConstraints = false
                v.addSubview(iv)
                v.addSubview(tf)
                v.imageView = iv
                v.textField = tf
                NSLayoutConstraint.activate([
                    iv.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 4),
                    iv.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                    iv.widthAnchor.constraint(equalToConstant: 16),
                    iv.heightAnchor.constraint(equalToConstant: 16),
                    tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 6),
                    tf.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -4),
                    tf.centerYAnchor.constraint(equalTo: v.centerYAnchor)
                ])
                return v
            }()
            cell.imageView?.image = NSWorkspace.shared.icon(forFile: entry.url.path)
            if category == .children {
                cell.textField?.stringValue = entry.url.lastPathComponent
            } else {
                let parentName = entry.url.deletingLastPathComponent().lastPathComponent
                cell.textField?.stringValue = "\(entry.url.lastPathComponent)  ·  \(parentName)"
            }
            cell.toolTip = entry.url.path
            return cell

        case "meta":
            if category == .buildProducts, let activity = entry.projectActivity {
                let badgeID = NSUserInterfaceItemIdentifier("metaBadge")
                let badge = (tableView.makeView(withIdentifier: badgeID, owner: self) as? SpaceStatusBadgeCell) ?? SpaceStatusBadgeCell()
                badge.identifier = badgeID
                let color: NSColor
                switch activity {
                case .active: color = .systemOrange
                case .idle: color = .systemGreen
                case .unknown: color = .secondaryLabelColor
                }
                badge.configure(text: entry.buildAgeDetailText(), color: color, tooltip: entry.buildAgeTooltipText())
                return badge
            }
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
            cell.identifier = id
            cell.font = .systemFont(ofSize: 11, weight: .medium)
            cell.lineBreakMode = .byTruncatingTail
            if let modified = entry.modified {
                let days = max(0, Calendar.current.dateComponents([.day], from: modified, to: Date()).day ?? 0)
                cell.stringValue = "\(FileItem.formattedDate(modified)) · \(DirectorySpaceReport.Entry.formattedDaysAgo(days))"
                cell.toolTip = L("修改时间：\(FileItem.formattedDate(modified))（距今 \(days) 天）", "Modified: \(FileItem.formattedDate(modified)) (\(days)d ago)")
                cell.textColor = .secondaryLabelColor
            } else {
                cell.stringValue = "—"
                cell.toolTip = nil
                cell.textColor = .secondaryLabelColor
            }
            return cell

        case "size":
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? SpaceTabSizeCell) ?? SpaceTabSizeCell()
            cell.identifier = id
            cell.sizeLabel.stringValue = entry.measuredSize
            let viewedBytes = spaceAnalysis.report?.bytes ?? 0
            let total = max(viewedBytes > 0 ? viewedBytes : (spaceAnalysis.progress?.bytes ?? 1), 1)
            let pct = Double(entry.bytes ?? 0) / Double(total) * 100
            cell.percentLabel.stringValue = pct >= 0.1 ? String(format: "%.1f%%", pct) : "<0.1%"
            cell.bar.fraction = Double(entry.bytes ?? 0) / Double(maximumBytes)
            cell.toolTip = entry.measuredSize
            return cell

        default:
            return nil
        }
    }

    func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) {
        switch tableColumn.identifier.rawValue {
        case "meta":
            if category == .buildProducts {
                presentBuildStatusColumnMenu(for: tableColumn)
            } else {
                tableSortMode = (tableSortMode == .ageDesc) ? .ageAsc : .ageDesc
                refreshUI()
            }
        case "size":
            tableSortMode = (tableSortMode == .sizeDesc) ? .sizeAsc : .sizeDesc
            refreshUI()
        case "name":
            tableSortMode = (tableSortMode == .nameAsc) ? .sizeDesc : .nameAsc
            refreshUI()
        default:
            break
        }
    }

    private func presentBuildStatusColumnMenu(for column: NSTableColumn) {
        let menu = NSMenu()
        let filterItems: [(title: String, filter: BuildStatusFilter)] = [
            (L("全部状态", "All Statuses"), .all),
            (L("仅看闲置（推荐清理）", "Idle Only (Recommended)"), .idleOnly),
            (L("仅看近期活跃", "Active Only"), .activeOnly)
        ]
        for (idx, item) in filterItems.enumerated() {
            let mi = NSMenuItem(title: item.title, action: #selector(selectBuildStatusFilter(_:)), keyEquivalent: "")
            mi.target = self
            mi.tag = idx
            mi.state = (buildStatusFilter == item.filter) ? .on : .off
            menu.addItem(mi)
        }
        menu.addItem(.separator())
        let sortOldest = NSMenuItem(title: L("按闲置天数排序（最久优先）", "Sort by Oldest First"), action: #selector(sortBuildByOldest), keyEquivalent: "")
        sortOldest.target = self
        sortOldest.state = (tableSortMode == .ageDesc) ? .on : .off
        menu.addItem(sortOldest)

        let sortNewest = NSMenuItem(title: L("按活跃时间排序（最近优先）", "Sort by Most Recent"), action: #selector(sortBuildByNewest), keyEquivalent: "")
        sortNewest.target = self
        sortNewest.state = (tableSortMode == .ageAsc) ? .on : .off
        menu.addItem(sortNewest)

        let sortSize = NSMenuItem(title: L("按占用大小排序", "Sort by Size"), action: #selector(sortBuildBySize), keyEquivalent: "")
        sortSize.target = self
        sortSize.state = (tableSortMode == .sizeDesc) ? .on : .off
        menu.addItem(sortSize)

        if let headerView = tableView.headerView {
            let colIdx = tableView.column(withIdentifier: column.identifier)
            let rect = colIdx >= 0 ? headerView.headerRect(ofColumn: colIdx) : headerView.bounds
            menu.popUp(positioning: nil, at: NSPoint(x: rect.minX, y: rect.maxY + 2), in: headerView)
        }
    }

    @objc private func selectBuildStatusFilter(_ sender: NSMenuItem) {
        switch sender.tag {
        case 1: buildStatusFilter = .idleOnly
        case 2: buildStatusFilter = .activeOnly
        default: buildStatusFilter = .all
        }
        refreshUI()
    }

    @objc private func sortBuildByOldest() {
        tableSortMode = .ageDesc
        refreshUI()
    }

    @objc private func sortBuildByNewest() {
        tableSortMode = .ageAsc
        refreshUI()
    }

    @objc private func sortBuildBySize() {
        tableSortMode = .sizeDesc
        refreshUI()
    }

    private func updateBuildPreview() {
        guard category == .buildProducts else { return }
        guard let selected = selectedSpaceEntries.first else {
            buildPreviewView.showEmpty(message: L("点击左侧构建产物目录，即可查看其内部子项与占用大小", "Select a build candidate to inspect its contents and sizes"))
            return
        }
        if let cachedSub = spaceAnalysis.report?.treeIndex?.report(for: selected.url) {
            let children = cachedSub.ranking(.children).entries
            buildPreviewView.display(parent: selected, children: children, totalBytes: max(selected.bytes ?? cachedSub.bytes, 1))
        } else {
            // Live fallback while scan is still in progress: list direct children immediately
            let rawItems = (try? DirectoryReader.items(at: selected.url)) ?? []
            let fallbackEntries: [DirectorySpaceReport.Entry] = rawItems.map { item in
                let bytes = item.fileSize ?? FolderSizeCalculator.shared.cachedSize(for: item.url, modifiedAt: item.modificationDate)
                return DirectorySpaceReport.Entry(
                    url: item.url,
                    isDirectory: item.isDirectory,
                    isPackage: item.isPackage,
                    modified: item.modificationDate,
                    identity: nil,
                    bytes: bytes,
                    state: bytes == nil ? .partial : .complete
                )
            }.sorted { ($0.bytes ?? -1) > ($1.bytes ?? -1) }
            buildPreviewView.display(parent: selected, children: fallbackEntries, totalBytes: max(selected.bytes ?? 1, 1))
        }
    }
}

// MARK: - Build Candidate Contents Preview Panel

@MainActor
private final class SpaceBuildContentsPreviewView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private let card = SpaceRoundedCardView(cornerRadius: 10, showsBorder: true)
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let metaLabel = NSTextField(labelWithString: "")
    private let drillButton = SpacePillButton(title: L("深入分析", "Drill Down"), symbol: "arrow.down.right.circle", tone: .accent)
    private let headerSeparator = NSBox()
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()

    private var parentEntry: DirectorySpaceReport.Entry?
    private var childEntries: [DirectorySpaceReport.Entry] = []
    private var totalBytes: Int64 = 1
    private var maxBytes: Int64 = 1

    var onDrillDown: ((URL) -> Void)?
    var onRevealFile: ((URL) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) { nil }

    func syncRowHeight() {
        tableView.rowHeight = max(26, AppSettings.shared.listRowHeight)
    }

    private func setup() {
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 22).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 22).isActive = true

        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        metaLabel.font = .systemFont(ofSize: 11)
        metaLabel.textColor = .secondaryLabelColor
        metaLabel.lineBreakMode = .byTruncatingMiddle
        metaLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        drillButton.target = self
        drillButton.action = #selector(drillDownClicked)
        drillButton.setContentHuggingPriority(.required, for: .horizontal)

        let textStack = NSStackView(views: [titleLabel, metaLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2

        let headerStack = NSStackView(views: [iconView, textStack, drillButton])
        headerStack.orientation = .horizontal
        headerStack.alignment = .centerY
        headerStack.spacing = 8
        headerStack.translatesAutoresizingMaskIntoConstraints = false

        headerSeparator.boxType = .separator
        headerSeparator.translatesAutoresizingMaskIntoConstraints = false

        let nameCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("childName"))
        nameCol.title = L("目录内容", "Contents")
        nameCol.minWidth = 120
        nameCol.width = 200
        nameCol.resizingMask = [.autoresizingMask, .userResizingMask]

        let sizeCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("childSize"))
        sizeCol.title = L("大小", "Size")
        sizeCol.minWidth = 85
        sizeCol.width = 110
        sizeCol.resizingMask = .userResizingMask

        tableView.addTableColumn(nameCol)
        tableView.addTableColumn(sizeCol)
        tableView.allowsColumnResizing = true
        tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        tableView.style = .plain
        tableView.rowHeight = max(26, AppSettings.shared.listRowHeight)
        tableView.backgroundColor = .clear
        tableView.cornerView = NSView()
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(rowDoubleClicked)

        scrollView.documentView = tableView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        emptyLabel.font = .systemFont(ofSize: 12)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        card.addSubview(headerStack)
        card.addSubview(headerSeparator)
        card.addSubview(scrollView)
        card.addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            headerStack.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
            headerStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            headerStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),

            headerSeparator.topAnchor.constraint(equalTo: headerStack.bottomAnchor, constant: 8),
            headerSeparator.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            headerSeparator.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            headerSeparator.heightAnchor.constraint(equalToConstant: 1),

            scrollView.topAnchor.constraint(equalTo: headerSeparator.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: card.bottomAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: card.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: card.leadingAnchor, constant: 20),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -20)
        ])
    }

    func showEmpty(message: String) {
        parentEntry = nil
        childEntries = []
        iconView.image = NSImage(systemSymbolName: "folder.badge.questionmark", accessibilityDescription: nil)
        titleLabel.stringValue = L("构建目录内容预览", "Build Folder Contents")
        metaLabel.stringValue = ""
        drillButton.isHidden = true
        emptyLabel.stringValue = message
        emptyLabel.isHidden = false
        scrollView.isHidden = true
        tableView.reloadData()
    }

    func display(parent: DirectorySpaceReport.Entry, children: [DirectorySpaceReport.Entry], totalBytes: Int64) {
        self.parentEntry = parent
        self.childEntries = children
        self.totalBytes = max(totalBytes, 1)
        self.maxBytes = max(children.first?.bytes ?? 1, 1)

        iconView.image = NSWorkspace.shared.icon(forFile: parent.url.path)
        let parentFolder = parent.url.deletingLastPathComponent().lastPathComponent
        titleLabel.stringValue = "\(parent.url.lastPathComponent)  (\(parentFolder))  ·  \(parent.measuredSize)"
        titleLabel.toolTip = parent.url.path
        let ageLine = parent.buildAgeDetailText()
        metaLabel.stringValue = L("\(ageLine) · 共 \(children.count) 个直接子项", "\(ageLine) · \(children.count) direct items")
        metaLabel.toolTip = parent.buildAgeTooltipText()
        drillButton.isHidden = false

        if children.isEmpty {
            emptyLabel.stringValue = L("该目录为空或暂无可读取子项", "Folder is empty or unreadable")
            emptyLabel.isHidden = false
            scrollView.isHidden = true
        } else {
            emptyLabel.isHidden = true
            scrollView.isHidden = false
        }
        tableView.reloadData()
    }

    @objc private func drillDownClicked() {
        guard let url = parentEntry?.url else { return }
        onDrillDown?(url)
    }

    @objc private func rowDoubleClicked() {
        let row = tableView.clickedRow
        guard childEntries.indices.contains(row) else { return }
        let item = childEntries[row]
        if item.isDirectory && !item.isPackage {
            onDrillDown?(item.url)
        } else {
            onRevealFile?(item.url)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { childEntries.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard childEntries.indices.contains(row), let id = tableColumn?.identifier else { return nil }
        let entry = childEntries[row]

        if id.rawValue == "childName" {
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                let v = NSTableCellView()
                v.identifier = id
                let iv = NSImageView()
                iv.translatesAutoresizingMaskIntoConstraints = false
                let tf = NSTextField(labelWithString: "")
                tf.font = .systemFont(ofSize: 12)
                tf.lineBreakMode = .byTruncatingMiddle
                tf.translatesAutoresizingMaskIntoConstraints = false
                v.addSubview(iv)
                v.addSubview(tf)
                v.imageView = iv
                v.textField = tf
                NSLayoutConstraint.activate([
                    iv.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 4),
                    iv.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                    iv.widthAnchor.constraint(equalToConstant: 15),
                    iv.heightAnchor.constraint(equalToConstant: 15),
                    tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 6),
                    tf.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -4),
                    tf.centerYAnchor.constraint(equalTo: v.centerYAnchor)
                ])
                return v
            }()
            cell.imageView?.image = NSWorkspace.shared.icon(forFile: entry.url.path)
            cell.textField?.stringValue = entry.url.lastPathComponent
            cell.toolTip = entry.url.path
            return cell
        }

        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? SpaceTabSizeCell) ?? SpaceTabSizeCell()
        cell.identifier = id
        if let bytes = entry.bytes {
            cell.sizeLabel.stringValue = FileItem.formattedSize(bytes)
            let pct = Double(bytes) / Double(totalBytes) * 100
            cell.percentLabel.stringValue = pct >= 0.1 ? String(format: "%.1f%%", pct) : "<0.1%"
            cell.bar.fraction = Double(bytes) / Double(maxBytes)
        } else {
            cell.sizeLabel.stringValue = L("—", "—")
            cell.percentLabel.stringValue = ""
            cell.bar.fraction = 0
        }
        return cell
    }
}

private final class SpaceTabSizeCell: NSTableCellView {
    let sizeLabel = NSTextField(labelWithString: "")
    let percentLabel = NSTextField(labelWithString: "")
    let bar = VolumeCapacityBar()

    init() {
        super.init(frame: .zero)
        sizeLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        sizeLabel.alignment = .right
        percentLabel.font = .monospacedDigitSystemFont(ofSize: 9.5, weight: .regular)
        percentLabel.textColor = .secondaryLabelColor
        percentLabel.alignment = .left

        let topRow = NSStackView(views: [percentLabel, NSView(), sizeLabel])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY

        let stack = NSStackView(views: [topRow, bar])
        stack.orientation = .vertical
        stack.alignment = .trailing
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            topRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            bar.widthAnchor.constraint(equalTo: stack.widthAnchor),
            bar.heightAnchor.constraint(equalToConstant: 3)
        ])
    }

    required init?(coder: NSCoder) { nil }
}

// MARK: - Spacedrive-Style Category Switcher

/// Spacedrive-style category switcher with a smooth sliding active pill indicator.
@MainActor
private final class SpaceCategoryPillBar: NSView {
    private let indicator = NSView()
    private let stack = NSStackView()
    private var buttons: [NSButton] = []
    private(set) var selectedIndex: Int = 0
    var onSelect: ((Int) -> Void)?

    init(titles: [String]) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false

        indicator.wantsLayer = true
        indicator.layer?.cornerRadius = 6
        indicator.layer?.borderWidth = 0.75
        addSubview(indicator)

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 30),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -3),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3)
        ])

        for (idx, title) in titles.enumerated() {
            let btn = NSButton()
            btn.title = title
            btn.tag = idx
            btn.isBordered = false
            btn.bezelStyle = .inline
            btn.font = .systemFont(ofSize: 12, weight: .medium)
            btn.target = self
            btn.action = #selector(itemClicked(_:))
            btn.translatesAutoresizingMaskIntoConstraints = false
            btn.heightAnchor.constraint(equalToConstant: 24).isActive = true
            buttons.append(btn)
            stack.addArrangedSubview(btn)
        }

        updateAppearance()
        updateButtonStyles()
    }

    required init?(coder: NSCoder) { nil }

    func updateTitles(_ titles: [String]) {
        for (idx, title) in titles.enumerated() where buttons.indices.contains(idx) {
            buttons[idx].title = title
        }
        updateButtonStyles()
        needsLayout = true
    }

    func select(index: Int, animated: Bool) {
        guard buttons.indices.contains(index) else { return }
        selectedIndex = index
        updateButtonStyles()
        positionIndicator(animated: animated)
    }

    override func layout() {
        super.layout()
        positionIndicator(animated: false)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
        updateButtonStyles()
    }

    private func updateAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.06 : 0.045).cgColor
            layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.45).cgColor
            indicator.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.88 : 0.92).cgColor
            indicator.layer?.borderColor = NSColor.controlAccentColor.cgColor
        }
    }

    private func updateButtonStyles() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for (idx, btn) in buttons.enumerated() {
                let isSelected = (idx == selectedIndex)
                let color: NSColor = isSelected ? .white : .secondaryLabelColor
                let weight: NSFont.Weight = isSelected ? .semibold : .medium
                btn.attributedTitle = NSAttributedString(string: "  \(btn.title.trimmingCharacters(in: .whitespaces))  ", attributes: [
                    .font: NSFont.systemFont(ofSize: 11.5, weight: weight),
                    .foregroundColor: color
                ])
            }
        }
    }

    private func positionIndicator(animated: Bool) {
        guard buttons.indices.contains(selectedIndex) else { return }
        stack.layoutSubtreeIfNeeded()
        let targetFrame = stack.convert(buttons[selectedIndex].frame, to: self)
        guard targetFrame.width > 0 else { return }
        if animated && indicator.frame.width > 0 {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.20
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                indicator.animator().frame = targetFrame
            }
        } else {
            indicator.frame = targetFrame
        }
    }

    @objc private func itemClicked(_ sender: NSButton) {
        guard sender.tag != selectedIndex else { return }
        select(index: sender.tag, animated: true)
        onSelect?(sender.tag)
    }
}



import AppKit
import Foundation
import QuartzCore

// Uses shared SpaceMetricStatCardView from SpaceUIComponents.swift.

// MARK: - Full-Width Space & Cleanup Tab ViewController

@MainActor
final class SpaceCleanupTabViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSSplitViewDelegate {
    let spaceAnalysis: PaneSpaceAnalysis
    private(set) var currentDirectory: URL
    private var backHistory: [URL] = []
    private var forwardHistory: [URL] = []
    private var treemapDrillOrigins: [URL: NSRect] = [:]
    private var pendingTreemapDrill: (target: URL, fromRect: NSRect?, zoomIn: Bool)?
    private var lastRenderedSpaceRevision = -1
    private var lastRenderedSpaceScanning = false
    private var lastRenderedSpaceLoading = false
    private var lastRenderedSpaceStale = false
    private var lastRenderedSpaceFeedback: String?

    var onOpenInWorkspace: ((URL, [URL]) -> Void)?
    var onSelectionChanged: (() -> Void)?
    var onDirectoryChanged: ((URL) -> Void)?

    private enum PrimarySection: Int {
        case systemStatus = 0
        case junkCleanup = 1
        case spaceAnalysis = 2
        case appUninstaller = 3
        case orphanLeftovers = 4
        case startupItems = 5
        case petAndWidgets = 6
        case aiAgents = 7
        case presence = 8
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
    private var breadcrumbMinimumWidth: NSLayoutConstraint?
    private let spinner = NSProgressIndicator()
    private let scanStatusPill = SemanticScanStatusPillView()
    private let spaceScanMotion = ScanMotionController()
    private var wasSpaceScanning = false
    private var mountedVolumes: [(name: String, url: URL)] = []

    // Overview strip
    private let volumeLabel = NSTextField(labelWithString: "")
    private let volumeBar = VolumeCapacityBar()
    private var volumeCapacityRefresh = VolumeCapacityRefreshState()
    private let cardsStack = GroupedMetricStrip()
    private let dirSizeCard = SpaceMetricStatCardView(title: L("当前目录占用", "Folder Size"), grouped: true, primary: true)
    private let filesCard = SpaceMetricStatCardView(title: L("扫描状态与文件数", "Files & Status"), grouped: true)
    private let cleanableCard = SpaceMetricStatCardView(title: L("可清理候选估算", "Cleanup Candidates"), grouped: true)
    private let freeSpaceCard = SpaceMetricStatCardView(title: L("当前卷可用空间", "Volume Available"), grouped: true)

    private static var primarySectionTitles: [String] {
        [
            L("系统状态", "System Status"),
            L("垃圾清理", "Junk Cleanup"),
            L("空间分析", "Space Analysis"),
            L("应用卸载", "Uninstall Apps"),
            L("已删应用残留", "Orphan Leftovers"),
            L("启动项", "Startup Items"),
            L("桌宠与小组件", "Pet & Widgets"),
            L("AI Agent", "AI Agents"),
            L("临场感知", "Presence")
        ]
    }

    private static var spaceSubCategoryTitles: [String] {
        DirectorySpaceReport.Category.allCases.map(\.title)
    }

    private static var childrenKindFilterTitles: [String] {
        [L("全部", "All"), L("仅目录", "Folders"), L("仅文件", "Files")]
    }

    // Primary section bar + Space Analysis sub-category bar + filter
    private let primaryModeBar = SpaceCategoryPillBar(
        titles: SpaceCleanupTabViewController.primarySectionTitles,
        controlSize: .regular, fontSize: 13, segmentTitlePadding: 18
    )
    private let categoryBar: SpaceCategoryPillBar
    private let childrenKindFilterBar = SpaceCategoryPillBar(titles: SpaceCleanupTabViewController.childrenKindFilterTitles, segmentTitlePadding: 16)
    private let subModeRow = NSStackView()
    private let subModeSpacer = NSView()
    private let filterField = NSSearchField()
    private let reasonBanner = NSTextField(wrappingLabelWithString: "")

    // Space Analysis idle landing container (sits directly on window canvas without an extra white card mask)
    private let analysisIdleCard = NSView()
    private let analysisIdlePathLabel = NSTextField(labelWithString: "")
    private let analysisStartButton = SpacePillButton(title: L("开始分析空间", "Start Space Analysis"), symbol: "chart.pie.fill", tone: .accent)

    // Content area (lazily instantiated per section to keep launch/idle memory minimal)
    private let topSection = NSStackView()
    private var primaryHeader: MaintenancePrimaryHeaderView?
    // Cached sections retain their state, but must not impose either
    // dimension on the active page. In particular, a hidden status view
    // with no width can reflow into one tall column; vertical pins would
    // export that height to the whole main window.
    private var optionalSectionConstraints: [ObjectIdentifier: [NSLayoutConstraint]] = [:]
    private var junkCleanupView: JunkCleanupView?
    private let spaceContentContainer = NSView()
    private let contentSplit = NSSplitView()
    private let treemapView = SpaceTreemapView()
    private let splitRightContainer = NSView()
    private let tableCard = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true)
    private let tableScroll = ColumnFittingScrollView()
    private let tableView = ContextMenuTableView()
    private let tablePathFooterBar = SpacePathFooterBar()
    private var tableCardHostConstraints: [NSLayoutConstraint] = []
    private weak var currentTableHost: NSView?
    private var appUninstallerView: AppUninstallerView?
    private var orphanLeftoversView: OrphanLeftoversView?
    private var startupItemsView: StartupItemsView?
    private var systemStatusView: SystemStatusDashboardView?
    private var pixelPetStudioView: PixelPetStudioView?
    private var agentHubView: AgentHubView?
    private var presenceView: PresenceSettingsView?

    // Contextual action toolbar (positioned above table)
    private let cleanupBar = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true)
    private let cleanupSummaryLabel = NSTextField(labelWithString: "")
    private let selectRecommendedButton = SpacePillButton(tone: .accent)
    private let clearChecksButton = SpacePillButton(tone: .subtle)
    private let revealButton = SpacePillButton(tone: .subtle)
    private let trashCheckedButton = SpacePillButton(tone: .destructive)
    private let undoDuplicateTrashButton = SpacePillButton(tone: .subtle)
    private var duplicateConfirmation = false
    private var duplicateOwnNotifications = Set<URL>()
    private nonisolated(unsafe) var directoryChangeObserver: NSObjectProtocol?
    private let duplicateTrashProvider: ((URL) throws -> URL?)?
    private var duplicateMutation: FileOperationCancellation?
    private var ordinaryMutation: FileOperationCancellation?
    private var ordinaryConfirmation = false
    private var duplicateBusy: Bool { duplicateConfirmation || duplicateMutation != nil || ordinaryConfirmation || ordinaryMutation != nil }
    private var duplicateGroupLabels: [URL: String] = [:]
    private static var duplicateReceipts: [String: [DuplicateSpaceScanner.TrashReceipt]] = [:]
    private var duplicateReceiptKey: String { (spaceAnalysis.scanRoot ?? currentDirectory).standardizedFileURL.path }
    private var canReviewDuplicates: Bool {
        guard !duplicateBusy, !spaceAnalysis.isScanning, !spaceAnalysis.duplicateStale,
              let report = spaceAnalysis.viewedDuplicateReport else { return false }
        return report.state == .complete || report.state == .partial
    }

    private enum ChildrenKindFilter: Int {
        case all = 0, foldersOnly = 1, filesOnly = 2
    }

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
    private var childrenKindFilter: ChildrenKindFilter = .all
    private var buildStatusFilter: BuildStatusFilter = .all
    private var tableSortMode: TableSortMode = .sizeDesc
    private var iconReloadScheduled = false

    // SplitView width management (preserves user-dragged divider width across live scan refreshes)
    private var isApplyingProgrammaticSplit = false
    private var userTreemapRatio: CGFloat?

    private var activeSection: PrimarySection {
        PrimarySection(rawValue: primaryModeBar.selectedIndex) ?? .systemStatus
    }

    private var isJunkCleanupTab: Bool { activeSection == .junkCleanup }
    private var isSpaceAnalysisTab: Bool { activeSection == .spaceAnalysis }
    private var isAppUninstallerTab: Bool { activeSection == .appUninstaller }
    private var isOrphanLeftoversTab: Bool { activeSection == .orphanLeftovers }
    private var isStartupItemsTab: Bool { activeSection == .startupItems }
    private var isSystemStatusTab: Bool { activeSection == .systemStatus }
    private var isPetAndWidgetsTab: Bool { activeSection == .petAndWidgets }
    private var isAIAgentsTab: Bool { activeSection == .aiAgents }
    private var isPresenceTab: Bool { activeSection == .presence }

    private var category: DirectorySpaceReport.Category {
        let idx = max(0, min(categoryBar.selectedIndex, DirectorySpaceReport.Category.allCases.count - 1))
        return DirectorySpaceReport.Category.allCases[idx]
    }

    private var isCleanupCategory: Bool {
        switch category {
        case .oldDownloads, .installers, .buildProducts, .duplicates: return true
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

    func openSettingsMaintenance(_ destination: SettingsMaintenanceDestination) {
        let section:PrimarySection
        switch destination {
        case .cleanup:section = .junkCleanup
        case .performance:section = .systemStatus
        case .agents:section = .aiAgents
        }
        primaryModeBar.select(index: section.rawValue, animated: true)
        primarySectionChanged()
    }

    func openAppUninstaller(selecting appURL: URL? = nil) {
        primaryModeBar.select(index: PrimarySection.appUninstaller.rawValue, animated: true)
        primarySectionChanged()
        if let appURL {
            ensureAppUninstallerView().focusApp(at: appURL)
        }
    }

    /// Spotlight prefix navigation. Only switches the visible section and applies
    /// the page's existing search filter; never scans-to-clean, cleans or uninstalls.
    func openSpotlightMaintenance(uninstaller: Bool, filter: String, selectingApp appURL: URL? = nil) {
        if uninstaller {
            openAppUninstaller(selecting: appURL)
        } else {
            openSettingsMaintenance(.cleanup)
        }
        let text = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        filterText = text
        filterField.stringValue = text
        filterChanged()
    }

    // Owned by the outer tab host. Presentation/occlusion and data refresh
    // must not end an intentional edit or change the first responder.
    var defaultNavigationResponder: NSView? { primaryHeader }

    func focusForTabNavigation() {
        primaryHeader?.focusNavigation()
    }

    private var isTabActive = false
    private var idleReclaimTask: Task<Void, Never>?

    func setTabActive(_ active: Bool) {
        guard isTabActive != active else { return }
        isTabActive = active
        updateSectionPresentation()
        if !active { pendingTreemapDrill = nil; treemapView.cancelDrillTransition() }
        if active {
            idleReclaimTask?.cancel()
            idleReclaimTask = nil
            if isViewLoaded {
                activateCurrentSectionView()
                refreshUI()
            }
        } else {
            systemStatusView?.stopMonitoring()
            scheduleIdleMemoryReclaim()
        }
    }

    private func updateSectionPresentation() {
        if !isTabActive || !isSpaceAnalysisTab { spaceScanMotion.cancelScan(); wasSpaceScanning = false }
        presenceView?.setPresentationActive(isTabActive && isPresenceTab)
        agentHubView?.setPresentationActive(isTabActive && isAIAgentsTab)
        pixelPetStudioView?.setPresentationActive(isTabActive && isPetAndWidgetsTab)
        junkCleanupView?.setPresentationActive(isTabActive && isJunkCleanupTab)
        appUninstallerView?.setPresentationActive(isTabActive && isAppUninstallerTab)
    }

    private func activateCurrentSectionView() {
        switch activeSection {
        case .systemStatus:
            let v = ensureSystemStatusView()
            v.alphaValue = 1.0
            if isTabActive { v.startMonitoring() }
            v.applySearchFilter(filterText)
        case .junkCleanup:
            let v = ensureJunkCleanupView()
            v.alphaValue = 1.0
            v.applySearchFilter(filterText)
        case .appUninstaller:
            let v = ensureAppUninstallerView()
            v.alphaValue = 1.0
            if isTabActive { v.ensureLoaded() }
            v.applySearchFilter(filterText)
        case .orphanLeftovers:
            let v = ensureOrphanLeftoversView()
            v.alphaValue = 1.0
            if isTabActive { v.ensureLoaded() }
            v.applySearchFilter(filterText)
        case .startupItems:
            let v = ensureStartupItemsView()
            v.alphaValue = 1.0
            if isTabActive { v.ensureLoaded() }
            v.applySearchFilter(filterText)
        case .petAndWidgets:
            let v = ensurePixelPetStudioView()
            v.alphaValue = 1.0
            v.syncFromSettings()
        case .aiAgents:
            let v = ensureAgentHubView()
            v.alphaValue = 1.0
            if isTabActive { v.ensureLoaded() }
            v.applySearchFilter(filterText)
        case .presence:
            let v = ensurePresenceView()
            v.alphaValue = 1.0
            v.syncFromSettings()
        case .spaceAnalysis:
            break
        }
    }

    /// Releases inactive heavy subviews and cached space scan trees 30s after leaving the tab
    /// so long-running memory footprint drops back to baseline without interrupting active scans.
    private func scheduleIdleMemoryReclaim() {
        idleReclaimTask?.cancel()
        idleReclaimTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            guard let self, !self.isTabActive else { return }
            if !self.duplicateBusy && !self.spaceAnalysis.isScanning && !self.spaceAnalysis.isLoadingCachedReport {
                self.spaceAnalysis.leave(self.currentDirectory, discard: true)
            }
            if let v = self.junkCleanupView, !v.isScanning, !v.isCleaning {
                self.reclaimSectionView(v)
                self.junkCleanupView = nil
            }
            if let v = self.appUninstallerView, !v.isScanning {
                self.reclaimSectionView(v)
                self.appUninstallerView = nil
            }
            if let v = self.orphanLeftoversView, !v.isScanning {
                self.reclaimSectionView(v)
                self.orphanLeftoversView = nil
            }
            if let v = self.startupItemsView, !v.isScanning {
                self.reclaimSectionView(v)
                self.startupItemsView = nil
            }
            if let v = self.systemStatusView {
                v.stopMonitoring()
                self.reclaimSectionView(v)
                self.systemStatusView = nil
            }
            if let v = self.pixelPetStudioView {
                self.reclaimSectionView(v)
                self.pixelPetStudioView = nil
            }
            if let v = self.agentHubView, v.canReclaim {
                self.reclaimSectionView(v)
                self.agentHubView = nil
            }
            if let v = self.presenceView {
                self.reclaimSectionView(v)
                self.presenceView = nil
            }
            // A scan that outlived the first idle deadline must not pin results forever.
            if self.duplicateBusy || self.spaceAnalysis.isScanning || self.spaceAnalysis.isLoadingCachedReport || self.junkCleanupView?.isScanning == true || self.junkCleanupView?.isCleaning == true || self.appUninstallerView?.isScanning == true || self.orphanLeftoversView?.isScanning == true || self.startupItemsView?.isScanning == true || self.agentHubView?.isScanning == true {
                self.scheduleIdleMemoryReclaim()
            }
        }
    }

    func prepareForClose() -> Bool {
        !duplicateBusy && (agentHubView?.prepareForClose() ?? true)
    }

    func stopAllScans() {
        spaceAnalysis.stop()
        wasSpaceScanning = false
        spaceScanMotion.cancelScan()
        junkCleanupView?.stopScan()
        appUninstallerView?.stopScan()
        orphanLeftoversView?.stopScan()
        systemStatusView?.stopMonitoring()
    }

    init(initialURL: URL, duplicatePolicy: DuplicateSpacePolicy = .init(),
         duplicateTrashProvider: ((URL) throws -> URL?)? = nil,
         categoryMaterialOverride: AppBackgroundMaterial? = nil) {
        self.categoryBar = SpaceCategoryPillBar(titles: Self.spaceSubCategoryTitles,
                                                forcedFallbackMaterial: categoryMaterialOverride, segmentTitlePadding: 12)
        self.duplicateTrashProvider = duplicateTrashProvider
        self.spaceAnalysis = PaneSpaceAnalysis(includesDuplicates: true, duplicatePolicy: duplicatePolicy)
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
            self?.spaceAnalysisChanged()
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsDidChange(_:)), name: .appSettingsDidChange, object: nil
        )
        directoryChangeObserver = NotificationCenter.default.addObserver(
            forName: .directoryContentsDidChange, object: nil, queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated { self?.directoryContentsChanged(note) }
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshVolumeCapacity), name: NSApplication.didBecomeActiveNotification, object: nil
        )
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(volumeMountChanged), name: name, object: nil)
        }
        openDirectory(currentDirectory, pushHistory: false)
        if isTabActive && isSystemStatusTab {
            ensureSystemStatusView().startMonitoring()
        }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        DispatchQueue.main.async { [weak self] in
            self?.ensureBalancedSplitIfNeeded(force: false)
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        // Space Analysis may be narrower than the enclosing workspace due
        // to sidebars. Keep the new text entry and primary scan reachable;
        // only compact the secondary open-in-tab control.
        let width = view.bounds.width
        guard width > 0 else { return }
        primaryHeader?.updateLayout(for: max(0, width - 32))
        let compact = width < 800
        let title = compact ? "" : L("新标签页打开", "Open in New Tab")
        if openInWorkspaceButton.title != title { openInWorkspaceButton.title = title }
        let minimum: CGFloat = compact ? 74 : 140
        if breadcrumbMinimumWidth?.constant != minimum { breadcrumbMinimumWidth?.constant = minimum }
        breadcrumbBar.setAvailableWidthHint(compact ? max(74, width-600) : nil)
        updateSpaceCategoryLayout(for: width)
        fitSpaceTableColumns()
    }

    /// A secondary kind filter is related to, but not part of, the main
    /// category selector. Let it move to its own compact row rather than
    /// forcing the entire workspace wide or compressing native pill labels.
    private func updateSpaceCategoryLayout(for width: CGFloat) {
        guard width > 0 else { return }
        let combinedWidth = categoryBar.intrinsicContentSize.width + childrenKindFilterBar.intrinsicContentSize.width
            + 32 + LiquidGlassTokens.Spacing.section
        // Compare localized intrinsic sizes, not a hard-coded English/Chinese
        // breakpoint. Also leave headroom for the separator and outer insets.
        let wrap = width < max(800, combinedWidth + 16) && !childrenKindFilterBar.isHidden
        let wanted: NSUserInterfaceLayoutOrientation = wrap ? .vertical : .horizontal
        if subModeRow.orientation != wanted {
            subModeRow.orientation = wanted
            subModeRow.alignment = wrap ? .leading : .centerY
            subModeRow.spacing = wrap ? LiquidGlassTokens.Spacing.tight : LiquidGlassTokens.Spacing.control
            subModeSpacer.isHidden = wrap
        }
    }

    /// Allocate visible columns from the *actual* scroll clip width, never
    /// from a long filename or a previously larger pane. The path/name label
    /// truncates in the middle; size and metadata remain visible without a
    /// horizontal scrollbar, including the treemap's narrowed right pane.
    private func fitSpaceTableColumns() {
        guard !spaceContentContainer.isHidden,
              let meta = tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("meta")),
              let check = tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("check")) else { return }
        var fixed: [MaintenanceTableColumnFit.Fixed] = []
        if !meta.isHidden { fixed.append(.init(id: "meta", preferred: 165, minimum: 64)) }
        if !check.isHidden { fixed.append(.init(id: "check", preferred: 28, minimum: 28)) }
        fixed.append(.init(id: "size", preferred: 138, minimum: 92))
        MaintenanceTableColumnFit.apply(to: tableView, viewport: tableScroll.contentView.bounds.width,
                                        primaryID: "name", primaryMinimum: 64, fixed: fixed)
    }

    private func applySpaceContentLayout(showTreemap: Bool, forceSplitBalance: Bool) {
        let targetHost: NSView = showTreemap ? splitRightContainer : spaceContentContainer
        let hostChanged = (currentTableHost !== targetHost)

        if contentSplit.isHidden != !showTreemap {
            contentSplit.isHidden = !showTreemap
        }

        if hostChanged {
            NSLayoutConstraint.deactivate(tableCardHostConstraints)
            tableCardHostConstraints.removeAll()
            tableCard.removeFromSuperview()
            tableCard.translatesAutoresizingMaskIntoConstraints = false
            targetHost.addSubview(tableCard)
            tableCardHostConstraints = [
                tableCard.topAnchor.constraint(equalTo: targetHost.topAnchor),
                tableCard.bottomAnchor.constraint(equalTo: targetHost.bottomAnchor),
                tableCard.leadingAnchor.constraint(equalTo: targetHost.leadingAnchor),
                tableCard.trailingAnchor.constraint(equalTo: targetHost.trailingAnchor)
            ]
            NSLayoutConstraint.activate(tableCardHostConstraints)
            currentTableHost = targetHost
        }

        if showTreemap && (hostChanged || forceSplitBalance) {
            spaceContentContainer.layoutSubtreeIfNeeded()
            ensureBalancedSplitIfNeeded(force: true)
            DispatchQueue.main.async { [weak self] in
                self?.ensureBalancedSplitIfNeeded(force: false)
            }
        }
    }

    private func ensureBalancedSplitIfNeeded(force: Bool = false) {
        guard !spaceContentContainer.isHidden, !contentSplit.isHidden else { return }
        let totalWidth = contentSplit.bounds.width
        guard totalWidth > 420 else { return }

        let minLeft: CGFloat = 220
        let maxLeft = max(minLeft, totalWidth - 340)
        let leftWidth = treemapView.frame.width
        let rightWidth = splitRightContainer.frame.width
        if force || leftWidth < minLeft - 4 || leftWidth > maxLeft + 4 || rightWidth < 340 - 4 {
            let ratio = userTreemapRatio ?? 0.50
            let target = min(max(round(totalWidth * ratio), minLeft), maxLeft)
            isApplyingProgrammaticSplit = true
            contentSplit.setPosition(target, ofDividerAt: 0)
            isApplyingProgrammaticSplit = false
        }
    }

    // MARK: - NSSplitViewDelegate

    func splitView(_ splitView: NSSplitView, canCollapseSubview subview: NSView) -> Bool {
        false
    }

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        if dividerIndex == 0 {
            return max(proposedMinimumPosition, 220)
        }
        return proposedMinimumPosition
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        let total = splitView.bounds.width
        if dividerIndex == 0 {
            return min(proposedMaximumPosition, max(220, total - 340))
        }
        return proposedMaximumPosition
    }

    func splitViewDidResizeSubviews(_ notification: Notification) {
        guard !isApplyingProgrammaticSplit, !spaceContentContainer.isHidden, !contentSplit.isHidden else { return }
        let totalWidth = contentSplit.bounds.width
        guard totalWidth > 420 else { return }

        let w = treemapView.frame.width
        if w >= 200 && w <= totalWidth - 300 {
            userTreemapRatio = min(max(w / totalWidth, 0.22), 0.72)
        }
    }

    deinit {
        if let directoryChangeObserver { NotificationCenter.default.removeObserver(directoryChangeObserver) }
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    func openDirectory(_ url: URL, pushHistory: Bool = true) {
        guard !duplicateBusy else { return }
        let target = url.standardizedFileURL
        if pushHistory && target != currentDirectory {
            backHistory.append(currentDirectory)
            forwardHistory.removeAll()
        }
        currentDirectory = target
        if pendingTreemapDrill?.target != target { pendingTreemapDrill = nil }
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
        updateSectionPresentation()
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

        // Compact Liquid Glass volume capacity capsule (sits on the SAME top row as primaryModeBar)
        let volumeTitleLabel = NSTextField(labelWithString: L("卷容量", "Volume"))
        volumeTitleLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        volumeTitleLabel.textColor = .secondaryLabelColor
        volumeTitleLabel.setContentHuggingPriority(.required, for: .horizontal)
        volumeTitleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        volumeLabel.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        volumeLabel.textColor = .labelColor
        volumeLabel.lineBreakMode = .byTruncatingMiddle
        volumeLabel.setContentHuggingPriority(.required, for: .vertical)
        volumeLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        volumeLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        volumeBar.translatesAutoresizingMaskIntoConstraints = false
        volumeBar.heightAnchor.constraint(equalToConstant: 6).isActive = true
        volumeBar.widthAnchor.constraint(equalToConstant: 76).isActive = true

        let volumeStack = NSStackView(views: [volumeTitleLabel, volumeBar, volumeLabel])
        volumeStack.orientation = .horizontal
        volumeStack.alignment = .centerY
        volumeStack.spacing = 8
        volumeStack.translatesAutoresizingMaskIntoConstraints = false

        let volumePill = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true)
        volumePill.translatesAutoresizingMaskIntoConstraints = false
        volumePill.addSubview(volumeStack)
        NSLayoutConstraint.activate([
            volumePill.heightAnchor.constraint(equalToConstant: 28),
            volumeStack.leadingAnchor.constraint(equalTo: volumePill.leadingAnchor, constant: LiquidGlassTokens.Spacing.related),
            volumeStack.trailingAnchor.constraint(equalTo: volumePill.trailingAnchor, constant: -LiquidGlassTokens.Spacing.related),
            volumeStack.centerYAnchor.constraint(equalTo: volumePill.centerYAnchor)
        ])
        volumePill.setContentHuggingPriority(.required, for: .horizontal)
        volumePill.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        // Use AppKit's own capsule bezel, search/cancel glyphs and focus
        // ring instead of the hand-drawn rectangular search imitation.
        filterField.placeholderString = L("搜索", "Search")
        filterField.setAccessibilityLabel(L("筛选路径或名称", "Filter paths or names"))
        filterField.toolTip = L("筛选路径或名称", "Filter paths or names")
        filterField.controlSize = .large
        filterField.bezelStyle = .roundedBezel
        filterField.sendsSearchStringImmediately = true
        NativeControlShape.applyCapsule(to: filterField)
        filterField.delegate = self
        filterField.target = self
        filterField.action = #selector(filterChanged)
        // Keep the native segmented control at its natural width, but do
        // not let its intrinsic width become the minimum of the whole window.
        // A medium window gets two rows; a genuinely narrow one gets a native
        // section picker with the same selection and all nine destinations.
        let primaryRow = MaintenancePrimaryHeaderView(
            tabs: primaryModeBar, titles: Self.primarySectionTitles,
            volume: volumePill, filter: filterField
        )
        primaryRow.onSelect = { [weak self] index in
            guard let self, self.primaryModeBar.selectedIndex != index else { return }
            self.primaryModeBar.select(index: index, animated: false)
            self.primarySectionChanged()
        }
        primaryHeader = primaryRow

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
        openInWorkspaceButton.setAccessibilityLabel(L("新标签页打开", "Open in New Tab"))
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
        breadcrumbBar.heightAnchor.constraint(equalToConstant: 28).isActive = true
        let crumbMinimum = breadcrumbBar.widthAnchor.constraint(greaterThanOrEqualToConstant: 140)
        crumbMinimum.isActive = true
        breadcrumbMinimumWidth = crumbMinimum
        // A long external volume name must not evict the actions. The
        // popup menu still exposes its full text and every mounted volume.
        volumePopup.widthAnchor.constraint(lessThanOrEqualToConstant: 150).isActive = true
        volumePopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 62).isActive = true
        volumePopup.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        volumePopup.setContentHuggingPriority(.required, for: .horizontal)
        volumePopup.cell?.lineBreakMode = .byTruncatingTail
        for fixedBtn in [backButton, forwardButton, upButton, openInWorkspaceButton, scanButton] as [NSView] {
            fixedBtn.setContentCompressionResistancePriority(.required, for: .horizontal)
            fixedBtn.setContentHuggingPriority(.required, for: .horizontal)
        }

        // Directory size is the focal measure; related facts share one surface.
        cardsStack.setMetrics([dirSizeCard, filesCard, cleanableCard, freeSpaceCard], primaryWeight: 1.2)

        // 5. Space Analysis secondary category bar
        categoryBar.onSelect = { [weak self] _ in
            self?.categoryChanged()
        }
        childrenKindFilterBar.onSelect = { [weak self] idx in
            guard let self else { return }
            self.childrenKindFilter = ChildrenKindFilter(rawValue: idx) ?? .all
            self.refreshUI()
        }
        subModeSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        subModeSpacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subModeRow.detachesHiddenViews = true
        subModeRow.addArrangedSubview(categoryBar)
        subModeRow.addArrangedSubview(subModeSpacer)
        subModeRow.addArrangedSubview(childrenKindFilterBar)
        subModeRow.orientation = .horizontal
        subModeRow.alignment = .centerY
        subModeRow.spacing = 10

        reasonBanner.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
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
        tableCard.addSubview(tablePathFooterBar)
        NSLayoutConstraint.activate([
            tableScroll.topAnchor.constraint(equalTo: tableCard.topAnchor),
            tableScroll.bottomAnchor.constraint(equalTo: tablePathFooterBar.topAnchor),
            tableScroll.leadingAnchor.constraint(equalTo: tableCard.leadingAnchor),
            tableScroll.trailingAnchor.constraint(equalTo: tableCard.trailingAnchor),
            tablePathFooterBar.leadingAnchor.constraint(equalTo: tableCard.leadingAnchor),
            tablePathFooterBar.trailingAnchor.constraint(equalTo: tableCard.trailingAnchor),
            tablePathFooterBar.bottomAnchor.constraint(equalTo: tableCard.bottomAnchor)
        ])

        contentSplit.isVertical = true
        contentSplit.dividerStyle = .thin
        contentSplit.delegate = self
        contentSplit.addArrangedSubview(treemapView)
        contentSplit.addArrangedSubview(splitRightContainer)
        contentSplit.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        contentSplit.setHoldingPriority(.init(260), forSubviewAt: 1)
        contentSplit.translatesAutoresizingMaskIntoConstraints = false
        spaceContentContainer.addSubview(contentSplit)
        NSLayoutConstraint.activate([
            contentSplit.topAnchor.constraint(equalTo: spaceContentContainer.topAnchor),
            contentSplit.bottomAnchor.constraint(equalTo: spaceContentContainer.bottomAnchor),
            contentSplit.leadingAnchor.constraint(equalTo: spaceContentContainer.leadingAnchor),
            contentSplit.trailingAnchor.constraint(equalTo: spaceContentContainer.trailingAnchor)
        ])
        spaceContentContainer.setContentHuggingPriority(.defaultLow, for: .vertical)
        spaceContentContainer.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        // 8. Contextual Action Bar (positioned directly above the table/treemap split)
        setupCleanupBar()

        for v in [primaryRow, headerBar, cardsStack, subModeRow, reasonBanner] {
            v.setContentHuggingPriority(.required, for: .vertical)
            v.setContentCompressionResistancePriority(.required, for: .vertical)
            topSection.addArrangedSubview(v)
        }
        topSection.orientation = .vertical
        topSection.distribution = .fill
        topSection.alignment = .leading
        topSection.spacing = 8
        topSection.detachesHiddenViews = true
        topSection.setHuggingPriority(.required, for: .vertical)
        topSection.setContentHuggingPriority(.required, for: .vertical)
        topSection.setContentCompressionResistancePriority(.required, for: .vertical)
        for v in [primaryRow, headerBar, cardsStack, subModeRow, reasonBanner] {
            let width = v.widthAnchor.constraint(equalTo: topSection.widthAnchor)
            if v === primaryRow { width.isActive = true }
            else { registerOptionalSectionConstraints([width], for: v) }
        }

        for v in [topSection, analysisIdleCard, cleanupBar, spaceContentContainer] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }

        NSLayoutConstraint.activate([
            topSection.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            topSection.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            topSection.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

            analysisIdleCard.topAnchor.constraint(equalTo: topSection.bottomAnchor, constant: 8),
            analysisIdleCard.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12),

            cleanupBar.topAnchor.constraint(equalTo: topSection.bottomAnchor, constant: 8),
            cleanupBar.heightAnchor.constraint(equalToConstant: 38),

            spaceContentContainer.topAnchor.constraint(equalTo: cleanupBar.bottomAnchor, constant: 8),
            // The table is reparented between this container and its split
            // pane, so keep the container's geometry stable while hidden.
            spaceContentContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            spaceContentContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            spaceContentContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12)
        ])

        for section in [analysisIdleCard, cleanupBar] {
            registerOptionalSectionConstraints([
                section.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
                section.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16)
            ], for: section)
        }

        // 恢复上次选择的功能分区，仅按需实例化当前激活的那个子视图
        let savedIdx = AppStorage.spaceCleanupSectionIndex
        if savedIdx >= 0 && savedIdx < Self.primarySectionTitles.count {
            primaryModeBar.select(index: savedIdx, animated: false)
        }
        primaryHeader?.syncSelection()
        activateCurrentSectionView()
    }

    private func registerOptionalSectionConstraints(_ constraints: [NSLayoutConstraint], for section: NSView) {
        optionalSectionConstraints[ObjectIdentifier(section)] = constraints
        if !section.isHidden { NSLayoutConstraint.activate(constraints) }
    }

    private func setSectionHidden(_ section: NSView?, _ hidden: Bool) {
        guard let section else { return }
        let constraints = optionalSectionConstraints[ObjectIdentifier(section)] ?? []
        if section.isHidden != hidden { section.isHidden = hidden }
        let changed = constraints.filter { $0.isActive == hidden }
        if hidden { NSLayoutConstraint.deactivate(changed) }
        else { NSLayoutConstraint.activate(changed) }
    }

    private func syncCachedSectionVisibility() {
        setSectionHidden(junkCleanupView, !isJunkCleanupTab)
        setSectionHidden(appUninstallerView, !isAppUninstallerTab)
        setSectionHidden(orphanLeftoversView, !isOrphanLeftoversTab)
        setSectionHidden(startupItemsView, !isStartupItemsTab)
        setSectionHidden(systemStatusView, !isSystemStatusTab)
        setSectionHidden(pixelPetStudioView, !isPetAndWidgetsTab)
        setSectionHidden(agentHubView, !isAIAgentsTab)
        setSectionHidden(presenceView, !isPresenceTab)
    }

    private func reclaimSectionView(_ section: NSView) {
        if let constraints = optionalSectionConstraints.removeValue(forKey: ObjectIdentifier(section)) {
            NSLayoutConstraint.deactivate(constraints)
        }
        section.removeFromSuperview()
    }

    private func pinSectionView(_ sectionView: NSView) {
        sectionView.translatesAutoresizingMaskIntoConstraints = false
        sectionView.setContentHuggingPriority(.init(1), for: .vertical)
        sectionView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        view.addSubview(sectionView)
        registerOptionalSectionConstraints([
            sectionView.topAnchor.constraint(equalTo: topSection.bottomAnchor, constant: 8),
            sectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12),
            sectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            sectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16)
        ], for: sectionView)
    }

    @discardableResult
    private func ensureJunkCleanupView() -> JunkCleanupView {
        if let existing = junkCleanupView { return existing }
        let v = JunkCleanupView()
        v.isHidden = !isJunkCleanupTab
        v.onOpenInNewTab = { [weak self] dir, sel in self?.onOpenInWorkspace?(dir, sel) }
        v.onCleanupCompleted = { [weak self] in
            // Mark the space analysis stale without leaking cleanup diagnostics
            // or its completion message into a different workspace section.
            self?.spaceAnalysis.recordTrashFeedback(nil)
            self?.volumeCapacityRefresh.invalidate()
            self?.refreshUI()
        }
        v.onStateChanged = { [weak self] in
            guard let self, self.isTabActive && self.isJunkCleanupTab else { return }
            self.refreshUI()
        }
        pinSectionView(v)
        junkCleanupView = v
        v.setPresentationActive(isTabActive && isJunkCleanupTab)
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
            self?.volumeCapacityRefresh.invalidate()
            self?.refreshUI()
        }
        pinSectionView(v)
        appUninstallerView = v
        v.setPresentationActive(isTabActive && isAppUninstallerTab)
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
            self?.volumeCapacityRefresh.invalidate()
            self?.refreshUI()
        }
        pinSectionView(v)
        orphanLeftoversView = v
        return v
    }

    @discardableResult
    private func ensureStartupItemsView() -> StartupItemsView {
        if let existing = startupItemsView { return existing }
        let v = StartupItemsView()
        v.isHidden = !isStartupItemsTab
        v.onOpenInNewTab = { [weak self] dir, sel in self?.onOpenInWorkspace?(dir, sel) }
        v.onOperationCompleted = { [weak self] msg in
            self?.spaceAnalysis.recordTrashFeedback(msg)
            self?.volumeCapacityRefresh.invalidate()
            self?.refreshUI()
        }
        pinSectionView(v)
        startupItemsView = v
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
    private func ensurePixelPetStudioView() -> PixelPetStudioView {
        if let existing = pixelPetStudioView { return existing }
        let v = PixelPetStudioView()
        v.isHidden = !isPetAndWidgetsTab
        pinSectionView(v)
        pixelPetStudioView = v
        v.setPresentationActive(isTabActive && isPetAndWidgetsTab)
        return v
    }

    @discardableResult
    private func ensureAgentHubView() -> AgentHubView {
        if let existing = agentHubView { return existing }
        let v = AgentHubView()
        v.isHidden = !isAIAgentsTab
        v.onOpenInNewTab = { [weak self] dir, sel in self?.onOpenInWorkspace?(dir, sel) }
        pinSectionView(v)
        agentHubView = v
        v.setPresentationActive(isTabActive && isAIAgentsTab)
        return v
    }

    @discardableResult
    private func ensurePresenceView() -> PresenceSettingsView {
        if let existing = presenceView { return existing }
        let v = PresenceSettingsView()
        v.isHidden = !isPresenceTab
        pinSectionView(v)
        presenceView = v
        v.setPresentationActive(isTabActive && isPresenceTab)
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
        descLbl.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body)
        descLbl.textColor = .secondaryLabelColor
        descLbl.alignment = .center
        descLbl.maximumNumberOfLines = 3

        analysisIdlePathLabel.font = .monospacedSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        analysisIdlePathLabel.textColor = .labelColor
        analysisIdlePathLabel.lineBreakMode = .byTruncatingMiddle
        analysisIdlePathLabel.alignment = .center
        analysisIdlePathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        descLbl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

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
        nameCol.minWidth = 26
        nameCol.width = 240
        nameCol.resizingMask = []

        let metaCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("meta"))
        metaCol.title = L("状态 / 距今 ▾", "Status / Age ▾")
        metaCol.minWidth = 24
        metaCol.width = 165
        metaCol.resizingMask = []

        let sizeCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("size"))
        sizeCol.headerCell.alignment = .right
        sizeCol.title = L("占用估算 ↓", "Estimated Size ↓")
        sizeCol.minWidth = 46
        sizeCol.width = 128
        sizeCol.resizingMask = []

        tableView.addTableColumn(checkCol)
        tableView.addTableColumn(nameCol)
        tableView.addTableColumn(metaCol)
        tableView.addTableColumn(sizeCol)
        tableView.allowsColumnResizing = false
        tableView.columnAutoresizingStyle = .noColumnAutoresizing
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
        tableScroll.onViewportWidthChange = { [weak self] in self?.fitSpaceTableColumns() }
        tableScroll.drawsBackground = false
        tableScroll.hasVerticalScroller = true
        tableScroll.hasHorizontalScroller = false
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
            if !duplicateBusy { spaceAnalysis.scan(currentDirectory) }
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
        cleanupBar.layer?.cornerCurve = .continuous

        cleanupSummaryLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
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

        undoDuplicateTrashButton.title = L("还原", "Restore")
        undoDuplicateTrashButton.setSymbol("arrow.uturn.backward")
        undoDuplicateTrashButton.target = self
        undoDuplicateTrashButton.action = #selector(restoreDuplicateTrash)
        undoDuplicateTrashButton.toolTip = L("核验并还原本次已移入废纸篓的重复文件，不覆盖已有文件。", "Restore verified duplicate files from Trash, without overwriting.")
        undoDuplicateTrashButton.isHidden = true

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let barStack = NSStackView(views: [
            scanStatusPill, cleanupSummaryLabel, spacer, selectRecommendedButton, clearChecksButton, revealButton, undoDuplicateTrashButton, trashCheckedButton
        ])
        barStack.orientation = .horizontal
        barStack.alignment = .centerY
        barStack.spacing = 6
        barStack.translatesAutoresizingMaskIntoConstraints = false
        cleanupBar.addSubview(barStack)
        NSLayoutConstraint.activate([
            barStack.leadingAnchor.constraint(equalTo: cleanupBar.leadingAnchor, constant: LiquidGlassTokens.Spacing.related),
            barStack.trailingAnchor.constraint(equalTo: cleanupBar.trailingAnchor, constant: -LiquidGlassTokens.Spacing.related),
            barStack.centerYAnchor.constraint(equalTo: cleanupBar.centerYAnchor)
        ])
        spaceScanMotion.bindSpinner(spinner)
        spaceScanMotion.bindStatusPill(scanStatusPill)
        spaceScanMotion.attachProgressBar(to: cleanupBar, edge: .bottom, height: 3)
        spaceScanMotion.attachAura(to: spaceContentContainer, height: 44)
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
            volumePopup.toolTip = mountedVolumes[idx].name
        }
    }

    private func spaceAnalysisChanged() {
        guard isTabActive, isSpaceAnalysisTab else { return }
        let scanning = spaceAnalysis.isScanning
        let loading = spaceAnalysis.isLoadingCachedReport
        if lastRenderedSpaceRevision == spaceAnalysis.reportRevision,
           lastRenderedSpaceScanning == scanning, lastRenderedSpaceLoading == loading,
           lastRenderedSpaceStale == spaceAnalysis.stale, lastRenderedSpaceFeedback == spaceAnalysis.lastTrashFeedback,
           let progress = spaceAnalysis.duplicateProgress {
            if category == .duplicates { reasonBanner.stringValue = duplicateProgressText(progress) }
            if let report = spaceAnalysis.report {
                filesCard.update(value: "\(report.files)", subtitle: L("核验重复文件…", "Verifying duplicates…"))
            }
            return
        }
        if lastRenderedSpaceRevision == spaceAnalysis.reportRevision, lastRenderedSpaceScanning == scanning, lastRenderedSpaceLoading == loading,
           lastRenderedSpaceStale == spaceAnalysis.stale, lastRenderedSpaceFeedback == spaceAnalysis.lastTrashFeedback,
           let progress = spaceAnalysis.progress, spaceAnalysis.scanRoot == currentDirectory {
            dirSizeCard.update(value: FileItem.formattedSize(progress.bytes), subtitle: L("正在多核扫描…", "Scanning across cores…"))
            filesCard.update(value: "\(progress.files)", subtitle: L("已读取文件数", "Files read so far"))
            return
        }
        refreshUI()
    }

    private func finishTreemapDrill(fromRect: NSRect?, zoomIn: Bool) {
        if spaceAnalysis.isLoadingCachedReport {
            pendingTreemapDrill = (currentDirectory, fromRect, zoomIn)
        } else {
            pendingTreemapDrill = nil
            treemapView.animateDrillTransition(fromRect: fromRect, zoomIn: zoomIn)
        }
    }

    /// Shared toolbar, independent of the selected primary section. Only the
    /// active workspace requests a refresh; the selected directory's metadata
    /// is queried off-main, never by a scan or a repeating timer.
    @objc private func refreshVolumeCapacity() {
        // Junk cleanup scans the user's home/system stores regardless of
        // which directory was last opened in Space Analysis.
        let capacityDirectory = isJunkCleanupTab ? FileManager.default.homeDirectoryForCurrentUser : currentDirectory
        let request = volumeCapacityRefresh.begin(
            for: capacityDirectory, active: isTabActive, now: ProcessInfo.processInfo.systemUptime
        )
        renderVolumeCapacity()
        guard let request else { return }
        Task { [weak self] in
            let capacity = await Task.detached(priority: .utility) {
                VolumeCapacityInfo.read(for: URL(fileURLWithPath: request.directory.path))
            }.value
            guard let self else { return }
            let accepted = self.volumeCapacityRefresh.complete(
                request, capacity: capacity, now: ProcessInfo.processInfo.systemUptime
            )
            guard self.isTabActive else { return }
            if accepted {
                self.renderVolumeCapacity()
                if self.isSpaceAnalysisTab, self.spaceAnalysis.progress == nil, let report = self.spaceAnalysis.report {
                    self.renderDirectoryVolumeShare(report)
                }
            } else {
                // The directory changed or a cleanup/remount invalidated the
                // read while in flight. Request the now-current directory.
                self.refreshVolumeCapacity()
            }
        }
    }

    private func renderVolumeCapacity() {
        if isJunkCleanupTab {
            junkCleanupView?.updateVolumeCapacity(volumeCapacityRefresh.capacity)
        }
        if let capacity = volumeCapacityRefresh.capacity {
            volumeLabel.stringValue = capacity.shortFreeText
            primaryHeader?.needsLayout = true
            volumeLabel.toolTip = capacity.summaryText
            volumeBar.toolTip = capacity.summaryText
            volumeBar.fraction = capacity.usedFraction
            if isSpaceAnalysisTab {
                let pct = Int(round(capacity.usedFraction * 100))
                freeSpaceCard.update(
                    value: FileItem.formattedSize(capacity.availableBytes),
                    subtitle: L("已用 \(pct)% · 共 \(FileItem.formattedSize(capacity.totalBytes))", "\(pct)% used of \(FileItem.formattedSize(capacity.totalBytes))"),
                    accentColor: capacity.usedFraction >= 0.90 ? .systemRed : (capacity.usedFraction >= 0.80 ? .systemOrange : nil)
                )
            }
        } else {
            let unavailable = volumeCapacityRefresh.hasCompleted
            let status = unavailable ? L("无法读取卷容量", "Volume info unavailable") : L("正在读取卷容量…", "Reading volume…")
            volumeLabel.stringValue = unavailable ? L("不可用", "Unavailable") : L("读取中…", "Reading…")
            primaryHeader?.needsLayout = true
            volumeLabel.toolTip = status
            volumeBar.toolTip = status
            volumeBar.fraction = 0
            if isSpaceAnalysisTab {
                freeSpaceCard.update(value: "—", subtitle: status)
            }
        }
    }

    @objc private func volumeMountChanged() {
        volumeCapacityRefresh.invalidate(clear: true)
        guard isTabActive else { return }
        refreshVolumeCapacity()
    }

    private func renderDirectoryVolumeShare(_ report: DirectorySpaceReport) {
        let shareText: String
        if let capacity = volumeCapacityRefresh.capacity, capacity.usedBytes > 0 {
            let pct = min(100, Int(round(Double(report.bytes) / Double(capacity.usedBytes) * 100)))
            shareText = L("约占卷已用空间的 \(pct)%", "~\(pct)% of used volume space")
        } else {
            shareText = currentDirectory.lastPathComponent
        }
        dirSizeCard.update(value: report.sizeText, subtitle: shareText)
    }

    private func refreshUI() {
        lastRenderedSpaceRevision = spaceAnalysis.reportRevision
        lastRenderedSpaceScanning = spaceAnalysis.isScanning
        lastRenderedSpaceLoading = spaceAnalysis.isLoadingCachedReport
        lastRenderedSpaceStale = spaceAnalysis.stale
        lastRenderedSpaceFeedback = spaceAnalysis.lastTrashFeedback
        refreshVolumeCapacity()

        let liveCandidates: (bytes: Int64, count: Int) = {
            guard isSpaceAnalysisTab, let report = spaceAnalysis.report else { return (0, 0) }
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
        analysisIdlePathLabel.toolTip = analysisIdlePathLabel.stringValue

        let hasSpaceDataOrScanning = (spaceAnalysis.report != nil || spaceAnalysis.isScanning)
        setSectionHidden(headerBar, !isSpaceAnalysisTab)
        setSectionHidden(cardsStack, !(isSpaceAnalysisTab && hasSpaceDataOrScanning))
        setSectionHidden(subModeRow, !(isSpaceAnalysisTab && hasSpaceDataOrScanning))

        // Scanning vs completed vs idle state for Space Analysis
        let isSpaceScanningNow = (spaceAnalysis.isScanning && isTabActive && isSpaceAnalysisTab)
        if isSpaceScanningNow {
            let liveScanStatus: String
            if spaceAnalysis.duplicateProgress != nil {
                liveScanStatus = L("正在核验重复文件…", "Verifying duplicates…")
            } else if let progress = spaceAnalysis.progress {
                liveScanStatus = L("多核扫描 · 已读 \(progress.files) 项", "Scanning · \(progress.files) files")
            } else {
                liveScanStatus = L("正在分析空间…", "Analyzing space…")
            }
            if !wasSpaceScanning {
                spaceScanMotion.beginScan(indeterminate: true, statusText: liveScanStatus)
            } else {
                spaceScanMotion.updateStatus(liveScanStatus)
            }
        } else if wasSpaceScanning {
            if spaceAnalysis.report != nil {
                spaceScanMotion.finishScan()
            } else {
                spaceScanMotion.cancelScan()
            }
        }
        wasSpaceScanning = isSpaceScanningNow

        if let progress = spaceAnalysis.progress {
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
            if let report = spaceAnalysis.report {
                scanButton.title = L("重新分析", "Rescan")
                scanButton.setSymbol("arrow.clockwise")
                scanButton.tone = .subtle
                renderDirectoryVolumeShare(report)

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

        if spaceAnalysis.isVerifyingDuplicates {
            scanButton.title = L("取消", "Cancel")
            scanButton.setSymbol("xmark")
            scanButton.tone = .subtle
            if let report = spaceAnalysis.report {
                filesCard.update(value: "\(report.files)", subtitle: L("核验重复文件…", "Verifying duplicates…"))
            }
        }
        if duplicateMutation != nil || ordinaryMutation != nil {
            scanButton.title = L("取消清理", "Cancel Cleanup")
            scanButton.setSymbol("xmark")
            scanButton.tone = .subtle
        }
        scanButton.isEnabled = !duplicateConfirmation && !ordinaryConfirmation

        // Banner text
        setSectionHidden(reasonBanner, isSystemStatusTab)
        if isJunkCleanupTab {
            if let feedback = junkCleanupView?.lastCompletionFeedback {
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
        } else if isStartupItemsTab {
            reasonBanner.stringValue = L(
                "统一管理用户/系统级 LaunchAgents、LaunchDaemons 与应用内嵌登录项，实时显示运行 PID/内存与失效残留，支持空格预览 plist 与一键启停。",
                "Manage user/system LaunchAgents, LaunchDaemons & embedded Login Items with live PID/memory, broken item detection, and Spacebar plist preview."
            )
            reasonBanner.textColor = .secondaryLabelColor
        } else if isSystemStatusTab {
            reasonBanner.stringValue = ""
        } else if isPetAndWidgetsTab {
            reasonBanner.stringValue = L(
                "自定义像素桌宠、管理桌面液态玻璃小组件，并查看像素风键盘与鼠标热力次数统计。",
                "Customize pixel pets, manage desktop widgets, and explore the pixel-art keyboard & mouse heatmap."
            )
            reasonBanner.textColor = .secondaryLabelColor
        } else if isAIAgentsTab {
            reasonBanner.stringValue = L(
                "按需流式管理 Claude Code / Codex / Cursor / Gemini / Antigravity 的对话用户输入、Skills、CLAUDE.md / AGENTS.md 指令、MCP 与 Artifacts，支持一键软链统一到 ~/.agents。",
                "On-demand hub for Agent prompts, Skills, CLAUDE.md/AGENTS.md rules, MCP servers, and Artifacts with ~/.agents symlink unification."
            )
            reasonBanner.textColor = .secondaryLabelColor
        } else if isPresenceTab {
            reasonBanner.stringValue = L(
                "通过被动 BLE 信号感知可信设备（iPhone、Apple Watch 等）远近，实现离开自动锁屏与临场联动；不保存系统密码，关闭即零后台耗电。",
                "Passively senses trusted BLE devices (iPhone, Apple Watch) for walk-away auto-lock and presence triggers; zero password storage and zero overhead when off."
            )
            reasonBanner.textColor = .secondaryLabelColor
        } else if isSpaceAnalysisTab && category == .duplicates && hasSpaceDataOrScanning {
            reasonBanner.stringValue = duplicateBannerText()
            reasonBanner.textColor = spaceAnalysis.duplicateStale ? .systemOrange : .secondaryLabelColor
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

        syncCachedSectionVisibility()

        let showSpaceIdle = isSpaceAnalysisTab && !hasSpaceDataOrScanning
        let showSpaceContent = isSpaceAnalysisTab && hasSpaceDataOrScanning
        let contentWasHidden = spaceContentContainer.isHidden
        setSectionHidden(analysisIdleCard, !showSpaceIdle)
        setSectionHidden(cleanupBar, !showSpaceContent)
        setSectionHidden(spaceContentContainer, !showSpaceContent)
        if !showSpaceContent { pendingTreemapDrill = nil; treemapView.cancelDrillTransition(); return }

        // Entries & columns (preserve user selection across live streaming refreshes)
        childrenKindFilterBar.isHidden = (category != .children)
        updateSpaceCategoryLayout(for: view.bounds.width)
        let previousSelection = Set(selectedSpaceEntries.map { $0.url.standardizedFileURL })
        var ranked: [DirectorySpaceReport.Entry]
        if category == .children, let report = spaceAnalysis.report {
            let base = report.ranking(.children).entries
            switch childrenKindFilter {
            case .all:
                if report.directFiles.isEmpty {
                    ranked = base
                } else {
                    var seen = Set(base.map { $0.url.standardizedFileURL.path })
                    var merged = base
                    for file in report.directFiles where seen.insert(file.url.standardizedFileURL.path).inserted {
                        merged.append(file)
                    }
                    ranked = merged
                }
            case .foldersOnly:
                ranked = base.filter { $0.isDirectory }
            case .filesOnly:
                ranked = report.directFiles.isEmpty ? base.filter { !$0.isDirectory } : report.directFiles
            }
        } else if category == .duplicates {
            duplicateGroupLabels.removeAll(keepingCapacity: true)
            ranked = []
            if let duplicateReport = spaceAnalysis.viewedDuplicateReport {
                for (index, group) in duplicateReport.groups.enumerated() {
                    let label = L("第 \(index + 1) 组 · \(group.files.count) 份", "Group \(index + 1) · \(group.files.count) copies")
                    for file in group.files {
                        duplicateGroupLabels[file.url.standardizedFileURL] = label
                        ranked.append(.init(url: file.url, isDirectory: false, isPackage: false,
                                            modified: file.modified, identity: file.identity, bytes: file.bytes))
                    }
                }
            }
            checkedURLs.formIntersection(Set(ranked.map(\.url)))
        } else {
            ranked = spaceAnalysis.report?.ranking(category).entries ?? []
        }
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
        if category != .duplicates { switch tableSortMode {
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
        } }
        entries = ranked
        maximumBytes = max(entries.compactMap(\.bytes).max() ?? 0, 1)

        // Update column header titles to reflect active filter & sort
        if let nameCol = tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("name")) {
            nameCol.title = category != .duplicates && tableSortMode == .nameAsc ? L("项目 ↑", "Item ↑") : L("项目", "Item")
        }
        if let sizeCol = tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("size")) {
            if category == .duplicates { sizeCol.title = L("文件大小", "File Size") }
            else { switch tableSortMode {
            case .sizeDesc: sizeCol.title = L("占用估算 ↓", "Estimated Size ↓")
            case .sizeAsc: sizeCol.title = L("占用估算 ↑", "Estimated Size ↑")
            default: sizeCol.title = L("占用估算", "Estimated Size")
            } }
        }
        if let metaCol = tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("meta")) {
            metaCol.isHidden = (category == .children)
            if category == .duplicates {
                metaCol.title = L("组别 / 副本", "Group / Copies")
            } else if category == .buildProducts {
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

        // Only Directory Breakdown (.children) uses Left Treemap + Right Table split;
        // all other categories render full-width single-pane tableCard.
        let showTreemap = (category == .children)
        applySpaceContentLayout(showTreemap: showTreemap, forceSplitBalance: contentWasHidden)
        if let checkCol = tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("check")) {
            if checkCol.isHidden != !isCleanupCategory {
                checkCol.isHidden = !isCleanupCategory
            }
        }

        fitSpaceTableColumns()
        tableView.reloadData()
        if !previousSelection.isEmpty {
            let restoredRows = entries.indices.filter { previousSelection.contains(entries[$0].url.standardizedFileURL) }
            if !restoredRows.isEmpty {
                tableView.selectRowIndexes(IndexSet(restoredRows), byExtendingSelection: false)
            } else {
                tableView.deselectAll(nil)
            }
        }
        let selectedURLSet = Set(selectedSpaceEntries.map { $0.url.standardizedFileURL })
        if showTreemap {
            treemapView.update(entries: entries, selectedURLs: selectedURLSet)
            if let pending = pendingTreemapDrill, pending.target == currentDirectory, !spaceAnalysis.isLoadingCachedReport {
                pendingTreemapDrill = nil
                treemapView.animateDrillTransition(fromRect: pending.fromRect, zoomIn: pending.zoomIn)
            }
        }
        updateCleanupBar()
        updateSpacePathFooter()
    }

    private func updateSpacePathFooter() {
        if let first = selectedSpaceEntries.first {
            tablePathFooterBar.setURL(first.url)
        } else {
            tablePathFooterBar.setURL(currentDirectory)
        }
    }

    private func updateCleanupBar() {
        selectRecommendedButton.isHidden = !isCleanupCategory || category == .duplicates
        let isDuplicates = category == .duplicates
        undoDuplicateTrashButton.isHidden = !isDuplicates || (Self.duplicateReceipts[duplicateReceiptKey]?.isEmpty ?? true)
        undoDuplicateTrashButton.isEnabled = !duplicateBusy && !spaceAnalysis.isScanning
        clearChecksButton.isHidden = !isCleanupCategory || checkedURLs.isEmpty

        let actionEntries: [DirectorySpaceReport.Entry]
        if isCleanupCategory {
            actionEntries = entries.filter { checkedURLs.contains(checkKey($0)) }
        } else {
            actionEntries = selectedSpaceEntries
        }

        let totalBytes = actionEntries.compactMap(\.bytes).reduce(0, +)
        if isDuplicates {
            if duplicateMutation != nil {
                cleanupSummaryLabel.stringValue = L("正在核验及处理文件…", "Verifying and processing files…")
            } else if actionEntries.isEmpty {
                let count = spaceAnalysis.viewedDuplicateReport?.groups.count ?? 0
                cleanupSummaryLabel.stringValue = L("\(count) 组 · \(entries.count) 份 · 手动勾选，每组保留一份", "\(count) groups · \(entries.count) copies · Check manually; retain one per group")
            } else {
                cleanupSummaryLabel.stringValue = L("已勾选 \(actionEntries.count) 份 · 逻辑大小 \(FileItem.formattedSize(totalBytes))", "\(actionEntries.count) checked · logical size \(FileItem.formattedSize(totalBytes))")
            }
        } else if isCleanupCategory {
            if actionEntries.isEmpty {
                cleanupSummaryLabel.stringValue = L("未勾选（共 \(entries.count) 项）· 勾选要清理的项目，或点「勾选建议项」", "0 checked (\(entries.count) found) · Check items or click Select Recommended")
            } else {
                cleanupSummaryLabel.stringValue = L(
                    "已勾选 \(actionEntries.count) 项 · 预计移入废纸篓 \(FileItem.formattedSize(totalBytes))",
                    "\(actionEntries.count) checked · ~\(FileItem.formattedSize(totalBytes)) to Trash"
                )
            }
        } else {
            if actionEntries.isEmpty {
                if category == .children {
                    let dirCount = entries.filter(\.isDirectory).count
                    let fileCount = entries.count - dirCount
                    cleanupSummaryLabel.stringValue = L(
                        "共 \(entries.count) 项（\(dirCount) 个目录 · \(fileCount) 个文件）· 单击选中可定位或移入废纸篓",
                        "\(entries.count) items (\(dirCount) folders · \(fileCount) files) · Select to reveal or move to Trash"
                    )
                } else {
                    cleanupSummaryLabel.stringValue = L("共 \(entries.count) 项 · 单击选中可定位或移入废纸篓", "\(entries.count) items · Select to reveal or move to Trash")
                }
            } else {
                cleanupSummaryLabel.stringValue = L(
                    "已选中 \(actionEntries.count) 项 · \(FileItem.formattedSize(totalBytes))",
                    "\(actionEntries.count) selected · \(FileItem.formattedSize(totalBytes))"
                )
            }
        }

        let hasSelection = !selectedSpaceEntries.isEmpty
        revealButton.isEnabled = hasSelection
        trashCheckedButton.isEnabled = !duplicateBusy && !actionEntries.isEmpty && (!isDuplicates || (
            canReviewDuplicates && (spaceAnalysis.viewedDuplicateReport.map {
                DuplicateSpaceScanner.canSelect(Set(actionEntries.map(\.url)), in: $0.groups)
            } ?? false)
        ))
        if isCleanupCategory {
            trashCheckedButton.title = actionEntries.isEmpty
                ? L("移到废纸篓", "Move to Trash")
                : L("移到废纸篓 (\(actionEntries.count) · \(FileItem.formattedSize(totalBytes)))", "Move to Trash (\(actionEntries.count) · \(FileItem.formattedSize(totalBytes)))")
        } else {
            trashCheckedButton.title = actionEntries.count > 1
                ? L("移到废纸篓 (\(actionEntries.count))", "Move to Trash (\(actionEntries.count))")
                : L("移到废纸篓", "Move to Trash")
        }
    }

    // MARK: - Actions

    @objc private func goBack() {
        guard !duplicateBusy else { return }
        guard let prev = backHistory.popLast() else { return }
        let departing = currentDirectory.standardizedFileURL
        if category == .children && !spaceContentContainer.isHidden { treemapView.prepareDrillTransition() }
        forwardHistory.append(currentDirectory)
        openDirectory(prev, pushHistory: false)
        if category == .children && !spaceContentContainer.isHidden {
            let targetRect = treemapView.tileRect(for: departing) ?? treemapDrillOrigins[departing]
            finishTreemapDrill(fromRect: targetRect, zoomIn: false)
        }
    }

    @objc private func goForward() {
        guard !duplicateBusy else { return }
        guard let next = forwardHistory.popLast() else { return }
        let canAnimate = (category == .children && !spaceContentContainer.isHidden)
        let originRect = canAnimate ? treemapView.tileRect(for: next) : nil
        if canAnimate { treemapView.prepareDrillTransition() }
        backHistory.append(currentDirectory)
        openDirectory(next, pushHistory: false)
        if category == .children && !spaceContentContainer.isHidden {
            finishTreemapDrill(fromRect: originRect, zoomIn: true)
        }
    }

    @objc private func goUp() {
        guard !duplicateBusy else { return }
        let departing = currentDirectory.standardizedFileURL
        let parent = currentDirectory.deletingLastPathComponent().standardizedFileURL
        guard parent != currentDirectory else { return }
        if category == .children && !spaceContentContainer.isHidden { treemapView.prepareDrillTransition() }
        openDirectory(parent)
        if category == .children && !spaceContentContainer.isHidden {
            let targetRect = treemapView.tileRect(for: departing) ?? treemapDrillOrigins[departing]
            finishTreemapDrill(fromRect: targetRect, zoomIn: false)
        }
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
        if isSpaceAnalysisTab, let duplicateMutation { duplicateMutation.cancel(); return }
        if isSpaceAnalysisTab, let ordinaryMutation { ordinaryMutation.cancel(); return }
        guard !duplicateBusy else { return }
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
        if isStartupItemsTab {
            ensureStartupItemsView().rescan()
            return
        }
        if spaceAnalysis.isScanning {
            spaceAnalysis.stop()
        } else {
            spaceAnalysis.scan(currentDirectory)
        }
    }

    @objc private func startSpaceAnalysisClicked() {
        guard !duplicateBusy else { return }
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
        // Commit an active edit before changing sections. If the outgoing
        // content owns focus, land on the stable header before it is hidden.
        // A click/keyboard selection of a visible section control keeps its
        // focus; mere data refreshes and resizing never end search editing.
        if let header = primaryHeader, let window = view.window {
            let responder = window.firstResponder as? NSView
            let searchFocused = window.firstResponder === filterField
                || (filterField.currentEditor() != nil && window.firstResponder === filterField.currentEditor())
            if searchFocused || (responder.map { $0.isDescendant(of: view) && !$0.isDescendant(of: header) } ?? false) {
                header.focusNavigation()
            }
        }
        AppStorage.spaceCleanupSectionIndex = primaryModeBar.selectedIndex
        primaryHeader?.syncSelection()
        // Release outgoing pages before constructing or measuring the new
        // content, not only after the remainder of refreshUI completes.
        syncCachedSectionVisibility()
        if !isSpaceAnalysisTab { pendingTreemapDrill = nil; treemapView.cancelDrillTransition() }
        updateSectionPresentation()
        checkedURLs.removeAll()
        if isSystemStatusTab {
            let v = ensureSystemStatusView()
            v.startMonitoring()
            v.applySearchFilter(filterText)
        } else {
            systemStatusView?.stopMonitoring()
        }
        if isJunkCleanupTab {
            ensureJunkCleanupView().applySearchFilter(filterText)
        } else if isAppUninstallerTab {
            let v = ensureAppUninstallerView()
            if isTabActive { v.ensureLoaded() }
            v.applySearchFilter(filterText)
        } else if isOrphanLeftoversTab {
            let v = ensureOrphanLeftoversView()
            if isTabActive { v.ensureLoaded() }
            v.applySearchFilter(filterText)
        } else if isStartupItemsTab {
            let v = ensureStartupItemsView()
            if isTabActive { v.ensureLoaded() }
            v.applySearchFilter(filterText)
        } else if isPetAndWidgetsTab {
            ensurePixelPetStudioView().syncFromSettings()
        } else if isAIAgentsTab {
            let v = ensureAgentHubView()
            if isTabActive { v.ensureLoaded() }
            v.applySearchFilter(filterText)
        } else if isPresenceTab {
            ensurePresenceView().syncFromSettings()
        }
        refreshUI()
        onSelectionChanged?()

        let activeView: NSView
        switch activeSection {
        case .junkCleanup:
            activeView = ensureJunkCleanupView()
        case .spaceAnalysis:
            activeView = (spaceAnalysis.report != nil || spaceAnalysis.isScanning) ? spaceContentContainer : analysisIdleCard
        case .appUninstaller:
            activeView = ensureAppUninstallerView()
        case .orphanLeftovers:
            activeView = ensureOrphanLeftoversView()
        case .startupItems:
            activeView = ensureStartupItemsView()
        case .systemStatus:
            activeView = ensureSystemStatusView()
        case .petAndWidgets:
            activeView = ensurePixelPetStudioView()
        case .aiAgents:
            activeView = ensureAgentHubView()
        case .presence:
            activeView = ensurePresenceView()
        }
        guard !FinderMotion.shouldReduceMotion else { activeView.alphaValue = 1; return }
        activeView.wantsLayer = true
        activeView.alphaValue = 0.0
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = FinderMotion.Timing.easeOut
            activeView.animator().alphaValue = 1.0
        }
    }

    #if DEBUG
    var testVolumeCapacityInfo: VolumeCapacityInfo? { volumeCapacityRefresh.capacity }
    var testVolumeCapacityDirectory: URL? { volumeCapacityRefresh.directory }
    var testVolumeCapacityHeader: String { volumeLabel.stringValue }
    var testJunkCapacityValue: String? { junkCleanupView?.testVolumeCapacityValue }
    var testJunkCapacityFootnote: String? { junkCleanupView?.testVolumeCapacityFootnote }

    var tableLayoutScanReady: Bool {
        !spaceAnalysis.isScanning && !spaceAnalysis.isLoadingCachedReport && !spaceAnalysis.isVerifyingDuplicates && spaceAnalysis.report != nil
    }

    func setCategoryForTableLayoutFixture(_ index:Int) {
        categoryBar.select(index:index,animated:false)
        categoryChanged()
    }
    #endif

    @objc private func categoryChanged() {
        pendingTreemapDrill = nil; treemapView.cancelDrillTransition()
        checkedURLs.removeAll()
        refreshUI()
        onSelectionChanged?()
        guard !FinderMotion.shouldReduceMotion else { spaceContentContainer.alphaValue = 1; return }
        spaceContentContainer.wantsLayer = true
        spaceContentContainer.alphaValue = 0.0
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            ctx.timingFunction = FinderMotion.Timing.easeOut
            spaceContentContainer.animator().alphaValue = 1.0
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
        } else if isStartupItemsTab {
            startupItemsView?.applySearchFilter(filterText)
        } else if isSystemStatusTab {
            systemStatusView?.applySearchFilter(filterText)
        } else if isAIAgentsTab {
            agentHubView?.applySearchFilter(filterText)
        } else {
            refreshUI()
        }
    }

    private func duplicateProgressText(_ progress: DuplicateSpaceProgress) -> String {
        let bytes = FileItem.formattedSize(progress.bytesRead)
        switch progress.phase {
        case .discovering: return L("空间分析正在发现候选文件 · 已读取 \(progress.visited) 项", "Space Analysis is discovering candidates · \(progress.visited) entries")
        case .verifying: return L("正在核验重复内容 · 已读取 \(bytes) · 可切换其他分类", "Verifying matching content · \(bytes) read · Other categories are available")
        }
    }

    private func duplicateBannerText() -> String {
        if duplicateMutation != nil { return L("正在核验保留副本与文件内容，请稍候。", "Rechecking retained copies and file content…") }
        if spaceAnalysis.duplicateStale {
            return spaceAnalysis.lastTrashFeedback ?? L("文件状态已变化或扫描已取消，重新分析后才能清理。", "Files changed or scan cancelled. Rescan before removing duplicates.")
        }
        if let progress = spaceAnalysis.duplicateProgress { return duplicateProgressText(progress) }
        guard let report = spaceAnalysis.viewedDuplicateReport else {
            return L("目录占用扫描完成后将自动核验重复文件。", "Duplicates will be verified automatically after the folder size scan.")
        }
        if report.state == .unavailable {
            return L("此范围不支持安全内容核验（仅支持有权限的本地文件；系统、网络、受保护项目不参与）。", "Content verification is unavailable in this scope. Only eligible local files are supported.")
        }
        let summary = L("\(report.groups.count) 组重复内容 · 逻辑冗余 \(FileItem.formattedSize(report.logicalDuplicateBytes))（非实际可释放空间）", "\(report.groups.count) groups · \(FileItem.formattedSize(report.logicalDuplicateBytes)) logical duplicates (not guaranteed reclaimable)")
        let partial = report.state == .partial ? L(" · 部分结果", " · Partial results") : ""
        let scope = report.scope.map { root in
            currentDirectory.path == "/" || currentDirectory.path == "/System/Volumes/Data"
                ? L(" · 核验范围：\(root.path)", " · Scope: \(root.path)") : ""
        } ?? ""
        let result = summary + partial + scope
        if let feedback = spaceAnalysis.lastTrashFeedback { return feedback + " · " + result }
        return result
    }

    private func confirmDuplicateTrash(_ entries: [DirectorySpaceReport.Entry]) {
        guard canReviewDuplicates, let report = spaceAnalysis.viewedDuplicateReport,
              let window = view.window, window.attachedSheet == nil else { NSSound.beep(); return }
        let chosen = Set(entries.map(\.url))
        guard !chosen.isEmpty, DuplicateSpaceScanner.canSelect(chosen, in: report.groups) else { NSSound.beep(); return }
        duplicateConfirmation = true
        updateCleanupBar()
        let scopeKey = duplicateReceiptKey
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("将选中的 \(chosen.count) 个重复文件移到废纸篓？", "Move \(chosen.count) selected duplicate files to Trash?")
        alert.informativeText = L("将重新核验内容和保留副本，发生变动的文件会跳过。不会永久删除；可还原已核验的废纸篓项目。", "Content and retained copies are rechecked. Changed files are skipped. Nothing is permanently deleted; verified Trash items can be restored.")
        alert.addButton(withTitle: L("移到废纸篓", "Move to Trash"))
        alert.addButton(withTitle: L("取消", "Cancel"))
        AlertPresenter.present(alert, in: window) { [weak self] response in
            guard let self else { return }
            self.duplicateConfirmation = false
            guard response == .alertFirstButtonReturn, self.canReviewDuplicates,
                  self.duplicateReceiptKey == scopeKey else { self.refreshUI(); return }
            self.performDuplicateTrash(chosen, report: report, receiptKey: scopeKey)
        }
    }

    private func performDuplicateTrash(_ chosen: Set<URL>, report: DuplicateSpaceReport, receiptKey: String) {
        let token = FileOperationCancellation()
        duplicateMutation = token
        refreshUI()
        let safety = spaceAnalysis.duplicatePolicy
        let fixtureProvider = duplicateTrashProvider
        FileOperations.performMutation({
            HeavyScanCoordinator.shared.run(name: "DuplicateSpaceTrash", control: token) {
                if let fixtureProvider {
                    return DuplicateSpaceScanner.trashSelected(chosen, report: report, policy: safety, control: token, trash: fixtureProvider)
                }
                return DuplicateSpaceScanner.trashSelected(chosen, report: report, policy: safety, control: token)
            }
        }, completion: { [weak self] outcome in
            guard let self, self.duplicateMutation === token else { return }
            self.duplicateMutation = nil
            self.checkedURLs.removeAll()
            switch outcome {
            case .success(let result):
                if let result {
                    Self.duplicateReceipts[receiptKey, default: []].append(contentsOf: result.receipts)
                    // Notify all other observers, including folder-size
                    // caches, while this controller reconciles exact confirmed
                    // removals from its own verified groups. External changes
                    // still mark the analysis stale.
                    let ownFolders = Set(result.moved.map { $0.deletingLastPathComponent().standardizedFileURL })
                    self.duplicateOwnNotifications = ownFolders
                    for folder in ownFolders { FileOperations.notifyChange(in: folder) }
                    self.duplicateOwnNotifications.removeAll()
                    let uncertain = result.moved.count != chosen.count || result.cancelled || !result.errors.isEmpty
                    let feedback = uncertain
                        ? L("重复文件：已移到废纸篓 \(result.moved.count) 项 · 跳过或未确认 \(max(0, chosen.count - result.moved.count)) 项。请重新分析。", "Duplicates: moved \(result.moved.count) · \(max(0, chosen.count - result.moved.count)) skipped/unconfirmed. Rescan to update.")
                        : L("已移到废纸篓 \(result.moved.count) 项，已更新重复分组。", "Moved \(result.moved.count) items to Trash; duplicate groups updated.")
                    self.spaceAnalysis.recordTrashFeedback(feedback, removedURLs: result.moved, preResolvedPaths: result.removedPaths)
                    if uncertain { self.spaceAnalysis.invalidateDuplicates() }
                    if !result.errors.isEmpty { AlertPresenter.showWarning(title: L("请检查部分清理结果", "Review cleanup results"), message: result.errors.prefix(5).joined(separator: "\n"), in: self.view.window) }
                } else {
                    self.spaceAnalysis.recordTrashFeedback(L("操作已取消", "Operation cancelled"))
                    self.spaceAnalysis.invalidateDuplicates()
                }
            case .failure(let error):
                self.spaceAnalysis.invalidateDuplicates()
                AlertPresenter.showError(title: L("清理失败", "Cleanup failed"), error: error, in: self.view.window)
            }
            self.volumeCapacityRefresh.invalidate()
            self.refreshUI()
        })
    }

    @objc private func restoreDuplicateTrash() {
        let key = duplicateReceiptKey
        guard !duplicateBusy, !spaceAnalysis.isScanning, let saved = Self.duplicateReceipts[key], !saved.isEmpty else { return }
        let token = FileOperationCancellation()
        duplicateMutation = token
        refreshUI()
        let safety = spaceAnalysis.duplicatePolicy
        FileOperations.performMutation({
            DuplicateSpaceScanner.restore(saved, policy: safety, control: token)
        }, completion: { [weak self] outcome in
            guard let self, self.duplicateMutation === token else { return }
            self.duplicateMutation = nil
            switch outcome {
            case .success(let result):
                Self.duplicateReceipts[key] = result.remaining.isEmpty ? nil : result.remaining
                for folder in Set(result.restored.map { $0.deletingLastPathComponent() }) { FileOperations.notifyChange(in: folder) }
                self.spaceAnalysis.recordTrashFeedback(L("已还原 \(result.restored.count) 项 · 未还原 \(result.remaining.count) 项（不会覆盖新文件）。请重新分析。", "Restored \(result.restored.count) · \(result.remaining.count) remaining (no overwrites). Rescan to update."))
                self.spaceAnalysis.invalidateDuplicates()
                if !result.errors.isEmpty { AlertPresenter.showWarning(title: L("部分文件仍保留在废纸篓", "Some files remain in Trash"), message: result.errors.prefix(5).joined(separator: "\n"), in: self.view.window) }
            case .failure(let error):
                AlertPresenter.showError(title: L("还原失败", "Restore failed"), error: error, in: self.view.window)
            }
            self.volumeCapacityRefresh.invalidate()
            self.refreshUI()
        })
    }

    @objc private func selectRecommendedCleanup() {
        guard category != .duplicates, !duplicateBusy else { return }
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
        if isCleanupCategory {
            targets = entries.filter { checkedURLs.contains(checkKey($0)) }
        } else {
            targets = selectedSpaceEntries
        }
        moveEntriesToTrash(targets)
    }

    private func trashSelectedEntries() {
        moveEntriesToTrash(selectedSpaceEntries)
    }

    private func moveEntriesToTrash(_ targetEntries: [DirectorySpaceReport.Entry]) {
        guard !duplicateBusy else { return }
        if category == .duplicates { confirmDuplicateTrash(targetEntries); return }
        guard !targetEntries.isEmpty else { NSSound.beep(); return }
        // Freeze identities before confirmation; do not silently trash the
        // path of a replacement or skip unavailable selected rows.
        let targets: [FileRemovalTarget]
        do {
            targets = try targetEntries.map { entry in
                let current = try FileIdentity(entry.url)
                guard entry.identity == nil || entry.identity == current else {
                    throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: L("项目已变化，请重新分析。", "An item changed. Rescan before removing.")])
                }
                return FileRemovalTarget(url: entry.url, identity: current)
            }
        } catch {
            spaceAnalysis.invalidate(containing: currentDirectory)
            AlertPresenter.showError(title: L("无法确认删除对象", "Couldn’t Verify Removal Targets"), error: error, in: view.window)
            return
        }
        let estimatedBytes = targetEntries.compactMap(\.bytes).reduce(0, +)
        let messageText = targets.count == 1
            ? L("确定要将“\(targets[0].url.lastPathComponent)”移到废纸篓吗？", "Move “\(targets[0].url.lastPathComponent)” to Trash?")
            : L("确定要将这 \(targets.count) 个项目移到废纸篓吗？", "Move \(targets.count) items to Trash?")
        let sizeInfo = estimatedBytes > 0 ? L("（预计约 \(FileItem.formattedSize(estimatedBytes))）", " (~\(FileItem.formattedSize(estimatedBytes)))") : ""
        let informativeText = L("文件将移入系统废纸篓\(sizeInfo)，可在废纸篓中还原。", "Items will be moved to Trash\(sizeInfo) and can be restored from Trash.")
        guard AppSettings.shared.confirmBeforeTrash else { performMoveEntriesToTrash(targets); return }
        guard let window = view.window, window.attachedSheet == nil else { return }
        ordinaryConfirmation = true
        updateCleanupBar()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = messageText
        alert.informativeText = informativeText
        alert.addButton(withTitle: L("移到废纸篓", "Move to Trash"))
        alert.addButton(withTitle: L("取消", "Cancel"))
        AlertPresenter.present(alert, in: window) { [weak self] response in
            guard let self else { return }
            self.ordinaryConfirmation = false
            if response == .alertFirstButtonReturn { self.performMoveEntriesToTrash(targets) }
            else { self.refreshUI() }
        }
    }

    private func performMoveEntriesToTrash(_ targets: [FileRemovalTarget]) {
        guard !duplicateBusy else { return }
        let token = FileOperationCancellation()
        ordinaryMutation = token
        refreshUI()
        let fixtureProvider = duplicateTrashProvider
        FileOperations.performMutation({
            // Publish affected directory notifications on main after the
            // successful prefix is known so even partial batches reconcile.
            var affected = Set<URL>()
            let report: FileRemovalReport
            if let fixtureProvider {
                report = FileOperations.remove(targets, mode: .trash, control: token, trash: fixtureProvider,
                                               notify: { affected.insert($0.standardizedFileURL) })
            } else {
                report = FileOperations.remove(targets, mode: .trash, control: token,
                                               notify: { affected.insert($0.standardizedFileURL) })
            }
            return (report, affected)
        }, completion: { [weak self] result in
            guard let self, self.ordinaryMutation === token else { return }
            self.ordinaryMutation = nil
            switch result {
            case .success(let (report, affected)):
                FileUndoHistory.shared.record(.trash, changes: report.trashChanges)
                self.checkedURLs.subtract(report.completed.map(\.standardizedFileURL))
                self.duplicateOwnNotifications = affected
                for folder in affected { FileOperations.notifyChange(in: folder) }
                self.duplicateOwnNotifications.removeAll()
                let feedback = report.isComplete
                    ? L("已移到废纸篓：\(report.completed.count) 项", "Moved \(report.completed.count) items to Trash")
                    : report.countsText
                self.spaceAnalysis.recordTrashFeedback(feedback, removedURLs: report.completed, preResolvedPaths: report.removedPaths)
                if report.needsReview {
                    self.spaceAnalysis.invalidate(containing: self.currentDirectory)
                    AlertPresenter.showWarning(title: L("检查删除结果", "Review Removal Results"), message: report.reviewText, in: self.view.window)
                }
            case .failure(let error):
                self.spaceAnalysis.invalidate(containing: self.currentDirectory)
                AlertPresenter.showError(title: L("移到废纸篓失败", "Couldn’t Move to Trash"), error: error, in: self.view.window)
            }
            self.volumeCapacityRefresh.invalidate()
            self.refreshUI()
        })
    }

    @objc private func tableDoubleClicked() {
        let row = tableView.clickedRow
        guard entries.indices.contains(row) else { return }
        handleEntryDoubleClick(entries[row])
    }

    private func handleEntryDoubleClick(_ entry: DirectorySpaceReport.Entry) {
        guard !duplicateBusy else { return }
        let exists = entry.availableItem != nil || FileManager.default.fileExists(atPath: entry.url.path)
        guard exists else {
            NSSound.beep()
            return
        }
        if entry.isDirectory && !entry.isPackage {
            let canSnapshot = (category == .children && !spaceContentContainer.isHidden)
            let originRect = canSnapshot ? treemapView.tileRect(for: entry.url) : nil
            if canSnapshot { treemapView.prepareDrillTransition() }
            if let originRect {
                treemapDrillOrigins[entry.url.standardizedFileURL] = originRect
            }
            if category != .children {
                categoryBar.select(index: 0, animated: true)
            }
            openDirectory(entry.url)
            if category == .children && !spaceContentContainer.isHidden {
                finishTreemapDrill(fromRect: originRect, zoomIn: true)
            }
        } else {
            onOpenInWorkspace?(entry.url.deletingLastPathComponent(), [entry.url])
        }
    }

    private func buildContextMenu(for targetEntries: [DirectorySpaceReport.Entry]) -> NSMenu {
        let menu = NSMenu()
        if category == .duplicates { menu.autoenablesItems = false }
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
            if category == .duplicates {
                trash.isEnabled = canReviewDuplicates && (spaceAnalysis.viewedDuplicateReport.map {
                    DuplicateSpaceScanner.canSelect(Set(targetEntries.map(\.url)), in: $0.groups)
                } ?? false)
            }
            menu.addItem(trash)
        }
        return menu
    }

    @objc private func contextDrillDown(_ sender: NSMenuItem) {
        guard !duplicateBusy else { return }
        guard let url = sender.representedObject as? URL else { return }
        let canSnapshot = (category == .children && !spaceContentContainer.isHidden)
        let originRect = canSnapshot ? treemapView.tileRect(for: url) : nil
        if canSnapshot { treemapView.prepareDrillTransition() }
        if let originRect {
            treemapDrillOrigins[url.standardizedFileURL] = originRect
        }
        openDirectory(url)
        if category == .children && !spaceContentContainer.isHidden {
            finishTreemapDrill(fromRect: originRect, zoomIn: true)
        }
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

    private func checkKey(_ entry: DirectorySpaceReport.Entry) -> URL {
        // Match original duplicate scan URLs (physical checked path); regular
        // analysis rows preserve the existing standardized URL selection.
        category == .duplicates ? entry.url : entry.url.standardizedFileURL
    }

    @objc private func rowCheckToggled(_ sender: NSButton) {
        let row = tableView.row(for: sender)
        guard entries.indices.contains(row) else { return }
        let url = checkKey(entries[row])
        if sender.state == .on {
            if category == .duplicates {
                let proposed = checkedURLs.union([url])
                guard canReviewDuplicates, let report = spaceAnalysis.viewedDuplicateReport,
                      DuplicateSpaceScanner.canSelect(proposed, in: report.groups) else {
                    sender.state = .off
                    NSSound.beep()
                    return
                }
            }
            checkedURLs.insert(url)
        } else {
            checkedURLs.remove(url)
        }
        updateCleanupBar()
    }

    @objc private func settingsDidChange(_ notification: Notification) {
        guard notification.affectsSettingsDomain(.cleanup, .appearance, .language, .typography, .fileBrowser) else { return }
        primaryModeBar.updateTitles(Self.primarySectionTitles)
        categoryBar.updateTitles(Self.spaceSubCategoryTitles)
        childrenKindFilterBar.updateTitles(Self.childrenKindFilterTitles)
        tableView.rowHeight = max(28, AppSettings.shared.listRowHeight + 2)
        junkCleanupView?.syncRowHeight()
        appUninstallerView?.syncRowHeight()
        orphanLeftoversView?.syncRowHeight()
        startupItemsView?.syncRowHeight()
        systemStatusView?.syncRowHeight()
        agentHubView?.syncRowHeight()
        refreshUI()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === filterField else { return false }
        switch commandSelector {
        case #selector(NSResponder.cancelOperation(_:)):
            if !filterText.isEmpty || !filterField.stringValue.isEmpty {
                filterField.stringValue = ""
                filterChanged()
            }
            endSearchEditing()
            return true
        case #selector(NSResponder.insertNewline(_:)):
            endSearchEditing()
            return true
        default:
            return false
        }
    }

    private func endSearchEditing() {
        if isSpaceAnalysisTab && !tableView.isHiddenOrHasHiddenAncestor {
            view.window?.makeFirstResponder(tableView)
        } else {
            primaryHeader?.focusNavigation()
        }
    }

    @objc private func directoryContentsChanged(_ note: Notification) {
        guard let changed = note.object as? URL else { return }
        if duplicateOwnNotifications.contains(changed.standardizedFileURL) { return }
        spaceAnalysis.invalidate(containing: changed)
        if isTabActive { refreshVolumeCapacity() }
    }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let urls = Set(selectedSpaceEntries.map { $0.url.standardizedFileURL })
        treemapView.updateSelection(urls)
        updateCleanupBar()
        updateSpacePathFooter()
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
                cb.state = checkedURLs.contains(checkKey(entry)) ? .on : .off
                cb.isEnabled = !duplicateBusy && (category != .duplicates || canReviewDuplicates)
            }
            return cell

        case "name":
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                let v = NSTableCellView()
                v.identifier = id
                let iv = NSImageView()
                iv.translatesAutoresizingMaskIntoConstraints = false
                let tf = NSTextField(labelWithString: "")
                tf.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .regular)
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
            cell.imageView?.image = FileIconCache.shared.asyncIcon(forPath: entry.url.path, pointSize: 16) { [weak self] in
                self?.scheduleVisibleIconReload()
            }
            if category == .children {
                cell.textField?.stringValue = entry.url.lastPathComponent
            } else {
                let parentName = entry.url.deletingLastPathComponent().lastPathComponent
                cell.textField?.stringValue = "\(entry.url.lastPathComponent)  ·  \(parentName)"
            }
            cell.toolTip = [cell.textField?.stringValue ?? "",entry.url.path].joined(separator:"\n")
            return cell

        case "meta":
            if category == .duplicates {
                let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
                cell.identifier = id
                cell.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
                cell.lineBreakMode = .byTruncatingTail
                cell.stringValue = duplicateGroupLabels[entry.url.standardizedFileURL] ?? "—"
                cell.textColor = .secondaryLabelColor
                cell.toolTip = cell.stringValue + "\n" + entry.url.path
                return cell
            }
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
                badge.configure(text: entry.buildAgeDetailText(), color: color, tooltip: nil)
                return badge
            }
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
            cell.identifier = id
            cell.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
            cell.lineBreakMode = .byTruncatingTail
            if let modified = entry.modified {
                let days = max(0, Calendar.current.dateComponents([.day], from: modified, to: Date()).day ?? 0)
                cell.stringValue = "\(FileItem.formattedDate(modified)) · \(DirectorySpaceReport.Entry.formattedDaysAgo(days))"
                cell.toolTip = cell.stringValue
                cell.textColor = LiquidGlassTokens.readableSecondaryText
            } else {
                cell.stringValue = "—"
                cell.toolTip = cell.stringValue
                cell.textColor = LiquidGlassTokens.readableSecondaryText
            }
            return cell

        case "size":
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? SpaceTabSizeCell) ?? SpaceTabSizeCell()
            cell.identifier = id
            cell.sizeLabel.stringValue = entry.measuredSize
            let viewedBytes = spaceAnalysis.report?.bytes ?? 0
            let total = max(viewedBytes > 0 ? viewedBytes : (spaceAnalysis.progress?.bytes ?? 1), 1)
            let pct = Double(entry.bytes ?? 0) / Double(total) * 100
            cell.percentLabel.isHidden = category == .duplicates || (tableColumn?.width ?? 138) < 118
            cell.percentLabel.stringValue = cell.percentLabel.isHidden ? "" : (pct >= 0.1 ? String(format: "%.1f%%", pct) : "<0.1%")
            cell.bar.fraction = Double(entry.bytes ?? 0) / Double(maximumBytes)
            cell.toolTip = [cell.sizeLabel.stringValue,cell.percentLabel.stringValue].filter{!$0.isEmpty}.joined(separator:" · ")
            return cell

        default:
            return nil
        }
    }

    func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) {
        guard category != .duplicates else { return } // verified groups stay together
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

    private func scheduleVisibleIconReload() {
        guard !iconReloadScheduled else { return }
        iconReloadScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in
            guard let self else { return }
            self.iconReloadScheduled = false
            let rows = self.tableView.rows(in: self.tableView.visibleRect)
            guard rows.length > 0 else { return }
            let colIdx = self.tableView.column(withIdentifier: NSUserInterfaceItemIdentifier("name"))
            guard colIdx >= 0 else { return }
            self.tableView.reloadData(forRowIndexes: IndexSet(integersIn: rows.location..<(rows.location + rows.length)), columnIndexes: IndexSet(integer: colIdx))
        }
    }

}

private final class SpaceTabSizeCell: NSTableCellView {
    let sizeLabel = NSTextField(labelWithString: "")
    let percentLabel = NSTextField(labelWithString: "")
    let bar = VolumeCapacityBar()

    init() {
        super.init(frame: .zero)
        sizeLabel.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        sizeLabel.alignment = .right
        sizeLabel.lineBreakMode = .byTruncatingTail
        sizeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        percentLabel.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular)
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





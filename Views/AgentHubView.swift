import AppKit
import ImageIO
import Foundation

// MARK: - AI Agent Hub View (On-Demand Prompts, Skills, Rules, MCP & Artifacts Manager)

@MainActor
final class AgentHubView: NSView, NSTableViewDataSource, NSTableViewDelegate, NSSplitViewDelegate, NSTextViewDelegate {
    private enum SubTab: Int, CaseIterable {
        case prompts = 0
        case skills = 1
        case rules = 2
        case mcp = 3
        case artifacts = 4

        var title: String {
            switch self {
            case .prompts:   return L("对话与用户输入", "User Prompts")
            case .skills:    return L("Skills 技能", "Skills")
            case .rules:     return L("指令文件", "Rules (.md)")
            case .mcp:       return L("MCP 服务", "MCP Servers")
            case .artifacts: return "Artifacts"
            }
        }
    }

    var onOpenInNewTab: ((URL, [URL]) -> Void)?
    var onStatusMessage: ((String) -> Void)?
    private(set) var isScanning = false

    // Toolbar controls
    private let subTabBar = SpaceCategoryPillBar(titles: SubTab.allCases.map(\.title))
    private let productFilterPopup = NSPopUpButton()
    private let primaryActionButton = SpacePillButton(tone: .accent)
    private let secondaryActionButton = SpacePillButton(tone: .subtle)
    private let openHubButton = SpacePillButton(title: "~/.agents", symbol: "folder.badge.gearshape", tone: .subtle)
    private let refreshButton = SpacePillButton(title: L("按需加载", "Load / Refresh"), symbol: "arrow.clockwise", tone: .subtle)
    private let spinner = NSProgressIndicator()
    private let scanStatusPill = SemanticScanStatusPillView()
    private let scanMotion = ScanMotionController()
    private let statusLabel = NSTextField(labelWithString: "")
    private var responsiveToolbar: AgentHubResponsiveToolbar!
    private var statusText: String {
        get { statusLabel.stringValue }
        set {
            if statusLabel.stringValue != newValue { statusLabel.stringValue = newValue }
            if statusLabel.toolTip != newValue { statusLabel.toolTip = newValue }
        }
    }

    // Compact Health Overview Strip (affectUI) & Artifacts Volume Meter (Bencho Context Meter)
    private let topInsightsStack = NSStackView()
    private let healthStripView = AgentHubHealthStripView()
    private let artifactsMeterContainer = SpaceRoundedCardView(cornerRadius: 10, showsBorder: true)
    private let artifactsMeterTitleLabel = NSTextField(labelWithString: "")
    private let artifactsMeterTotalLabel = RollingNumberLabel(
        initialText: "0 KB",
        font: RollingNumberLabel.makeRoundedTabularFont(size: 11, weight: .semibold),
        textColor: .labelColor
    )
    private let artifactsMeterBar = SegmentedMeterBarView(barHeight: 6, showsLegend: true)
    private var healthScanTask: Task<Void, Never>?
    private var lastHealthReport: AgentHubHealthReport?

    // Master-detail split
    private let splitView = NSSplitView()
    private let tableCard = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true)
    private let tableScroll = ColumnFittingScrollView()
    private let tableView = NSTableView()

    private let detailCard = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true)
    private let detailTitleLabel = NSTextField(labelWithString: "")
    private let detailMetaLabel = NSTextField(labelWithString: "")
    private let detailModeTabs = NSSegmentedControl(
        labels: [L("预览", "Preview"), L("源码", "Source")],
        trackingMode: .selectOne,
        target: nil,
        action: nil
    )
    private let detailCopyButton = NSButton()
    private let detailSaveButton = NSButton()
    private let detailDiscardButton = NSButton()
    private let detailRevealButton = NSButton()
    private let detailTextScroll = GlassScrollView()
    private let detailTextView = NSTextView()
    private var detailWebPreview: HTMLPreviewView?
    private let detailImageView = NSImageView()
    private let detailEmptyLabel = NSTextField(wrappingLabelWithString: "")

    // Lazy per-subtab datasets
    private var loadedTabs: Set<SubTab> = []
    private var inFlightTabs: Set<SubTab> = []
    private var loadTasks: [SubTab: Task<Void, Never>] = [:]
    private var presentationActive = false
    // Debug-only synthetic fixture never invokes AgentHubService scanners or
    // mutations. The production view is unchanged when this flag is false.
    private var isPerformanceFixture = false
    private var tabLoadGeneration: [SubTab: Int] = [:]
    private var activeSubTab: SubTab = .prompts
    private var selectedProductFilter: AgentProduct?
    private var searchFilter: String = ""

    private struct PromptFilterKey: Equatable, Sendable {
        let query: String
        let product: AgentProduct?
        let productNames: [AgentProduct: String]
        var isUnfiltered: Bool { query.isEmpty && product == nil }
    }

    private struct PromptProjection: Sendable {
        let key: PromptFilterKey
        let items: [AgentPromptEntry]
        let identities: [String]
    }
    private struct PromptSearchRow: Sendable {
        let identity: String
        let project: String
        let body: String?
    }
    /// Only the bounded, disposable UI dataset is indexed; long prompts beyond
    /// the byte budget use the identical uncached search, never a truncated one.
    private struct PromptSearchIndex: Sendable {
        let rows: [PromptSearchRow]
        let bodyBytes: Int
    }
    private var promptSearchIndex: PromptSearchIndex?

    private var allPrompts: [AgentPromptEntry] = [] {
        didSet {
            cancelPromptFilter()
            cachedAllPrompts = nil
            cachedRecentPrompts = nil
            promptSearchIndex = nil
            projectedPromptKey = nil
        }
    }
    private var filteredPrompts: [AgentPromptEntry] = []
    private var cachedAllPrompts: PromptProjection?
    private var cachedRecentPrompts: PromptProjection?
    private var projectedPromptKey: PromptFilterKey?
    private var promptFilterTask: Task<Void, Never>?
    private var promptFilterGeneration: UInt64 = 0
    private var promptFiltering = false
    private var lastPromptFilterLatencyMs: Double = 0
    private var lastPromptCommitMs: Double = 0
    private var lastPromptIndexBuildMs: Double = 0
    private var lastPromptProjectionMs: Double = 0
    private var promptFilterStartedAt: CFAbsoluteTime = 0
    private var displayedTab: SubTab?
    private var displayedIdentities: [String] = []

    private var allSkills: [AgentSkillItem] = []
    private var filteredSkills: [AgentSkillItem] = []

    private var allRules: [AgentRuleFileItem] = []
    private var filteredRules: [AgentRuleFileItem] = []

    private var allMCP: [AgentMCPServerItem] = []
    private var filteredMCP: [AgentMCPServerItem] = []

    private var allArtifacts: [AgentArtifactItem] = []
    private var filteredArtifacts: [AgentArtifactItem] = []

    private var selectionIntent = AgentHubSelectionIntent()
    private var presentedIdentity: String?
    private var rebuildingSelection = false
    private var resolvingEditIntent = false
    private var deferredListRebuild = false
    private var currentEditBaseline: AgentHubEditBaseline?
    private var detailBaseTitle = ""
    private var currentEditableFileURL: URL?
    private var currentEditableTargetValid = false
    private var currentRevealFileURL: URL?
    private var currentDetailLanguage: CodeLanguage?
    private var currentRenderedFormat: RenderedPreviewFormat?
    private var currentRenderedFileURL: URL?
    private var currentRenderedBaseDir: URL?
    private var detailRenderGeneration: Int = 0
    private var hasAppliedInitialSplit = false
    private var wideDividerFraction: CGFloat = 0.45
    private var stackedDividerFraction: CGFloat = 0.37
    private var isChangingSplitOrientation = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        setupUI()
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            DispatchQueue.main.async { [weak self] in
                self?.ensureBalancedSplitIfNeeded()
            }
        }
    }

    override func layout() {
        super.layout()
        responsiveToolbar?.updateLayout(for: bounds.width)
        ensureBalancedSplitIfNeeded()
    }

    /// Both cards remain mounted, including the live source editor. In a
    /// narrow window the table moves above the detail instead of forcing
    /// either pane below its readable horizontal width.
    private func ensureBalancedSplitIfNeeded() {
        let w = splitView.bounds.width
        let h = splitView.bounds.height
        guard w > 0, h > 0, !isChangingSplitOrientation else { return }
        // The table's fixed-minimum columns need approximately 334pt and
        // the detail header needs room for its document controls and title.
        // A 740pt threshold leaves space for both at normal density.
        let vertical = w >= 740
        let changedOrientation = splitView.isVertical != vertical
        if changedOrientation {
            isChangingSplitOrientation = true
            if hasAppliedInitialSplit {
                if splitView.isVertical {
                    wideDividerFraction = tableCard.frame.width / max(1, tableCard.frame.width + detailCard.frame.width)
                } else {
                    stackedDividerFraction = tableCard.frame.height / max(1, tableCard.frame.height + detailCard.frame.height)
                }
            }
            splitView.isVertical = vertical
            splitView.adjustSubviews()
            hasAppliedInitialSplit = false
            isChangingSplitOrientation = false
        }
        let available = max(0, (vertical ? w : h) - splitView.dividerThickness)
        let minFirst = splitMinimum(available: available, vertical: vertical, first: true)
        let minSecond = splitMinimum(available: available, vertical: vertical, first: false)
        let firstLength = vertical ? tableCard.frame.width : tableCard.frame.height
        let secondLength = vertical ? detailCard.frame.width : detailCard.frame.height
        if !hasAppliedInitialSplit || firstLength < minFirst - 1 || secondLength < minSecond - 1 {
            let fraction = vertical ? wideDividerFraction : stackedDividerFraction
            let target = min(max(minFirst, available - minSecond), max(minFirst, round(available * fraction)))
            splitView.setPosition(target, ofDividerAt: 0)
            hasAppliedInitialSplit = true
        }
    }

    private func splitMinimum(available: CGFloat, vertical: Bool, first: Bool) -> CGFloat {
        if vertical { return min(first ? 334 : 350, available * 0.5) }
        // Keep both the list and source pane accessible even in the
        // declared minimum-height workspace. At very short heights allow
        // the divider to proportionally shrink rather than grow the window.
        return first ? min(128, available * 0.40) : min(156, available * 0.48)
    }

    func setPresentationActive(_ active: Bool) {
        guard presentationActive != active else { return }
        presentationActive = active
        if active {
            ensureLoaded()
            if loadedTabs.contains(activeSubTab), activeSubTab == .prompts,
               projectedPromptKey != promptFilterKey() { rebuildFilteredLists() }
            // Retain selection, scroll position and unsaved source text during a
            // short hide. If a pending image was cancelled, only re-open that image.
            if loadedTabs.contains(activeSubTab), !detailImageView.isHidden, detailImageView.image == nil {
                updateDetailForSelectedRow()
            }
        } else {
            cancelLoads()
            detailRenderGeneration &+= 1
        }
    }

    private func cancelLoads() {
        cancelPromptFilter()
        healthScanTask?.cancel()
        healthScanTask = nil
        for (tab, task) in loadTasks {
            task.cancel()
            tabLoadGeneration[tab] = (tabLoadGeneration[tab] ?? 0) + 1
        }
        loadTasks.removeAll()
        inFlightTabs.removeAll()
        isScanning = false
        scanMotion.cancelScan()
    }

    func ensureLoaded() {
        DispatchQueue.main.async { [weak self] in
            self?.ensureBalancedSplitIfNeeded()
        }
        refreshHealthReport(force: false)
        if !loadedTabs.contains(activeSubTab) {
            loadActiveSubTab(force: false)
        }
    }

    func applySearchFilter(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != searchFilter else { return }
        searchFilter = trimmed
        rebuildFilteredLists()
    }

    func syncRowHeight() {
        subTabBar.updateTitles(SubTab.allCases.map(\.title))
        responsiveToolbar?.updateTitles(SubTab.allCases.map(\.title), selectedIndex: activeSubTab.rawValue)
        tableView.rowHeight = max(32, AppSettings.shared.listRowHeight + 6)
        updateContextualButtons()
        if presentationActive, activeSubTab == .prompts, loadedTabs.contains(activeSubTab),
           projectedPromptKey != promptFilterKey() { rebuildFilteredLists() }
    }

    // MARK: - UI Setup

    private func setupUI() {
        // 1. Sub-tab switcher (reusing unified Spacedrive-style pill bar)
        subTabBar.onSelect = { [weak self] idx in
            self?.subTabSelected(idx)
        }

        // Agent filter popup
        productFilterPopup.controlSize = .small
        productFilterPopup.addItem(withTitle: L("全部 Agent", "All Agents"))
        for prod in AgentProduct.allCases {
            productFilterPopup.addItem(withTitle: prod.displayName)
        }
        productFilterPopup.target = self
        productFilterPopup.action = #selector(productFilterChanged)

        primaryActionButton.target = self
        primaryActionButton.action = #selector(primaryActionClicked)

        secondaryActionButton.target = self
        secondaryActionButton.action = #selector(secondaryActionClicked)

        openHubButton.toolTip = L("在新标签页打开统一管理目录 ~/.agents", "Open ~/.agents hub folder in new tab")
        openHubButton.target = self
        openHubButton.action = #selector(openHubFolderClicked)

        refreshButton.target = self
        refreshButton.action = #selector(refreshClicked)

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        statusLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        responsiveToolbar = AgentHubResponsiveToolbar(
            tabs: subTabBar, titles: SubTab.allCases.map(\.title),
            utilities: [productFilterPopup, scanStatusPill, refreshButton, openHubButton],
            status: statusLabel, actions: [secondaryActionButton, primaryActionButton]
        )
        responsiveToolbar.onSelect = { [weak self] idx in
            guard let self else { return }
            self.subTabBar.select(index: idx, animated: false)
            self.subTabSelected(idx)
            self.responsiveToolbar.syncSelection(self.activeSubTab.rawValue)
        }

        // 2. Left Table
        let agentCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("agent"))
        agentCol.title = "Agent"
        agentCol.width = 84
        agentCol.minWidth = 74
        agentCol.maxWidth = 112

        let titleCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("title"))
        titleCol.title = L("内容 / 名称", "Content / Name")
        titleCol.minWidth = 140
        titleCol.width = 210
        titleCol.resizingMask = [.autoresizingMask, .userResizingMask]

        let metaCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("meta"))
        metaCol.title = L("状态 / 时间", "Status / Time")
        metaCol.minWidth = 96
        metaCol.width = 136
        metaCol.resizingMask = .userResizingMask

        tableView.addTableColumn(agentCol)
        tableView.addTableColumn(titleCol)
        tableView.addTableColumn(metaCol)
        tableView.columnAutoresizingStyle = .noColumnAutoresizing
        tableView.style = .plain
        tableView.intercellSpacing = NSSize(width: 8, height: 2)
        tableView.rowHeight = max(32, AppSettings.shared.listRowHeight + 6)
        tableView.backgroundColor = .clear
        tableView.cornerView = NSView()
        tableView.dataSource = self
        tableView.delegate = self
        tableView.allowsEmptySelection = true

        tableScroll.documentView = tableView
        tableScroll.onViewportWidthChange = { [weak self] in
            guard let self else { return }
            MaintenanceTableColumnFit.apply(to: self.tableView, viewport: self.tableScroll.contentView.bounds.width,
                primaryID:"title", primaryMinimum:100, fixed: [
                    .init(id:"agent",preferred:84,minimum:70), .init(id:"meta",preferred:136,minimum:88)])
        }
        tableScroll.drawsBackground = false
        tableScroll.hasVerticalScroller = true
        tableScroll.autohidesScrollers = true
        tableScroll.borderType = .noBorder
        tableScroll.translatesAutoresizingMaskIntoConstraints = false
        tableCard.addSubview(tableScroll)
        NSLayoutConstraint.activate([
            tableScroll.topAnchor.constraint(equalTo: tableCard.topAnchor),
            tableScroll.bottomAnchor.constraint(equalTo: tableCard.bottomAnchor),
            tableScroll.leadingAnchor.constraint(equalTo: tableCard.leadingAnchor),
            tableScroll.trailingAnchor.constraint(equalTo: tableCard.trailingAnchor)
        ])
        scanMotion.bindSpinner(spinner)
        scanMotion.bindStatusPill(scanStatusPill)
        scanMotion.attachProgressBar(to: tableCard, edge: .top, height: 3)
        scanMotion.attachAura(to: tableCard, height: 38)

        // 3. Right Detail Card. NSSplitView owns its arranged views' frames,
        // so seed a valid geometry before their Auto Layout constraints are
        // installed. Otherwise its initial autoresizing-mask width/height=0
        // conflicts with every detail inset before the host's first layout.
        let seedWidth = max(bounds.width, 760)
        let seedHeight = max(bounds.height - 80, 360)
        let seedLeft = round(seedWidth * 0.45)
        splitView.frame = NSRect(x: 0, y: 0, width: seedWidth, height: seedHeight)
        tableCard.frame = NSRect(x: 0, y: 0, width: seedLeft, height: seedHeight)
        detailCard.frame = NSRect(x: seedLeft + 1, y: 0, width: seedWidth - seedLeft - 1, height: seedHeight)
        setupDetailCard()

        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.delegate = self
        splitView.addArrangedSubview(tableCard)
        splitView.addArrangedSubview(detailCard)
        splitView.adjustSubviews()
        splitView.setPosition(seedLeft, ofDividerAt: 0)
        splitView.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        splitView.setHoldingPriority(.defaultLow, forSubviewAt: 1)
        splitView.setContentHuggingPriority(.init(1), for: .vertical)
        splitView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        tableCard.setContentHuggingPriority(.init(1), for: .vertical)
        tableCard.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detailCard.setContentHuggingPriority(.init(1), for: .vertical)
        detailCard.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        responsiveToolbar.setContentHuggingPriority(.required, for: .vertical)
        responsiveToolbar.setContentCompressionResistancePriority(.required, for: .vertical)

        setupTopInsightsStack()

        for v in [responsiveToolbar!, topInsightsStack, splitView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }

        NSLayoutConstraint.activate([
            responsiveToolbar.topAnchor.constraint(equalTo: topAnchor),
            responsiveToolbar.leadingAnchor.constraint(equalTo: leadingAnchor),
            responsiveToolbar.trailingAnchor.constraint(equalTo: trailingAnchor),
            topInsightsStack.topAnchor.constraint(equalTo: responsiveToolbar.bottomAnchor, constant: 6),
            topInsightsStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            topInsightsStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            splitView.topAnchor.constraint(equalTo: topInsightsStack.bottomAnchor, constant: 6),
            splitView.leadingAnchor.constraint(equalTo: leadingAnchor),
            splitView.trailingAnchor.constraint(equalTo: trailingAnchor),
            splitView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        updateContextualButtons()
        showDetailEmpty(L("在左侧选择一条记录即可查看详情、编辑指令或一键软链统一到 ~/.agents。",
                          "Select an item on the left to inspect, edit rules, or symlink to ~/.agents."))
    }

    private func configureDetailIconButton(_ button: NSButton, symbol: String, toolTip: String, accent: Bool = false, action: Selector) {
        button.title = ""
        button.bezelStyle = .texturedRounded
        button.controlSize = .small
        button.imagePosition = .imageOnly
        let cfg = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .medium)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: toolTip)?.withSymbolConfiguration(cfg)
        if accent {
            button.contentTintColor = .controlAccentColor
        }
        button.toolTip = toolTip
        button.target = self
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 26),
            button.heightAnchor.constraint(equalToConstant: 24)
        ])
    }

    private func setupDetailCard() {
        detailTitleLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .semibold)
        detailTitleLabel.lineBreakMode = .byTruncatingMiddle
        detailTitleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        detailTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detailTitleLabel.setContentHuggingPriority(.required, for: .vertical)
        detailTitleLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        detailMetaLabel.font = .monospacedSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular)
        detailMetaLabel.textColor = .secondaryLabelColor
        detailMetaLabel.lineBreakMode = .byTruncatingMiddle
        detailMetaLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        detailMetaLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detailMetaLabel.setContentHuggingPriority(.required, for: .vertical)
        detailMetaLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        detailModeTabs.controlSize = .small
        detailModeTabs.segmentStyle = .texturedRounded
        detailModeTabs.target = self
        detailModeTabs.action = #selector(detailModeChanged)
        detailModeTabs.isHidden = true
        detailModeTabs.setContentHuggingPriority(.required, for: .horizontal)
        detailModeTabs.setContentCompressionResistancePriority(.required, for: .horizontal)

        configureDetailIconButton(detailCopyButton, symbol: "doc.on.doc", toolTip: L("复制内容", "Copy Content"), action: #selector(copyDetailClicked))
        configureDetailIconButton(detailSaveButton, symbol: "square.and.arrow.down", toolTip: L("保存修改", "Save Changes"), accent: true, action: #selector(saveDetailClicked))
        detailSaveButton.isHidden = true
        configureDetailIconButton(detailDiscardButton, symbol: "arrow.uturn.backward", toolTip: L("检查未保存修改", "Review Unsaved Changes"), action: #selector(reviewUnsavedClicked))
        detailDiscardButton.isHidden = true
        configureDetailIconButton(detailRevealButton, symbol: "plus.rectangle.on.folder", toolTip: L("在新标签页定位", "Reveal in New Tab"), action: #selector(revealDetailClicked))

        let headerContainer = NSView()
        headerContainer.translatesAutoresizingMaskIntoConstraints = false

        detailTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        detailMetaLabel.translatesAutoresizingMaskIntoConstraints = false

        let buttonRow = NSStackView(views: [detailModeTabs, detailCopyButton, detailSaveButton, detailDiscardButton, detailRevealButton])
        buttonRow.orientation = .horizontal
        buttonRow.alignment = .centerY
        buttonRow.spacing = 6
        buttonRow.setHuggingPriority(.required, for: .horizontal)
        buttonRow.setContentHuggingPriority(.required, for: .horizontal)
        buttonRow.setContentCompressionResistancePriority(.required, for: .horizontal)
        buttonRow.translatesAutoresizingMaskIntoConstraints = false

        headerContainer.addSubview(detailTitleLabel)
        headerContainer.addSubview(detailMetaLabel)
        headerContainer.addSubview(buttonRow)
        // A temporarily collapsed native split pane can be narrower than
        // the header's controls. Prefer the normal margins at all real sizes
        // without forcing an unsatisfiable negative label width.
        let titleTrailing = detailTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: buttonRow.leadingAnchor, constant: -8)
        let metaTrailing = detailMetaLabel.trailingAnchor.constraint(lessThanOrEqualTo: buttonRow.leadingAnchor, constant: -8)
        titleTrailing.priority = .init(999)
        metaTrailing.priority = .init(999)
        NSLayoutConstraint.activate([
            headerContainer.heightAnchor.constraint(greaterThanOrEqualToConstant: 48),

            buttonRow.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor, constant: -10),
            buttonRow.centerYAnchor.constraint(equalTo: headerContainer.centerYAnchor),

            detailTitleLabel.topAnchor.constraint(equalTo: headerContainer.topAnchor, constant: 10),
            detailTitleLabel.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor, constant: 12),
            titleTrailing,

            detailMetaLabel.topAnchor.constraint(equalTo: detailTitleLabel.bottomAnchor, constant: 3),
            detailMetaLabel.leadingAnchor.constraint(equalTo: detailTitleLabel.leadingAnchor),
            metaTrailing,
            detailMetaLabel.bottomAnchor.constraint(equalTo: headerContainer.bottomAnchor, constant: -8)
        ])

        let sep = SoftSeparatorView(axis: .horizontal)
        sep.translatesAutoresizingMaskIntoConstraints = false

        detailTextView.delegate = self
        detailTextView.isRichText = false
        detailTextView.isAutomaticQuoteSubstitutionEnabled = false
        detailTextView.isAutomaticDashSubstitutionEnabled = false
        detailTextView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        detailTextView.textContainerInset = NSSize(width: 10, height: 10)
        detailTextView.drawsBackground = false
        detailTextView.isVerticallyResizable = true
        detailTextView.isHorizontallyResizable = false
        detailTextView.autoresizingMask = [.width]
        detailTextView.minSize = NSSize(width: 0, height: 0)
        detailTextView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        detailTextView.textContainer?.widthTracksTextView = true
        detailTextView.textContainer?.containerSize = NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude)

        detailTextScroll.documentView = detailTextView
        detailTextScroll.drawsBackground = false
        detailTextScroll.hasVerticalScroller = true
        detailTextScroll.autohidesScrollers = true
        detailTextScroll.borderType = .noBorder
        detailTextScroll.setContentHuggingPriority(.init(1), for: .vertical)
        detailTextScroll.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        detailTextScroll.translatesAutoresizingMaskIntoConstraints = false

        detailImageView.imageScaling = .scaleProportionallyDown
        detailImageView.isHidden = true
        detailImageView.setContentHuggingPriority(.init(1), for: .vertical)
        detailImageView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        detailImageView.translatesAutoresizingMaskIntoConstraints = false

        detailEmptyLabel.font = .systemFont(ofSize: 12)
        detailEmptyLabel.textColor = .secondaryLabelColor
        detailEmptyLabel.alignment = .center
        detailEmptyLabel.translatesAutoresizingMaskIntoConstraints = false

        for v in [headerContainer, sep, detailTextScroll, detailImageView, detailEmptyLabel] {
            detailCard.addSubview(v)
        }
        let imageTrailing = detailImageView.trailingAnchor.constraint(equalTo: detailCard.trailingAnchor, constant: -12)
        let imageBottom = detailImageView.bottomAnchor.constraint(equalTo: detailCard.bottomAnchor, constant: -12)
        let textBottom = detailTextScroll.bottomAnchor.constraint(equalTo: detailCard.bottomAnchor)
        let emptyLeading = detailEmptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: detailCard.leadingAnchor, constant: 24)
        let emptyTrailing = detailEmptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: detailCard.trailingAnchor, constant: -24)
        // Preserve regular inset geometry; allow only transient collapsed
        // dimensions to shrink without AppKit breaking required constraints.
        for preference in [imageTrailing, imageBottom, textBottom, emptyLeading, emptyTrailing] {
            preference.priority = .init(999)
        }
        NSLayoutConstraint.activate([
            headerContainer.topAnchor.constraint(equalTo: detailCard.topAnchor),
            headerContainer.leadingAnchor.constraint(equalTo: detailCard.leadingAnchor),
            headerContainer.trailingAnchor.constraint(equalTo: detailCard.trailingAnchor),

            sep.topAnchor.constraint(equalTo: headerContainer.bottomAnchor),
            sep.leadingAnchor.constraint(equalTo: detailCard.leadingAnchor),
            sep.trailingAnchor.constraint(equalTo: detailCard.trailingAnchor),
            sep.heightAnchor.constraint(equalToConstant: 1),

            detailTextScroll.topAnchor.constraint(equalTo: sep.bottomAnchor),
            detailTextScroll.leadingAnchor.constraint(equalTo: detailCard.leadingAnchor),
            detailTextScroll.trailingAnchor.constraint(equalTo: detailCard.trailingAnchor),
            textBottom,

            detailImageView.topAnchor.constraint(equalTo: sep.bottomAnchor, constant: 12),
            detailImageView.leadingAnchor.constraint(equalTo: detailCard.leadingAnchor, constant: 12),
            imageTrailing,
            imageBottom,

            detailEmptyLabel.centerXAnchor.constraint(equalTo: detailCard.centerXAnchor),
            detailEmptyLabel.centerYAnchor.constraint(equalTo: detailCard.centerYAnchor),
            emptyLeading,
            emptyTrailing
        ])
    }

    // MARK: - On-Demand Loading

    private func loadActiveSubTab(force: Bool) {
        let tab = activeSubTab
        guard presentationActive else { return }
        if isPerformanceFixture {
            if displayedTab != tab { rebuildFilteredLists() }
            return
        }
        // Repeated refresh clicks never spawn competing scans for one section.
        if inFlightTabs.contains(tab) { return }
        if !force && loadedTabs.contains(tab) { return }
        inFlightTabs.insert(tab)
        let gen = (tabLoadGeneration[tab] ?? 0) + 1
        tabLoadGeneration[tab] = gen
        isScanning = true
        scanMotion.beginScan(indeterminate: true, statusText: L("正在扫描 \(tab.title)…", "Scanning \(tab.title)…"))
        statusText = L("正在按需流式扫描 \(tab.title)…", "Scanning \(tab.title) on demand…")
        let startedAt = Date()

        loadTasks[tab] = Task { [weak self] in
            switch tab {
            case .prompts:
                let items = await AgentHubService.scanUserPrompts()
                await MainActor.run {
                    guard let self, !Task.isCancelled, self.presentationActive, self.tabLoadGeneration[tab] == gen else { return }
                    self.allPrompts = items
                    self.finishLoading(tab: tab, count: items.count, startedAt: startedAt)
                }
            case .skills:
                let items = await AgentHubService.scanSkills()
                await MainActor.run {
                    guard let self, !Task.isCancelled, self.presentationActive, self.tabLoadGeneration[tab] == gen else { return }
                    self.allSkills = items
                    self.finishLoading(tab: tab, count: items.count, startedAt: startedAt)
                }
            case .rules:
                let items = await AgentHubService.scanRuleFiles()
                await MainActor.run {
                    guard let self, !Task.isCancelled, self.presentationActive, self.tabLoadGeneration[tab] == gen else { return }
                    self.allRules = items
                    self.finishLoading(tab: tab, count: items.count, startedAt: startedAt)
                }
            case .mcp:
                let items = await AgentHubService.scanMCPServers()
                await MainActor.run {
                    guard let self, !Task.isCancelled, self.presentationActive, self.tabLoadGeneration[tab] == gen else { return }
                    self.allMCP = items
                    self.finishLoading(tab: tab, count: items.count, startedAt: startedAt)
                }
            case .artifacts:
                let items = await AgentHubService.scanArtifacts()
                await MainActor.run {
                    guard let self, !Task.isCancelled, self.presentationActive, self.tabLoadGeneration[tab] == gen else { return }
                    self.allArtifacts = items
                    self.finishLoading(tab: tab, count: items.count, startedAt: startedAt)
                }
            }
        }
    }

    private func finishLoading(tab: SubTab, count: Int, startedAt: Date) {
        let elapsedMs = Int(Date().timeIntervalSince(startedAt) * 1000)
        DebugLog.info("AgentHub", "Loaded tab=\(tab) count=\(count) elapsed=\(elapsedMs)ms")
        loadTasks.removeValue(forKey: tab)
        inFlightTabs.remove(tab)
        loadedTabs.insert(tab)
        isScanning = !inFlightTabs.isEmpty
        if !isScanning {
            scanMotion.finishScan()
        }
        if activeSubTab == tab {
            rebuildFilteredLists(refreshDetail: true)
            ensureBalancedSplitIfNeeded()
        }
    }

    // MARK: - NSSplitViewDelegate

    func splitView(_ splitView: NSSplitView, canCollapseSubview subview: NSView) -> Bool {
        false
    }

    nonisolated func splitView(_ splitView: NSSplitView, shouldCollapseSubview subview: NSView, forDoubleClickOnDividerAt dividerIndex: Int) -> Bool {
        false
    }

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        let length = splitView.isVertical ? splitView.bounds.width : splitView.bounds.height
        let available = max(0, length - splitView.dividerThickness)
        return splitMinimum(available: available, vertical: splitView.isVertical, first: true)
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        let length = splitView.isVertical ? splitView.bounds.width : splitView.bounds.height
        let available = max(0, length - splitView.dividerThickness)
        return max(0, available - splitMinimum(available: available, vertical: splitView.isVertical, first: false))
    }

    private func promptFilterKey() -> PromptFilterKey {
        PromptFilterKey(query: searchFilter.lowercased(), product: selectedProductFilter,
                        productNames: Dictionary(uniqueKeysWithValues: AgentProduct.allCases.map { ($0, $0.displayName.lowercased()) }))
    }

    private func cancelPromptFilter() {
        promptFilterGeneration &+= 1
        promptFilterTask?.cancel()
        promptFilterTask = nil
        promptFiltering = false
        if !tableView.isEnabled { tableView.isEnabled = true }
    }

    private nonisolated static func indexPrompts(_ prompts: [AgentPromptEntry]) -> PromptSearchIndex? {
        let budget = 12 * 1024 * 1024
        var bytes = 0
        var rows: [PromptSearchRow] = []
        rows.reserveCapacity(prompts.count)
        for (offset, item) in prompts.enumerated() {
            if offset.isMultiple(of: 32), Task.isCancelled { return nil }
            var body: String?
            if item.promptText.utf8.count <= budget - bytes {
                let normalized = item.promptText.lowercased()
                let cost = normalized.utf8.count
                if cost <= budget - bytes {
                    body = normalized
                    bytes += cost
                }
            }
            rows.append(PromptSearchRow(
                identity: AgentHubSelectionIntent.identity(item.id, product: item.product, source: item.sourceFileURL),
                project: item.projectName.lowercased(), body: body
            ))
        }
        return Task.isCancelled ? nil : PromptSearchIndex(rows: rows, bodyBytes: bytes)
    }

    private nonisolated static func projectPrompts(_ prompts: [AgentPromptEntry],
                                                   key: PromptFilterKey,
                                                   index: PromptSearchIndex) -> PromptProjection? {
        var items: [AgentPromptEntry] = []
        var identities: [String] = []
        items.reserveCapacity(prompts.count)
        identities.reserveCapacity(prompts.count)
        for (offset, item) in prompts.enumerated() {
            if offset.isMultiple(of: 32), Task.isCancelled { return nil }
            if let product = key.product, product != item.product { continue }
            let row = index.rows[offset]
            if !key.query.isEmpty,
               !row.project.contains(key.query),
               !(key.productNames[item.product]?.contains(key.query) ?? false),
               !(row.body ?? item.promptText.lowercased()).contains(key.query) { continue }
            items.append(item)
            identities.append(row.identity)
        }
        guard !Task.isCancelled else { return nil }
        return PromptProjection(key: key, items: items, identities: identities)
    }

    private func rebuildPromptList(refreshDetail: Bool) {
        let key = promptFilterKey()
        if isPerformanceFixture { promptFilterStartedAt = CFAbsoluteTimeGetCurrent() }
        cancelPromptFilter()
        guard presentationActive else { return }
        if let cached = [cachedAllPrompts, cachedRecentPrompts].compactMap({ $0 }).first(where: { $0.key == key }) {
            if isPerformanceFixture { lastPromptIndexBuildMs = 0; lastPromptProjectionMs = 0 }
            commitPromptProjection(cached, refreshDetail: refreshDetail)
            return
        }
        if allPrompts.isEmpty {
            commitPromptProjection(PromptProjection(key: key, items: [], identities: []), refreshDetail: refreshDetail)
            return
        }
        let generation = promptFilterGeneration
        if displayedTab != .prompts {
            // Never expose rows from another tab or an obsolete query as the
            // new selection. Same-tab filtering leaves the old list visible,
            // but disables list actions until the current projection arrives.
            filteredPrompts.removeAll(keepingCapacity: false)
            displayedTab = .prompts
            displayedIdentities = []
            projectedPromptKey = nil
            rebuildingSelection = true
            tableView.reloadData()
            tableView.deselectAll(nil)
            rebuildingSelection = false
        }
        promptFiltering = true
        tableView.isEnabled = false
        statusText = L("正在筛选用户输入…", "Filtering user prompts…")
        updateSelectionActions()
        let source = allPrompts
        let cachedIndex = promptSearchIndex
        let measureFixture = isPerformanceFixture
        promptFilterTask = Task.detached(priority: .userInitiated) { [weak self] in
            let started = measureFixture ? CFAbsoluteTimeGetCurrent() : 0
            guard let index = cachedIndex ?? Self.indexPrompts(source) else { return }
            let indexFinished = measureFixture ? CFAbsoluteTimeGetCurrent() : 0
            guard let projection = Self.projectPrompts(source, key: key, index: index),
                  !Task.isCancelled else { return }
            let projectionFinished = measureFixture ? CFAbsoluteTimeGetCurrent() : 0
            await MainActor.run { [weak self] in
                guard let self, self.promptFilterGeneration == generation,
                      self.presentationActive, self.activeSubTab == .prompts else { return }
                self.promptFilterTask = nil
                self.promptSearchIndex = index
                if measureFixture {
                    self.lastPromptIndexBuildMs = cachedIndex == nil ? (indexFinished - started) * 1000 : 0
                    self.lastPromptProjectionMs = (projectionFinished - indexFinished) * 1000
                }
                self.promptFiltering = false
                self.tableView.isEnabled = true
                if projection.key.isUnfiltered { self.cachedAllPrompts = projection }
                else { self.cachedRecentPrompts = projection }
                if self.resolvingEditIntent {
                    self.deferredListRebuild = true
                    return
                }
                self.commitPromptProjection(projection, refreshDetail: refreshDetail)
            }
        }
    }

    private func commitPromptProjection(_ projection: PromptProjection, refreshDetail: Bool) {
        let commitStart = isPerformanceFixture ? CFAbsoluteTimeGetCurrent() : 0
        let changed = displayedTab != .prompts || displayedIdentities != projection.identities
        filteredPrompts = projection.items
        projectedPromptKey = projection.key
        statusText = L(
            "已提取 \(filteredPrompts.count) 条用户输入（仅流式读取，不驻留全量日志）",
            "\(filteredPrompts.count) user prompts extracted (streamed on demand)"
        )
        commitFilteredList(identities: projection.identities, reload: changed || refreshDetail, refreshDetail: refreshDetail)
        if isPerformanceFixture {
            let finished = CFAbsoluteTimeGetCurrent()
            lastPromptFilterLatencyMs = (finished - promptFilterStartedAt) * 1000
            lastPromptCommitMs = (finished - commitStart) * 1000
        }
    }

    private func rebuildFilteredLists(refreshDetail: Bool = false) {
        if resolvingEditIntent {
            deferredListRebuild = true
            return
        }
        if activeSubTab == .prompts {
            artifactsMeterContainer.isHidden = true
            rebuildPromptList(refreshDetail: refreshDetail)
            return
        }
        let q = searchFilter.lowercased()
        let prod = selectedProductFilter

        switch activeSubTab {
        case .prompts: return

        case .skills:
            filteredSkills = allSkills.filter { item in
                if let prod, item.product != prod { return false }
                if !q.isEmpty {
                    return item.name.lowercased().contains(q)
                        || item.description.lowercased().contains(q)
                        || item.product.displayName.lowercased().contains(q)
                }
                return true
            }
            let linkedCount = filteredSkills.filter(\.isLinkedToHub).count
            statusText = L(
                "共 \(filteredSkills.count) 个 Skill（已软链至 ~/.agents/skills：\(linkedCount)）",
                "\(filteredSkills.count) skills (\(linkedCount) symlinked to ~/.agents/skills)"
            )

        case .rules:
            filteredRules = allRules.filter { item in
                if let prod, item.product != prod { return false }
                if !q.isEmpty {
                    return item.fileName.lowercased().contains(q)
                        || item.fileURL.path.lowercased().contains(q)
                        || item.product.displayName.lowercased().contains(q)
                }
                return true
            }
            statusText = L(
                "统一管理 CLAUDE.md / GEMINI.md / AGENTS.md 等全局指令（支持直接编辑与软链到 ~/.agents/AGENTS.md）",
                "Manage CLAUDE.md / GEMINI.md / AGENTS.md with inline editing & ~/.agents/AGENTS.md symlinking"
            )

        case .mcp:
            filteredMCP = allMCP.filter { item in
                if let prod, item.product != prod { return false }
                if !q.isEmpty {
                    return item.name.lowercased().contains(q)
                        || item.commandOrURL.lowercased().contains(q)
                        || item.product.displayName.lowercased().contains(q)
                }
                return true
            }
            statusText = L(
                "共发现 \(filteredMCP.count) 个 MCP 服务配置，可一键汇总并软链至 ~/.agents/mcp.json",
                "\(filteredMCP.count) MCP servers found; consolidate & symlink to ~/.agents/mcp.json"
            )

        case .artifacts:
            filteredArtifacts = allArtifacts.filter { item in
                if let prod, item.product != prod { return false }
                if !q.isEmpty {
                    return item.title.lowercased().contains(q)
                        || item.relativeContext.lowercased().contains(q)
                        || item.product.displayName.lowercased().contains(q)
                }
                return true
            }
            let totalBytes = filteredArtifacts.reduce(Int64(0)) { $0 + $1.byteCount }
            statusText = L(
                "共 \(filteredArtifacts.count) 个 Agent Artifacts · 共 \(FileItem.formattedSize(totalBytes))",
                "\(filteredArtifacts.count) Agent Artifacts · \(FileItem.formattedSize(totalBytes))"
            )
        }

        updateArtifactsMeterBar()
        let identities = buildFilteredIdentities()
        commitFilteredList(identities: identities,
                           reload: displayedTab != activeSubTab || displayedIdentities != identities || refreshDetail,
                           refreshDetail: refreshDetail)
    }

    private func commitFilteredList(identities: [String], reload: Bool, refreshDetail: Bool) {
        let wasSameTab = displayedTab == activeSubTab
        // Preserve the visible top-row identity if it survives a same-tab
        // filter. No O(n) identity reconstruction during scrolling/selection.
        let oldTop: (String, CGFloat)? = {
            guard wasSameTab, reload else { return nil }
            let top = tableView.rows(in: tableScroll.contentView.bounds).location
            guard displayedIdentities.indices.contains(top) else { return nil }
            return (displayedIdentities[top], tableScroll.contentView.bounds.minY - tableView.rect(ofRow: top).minY)
        }()
        displayedTab = activeSubTab
        displayedIdentities = identities
        let index = selectionIntent.row(in: identities, section: activeSubTab.rawValue)
        rebuildingSelection = true
        if reload { tableView.reloadData() }
        if let index {
            if tableView.selectedRow != index { tableView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false) }
        } else if tableView.selectedRow >= 0 {
            tableView.deselectAll(nil)
        }
        if reload {
            // Keep the anchored row when it survives, but clamp: if it moved toward
            // the end (or vanished while the list shrank) an unclamped origin scrolls
            // past the document and leaves a blank viewport.
            tableView.layoutSubtreeIfNeeded()
            tableScroll.layoutSubtreeIfNeeded()
            let clip = tableScroll.contentView
            var target = clip.bounds.origin
            if let (identity, offset) = oldTop, let row = identities.firstIndex(of: identity) {
                target = NSPoint(x: clip.bounds.minX, y: tableView.rect(ofRow: row).minY + offset)
            }
            let clamped = clip.constrainBoundsRect(NSRect(origin: target, size: clip.bounds.size)).origin
            if abs(clamped.x - clip.bounds.minX) > 0.5 || abs(clamped.y - clip.bounds.minY) > 0.5 {
                clip.scroll(to: clamped)
                tableScroll.reflectScrolledClipView(clip)
            }
        }
        rebuildingSelection = false
        let nextID = index.map { identities[$0] }
        // Live filtering/refresh may hide a row without discarding its draft.
        if hasUnsavedChanges {
            updateEditIndicator()
        } else if nextID != presentedIdentity || refreshDetail || !wasSameTab {
            if nextID != nil {
                updateDetailForSelectedRow()
            } else {
                presentedIdentity = nil
                showDetailEmpty(identities.isEmpty
                    ? L("当前筛选条件下暂无记录。", "No matching records.")
                    : L("在左侧选择一条记录查看详情。", "Select an item on the left."))
            }
        } else if nextID == nil, identities.isEmpty {
            // Already showing an empty detail: just update the reason.
            let message = L("当前筛选条件下暂无记录。", "No matching records.")
            if detailEmptyLabel.stringValue != message { detailEmptyLabel.stringValue = message }
        } else if nextID == nil, !identities.isEmpty, !detailEmptyLabel.isHidden {
            let message = L("在左侧选择一条记录查看详情。", "Select an item on the left.")
            if detailEmptyLabel.stringValue != message { detailEmptyLabel.stringValue = message }
        }
        updateSelectionActions()
    }

    private func filteredIdentities() -> [String] { displayedIdentities }

    private func buildFilteredIdentities() -> [String] {
        func key(_ id: String, _ product: AgentProduct, _ url: URL) -> String {
            AgentHubSelectionIntent.identity(id, product: product, source: url)
        }
        switch activeSubTab {
        case .prompts: return displayedIdentities
        case .skills: return filteredSkills.map { key($0.id, $0.product, $0.directoryURL) }
        case .rules: return filteredRules.map { key($0.id, $0.product, $0.fileURL) }
        case .mcp: return filteredMCP.map { key($0.id, $0.product, $0.configFileURL) }
        case .artifacts: return filteredArtifacts.map { key($0.id, $0.product, $0.fileURL) }
        }
    }

    private func updateSelectionActions() {
        let selected = tableView.selectedRow >= 0
        let blocked = promptFiltering || (hasUnsavedChanges && !selected)
        primaryActionButton.isEnabled = !blocked && (activeSubTab == .mcp || (activeSubTab == .prompts ? !filteredPrompts.isEmpty : selected))
        secondaryActionButton.isEnabled = !blocked && (activeSubTab == .mcp || selected)
    }

    private func updateContextualButtons() {
        switch activeSubTab {
        case .prompts:
            primaryActionButton.title = L("导出用户输入 (.md)", "Export Prompts (.md)")
            primaryActionButton.setSymbol("square.and.arrow.up")
            primaryActionButton.tone = .accent
            primaryActionButton.isHidden = false
            secondaryActionButton.isHidden = true

        case .skills:
            primaryActionButton.title = L("归集所选到 ~/.agents", "Unify to ~/.agents")
            primaryActionButton.setSymbol("link.badge.plus")
            primaryActionButton.tone = .accent
            primaryActionButton.isHidden = false

            secondaryActionButton.title = L("同步所选到全部 Agent", "Sync to All Agents")
            secondaryActionButton.setSymbol("arrow.triangle.2.circlepath")
            secondaryActionButton.tone = .subtle
            secondaryActionButton.isHidden = false

        case .rules:
            primaryActionButton.title = L("软链到 ~/.agents/AGENTS.md", "Symlink to ~/.agents")
            primaryActionButton.setSymbol("link")
            primaryActionButton.tone = .accent
            primaryActionButton.isHidden = false
            secondaryActionButton.isHidden = true

        case .mcp:
            primaryActionButton.title = L("汇总到 ~/.agents/mcp.json", "Consolidate to Hub")
            primaryActionButton.setSymbol("tray.and.arrow.down")
            primaryActionButton.tone = .accent
            primaryActionButton.isHidden = false

            secondaryActionButton.title = L("软链 Cursor / Antigravity MCP", "Symlink Standalone MCP")
            secondaryActionButton.setSymbol("link")
            secondaryActionButton.tone = .subtle
            secondaryActionButton.isHidden = false

        case .artifacts:
            primaryActionButton.title = L("移到废纸篓", "Move to Trash")
            primaryActionButton.setSymbol("trash")
            primaryActionButton.tone = .destructive
            primaryActionButton.isHidden = false
            secondaryActionButton.isHidden = true
        }
        responsiveToolbar?.needsLayout = true
    }

    // MARK: - Actions

    private func subTabSelected(_ index: Int) {
        let next = SubTab(rawValue: index) ?? .prompts
        guard next != activeSubTab else { return }
        guard resolveUnsavedEdit() else {
            subTabBar.select(index: activeSubTab.rawValue, animated: false)
            responsiveToolbar.syncSelection(activeSubTab.rawValue)
            return
        }
        cancelLoads()
        activeSubTab = next
        responsiveToolbar.syncSelection(next.rawValue)
        presentedIdentity = nil
        updateContextualButtons()
        showDetailEmpty(L("在左侧选择一条记录查看详情。", "Select an item on the left."))
        rebuildFilteredLists()
        loadActiveSubTab(force: false)
    }

    @objc private func productFilterChanged() {
        let idx = productFilterPopup.indexOfSelectedItem
        if idx <= 0 {
            selectedProductFilter = nil
        } else if AgentProduct.allCases.indices.contains(idx - 1) {
            selectedProductFilter = AgentProduct.allCases[idx - 1]
        }
        rebuildFilteredLists()
    }

    @objc private func refreshClicked() {
        refreshHealthReport(force: true)
        loadActiveSubTab(force: true)
    }

    private func setupTopInsightsStack() {
        topInsightsStack.orientation = .vertical
        topInsightsStack.alignment = .leading
        topInsightsStack.spacing = 6
        topInsightsStack.detachesHiddenViews = true
        topInsightsStack.setContentHuggingPriority(.required, for: .vertical)
        topInsightsStack.setContentCompressionResistancePriority(.required, for: .vertical)
        topInsightsStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        healthStripView.onReviewBrokenLinks = { [weak self] in
            self?.reviewBrokenLinks()
        }
        healthStripView.onExpandChanged = { [weak self] _ in
            DispatchQueue.main.async {
                self?.ensureBalancedSplitIfNeeded()
            }
        }

        artifactsMeterContainer.setContentHuggingPriority(.required, for: .vertical)
        artifactsMeterContainer.setContentCompressionResistancePriority(.required, for: .vertical)
        artifactsMeterContainer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        artifactsMeterContainer.isHidden = true

        artifactsMeterTitleLabel.font = .systemFont(ofSize: 10.5, weight: .semibold)
        artifactsMeterTitleLabel.textColor = .secondaryLabelColor
        artifactsMeterTitleLabel.stringValue = L("当前列表体积按 Agent 分布", "Listed Artifacts by Agent")
        artifactsMeterTitleLabel.lineBreakMode = .byTruncatingTail
        artifactsMeterTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let headerRow = NSStackView(views: [artifactsMeterTitleLabel, artifactsMeterTotalLabel])
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 8
        headerRow.translatesAutoresizingMaskIntoConstraints = false

        let meterStack = NSStackView(views: [headerRow, artifactsMeterBar])
        meterStack.orientation = .vertical
        meterStack.alignment = .leading
        meterStack.spacing = 5
        meterStack.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 7, right: 10)
        meterStack.translatesAutoresizingMaskIntoConstraints = false
        artifactsMeterContainer.addSubview(meterStack)
        NSLayoutConstraint.activate([
            meterStack.topAnchor.constraint(equalTo: artifactsMeterContainer.topAnchor),
            meterStack.bottomAnchor.constraint(equalTo: artifactsMeterContainer.bottomAnchor),
            meterStack.leadingAnchor.constraint(equalTo: artifactsMeterContainer.leadingAnchor),
            meterStack.trailingAnchor.constraint(equalTo: artifactsMeterContainer.trailingAnchor),
            headerRow.widthAnchor.constraint(equalTo: meterStack.widthAnchor, constant: -20),
            artifactsMeterBar.widthAnchor.constraint(equalTo: meterStack.widthAnchor, constant: -20)
        ])

        topInsightsStack.addArrangedSubview(healthStripView)
        topInsightsStack.addArrangedSubview(artifactsMeterContainer)
        NSLayoutConstraint.activate([
            healthStripView.widthAnchor.constraint(equalTo: topInsightsStack.widthAnchor),
            artifactsMeterContainer.widthAnchor.constraint(equalTo: topInsightsStack.widthAnchor)
        ])
    }

    private func refreshHealthReport(force: Bool) {
        if isPerformanceFixture {
            let report = AgentHubService.computeHealthReport(skills: allSkills, rules: allRules, mcp: allMCP)
            lastHealthReport = report
            healthStripView.update(report: report)
            return
        }
        guard presentationActive else { return }
        if !force {
            if healthScanTask != nil { return }
            if let cached = lastHealthReport, Date().timeIntervalSince(cached.scannedAt) < 30 { return }
        }
        healthScanTask?.cancel()
        healthScanTask = Task { [weak self] in
            let report = await AgentHubService.scanHealthReport()
            await MainActor.run { [weak self] in
                guard let self, !Task.isCancelled, self.presentationActive else { return }
                self.healthScanTask = nil
                self.lastHealthReport = report
                self.healthStripView.update(report: report)
            }
        }
    }

    /// The overview is read-only. Review a specific unavailable link in the
    /// existing workspace; never automatically delete or synchronize files.
    private func reviewBrokenLinks() {
        guard !isPerformanceFixture, let report = lastHealthReport,
              !report.brokenSymlinks.isEmpty else { return }
        let links = report.brokenSymlinks
        let alert = NSAlert()
        alert.messageText = L("查看失效软链", "Review unavailable symlinks")
        alert.informativeText = L(
            "请选择一个位置检查。未统一的 Agent 配置不是故障；不会自动删除或修改任何配置。",
            "Choose one location to inspect. Independent Agent configurations are valid; nothing will be deleted or modified."
        )
        let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 420, height: 28))
        for link in links {
            picker.addItem(withTitle: link.path.path)
            picker.lastItem?.toolTip = link.path.path + " → " + link.destination
        }
        alert.accessoryView = picker
        alert.addButton(withTitle: L("查看位置", "Reveal Location"))
        let cancel = alert.addButton(withTitle: L("取消", "Cancel"))
        cancel.keyEquivalent = "\u{1b}"
        guard alert.runModal() == .alertFirstButtonReturn,
              links.indices.contains(picker.indexOfSelectedItem), resolveUnsavedEdit() else { return }
        let link = links[picker.indexOfSelectedItem]
        onOpenInNewTab?(link.path.deletingLastPathComponent(), [link.path])
    }

    private func updateArtifactsMeterBar() {
        guard activeSubTab == .artifacts, !filteredArtifacts.isEmpty else {
            artifactsMeterContainer.isHidden = true
            return
        }
        artifactsMeterContainer.isHidden = false
        artifactsMeterTitleLabel.stringValue = L(
            "当前 \(filteredArtifacts.count) 项体积", "\(filteredArtifacts.count) listed items"
        )
        artifactsMeterTitleLabel.toolTip = L("仅当前列表，最多 200 个最近项目，不是磁盘总占用。",
                                           "Current list only, up to 200 recent items, not total disk usage.")
        var bytesByProduct: [AgentProduct: Int64] = [:]
        var totalBytes: Int64 = 0
        for item in filteredArtifacts {
            bytesByProduct[item.product, default: 0] += max(0, item.byteCount)
            totalBytes += max(0, item.byteCount)
        }
        artifactsMeterTotalLabel.setText(FileItem.formattedSize(totalBytes), animated: true)
        let segments: [SegmentedMeterBarView.Segment] = bytesByProduct
            .filter { $0.value > 0 }
            .sorted { $0.value > $1.value }
            .map { product, bytes in
                SegmentedMeterBarView.Segment(
                    id: product.rawValue,
                    label: product.shortBadge,
                    value: Double(bytes),
                    formattedValue: FileItem.formattedSize(bytes),
                    color: product.tintColor
                )
            }
        artifactsMeterBar.update(
            segments: segments,
            totalCapacity: Double(max(1, totalBytes)),
            emptyText: L("暂无占用", "0 B"),
            animated: true
        )
    }

    @objc private func openHubFolderClicked() {
        guard !isPerformanceFixture else { return }
        let hub = AgentHubService.hubRootURL
        try? FileManager.default.createDirectory(at: hub, withIntermediateDirectories: true)
        onOpenInNewTab?(hub, [])
    }

    @objc private func primaryActionClicked() {
        guard !isPerformanceFixture, !promptFiltering, resolveUnsavedEdit(), !promptFiltering else { return }
        let row = tableView.selectedRow
        switch activeSubTab {
        case .prompts:
            guard !filteredPrompts.isEmpty else { NSSound.beep(); return }
            // Freeze the explicitly requested export while the save sheet is
            // open; background filter completions must not change its scope.
            let prompts = filteredPrompts
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "agent-user-prompts.md"
            panel.allowedContentTypes = [.plainText]
            panel.beginSheetModal(for: window ?? NSApp.mainWindow ?? NSWindow()) { [weak self] resp in
                guard resp == .OK, let url = panel.url, let self else { return }
                do {
                    try AgentHubService.exportPromptsMarkdown(prompts, to: url)
                    self.showFeedback(L("已导出 \(prompts.count) 条用户输入到 \(url.lastPathComponent)", "Exported \(prompts.count) prompts."))
                } catch {
                    AlertPresenter.showError(title: L("导出失败", "Export Failed"), error: error, in: self.window)
                }
            }

        case .skills:
            guard filteredSkills.indices.contains(row) else { NSSound.beep(); return }
            let skill = filteredSkills[row]
            do {
                let msg = try AgentHubService.unifySkillToHub(skill)
                DebugLog.info("AgentHub", "Unified skill=\(skill.name) product=\(skill.product.shortBadge)")
                refreshHealthReport(force: true)
                showFeedback(msg)
                loadActiveSubTab(force: true)
            } catch {
                DebugLog.error("AgentHub", "Unify skill=\(skill.name) failed: \(error.localizedDescription)")
                AlertPresenter.showError(title: L("归集软链失败", "Symlink Failed"), error: error, in: window)
            }

        case .rules:
            guard filteredRules.indices.contains(row) else { NSSound.beep(); return }
            let rule = filteredRules[row]
            do {
                let msg = try AgentHubService.symlinkRuleToHub(rule)
                DebugLog.info("AgentHub", "Symlinked rule=\(rule.fileName) product=\(rule.product.shortBadge)")
                refreshHealthReport(force: true)
                showFeedback(msg)
                loadActiveSubTab(force: true)
            } catch {
                DebugLog.error("AgentHub", "Symlink rule=\(rule.fileName) failed: \(error.localizedDescription)")
                AlertPresenter.showError(title: L("软链指令文件失败", "Symlink Rule Failed"), error: error, in: window)
            }

        case .mcp:
            do {
                let msg = try AgentHubService.consolidateMCPToHub()
                DebugLog.info("AgentHub", "Consolidated MCP configs to ~/.agents/mcp.json")
                refreshHealthReport(force: true)
                showFeedback(msg)
                loadActiveSubTab(force: true)
            } catch {
                DebugLog.error("AgentHub", "Consolidate MCP failed: \(error.localizedDescription)")
                AlertPresenter.showError(title: L("汇总 MCP 失败", "Consolidate MCP Failed"), error: error, in: window)
            }

        case .artifacts:
            guard filteredArtifacts.indices.contains(row) else { NSSound.beep(); return }
            let item = filteredArtifacts[row]
            AlertPresenter.confirmTrash(
                messageText: L("确定要将“\(item.title)”移到废纸篓吗？", "Move “\(item.title)” to Trash?"),
                informativeText: L("文件将移入系统废纸篓，可在废纸篓中还原。", "Item will be moved to Trash and can be restored."),
                in: window
            ) { [weak self] in
                do {
                    try FileOperations.moveToTrash(urls: [item.fileURL])
                    DebugLog.info("AgentHub", "Trashed artifact path=\(item.fileURL.path)")
                    self?.showFeedback(L("已将 \(item.title) 移到废纸篓", "Moved \(item.title) to Trash"))
                    self?.loadActiveSubTab(force: true)
                } catch {
                    DebugLog.error("AgentHub", "Trash artifact failed path=\(item.fileURL.path) err=\(error.localizedDescription)")
                    AlertPresenter.showError(title: L("移到废纸篓失败", "Move to Trash Failed"), error: error, in: self?.window)
                }
            }
        }
    }

    @objc private func secondaryActionClicked() {
        guard !isPerformanceFixture, !promptFiltering, resolveUnsavedEdit(), !promptFiltering else { return }
        let row = tableView.selectedRow
        switch activeSubTab {
        case .skills:
            guard filteredSkills.indices.contains(row) else { NSSound.beep(); return }
            let skill = filteredSkills[row]
            do {
                let msg = try AgentHubService.unifyAndLinkSkillToInstalledAgents(skill)
                DebugLog.info("AgentHub", "Synced skill=\(skill.name) to installed agents")
                refreshHealthReport(force: true)
                showFeedback(msg)
                loadActiveSubTab(force: true)
            } catch {
                DebugLog.error("AgentHub", "Sync skill=\(skill.name) failed: \(error.localizedDescription)")
                AlertPresenter.showError(title: L("同步软链失败", "Sync Failed"), error: error, in: window)
            }

        case .mcp:
            do {
                let msg = try AgentHubService.symlinkStandaloneMCPConfigsToHub()
                DebugLog.info("AgentHub", "Symlinked standalone MCP configs to hub")
                refreshHealthReport(force: true)
                showFeedback(msg)
                loadActiveSubTab(force: true)
            } catch {
                DebugLog.error("AgentHub", "Symlink standalone MCP failed: \(error.localizedDescription)")
                AlertPresenter.showError(title: L("软链 MCP 失败", "Symlink MCP Failed"), error: error, in: window)
            }

        default:
            break
        }
    }

    @objc private func copyDetailClicked() {
        guard !isPerformanceFixture else { return }
        let text = detailTextView.string
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        showFeedback(L("已复制到剪贴板", "Copied to clipboard"))
    }

    var hasUnsavedChanges: Bool {
        currentEditBaseline?.isDirty(detailTextView.string) == true
    }

    /// Idle reclamation must not destroy a draft or an in-flight decision.
    private var editorLifecycle: AgentHubEditorLifecycle {
        AgentHubEditorLifecycle(dirty: hasUnsavedChanges, scanning: isScanning, resolving: resolvingEditIntent)
    }
    var canReclaim: Bool { editorLifecycle.canReclaim }

    /// Explicit close/quit, unlike ordinary tab deactivation, requires a decision.
    func prepareForClose() -> Bool { resolveUnsavedEdit() }

    func textDidChange(_ notification: Notification) {
        updateEditIndicator()
        updateSelectionActions()
    }

    private func updateEditIndicator() {
        let dirty = hasUnsavedChanges
        let hidden = dirty && tableView.selectedRow < 0
        let suffix = hidden ? L(" · 未保存（当前筛选隐藏）", " · Unsaved (filtered out)")
                            : (dirty ? L(" · 未保存", " · Unsaved") : "")
        detailTitleLabel.stringValue = detailBaseTitle + suffix
        detailTitleLabel.toolTip = detailTitleLabel.stringValue
        detailSaveButton.isEnabled = currentEditableTargetValid
        detailDiscardButton.isHidden = !dirty
        detailCopyButton.isHidden = detailTextView.string.isEmpty
        detailSaveButton.isHidden = !currentEditableTargetValid || (detailTextScroll.isHidden && !dirty)
    }

    @objc private func reviewUnsavedClicked() {
        guard resolveUnsavedEdit() else { return }
        rebuildFilteredLists(refreshDetail: true)
    }

    @objc private func saveDetailClicked() {
        if saveCurrentEdit(), tableView.selectedRow < 0 {
            rebuildFilteredLists(refreshDetail: true)
        }
    }

    @discardableResult
    private func saveCurrentEdit() -> Bool {
        guard !isPerformanceFixture, let baseline = currentEditBaseline, currentEditableTargetValid else { NSSound.beep(); return false }
        guard hasUnsavedChanges else { return true }
        do {
            let text = detailTextView.string
            let msg = try baseline.save(text, validateMCP: activeSubTab == .mcp, home: AgentHubService.homeURL)
            // Do not rebase a second draft to a different alias target.
            let updated = try? AgentHubService.editableTarget(baseline.resolvedURL)
            currentEditBaseline = AgentHubEditBaseline(logicalURL: baseline.logicalURL,
                resolvedURL: baseline.resolvedURL, stamp: updated?.1, text: text)

            updateEditIndicator()
            updateSelectionActions()
            showFeedback(msg)
            return true
        } catch {
            DebugLog.error("AgentHub", "Save file failed path=\(baseline.logicalURL.path) err=\(error.localizedDescription)")
            AlertPresenter.showError(title: L("保存失败", "Save Failed"), error: error, in: window)
            return false
        }
    }

    // Live filtering/refresh never calls this; explicit moves require a decision.
    private func resolveUnsavedEdit() -> Bool {
        switch editorLifecycle.closeDisposition {
        case .allow: return true
        case .blocked: return false
        case .resolveDraft: break
        }
        resolvingEditIntent = true
        defer {
            resolvingEditIntent = false
            if deferredListRebuild {
                deferredListRebuild = false
                DispatchQueue.main.async { [weak self] in self?.rebuildFilteredLists(refreshDetail: true) }
            }
        }
        let alert = NSAlert()
        alert.messageText = L("保存未完成的修改？", "Save unsaved changes?")
        alert.informativeText = detailBaseTitle + "\n" + L(
            "保存后继续，或明确放弃当前草稿。取消会保留编辑内容。",
            "Save and continue, or explicitly discard this draft. Cancel keeps your edits.")
        alert.addButton(withTitle: L("保存", "Save"))
        let cancelButton = alert.addButton(withTitle: L("取消", "Cancel"))
        cancelButton.keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: L("放弃修改", "Discard Changes"))
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return saveCurrentEdit()
        case .alertThirdButtonReturn:
            if let baseline = currentEditBaseline { detailTextView.string = baseline.text }
            updateEditIndicator()
            updateSelectionActions()
            return true
        default:
            return false
        }
    }

    @objc private func revealDetailClicked() {
        guard !isPerformanceFixture, let url = currentRevealFileURL else { return }
        let parent = url.deletingLastPathComponent()
        onOpenInNewTab?(parent, [url])
    }

    private func showFeedback(_ msg: String) {
        statusText = msg
        onStatusMessage?(msg)
    }

    // MARK: - Detail Rendering (Reusing Quick Look Markdown / HTML Preview & Syntax Highlighting)

    private func discardDetailWebPreview() {
        detailWebPreview?.stop()
        detailWebPreview?.removeFromSuperview()
        detailWebPreview = nil
    }

    private func mountDetailWebPreview(format: RenderedPreviewFormat, fileURL: URL?, markdownText: String, baseDir: URL?) {
        discardDetailWebPreview()
        let page: HTMLPreviewView
        if format == .html, let fileURL {
            page = HTMLPreviewView(
                file: fileURL,
                format: .html,
                loadingText: L("正在加载预览…", "Loading preview…"),
                failureText: L("无法预览此文档。", "This document couldn’t be previewed.")
            )
        } else {
            page = HTMLPreviewView(
                markdownText: markdownText,
                baseDirectory: baseDir,
                loadingText: L("正在加载预览…", "Loading preview…"),
                failureText: L("无法预览此文档。", "This document couldn’t be previewed.")
            )
        }
        page.translatesAutoresizingMaskIntoConstraints = false
        detailCard.addSubview(page)
        NSLayoutConstraint.activate([
            page.topAnchor.constraint(equalTo: detailTextScroll.topAnchor),
            page.leadingAnchor.constraint(equalTo: detailTextScroll.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: detailTextScroll.trailingAnchor),
            page.bottomAnchor.constraint(equalTo: detailTextScroll.bottomAnchor)
        ])
        detailWebPreview = page
    }

    @objc private func detailModeChanged() {
        guard let format = currentRenderedFormat else { return }
        let showingSource = (detailModeTabs.selectedSegment == 1)
        if showingSource {
            detailWebPreview?.isHidden = true
            detailTextScroll.isHidden = false
            detailSaveButton.isHidden = (currentEditableFileURL == nil || !currentEditableTargetValid)
            if let lang = currentDetailLanguage {
                applySyntaxHighlightingAsync(text: detailTextView.string, language: lang)
            }
        } else {
            detailTextScroll.isHidden = true
            detailSaveButton.isHidden = true
            mountDetailWebPreview(
                format: format,
                fileURL: currentRenderedFileURL,
                markdownText: detailTextView.string,
                baseDir: currentRenderedBaseDir
            )
        }
        updateEditIndicator()
    }

    private func applySyntaxHighlightingAsync(text: String, language: CodeLanguage) {
        guard !text.isEmpty, text.utf8.count <= CodeDocument.maximumBytes else { return }
        detailRenderGeneration &+= 1
        let gen = detailRenderGeneration
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        guard currentEditBaseline == nil || normalized == text else { return }
        let document = CodeDocument(language: language, text: normalized)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let tokens = CodeHighlighter.shared.tokens(for: document)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.detailRenderGeneration == gen else { return }
                // Avoid clobbering user edits if they already started typing in source view
                guard self.detailTextView.string == text else { return }
                let savedSelection = self.detailTextView.selectedRange()
                let savedOrigin = self.detailTextScroll.contentView.bounds.origin
                CodePreviewText.render(document, tokens: tokens, in: self.detailTextView)
                if savedSelection.location <= (document.text as NSString).length {
                    self.detailTextView.setSelectedRange(savedSelection)
                }
                self.detailTextScroll.contentView.scroll(to: savedOrigin)
                self.detailTextScroll.reflectScrolledClipView(self.detailTextScroll.contentView)
            }
        }
    }

    private func showDetailEmpty(_ message: String) {
        detailRenderGeneration &+= 1
        discardDetailWebPreview()
        currentEditBaseline = nil
        currentEditableFileURL = nil

        currentEditableTargetValid = false

        currentRevealFileURL = nil
        currentDetailLanguage = nil
        currentRenderedFormat = nil
        currentRenderedFileURL = nil
        currentRenderedBaseDir = nil
        detailBaseTitle = activeSubTab.title
        detailTitleLabel.stringValue = detailBaseTitle
        detailTitleLabel.toolTip = detailBaseTitle
        detailMetaLabel.stringValue = ""
        detailModeTabs.isHidden = true
        detailCopyButton.isHidden = true
        detailDiscardButton.isHidden = true
        detailSaveButton.isHidden = true
        detailRevealButton.isHidden = true
        detailTextScroll.isHidden = true
        detailImageView.isHidden = true
        detailEmptyLabel.stringValue = message
        detailEmptyLabel.isHidden = false
    }

    private func showDetailDocument(
        title: String,
        meta: String,
        content: String,
        language: CodeLanguage?,
        renderedFormat: RenderedPreviewFormat?,
        renderedFileURL: URL? = nil,
        baseDirectory: URL? = nil,
        editableURL: URL?,
        revealURL: URL?
    ) {
        detailRenderGeneration &+= 1
        discardDetailWebPreview()
        currentEditBaseline = nil
        currentEditableFileURL = editableURL


        currentEditableTargetValid = false
        if !isPerformanceFixture, let editableURL, let resolved = try? AgentHubService.editableTarget(editableURL) {

            currentEditableTargetValid = true
            currentEditBaseline = AgentHubEditBaseline(logicalURL: editableURL, resolvedURL: resolved.0, stamp: resolved.1, text: content)
        }
        currentRevealFileURL = revealURL
        currentDetailLanguage = language
        currentRenderedFormat = renderedFormat
        currentRenderedFileURL = renderedFileURL
        currentRenderedBaseDir = baseDirectory

        detailBaseTitle = title
        detailTitleLabel.stringValue = title
        detailMetaLabel.stringValue = meta
        detailMetaLabel.toolTip = meta
        detailTextView.undoManager?.removeAllActions(withTarget: detailTextView)
        detailTextView.textStorage?.setAttributedString(NSAttributedString(string: content, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .regular),
            .foregroundColor: NSColor.textColor
        ]))
        detailTextView.isEditable = (editableURL != nil && currentEditableTargetValid)
        detailDiscardButton.isHidden = true
        detailTitleLabel.toolTip = title
        detailCopyButton.isHidden = content.isEmpty
        detailRevealButton.isHidden = (revealURL == nil)
        detailEmptyLabel.isHidden = true
        detailImageView.isHidden = true

        if let format = renderedFormat {
            detailModeTabs.setLabel(format == .html ? L("网页", "Page") : L("预览", "Preview"), forSegment: 0)
            detailModeTabs.setLabel(L("源码", "Source"), forSegment: 1)
            detailModeTabs.selectedSegment = 0
            detailModeTabs.isHidden = false
            detailTextScroll.isHidden = true
            detailSaveButton.isHidden = true
            mountDetailWebPreview(format: format, fileURL: renderedFileURL, markdownText: content, baseDir: baseDirectory)
        } else {
            detailModeTabs.isHidden = true
            detailTextScroll.isHidden = false
            detailSaveButton.isHidden = (editableURL == nil || !currentEditableTargetValid)
            if let language {
                applySyntaxHighlightingAsync(text: content, language: language)
            }
        }
    }

    private func showDetailImage(title: String, meta: String, imageURL: URL) {
        detailRenderGeneration &+= 1
        discardDetailWebPreview()
        currentEditBaseline = nil
        currentEditableFileURL = nil

        currentEditableTargetValid = false

        currentRevealFileURL = imageURL
        currentDetailLanguage = nil
        currentRenderedFormat = nil
        currentRenderedFileURL = nil
        currentRenderedBaseDir = nil
        detailBaseTitle = title
        detailTitleLabel.stringValue = title
        detailMetaLabel.stringValue = meta
        detailModeTabs.isHidden = true
        detailCopyButton.isHidden = true
        detailDiscardButton.isHidden = true
        detailSaveButton.isHidden = true
        detailRevealButton.isHidden = false
        detailEmptyLabel.isHidden = true
        detailTextScroll.isHidden = true
        detailImageView.image = nil
        detailImageView.isHidden = false
        let generation = detailRenderGeneration
        let pixels = max(512, min(2048, Int(max(detailImageView.bounds.width, detailImageView.bounds.height) * (window?.backingScaleFactor ?? 2))))
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let source = CGImageSourceCreateWithURL(imageURL as CFURL, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: pixels
                  ] as CFDictionary) else { return }
            DispatchQueue.main.async {
                guard let self, self.presentationActive, self.detailRenderGeneration == generation else { return }
                self.detailImageView.image = NSImage(cgImage: cg, size: .zero)
            }
        }
    }

    private func updateDetailForSelectedRow() {
        let row = tableView.selectedRow
        let identities = filteredIdentities()
        guard identities.indices.contains(row) else {
            presentedIdentity = nil
            showDetailEmpty(L("在左侧选择一条记录查看详情。", "Select an item on the left."))
            return
        }
        let preservingSource = presentedIdentity == identities[row] && !detailTextScroll.isHidden
        let savedRange = detailTextView.selectedRange()
        let savedOrigin = detailTextScroll.contentView.bounds.origin
        defer {
            if preservingSource && detailImageView.isHidden && currentDetailLanguage != nil {
                if currentRenderedFormat != nil {
                    detailModeTabs.selectedSegment = 1
                    detailModeChanged()
                }
                let count = (detailTextView.string as NSString).length
                let start = min(savedRange.location, count)
                detailTextView.setSelectedRange(NSRange(location: start, length: min(savedRange.length, count - start)))
                detailTextScroll.contentView.scroll(to: savedOrigin)
                detailTextScroll.reflectScrolledClipView(detailTextScroll.contentView)
            }
        }
        presentedIdentity = identities[row]
        selectionIntent.select(identities[row], in: activeSubTab.rawValue)

        switch activeSubTab {
        case .prompts:
            guard filteredPrompts.indices.contains(row) else { return }
            let item = filteredPrompts[row]
            showDetailDocument(
                title: "[\(item.product.displayName)] \(item.projectName)",
                meta: "\(DisplayFormatters.dateTimeSeconds(item.timestamp)) · \(item.sourceFileURL.path)",
                content: item.promptText,
                language: .markdown,
                renderedFormat: .markdown,
                baseDirectory: item.sourceFileURL.deletingLastPathComponent(),
                editableURL: nil,
                revealURL: item.sourceFileURL
            )

        case .skills:
            guard filteredSkills.indices.contains(row) else { return }
            let item = filteredSkills[row]
            let content: String
            if let md = item.skillFileURL, let text = try? String(contentsOf: md, encoding: .utf8) {
                content = text
            } else {
                content = L("# \(item.name)\n\n该技能目录暂未包含 SKILL.md，点击右上角「新标签页定位」可直接浏览目录内容。",
                            "# \(item.name)\n\nNo SKILL.md found in this folder.")
            }
            let linkInfo = item.isLinkedToHub
                ? L("已软链 → ~/.agents/skills/\(item.name)", "Symlinked → ~/.agents/skills/\(item.name)")
                : (item.symlinkDestination.map { "Symlink → \($0)" } ?? item.directoryURL.path)
            showDetailDocument(
                title: "\(item.name) (\(item.product.shortBadge))",
                meta: linkInfo,
                content: content,
                language: .markdown,
                renderedFormat: .markdown,
                renderedFileURL: item.skillFileURL,
                baseDirectory: item.directoryURL,
                editableURL: item.skillFileURL,
                revealURL: item.directoryURL
            )

        case .rules:
            guard filteredRules.indices.contains(row) else { return }
            let item = filteredRules[row]
            let resolvedURL = item.fileURL.resolvingSymlinksInPath()
            let content = (try? String(contentsOf: resolvedURL, encoding: .utf8))
                ?? L("# \(item.fileName)\n\n（尚未创建，切至「源码」直接编辑并点击「保存」即可新建，或点击上方按钮软链到 ~/.agents/AGENTS.md）",
                     "# \(item.fileName)\n\n(Not created yet. Switch to Source to edit & save, or symlink to ~/.agents/AGENTS.md.)")
            let linkInfo = item.isLinkedToHub
                ? L("已软链 → ~/.agents/AGENTS.md", "Symlinked → ~/.agents/AGENTS.md")
                : item.fileURL.path
            showDetailDocument(
                title: "\(item.product.displayName) · \(item.fileName)",
                meta: linkInfo,
                content: content,
                language: .markdown,
                renderedFormat: .markdown,
                renderedFileURL: item.exists ? resolvedURL : nil,
                baseDirectory: resolvedURL.deletingLastPathComponent(),
                editableURL: item.fileURL,
                revealURL: item.fileURL
            )

        case .mcp:
            guard filteredMCP.indices.contains(row) else { return }
            let item = filteredMCP[row]
            let editable: URL? = (item.product == .sharedHub) ? item.configFileURL : nil
            let content: String
            if item.product == .sharedHub, let full = try? String(contentsOf: item.configFileURL, encoding: .utf8) {
                content = full
            } else {
                content = item.rawJSONPreview
            }
            let linkInfo = item.isConfigSymlinkedToHub
                ? L("配置已软链 → ~/.agents/mcp.json", "Linked → ~/.agents/mcp.json")
                : item.configFileURL.path
            showDetailDocument(
                title: "\(item.name) (\(item.product.shortBadge))",
                meta: linkInfo,
                content: content,
                language: .json,
                renderedFormat: nil,
                editableURL: editable,
                revealURL: item.configFileURL
            )

        case .artifacts:
            guard filteredArtifacts.indices.contains(row) else { return }
            let item = filteredArtifacts[row]
            let meta = "\(FileItem.formattedSize(item.byteCount)) · \(FileItem.formattedDate(item.modifiedAt)) · \(item.fileURL.path)"
            if item.isImage {
                showDetailImage(title: item.title, meta: meta, imageURL: item.fileURL)
            } else {
                let text: String
                if item.byteCount <= 512 * 1024, let s = try? String(contentsOf: item.fileURL, encoding: .utf8) {
                    text = s
                } else {
                    text = L("文件较大或为二进制格式（\(FileItem.formattedSize(item.byteCount))），点击右上角「新标签页定位」查看。",
                             "Binary or large file (\(FileItem.formattedSize(item.byteCount))). Click Reveal to open.")
                }
                let format = RenderedPreviewFormat(file: item.fileURL)
                let lang = format?.sourceLanguage ?? CodeLanguage(filename: item.fileURL.lastPathComponent)
                showDetailDocument(
                    title: item.title,
                    meta: meta,
                    content: text,
                    language: lang,
                    renderedFormat: format,
                    renderedFileURL: item.fileURL,
                    baseDirectory: item.fileURL.deletingLastPathComponent(),
                    editableURL: nil,
                    revealURL: item.fileURL
                )
            }
        }
    }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        switch activeSubTab {
        case .prompts:   return filteredPrompts.count
        case .skills:    return filteredSkills.count
        case .rules:     return filteredRules.count
        case .mcp:       return filteredMCP.count
        case .artifacts: return filteredArtifacts.count
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !rebuildingSelection, !resolvingEditIntent, !promptFiltering else { return }
        let ids = filteredIdentities()
        let selected = tableView.selectedRow
        let next = ids.indices.contains(selected) ? ids[selected] : nil
        guard next != presentedIdentity else { return }
        guard resolveUnsavedEdit() else {
            rebuildingSelection = true
            if let presentedIdentity, let row = ids.firstIndex(of: presentedIdentity) {
                tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            } else {
                tableView.deselectAll(nil)
            }
            rebuildingSelection = false
            updateEditIndicator()
            updateSelectionActions()
            return
        }
        updateDetailForSelectedRow()
        updateSelectionActions()
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        tableView.reusableRowView(GlassListRowView())
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier else { return nil }
        let product: AgentProduct
        let titleText: String
        let metaText: String
        var fullTitleTooltip: String?
        let needsTitle = id.rawValue == "title"
        let needsMeta = id.rawValue == "meta"

        switch activeSubTab {
        case .prompts:
            guard filteredPrompts.indices.contains(row) else { return nil }
            let item = filteredPrompts[row]
            product = item.product
            if needsTitle {
                // The cell is one line and visibly truncates. Limit text
                // measurement, retain the complete prompt in tooltip/detail.
                titleText = item.promptText.prefix(512).replacingOccurrences(of: "\n", with: " ")
                fullTitleTooltip = item.promptText
            } else { titleText = "" }
            metaText = needsMeta ? "\(item.projectName) · \(FileItem.formattedDate(item.timestamp))" : ""
        case .skills:
            guard filteredSkills.indices.contains(row) else { return nil }
            let item = filteredSkills[row]
            product = item.product
            titleText = item.description.isEmpty ? item.name : "\(item.name)  —  \(item.description)"
            metaText = item.isLinkedToHub ? L("软链 → ~/.agents", "Linked → Hub") : (item.isSymlink ? L("软链接", "Symlink") : L("本地独立", "Local"))
        case .rules:
            guard filteredRules.indices.contains(row) else { return nil }
            let item = filteredRules[row]
            product = item.product
            titleText = item.fileName
            if item.isLinkedToHub {
                metaText = L("软链 → ~/.agents", "Linked → Hub")
            } else if item.exists {
                metaText = FileItem.formattedSize(item.byteCount)
            } else {
                metaText = L("未创建", "Not Created")
            }
        case .mcp:
            guard filteredMCP.indices.contains(row) else { return nil }
            let item = filteredMCP[row]
            product = item.product
            titleText = "\(item.name)  ·  \(item.commandOrURL)"
            metaText = item.isConfigSymlinkedToHub ? L("软链 → ~/.agents", "Linked → Hub") : item.configFileURL.lastPathComponent
        case .artifacts:
            guard filteredArtifacts.indices.contains(row) else { return nil }
            let item = filteredArtifacts[row]
            product = item.product
            titleText = "\(item.title)  (\(item.relativeContext))"
            metaText = "\(FileItem.formattedSize(item.byteCount)) · \(FileItem.formattedDate(item.modifiedAt))"
        }

        switch id.rawValue {
        case "agent":
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? SpaceStatusBadgeCell) ?? {
                let badge = SpaceStatusBadgeCell()
                badge.identifier = id
                return badge
            }()
            cell.configure(text: product.shortBadge, color: product.tintColor, tooltip: product.displayName)
            return cell

        case "title":
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? AgentTableTextCell) ?? {
                let v = AgentTableTextCell(
                    font: .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .regular),
                    normalColor: .labelColor,
                    emphasizedColor: .white,
                    alignment: .left,
                    lineBreakMode: .byTruncatingTail,
                    leadingInset: 2,
                    trailingInset: 4
                )
                v.identifier = id
                return v
            }()
            cell.setText(titleText, toolTip: fullTitleTooltip ?? titleText)
            return cell

        case "meta":
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? AgentTableTextCell) ?? {
                let v = AgentTableTextCell(
                    font: .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular),
                    normalColor: .secondaryLabelColor,
                    emphasizedColor: NSColor.white.withAlphaComponent(0.86),
                    alignment: .right,
                    lineBreakMode: .byTruncatingMiddle,
                    leadingInset: 2,
                    trailingInset: 6
                )
                v.identifier = id
                return v
            }()
            cell.setText(metaText, toolTip: metaText)
            return cell

        default:
            return nil
        }
    }
}

@MainActor
private final class AgentTableTextCell: NSTableCellView {
    private let label = NSTextField(labelWithString: "")
    private let normalColor: NSColor
    private let emphasizedColor: NSColor

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { updateTextColor() }
    }

    init(
        font: NSFont,
        normalColor: NSColor,
        emphasizedColor: NSColor,
        alignment: NSTextAlignment,
        lineBreakMode: NSLineBreakMode,
        leadingInset: CGFloat,
        trailingInset: CGFloat
    ) {
        self.normalColor = normalColor
        self.emphasizedColor = emphasizedColor
        super.init(frame: .zero)

        label.font = font
        label.alignment = alignment
        label.lineBreakMode = lineBreakMode
        label.usesSingleLineMode = true
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        textField = label

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: leadingInset),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -trailingInset),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        updateTextColor()
    }

    required init?(coder: NSCoder) { nil }

    func setText(_ text: String, toolTip: String?) {
        if label.stringValue != text { label.stringValue = text }
        if self.toolTip != toolTip { self.toolTip = toolTip }
        updateTextColor()
    }

    private func updateTextColor() {
        label.textColor = (backgroundStyle == .emphasized) ? emphasizedColor : normalColor
    }
}


#if DEBUG
extension AgentHubView {
    struct ResponsiveFixtureGeometry {
        let toolbarStacked: Bool
        let toolbar: NSRect
        let toolbarControls: [NSRect]
        let splitVertical: Bool
        let table: NSRect
        let detail: NSRect
        let detailActions: [NSRect]
    }

    /// Observe the actual mounted production controls, not a parallel
    /// sizing model. Used by the isolated native resize regression.
    var responsiveFixtureGeometry: ResponsiveFixtureGeometry {
        precondition(isPerformanceFixture)
        let toolbarFrames = responsiveToolbar.visibleControls.map { $0.convert($0.bounds, to: self) }
        let detailActions = [detailModeTabs, detailCopyButton, detailSaveButton, detailDiscardButton, detailRevealButton]
            .filter { !$0.isHidden }.map { $0.convert($0.bounds, to: self) }
        return ResponsiveFixtureGeometry(toolbarStacked: responsiveToolbar.stacked,
            toolbar: responsiveToolbar.convert(responsiveToolbar.bounds, to: self),
            toolbarControls: toolbarFrames, splitVertical: splitView.isVertical,
            table: tableCard.convert(tableCard.bounds, to: self),
            detail: detailCard.convert(detailCard.bounds, to: self), detailActions: detailActions)
    }

    struct PerformanceFixtureState {
        let tab: Int
        let rows: Int
        let selected: Int
        let visibleY: CGFloat
        let detailVisible: Bool
        let scanning: Bool
        let filtering: Bool
        let selectionIdentity: String?
        let appliedPromptQuery: String?
        let lastFilterLatencyMs: Double
        let lastCommitMs: Double
        let promptIndexBytes: Int
        let lastIndexBuildMs: Double
        let lastProjectionMs: Double
        let dirty: Bool
        let draft: String
    }

    static func makePerformanceFixture(root: URL) throws -> AgentHubView {
        let temp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        precondition(root.resolvingSymlinksInPath().path.hasPrefix(
            temp.appendingPathComponent("FinderXAgentHubExpandedFixture-").path),
            "Only a disposable synthetic Agent Hub root is allowed")
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        let note = root.appendingPathComponent("synthetic.md")
        let json = root.appendingPathComponent("synthetic.json")
        let markdown = "# Synthetic document\n\n" + String(repeating: "Generated test document. No user configuration or history.\n\n", count: 65)
        try Data(markdown.utf8).write(to: note)
        try Data(#"{"fixture": true}"#.utf8).write(to: json)

        let view = AgentHubView(frame: .zero)
        view.isPerformanceFixture = true
        let products = AgentProduct.allCases
        let t = Date(timeIntervalSince1970: 1_700_000_000)
        view.allPrompts = (0..<4000).map { i in
            AgentPromptEntry(id: "prompt-\(i)", product: products[i % products.count], timestamp: t,
                projectName: "fixture-token-\(i % 10) synthetic project \(i)",
                promptText: "# Synthetic prompt \(i)\n\nfixture-token-\(i % 10)\n" + String(repeating: "Generated benchmark text. ", count: 60),
                sourceFileURL: root.appendingPathComponent("fixture-\(i).jsonl"))
        }
        view.allSkills = (0..<640).map { i in
            AgentSkillItem(id: "skill-\(i)", name: "fixture-token-\(i % 10) Skill \(i)", product: products[i % products.count],
                description: "Synthetic skill", directoryURL: root, skillFileURL: note,
                isSymlink: false, symlinkDestination: nil, isLinkedToHub: false)
        }
        view.allRules = (0..<80).map { i in
            AgentRuleFileItem(id: "rule-\(i)", product: products[i % products.count],
                fileName: "fixture-token-\(i % 10) Rule \(i).md", fileURL: note, exists: true,
                isSymlink: false, symlinkDestination: nil, isLinkedToHub: false,
                byteCount: Int64(markdown.utf8.count), modifiedAt: t)
        }
        view.allMCP = (0..<240).map { i in
            AgentMCPServerItem(id: "mcp-\(i)", name: "fixture-token-\(i % 10) Server \(i)",
                product: products[i % products.count], commandOrURL: "synthetic-fixture", argsSummary: "test only",
                configFileURL: json, isConfigSymlinkedToHub: false, rawJSONPreview: #"{"fixture": true}"#)
        }
        view.allArtifacts = (0..<600).map { i in
            AgentArtifactItem(id: "artifact-\(i)", product: products[i % products.count],
                title: "fixture-token-\(i % 10) Artifact \(i)", relativeContext: "synthetic only",
                fileURL: note, fileExtension: "md", byteCount: Int64(markdown.utf8.count), modifiedAt: t, isImage: false)
        }
        view.loadedTabs = Set(SubTab.allCases)
        view.setPresentationActive(true)
        return view
    }

    var performanceState: PerformanceFixtureState {
        precondition(isPerformanceFixture)
        return PerformanceFixtureState(tab: activeSubTab.rawValue, rows: numberOfRows(in: tableView),
            selected: tableView.selectedRow, visibleY: tableScroll.contentView.bounds.minY,
            detailVisible: !detailEmptyLabel.isHidden ? false : (!detailTextScroll.isHidden || detailWebPreview != nil || !detailImageView.isHidden),
            scanning: isScanning, filtering: promptFiltering,
            selectionIdentity: presentedIdentity, appliedPromptQuery: projectedPromptKey?.query,
            lastFilterLatencyMs: lastPromptFilterLatencyMs, lastCommitMs: lastPromptCommitMs,
            promptIndexBytes: promptSearchIndex?.bodyBytes ?? 0,
            lastIndexBuildMs: lastPromptIndexBuildMs, lastProjectionMs: lastPromptProjectionMs,
            dirty: hasUnsavedChanges, draft: hasUnsavedChanges ? detailTextView.string : "")
    }

    var performancePromptIDs: [String] {
        precondition(isPerformanceFixture)
        return filteredPrompts.map(\.id)
    }

    /// A disposable draft injected only for testing the filter's preservation
    /// of an unsaved editor; no write, mutation or modal is performed.
    func performanceMarkDraft(_ text: String) {
        precondition(isPerformanceFixture)
        let url = URL(fileURLWithPath: "/__FinderX_AgentHubFixture__/draft.md")
        currentEditBaseline = AgentHubEditBaseline(logicalURL: url, resolvedURL: url, stamp: nil, text: detailTextView.string)
        detailTextView.string = text
        updateEditIndicator()
        updateSelectionActions()
    }

    func performanceClearDraft() {
        precondition(isPerformanceFixture)
        currentEditBaseline = nil
        updateEditIndicator()
        updateSelectionActions()
    }

    func performanceSwitchTab(_ index: Int) {
        precondition(isPerformanceFixture && SubTab.allCases.indices.contains(index))
        subTabBar.select(index: index, animated: true)
        subTabSelected(index)
    }

    func performanceSelectRow(_ row: Int) {
        precondition(isPerformanceFixture)
        guard (0..<numberOfRows(in: tableView)).contains(row) else { return }
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        tableView.scrollRowToVisible(row)
    }

    func performanceScroll(fraction: Double) {
        precondition(isPerformanceFixture)
        let rows = numberOfRows(in: tableView)
        guard rows > 0 else { return }
        tableView.scrollRowToVisible(Int(Double(rows-1)*max(0,min(1,fraction))))
    }

    func performanceDispose() {
        precondition(isPerformanceFixture)
        setPresentationActive(false)
        discardDetailWebPreview()
        detailRenderGeneration &+= 1
        allPrompts.removeAll(); filteredPrompts.removeAll()
        allSkills.removeAll(); filteredSkills.removeAll()
        allRules.removeAll(); filteredRules.removeAll()
        allMCP.removeAll(); filteredMCP.removeAll()
        allArtifacts.removeAll(); filteredArtifacts.removeAll()
        displayedIdentities.removeAll()
        tableView.reloadData()
    }
}
#endif

import AppKit
import Foundation
import QuartzCore

// MARK: - Per-Core CPU Bar Chart View (Mole-Inspired)

private final class PerCoreCPUBarsView: NSView {
    var coreUsages: [Double] = [] {
        didSet {
            if oldValue == coreUsages { return }
            if FinderMotion.shouldReduceMotion || !canAnimateChart || displayUsages.count != coreUsages.count {
                stopInterpolation()
                displayUsages = coreUsages
                needsDisplay = true
            } else {
                startUsages = displayUsages
                targetUsages = coreUsages
                animStartTime = CACurrentMediaTime()
                startInterpolationIfNeeded()
            }
        }
    }

    private var displayUsages: [Double] = []
    private var startUsages: [Double] = []
    private var targetUsages: [Double] = []
    private var canAnimateChart: Bool {
        !isHiddenOrHasHiddenAncestor && window?.isVisible == true && window?.occlusionState.contains(.visible) == true
    }
    private var animStartTime: CFTimeInterval = 0
    private let animDuration: CFTimeInterval = 0.26

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            stopInterpolation()
            displayUsages = coreUsages
        }
    }

    private func stopInterpolation() {
        StatusGraphMotionClock.shared.unregister(self)
    }

    private func startInterpolationIfNeeded() {
        StatusGraphMotionClock.shared.register(self) { [weak self] in self?.stepInterpolation() ?? false }
    }

    private func stepInterpolation() -> Bool {
        guard canAnimateChart, !FinderMotion.shouldReduceMotion else {
            displayUsages = coreUsages
            needsDisplay = true
            return false
        }
        let elapsed = CACurrentMediaTime() - animStartTime
        let rawT = min(1.0, max(0.0, elapsed / animDuration))
        let eased = 1.0 - pow(1.0 - rawT, 3.0)
        if startUsages.count == targetUsages.count {
            displayUsages = zip(startUsages, targetUsages).map { s, t in s + (t - s) * eased }
        } else { displayUsages = targetUsages }
        needsDisplay = true
        if rawT >= 1.0 {
            displayUsages = targetUsages
            return false
        }
        return true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let plotted = displayUsages.isEmpty ? coreUsages : displayUsages
        guard !plotted.isEmpty else { return }
        let count = plotted.count
        let gap: CGFloat = count > 16 ? 2 : 3
        let totalGap = gap * CGFloat(max(0, count - 1))
        let barWidth = max(3, (bounds.width - totalGap) / CGFloat(count))
        let maxH = max(4, bounds.height - 2)

        for (idx, rawPct) in plotted.enumerated() {
            let pct = min(100, max(0, rawPct)) / 100.0
            let x = CGFloat(idx) * (barWidth + gap)
            let trackRect = NSRect(x: x, y: 1, width: barWidth, height: maxH)
            NSColor.secondaryLabelColor.withAlphaComponent(0.14).setFill()
            NSBezierPath(roundedRect: trackRect, xRadius: 2, yRadius: 2).fill()

            let fillH = max(2, maxH * CGFloat(pct))
            let fillRect = NSRect(x: x, y: 1, width: barWidth, height: fillH)
            let color: NSColor
            if pct >= 0.85 {
                color = .systemRed
            } else if pct >= 0.60 {
                color = .systemOrange
            } else if idx < count / 2 {
                color = .systemBlue
            } else {
                color = .systemGreen
            }
            color.withAlphaComponent(0.88).setFill()
            NSBezierPath(roundedRect: fillRect, xRadius: 2, yRadius: 2).fill()
        }
    }
}

// MARK: - System Status Dashboard View

@MainActor
final class SystemStatusDashboardView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    var onOpenInNewTab: ((URL, [URL]) -> Void)?

    private enum TableMode: Int, CaseIterable {
        case processes = 0
        case ports = 1
        case developerLoad = 2

        var title: String {
            switch self {
            case .processes: return L("进程列表", "Processes")
            case .ports: return L("监听端口", "Listening Ports")
            case .developerLoad: return L("开发负载", "Developer Load")
            }
        }
    }

    private enum SortColumn: String {
        case name, memory, cpu, pid
    }

    private enum PortSortColumn: String {
        case port, process, address, user, pid
    }

    private var telemetryToken: UUID?
    private var latestSnapshot: SystemTelemetrySnapshot?
    private var tableMode: TableMode = .processes
    private var allProcesses: [SystemProcessUsage] = []
    private var visibleProcesses: [SystemProcessUsage] = []
    private var allPorts: [ListeningPortEntry] = []
    private var visiblePorts: [ListeningPortEntry] = []
    private var processesNeedsRebuild = false
    private var portsNeedsRebuild = false
    /// A filter typed while this table was hidden must still return it to the top when shown.
    private var processesResetScrollOnRebuild = false
    private var portsResetScrollOnRebuild = false
    private var isFetchingPorts = false
    private var lastPortsFetchAt: Date?
    private var portsFetchTask: Task<Void, Never>?
    private var portsRefreshTimer: Timer?
    private var filterText = ""
    private var sortColumn: SortColumn = AppStorage.processSortColumnRaw.flatMap(SortColumn.init(rawValue:)) ?? .cpu
    private var sortAscending = AppStorage.processSortAscending ?? false
    private var portSortColumn: PortSortColumn = .port
    private var portSortAscending = true
    private var diskHealthPopover: NSPopover?
    private var diskHealthController: DiskHealthDetailPopoverController?
    private var fanControlPopover: NSPopover?
    private var fanControlController: FanControlPopoverController?
    private var batteryGuardPopover: NSPopover?
    private var batteryGuardController: BatteryGuardPopoverController?

    // 8 Metric Cards — shared native cards keep their identity when the
    // viewport adapts, so sampling/hover/control state survives a resize.
    private let healthCard = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true, isInteractive: true)
    private let healthChipLabel = NSTextField(labelWithString: "")
    private let healthScoreLabel = RollingNumberLabel(initialText: "—")
    private let healthStatusLabel = NSTextField(labelWithString: "")
    private let healthFooterLabel = NSTextField(labelWithString: "")

    private let cpuCard = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true, isInteractive: true)
    private let cpuTempLabel = NSTextField(labelWithString: "")
    private let cpuValueLabel = RollingNumberLabel(initialText: "—")
    private let cpuCoreBars = PerCoreCPUBarsView()
    private let cpuFooterLabel = NSTextField(labelWithString: "")

    private let gpuCard = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true, isInteractive: true)
    private let gpuTempLabel = NSTextField(labelWithString: "")
    private let gpuValueLabel = RollingNumberLabel(initialText: "—")
    private let gpuSparkline = TelemetrySparklineView()
    private let gpuFooterLabel = NSTextField(labelWithString: "")

    private let memCard = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true, isInteractive: true)
    private let memPressureLabel = NSTextField(labelWithString: "")
    private let memValueLabel = RollingNumberLabel(initialText: "—")
    private let memSparkline = TelemetrySparklineView()
    private let memFooterLabel = NSTextField(labelWithString: "")

    private let batteryCard = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true, isInteractive: true)
    private let batteryHealthLabel = NSTextField(labelWithString: "")
    private let batteryValueLabel = RollingNumberLabel(initialText: "—")
    private let batteryBar = VolumeCapacityBar()
    private let batteryFooterLabel = NSTextField(labelWithString: "")

    private let diskCard = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true, isInteractive: true)
    private let diskTotalLabel = NSTextField(labelWithString: "")
    private let diskFreeLabel = RollingNumberLabel(initialText: "—")
    private let diskBar = VolumeCapacityBar()
    private let diskIOLabel = NSTextField(labelWithString: "")

    private let netCard = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true, isInteractive: true)
    private let netTypeLabel = NSTextField(labelWithString: "")
    private let netDownLabel = RollingNumberLabel(initialText: "—")
    private let netSparkline = TelemetrySparklineView()
    private let netUpLabel = NSTextField(labelWithString: "")

    private let fanCard = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true, isInteractive: true)
    private let fanPctLabel = NSTextField(labelWithString: "")
    private let fanValueLabel = RollingNumberLabel(initialText: "—")
    private let fanBar = VolumeCapacityBar()
    private let fanFooterLabel = NSTextField(labelWithString: "")

    // The metric area scrolls only when its natural grid height does not
    // fit above a usable process table. A separate viewport prevents the
    // narrow layout's vertical growth from making the table unreachable.
    private let metricScroll = GlassScrollView()
    private let metricDocument = FlippedDocumentView()
    private var metricViewportHeight: NSLayoutConstraint?
    private struct MetricCardPlacement {
        let leading: NSLayoutConstraint
        let top: NSLayoutConstraint
        let width: NSLayoutConstraint
        let height: NSLayoutConstraint
    }
    private var metricPlacements: [MetricCardPlacement] = []
    private var metricColumns = 4
    private var metricLayoutWidth: CGFloat = 0
    private var metricLayoutHeight: CGFloat = 0
    private let metricsMinimumCardWidth: CGFloat = 272
    private let metricsMinimumTableHeight: CGFloat = 176
    private var metricCards: [NSView] {
        [healthCard, cpuCard, gpuCard, memCard, batteryCard, diskCard, netCard, fanCard]
    }

    // Process & Listening Ports Table Card
    private let processCard = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true)
    private let modeTabBar = SpaceCategoryPillBar(titles: TableMode.allCases.map(\.title))
    private let procHeaderLabel = NSTextField(labelWithString: "")
    private let activityBtn = SpacePillButton(title: L("活动监视器", "Activity Monitor"), symbol: "waveform.path.ecg", tone: .subtle)
    private let portsRefreshBtn = SpacePillButton(title: L("刷新端口", "Refresh"), symbol: "arrow.clockwise", tone: .subtle)
    private let procSeparator = SoftSeparatorView(axis: .horizontal)
    private let procScroll = ColumnFittingScrollView()
    private let procTable = ContextMenuTableView()
    private let portsScroll = ColumnFittingScrollView()
    private let portsTable = ContextMenuTableView()
    private let procPathFooterBar = SpacePathFooterBar()
    private lazy var developerLoadView = DeveloperLoadSummaryView(frame: .zero)
    private struct ProcessRowID: Hashable {
        let pid: Int32
        let identity: ProcessStartIdentity?
        init(_ process: SystemProcessUsage) { pid = process.pid; identity = process.startIdentity }
    }
    private var selectedProcessID: ProcessRowID?
    private var restoringProcessSelection = false
    private struct PortRowID: Hashable {
        let key: String
        let identity: ProcessStartIdentity?
        init(_ entry: ListeningPortEntry) { key = entry.id; identity = entry.startIdentity }
    }
    private var selectedPortID: PortRowID?
    private var restoringPortSelection = false

    // Icon presentation is cached by verified row identity and executable;
    // context-menu/reveal/termination operations still resolve live identity.
    private struct ProcessIconKey: Hashable {
        let row: ProcessRowID
        let path: String
    }
    private var processIconPaths: [ProcessIconKey: String] = [:]

    override init(frame: NSRect) {
        super.init(frame: frame)
        setupUI()
    }

    required init?(coder: NSCoder) { nil }

    func startMonitoring() {
        guard telemetryToken == nil else { return }
        telemetryToken = SystemMonitorService.shared.subscribe(mode: .full) { [weak self] snap in
            self?.render(snap)
        }
        SystemMonitorService.shared.refreshProcessesNow()
        if tableMode == .ports {
            refreshPortsNow()
            startPortsAutoRefreshIfNeeded()
        }
    }

    private static let defaultProcessIcon: NSImage = {
        let img = NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil)
            ?? NSImage(size: NSSize(width: 16, height: 16))
        img.size = NSSize(width: 16, height: 16)
        return img
    }()
    private var iconReloadScheduled = false

    private func cachedProcessIcon(for path: String) -> NSImage {
        guard !path.isEmpty else { return Self.defaultProcessIcon }
        return FileIconCache.shared.asyncIcon(forPath: path, pointSize: 16) { [weak self] in
            self?.scheduleVisibleIconReload()
        }
    }

    private func scheduleVisibleIconReload() {
        guard !iconReloadScheduled else { return }
        iconReloadScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            guard let self else { return }
            self.iconReloadScheduled = false
            guard self.tableMode != .developerLoad else { return }
            let activeTable = (self.tableMode == .ports) ? self.portsTable : self.procTable
            let visibleRange = activeTable.rows(in: activeTable.visibleRect)
            guard visibleRange.length > 0 else { return }
            let rowIndexes = IndexSet(integersIn: visibleRange.location..<(visibleRange.location + visibleRange.length))
            let colIndex = (self.tableMode == .ports) ? 1 : 0
            if colIndex < activeTable.numberOfColumns {
                activeTable.reloadData(forRowIndexes: rowIndexes, columnIndexes: IndexSet(integer: colIndex))
            }
        }
    }

    func stopMonitoring() {
        diskHealthPopover?.performClose(nil)
        fanControlPopover?.performClose(nil)
        batteryGuardPopover?.performClose(nil)
        batteryGuardController = nil
        batteryGuardPopover = nil
        stopPortsPolling(cancelInFlight: true)
        lastPortsFetchAt = nil
        processesNeedsRebuild = false
        portsNeedsRebuild = false
        allProcesses.removeAll(keepingCapacity: false)
        visibleProcesses.removeAll(keepingCapacity: false)
        allPorts.removeAll(keepingCapacity: false)
        visiblePorts.removeAll(keepingCapacity: false)
        selectedProcessID = nil
        selectedPortID = nil
        processIconPaths.removeAll(keepingCapacity: false)
        latestSnapshot = nil
        developerLoadView.setSummary(nil)
        procTable.reloadData()
        portsTable.reloadData()
        procPathFooterBar.setPath(nil)
        if let token = telemetryToken {
            SystemMonitorService.shared.unsubscribe(token)
            telemetryToken = nil
        }
    }

    func applySearchFilter(_ text: String) {
        guard filterText != text else { return }
        filterText = text
        switch tableMode {
        case .processes:
            rebuildVisibleProcesses(resetScroll: true)
            portsNeedsRebuild = true
            portsResetScrollOnRebuild = true
        case .ports:
            rebuildVisiblePorts(resetScroll: true)
            processesNeedsRebuild = true
            processesResetScrollOnRebuild = true
        case .developerLoad:
            developerLoadView.applySearchFilter(text)
            processesNeedsRebuild = true
            portsNeedsRebuild = true
            processesResetScrollOnRebuild = true
            portsResetScrollOnRebuild = true
        }
    }

    func syncRowHeight() {
        modeTabBar.updateTitles(TableMode.allCases.map(\.title))
        if tableMode == .developerLoad { developerLoadView.syncAppearanceAndLanguage() }
        let h = max(26, AppSettings.shared.listRowHeight + 2)
        procTable.rowHeight = h
        portsTable.rowHeight = h
        updateSortHeaderTitles()
        updatePortSortHeaderTitles()
        updateTableHeaderCount()
    }

    // MARK: - UI Setup

    private func setupUI() {
        // Row 1 cards
        configureMetricCard(
            card: healthCard,
            symbol: "sun.max.fill",
            title: L("健康度", "Health"),
            rightLabel: healthChipLabel,
            bigLabel: healthScoreLabel,
            middleView: healthStatusLabel,
            footerLabel: healthFooterLabel
        )
        healthStatusLabel.font = .systemFont(ofSize: 12, weight: .medium)
        healthStatusLabel.textColor = LiquidGlassTokens.readableSecondaryText

        configureMetricCard(
            card: cpuCard,
            symbol: "cpu",
            title: "CPU",
            rightLabel: cpuTempLabel,
            bigLabel: cpuValueLabel,
            middleView: cpuCoreBars,
            footerLabel: cpuFooterLabel
        )
        cpuCoreBars.heightAnchor.constraint(equalToConstant: 24).isActive = true

        gpuSparkline.lineColor = .controlAccentColor
        gpuSparkline.maxValue = 100
        configureMetricCard(
            card: gpuCard,
            symbol: "rectangle.3.group",
            title: "GPU",
            rightLabel: gpuTempLabel,
            bigLabel: gpuValueLabel,
            middleView: gpuSparkline,
            footerLabel: gpuFooterLabel
        )
        gpuSparkline.heightAnchor.constraint(equalToConstant: 24).isActive = true

        memSparkline.lineColor = .controlAccentColor
        memSparkline.maxValue = 100
        configureMetricCard(
            card: memCard,
            symbol: "memorychip",
            title: L("内存", "Memory"),
            rightLabel: memPressureLabel,
            bigLabel: memValueLabel,
            middleView: memSparkline,
            footerLabel: memFooterLabel
        )
        memSparkline.heightAnchor.constraint(equalToConstant: 24).isActive = true

        // Row 2 cards
        configureMetricCard(
            card: batteryCard,
            symbol: "battery.100",
            title: L("电池", "Battery"),
            rightLabel: batteryHealthLabel,
            bigLabel: batteryValueLabel,
            middleView: batteryBar,
            footerLabel: batteryFooterLabel
        )
        batteryBar.semanticMode = .remainingHealth
        batteryBar.heightAnchor.constraint(equalToConstant: 6).isActive = true
        batteryCard.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(batteryCardClicked)))
        batteryCard.toolTip = L("点击打开智能电池寿命守护与防休眠设置", "Click to open Smart Battery Guard & Keep-Awake controls")
        batteryCard.setAccessibilityRole(.button)
        batteryCard.setAccessibilityHelp(L("点击打开智能电池寿命守护与防休眠设置", "Click to open Smart Battery Guard & Keep-Awake controls"))

        configureMetricCard(
            card: diskCard,
            symbol: "internaldrive",
            title: L("磁盘与健康", "Disk & Health"),
            rightLabel: diskTotalLabel,
            bigLabel: diskFreeLabel,
            middleView: diskBar,
            footerLabel: diskIOLabel
        )
        diskBar.heightAnchor.constraint(equalToConstant: 6).isActive = true
        diskCard.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(diskCardClicked)))
        diskCard.toolTip = L("点击查看硬盘 S.M.A.R.T. 健康详情", "Click to view Disk S.M.A.R.T. health details")
        diskCard.setAccessibilityRole(.button)
        diskCard.setAccessibilityHelp(L("点击查看硬盘 S.M.A.R.T. 健康详情", "Click to view Disk S.M.A.R.T. health details"))

        netSparkline.lineColor = .controlAccentColor
        netSparkline.maxValue = nil
        configureMetricCard(
            card: netCard,
            symbol: "network",
            title: L("网络", "Network"),
            rightLabel: netTypeLabel,
            bigLabel: netDownLabel,
            middleView: netSparkline,
            footerLabel: netUpLabel
        )
        netSparkline.heightAnchor.constraint(equalToConstant: 22).isActive = true

        configureMetricCard(
            card: fanCard,
            symbol: "fanblades",
            title: L("风扇与散热", "Fan & Thermal"),
            rightLabel: fanPctLabel,
            bigLabel: fanValueLabel,
            middleView: fanBar,
            footerLabel: fanFooterLabel
        )
        fanBar.semanticMode = .fanLoad
        fanBar.heightAnchor.constraint(equalToConstant: 6).isActive = true
        fanCard.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(fanCardClicked)))
        fanCard.toolTip = L("点击开启智能温控或切换散热模式", "Click to configure smart temperature-based fan cooling")
        fanCard.setAccessibilityRole(.button)
        fanCard.setAccessibilityHelp(L("点击开启智能温控或切换散热模式", "Click to configure smart temperature-based fan cooling"))

        // Exactly one native card view per metric; lay out the document
        // explicitly (no row's intrinsic width can force four columns).
        for (index, card) in metricCards.enumerated() {
            card.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            card.translatesAutoresizingMaskIntoConstraints = false
            metricDocument.addSubview(card)
            // Constraints terminate inside the scroll document. Merely
            // assigning frames to views with internal Auto Layout can let
            // AppKit resize them to fittingSize on its next pass.
            let placement = MetricCardPlacement(
                leading: card.leadingAnchor.constraint(equalTo: metricDocument.leadingAnchor),
                top: card.topAnchor.constraint(equalTo: metricDocument.topAnchor),
                width: card.widthAnchor.constraint(equalToConstant: metricsMinimumCardWidth),
                height: card.heightAnchor.constraint(equalToConstant: index < 4 ? 134 : 130)
            )
            metricPlacements.append(placement)
            NSLayoutConstraint.activate([placement.leading,placement.top,placement.width,placement.height])
        }
        metricScroll.documentView = metricDocument
        metricScroll.hasHorizontalScroller = false
        metricScroll.hasVerticalScroller = false
        metricScroll.setAccessibilityLabel(L("系统指标", "System metrics"))

        setupProcessCard()
        metricScroll.translatesAutoresizingMaskIntoConstraints = false
        processCard.translatesAutoresizingMaskIntoConstraints = false
        addSubview(metricScroll)
        addSubview(processCard)

        // Express the natural metrics height and minimum table height to
        // Auto Layout. Computing a viewport from our pre-layout bounds can
        // leave the first real tab presentation at zero height; the split
        // host may assign its final height only after this view lays out.
        let height = metricScroll.heightAnchor.constraint(equalToConstant: 276)
        // This is a preferred scroll viewport, not a window minimum.
        // Default-high can grow the split-view/window instead of scrolling.
        height.priority = .defaultLow
        metricViewportHeight = height
        let tableMinimum = processCard.heightAnchor.constraint(greaterThanOrEqualToConstant: metricsMinimumTableHeight)
        tableMinimum.priority = .init(999)
        NSLayoutConstraint.activate([
            metricScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 0),
            tableMinimum,
            metricScroll.topAnchor.constraint(equalTo: topAnchor),
            metricScroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            metricScroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            height,
            processCard.topAnchor.constraint(equalTo: metricScroll.bottomAnchor, constant: LiquidGlassTokens.Spacing.related),
            processCard.leadingAnchor.constraint(equalTo: leadingAnchor),
            processCard.trailingAnchor.constraint(equalTo: trailingAnchor),
            processCard.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    override func layout() {
        super.layout()
        layoutMetricGrid()
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = frame.size != newSize
        super.setFrameSize(newSize)
        // Split view constraints can resize this page without changing the
        // telemetry or any child constraints. Reconcile width policy at the
        // actual frame assignment, not only when another child happens to
        // trigger layout.
        if changed, metricViewportHeight != nil {
            layoutMetricGrid()
            needsLayout = true
        }
    }

    private func layoutMetricGrid() {
        let width = bounds.width
        guard width > 0 else { return }
        let gap = LiquidGlassTokens.Spacing.related
        // Size for localized metric labels, not a transient telemetry value:
        // e.g. long wattage, memory/swap or device model. No oscillation when
        // a live number changes, and never a partially readable 146pt card.
        let cols: Int
        if width >= metricsMinimumCardWidth * 4 + gap * 3 { cols = 4 }
        else if width >= metricsMinimumCardWidth * 2 + gap { cols = 2 }
        else { cols = 1 }
        let rowCount = (metricCards.count + cols - 1) / cols
        func rowHeight(_ row: Int, columns: Int) -> CGFloat {
            row * columns < 4 ? 134 : 130
        }
        func topOfRow(_ row: Int, columns: Int) -> CGFloat {
            (0..<row).reduce(CGFloat.zero) { $0 + rowHeight($1, columns: columns) + gap }
        }
        let naturalHeight = topOfRow(rowCount, columns: cols) - gap
        guard let heightConstraint = metricViewportHeight else { return }
        if abs(heightConstraint.constant - naturalHeight) > 0.25 { heightConstraint.constant = naturalHeight }

        let previousOrigin = max(0, metricScroll.contentView.bounds.minY)
        let changedColumns = cols != metricColumns
        let changedGeometry = changedColumns || abs(width-metricLayoutWidth) > 0.25 ||
            abs(naturalHeight-metricLayoutHeight) > 0.25
        var anchor = 0
        if changedColumns && previousOrigin > 0 {
            let previousRows = (metricCards.count + metricColumns - 1) / metricColumns
            for row in 0..<previousRows where topOfRow(row, columns: metricColumns) <= previousOrigin {
                anchor = row * metricColumns
            }
        }

        if changedGeometry {
            metricColumns = cols
            metricLayoutWidth = width
            metricLayoutHeight = naturalHeight
            metricDocument.frame = CGRect(x: 0, y: 0, width: width, height: naturalHeight)
            let tileWidth = max(0, (width - CGFloat(cols-1)*gap) / CGFloat(cols))
            for (index, placement) in metricPlacements.enumerated() {
                let row = index / cols
                let col = index % cols
                placement.leading.constant = CGFloat(col)*(tileWidth+gap)
                placement.top.constant = topOfRow(row,columns:cols)
                placement.width.constant = tileWidth
                placement.height.constant = rowHeight(row,columns:cols)
            }
            metricDocument.layoutSubtreeIfNeeded()
        }
        let viewport = metricScroll.contentView.bounds.height
        let scrollable = naturalHeight > viewport + 0.5
        if metricScroll.hasVerticalScroller != scrollable { metricScroll.hasVerticalScroller = scrollable }
        let wantedY = changedColumns ? topOfRow(anchor/cols,columns:cols) : previousOrigin
        let clamped = scrollable ? max(0, min(wantedY,naturalHeight-viewport)) : 0
        if abs(metricScroll.contentView.bounds.minY - clamped) > 0.5 {
            metricScroll.contentView.scroll(to: NSPoint(x:0,y:clamped))
            metricScroll.reflectScrolledClipView(metricScroll.contentView)
        }
    }

    private func configureMetricCard(
        card: NSView,
        symbol: String,
        iconTint: NSColor? = nil,
        title: String,
        rightLabel: NSTextField,
        bigLabel: RollingNumberLabel,
        middleView: NSView,
        footerLabel: NSTextField
    ) {
        let iconBadge = TintedIconBadgeView(
            symbol: symbol,
            tint: iconTint,
            size: 24,
            cornerRadius: LiquidGlassTokens.Radius.small,
            symbolPointSize: LiquidGlassTokens.FontSize.secondary,
            symbolWeight: .semibold
        )

        let titleLbl = NSTextField(labelWithString: title)
        titleLbl.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLbl.textColor = LiquidGlassTokens.readableSecondaryText
        titleLbl.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        titleLbl.lineBreakMode = .byTruncatingTail

        // 为每张核心状态卡片及其主读数设置无障碍语义标识，方便辅助技术定位。
        card.setAccessibilityRole(.group)
        card.setAccessibilityLabel(title)
        bigLabel.setAccessibilityLabel(L("\(title)当前读数", "\(title) current reading"))

        rightLabel.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        rightLabel.textColor = LiquidGlassTokens.readableSecondaryText
        rightLabel.alignment = .right
        rightLabel.lineBreakMode = .byTruncatingTail
        rightLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let topRow = NSStackView(views: [iconBadge, titleLbl, spacer, rightLabel])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = LiquidGlassTokens.Spacing.control
        topRow.setCustomSpacing(LiquidGlassTokens.Spacing.tight, after: iconBadge)
        topRow.setContentHuggingPriority(.required, for: .vertical)
        topRow.setContentCompressionResistancePriority(.required, for: .vertical)

        bigLabel.font = RollingNumberLabel.makeRoundedTabularFont(size: LiquidGlassTokens.FontSize.title, weight: .bold)
        bigLabel.textColor = .labelColor
        bigLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        bigLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        bigLabel.setContentHuggingPriority(.required, for: .vertical)

        footerLabel.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular)
        footerLabel.textColor = LiquidGlassTokens.readableSecondaryText
        footerLabel.lineBreakMode = .byTruncatingTail
        footerLabel.setContentHuggingPriority(.required, for: .vertical)
        footerLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        footerLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        // Flexible vertical spacers above & below middleView so every card in a row aligns its
        // header, big KPI figure, and footer baseline evenly without awkward bottom voids.
        let upperFlex = NSView()
        upperFlex.translatesAutoresizingMaskIntoConstraints = false
        upperFlex.setContentHuggingPriority(.defaultLow, for: .vertical)
        upperFlex.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        let lowerFlex = NSView()
        lowerFlex.translatesAutoresizingMaskIntoConstraints = false
        lowerFlex.setContentHuggingPriority(.defaultLow, for: .vertical)
        lowerFlex.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        let vStack = NSStackView(views: [topRow, bigLabel, upperFlex, middleView, lowerFlex, footerLabel])
        vStack.orientation = .vertical
        vStack.alignment = .leading
        vStack.spacing = 0
        vStack.setCustomSpacing(LiquidGlassTokens.Spacing.control, after: topRow)
        vStack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(vStack)

        NSLayoutConstraint.activate([
            vStack.topAnchor.constraint(equalTo: card.topAnchor, constant: LiquidGlassTokens.Spacing.related),
            vStack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -LiquidGlassTokens.Spacing.related),
            vStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            vStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            topRow.widthAnchor.constraint(equalTo: vStack.widthAnchor),
            bigLabel.widthAnchor.constraint(equalTo: vStack.widthAnchor),
            middleView.widthAnchor.constraint(equalTo: vStack.widthAnchor),
            footerLabel.widthAnchor.constraint(equalTo: vStack.widthAnchor),
            upperFlex.heightAnchor.constraint(greaterThanOrEqualToConstant: LiquidGlassTokens.Spacing.tight),
            lowerFlex.heightAnchor.constraint(greaterThanOrEqualToConstant: LiquidGlassTokens.Spacing.tight),
            lowerFlex.heightAnchor.constraint(equalTo: upperFlex.heightAnchor)
        ])
    }

    private func setupProcessCard() {
        modeTabBar.onSelect = { [weak self] idx in
            guard let mode = TableMode(rawValue: idx) else { return }
            self?.switchTableMode(mode, animated: true)
        }
        modeTabBar.setAccessibilityRole(.tabGroup)
        modeTabBar.setAccessibilityLabel(L("系统状态明细视图切换", "System status detail view switcher"))

        procHeaderLabel.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        procHeaderLabel.textColor = .secondaryLabelColor
        procHeaderLabel.stringValue = ""

        activityBtn.target = self
        activityBtn.action = #selector(openActivityMonitorClicked)
        activityBtn.setAccessibilityLabel(L("打开系统活动监视器", "Open Activity Monitor"))

        portsRefreshBtn.target = self
        portsRefreshBtn.action = #selector(refreshPortsClicked)
        portsRefreshBtn.setAccessibilityLabel(L("刷新监听端口列表", "Refresh listening ports"))

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let headerRow = NSStackView(views: [modeTabBar, procHeaderLabel, spacer, portsRefreshBtn, activityBtn])
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 8
        headerRow.translatesAutoresizingMaskIntoConstraints = false

        procSeparator.translatesAutoresizingMaskIntoConstraints = false

        // Processes table
        let nameCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("pName"))
        nameCol.title = L("进程名称", "Process Name")
        nameCol.minWidth = 200
        nameCol.width = 320
        nameCol.resizingMask = [.autoresizingMask, .userResizingMask]

        let memCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("pMem"))
        memCol.title = L("内存", "Memory")
        memCol.minWidth = 86
        memCol.width = 104
        memCol.headerCell.alignment = .right
        memCol.resizingMask = .userResizingMask

        let cpuCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("pCPU"))
        cpuCol.title = "% CPU"
        cpuCol.minWidth = 86
        cpuCol.width = 104
        cpuCol.headerCell.alignment = .right
        cpuCol.resizingMask = .userResizingMask

        let pidCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("pPID"))
        pidCol.title = "PID"
        pidCol.minWidth = 64
        pidCol.width = 76
        pidCol.headerCell.alignment = .right
        pidCol.resizingMask = .userResizingMask

        let rowH = max(26, AppSettings.shared.listRowHeight + 2)
        procTable.addTableColumn(nameCol)
        procTable.addTableColumn(memCol)
        procTable.addTableColumn(cpuCol)
        procTable.addTableColumn(pidCol)
        procTable.allowsColumnResizing = true
        procTable.columnAutoresizingStyle = .noColumnAutoresizing
        procTable.style = .plain
        procTable.rowHeight = rowH
        procTable.backgroundColor = .clear
        procTable.cornerView = NSView()
        procTable.dataSource = self
        procTable.delegate = self
        procTable.menuProvider = { [weak self] row in
            guard let self, self.visibleProcesses.indices.contains(row) else { return nil }
            return self.buildProcessContextMenu(for: self.visibleProcesses[row])
        }

        // Listening Ports table
        let ptPortCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("ptPort"))
        ptPortCol.title = L("端口", "Port")
        ptPortCol.minWidth = 76
        ptPortCol.width = 96
        ptPortCol.headerCell.alignment = .right
        ptPortCol.resizingMask = .userResizingMask

        let ptProcCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("ptProc"))
        ptProcCol.title = L("进程名称", "Process Name")
        ptProcCol.minWidth = 170
        ptProcCol.width = 240
        ptProcCol.resizingMask = [.autoresizingMask, .userResizingMask]

        let ptAddrCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("ptAddr"))
        ptAddrCol.title = L("监听地址", "Bind Address")
        ptAddrCol.minWidth = 120
        ptAddrCol.width = 160
        ptAddrCol.resizingMask = .userResizingMask

        let ptUserCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("ptUser"))
        ptUserCol.title = L("用户", "User")
        ptUserCol.minWidth = 72
        ptUserCol.width = 90
        ptUserCol.resizingMask = .userResizingMask

        let ptPIDCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("ptPID"))
        ptPIDCol.title = "PID"
        ptPIDCol.minWidth = 64
        ptPIDCol.width = 76
        ptPIDCol.headerCell.alignment = .right
        ptPIDCol.resizingMask = .userResizingMask

        portsTable.addTableColumn(ptPortCol)
        portsTable.addTableColumn(ptProcCol)
        portsTable.addTableColumn(ptAddrCol)
        portsTable.addTableColumn(ptUserCol)
        portsTable.addTableColumn(ptPIDCol)
        portsTable.allowsColumnResizing = true
        portsTable.columnAutoresizingStyle = .noColumnAutoresizing
        portsTable.style = .plain
        portsTable.rowHeight = rowH
        portsTable.backgroundColor = .clear
        portsTable.cornerView = NSView()
        portsTable.dataSource = self
        portsTable.delegate = self
        portsTable.menuProvider = { [weak self] row in
            guard let self, self.visiblePorts.indices.contains(row) else { return nil }
            return self.buildPortContextMenu(for: self.visiblePorts[row])
        }

        updateSortHeaderTitles()
        updatePortSortHeaderTitles()

        procScroll.documentView = procTable
        procScroll.onViewportWidthChange = { [weak self] in self?.fitProcessColumns() }
        procScroll.drawsBackground = false
        procScroll.hasVerticalScroller = true
        procScroll.autohidesScrollers = true
        procScroll.borderType = .noBorder
        procScroll.translatesAutoresizingMaskIntoConstraints = false

        portsScroll.documentView = portsTable
        portsScroll.onViewportWidthChange = { [weak self] in self?.fitPortColumns() }
        portsScroll.drawsBackground = false
        portsScroll.hasVerticalScroller = true
        portsScroll.autohidesScrollers = true
        portsScroll.borderType = .noBorder
        portsScroll.translatesAutoresizingMaskIntoConstraints = false

        procPathFooterBar.translatesAutoresizingMaskIntoConstraints = false
        processCard.addSubview(headerRow)
        processCard.addSubview(procSeparator)
        processCard.addSubview(procScroll)
        processCard.addSubview(portsScroll)
        processCard.addSubview(procPathFooterBar)
        developerLoadView.translatesAutoresizingMaskIntoConstraints = false
        processCard.addSubview(developerLoadView)

        NSLayoutConstraint.activate([
            headerRow.topAnchor.constraint(equalTo: processCard.topAnchor, constant: 10),
            headerRow.leadingAnchor.constraint(equalTo: processCard.leadingAnchor, constant: 12),
            headerRow.trailingAnchor.constraint(equalTo: processCard.trailingAnchor, constant: -12),

            procSeparator.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 8),
            procSeparator.leadingAnchor.constraint(equalTo: processCard.leadingAnchor),
            procSeparator.trailingAnchor.constraint(equalTo: processCard.trailingAnchor),
            procSeparator.heightAnchor.constraint(equalToConstant: 1),

            procScroll.topAnchor.constraint(equalTo: procSeparator.bottomAnchor),
            procScroll.leadingAnchor.constraint(equalTo: processCard.leadingAnchor),
            procScroll.trailingAnchor.constraint(equalTo: processCard.trailingAnchor),
            procScroll.bottomAnchor.constraint(equalTo: procPathFooterBar.topAnchor),

            portsScroll.topAnchor.constraint(equalTo: procSeparator.bottomAnchor),
            portsScroll.leadingAnchor.constraint(equalTo: processCard.leadingAnchor),
            portsScroll.trailingAnchor.constraint(equalTo: processCard.trailingAnchor),
            portsScroll.bottomAnchor.constraint(equalTo: procPathFooterBar.topAnchor),

            developerLoadView.topAnchor.constraint(equalTo: procSeparator.bottomAnchor),
            developerLoadView.leadingAnchor.constraint(equalTo: processCard.leadingAnchor),
            developerLoadView.trailingAnchor.constraint(equalTo: processCard.trailingAnchor),
            developerLoadView.bottomAnchor.constraint(equalTo: processCard.bottomAnchor),

            procPathFooterBar.leadingAnchor.constraint(equalTo: processCard.leadingAnchor),
            procPathFooterBar.trailingAnchor.constraint(equalTo: processCard.trailingAnchor),
            procPathFooterBar.bottomAnchor.constraint(equalTo: processCard.bottomAnchor)
        ])

        switchTableMode(.processes, animated: false)
    }

    private func fitProcessColumns() {
        MaintenanceTableColumnFit.apply(to: procTable, viewport: procScroll.contentView.bounds.width,
            primaryID: "pName", primaryMinimum: 100, fixed: [
                .init(id:"pMem",preferred:104,minimum:82),
                .init(id:"pCPU",preferred:104,minimum:78),
                .init(id:"pPID",preferred:76,minimum:60)])
    }

    private func fitPortColumns() {
        MaintenanceTableColumnFit.apply(to: portsTable, viewport: portsScroll.contentView.bounds.width,
            primaryID: "ptProc", primaryMinimum: 108, fixed: [
                .init(id:"ptAddr",preferred:160,minimum:96),
                .init(id:"ptUser",preferred:90,minimum:58),
                .init(id:"ptPort",preferred:96,minimum:66),
                .init(id:"ptPID",preferred:76,minimum:60)])
    }

    // MARK: - Render Live Telemetry

    #if DEBUG
    /// The entire document (not just its visible clip) is measured by the
    /// isolated spacing audit. Offscreen scrolling is not an overflow bug.
    var metricGridForLayoutFixture: NSView { metricDocument }
    var metricScrollForLayoutFixture: NSScrollView { metricScroll }
    var metricCardsForLayoutFixture: [NSView] { metricCards }
    var metricColumnsForLayoutFixture: Int { metricColumns }
    var processCardForLayoutFixture: NSView { processCard }
    func setTableModeForLayoutFixture(_ mode: Int) {
        if let mode = TableMode(rawValue: mode) { switchTableMode(mode, animated: false) }
    }

    /// Native-view benchmark input only. No subscription, OS sampling or port discovery.
    func renderMotionFixture(_ snapshot: SystemTelemetrySnapshot) {
        render(snapshot)
    }

    /// Directly inject existing sample rows; never subscribe, scan ports, or persist sort settings.
    func renderTableMotionFixture(processes: [SystemProcessUsage]) {
        precondition(telemetryToken == nil)
        switchTableMode(.processes, animated: false)
        allProcesses = processes
        rebuildVisibleProcesses()
    }

    func renderTableMotionFixture(ports: [ListeningPortEntry]) {
        precondition(telemetryToken == nil)
        switchTableMode(.ports, animated: false)
        allPorts = ports
        rebuildVisiblePorts()
    }

    func sortTableMotionFixture(step: Int) {
        precondition(telemetryToken == nil)
        if tableMode == .ports {
            portSortColumn = [PortSortColumn.port, .process, .address, .pid][step % 4]
            portSortAscending = (step % 2 == 0)
            updatePortSortHeaderTitles()
            rebuildVisiblePorts()
            if !visiblePorts.isEmpty { portsTable.scrollRowToVisible((step * 13) % visiblePorts.count) }
        } else {
            sortColumn = [SortColumn.cpu, .memory, .name, .pid][step % 4]
            sortAscending = (step % 2 == 0)
            updateSortHeaderTitles()
            rebuildVisibleProcesses()
            if !visibleProcesses.isEmpty { procTable.scrollRowToVisible((step * 11) % visibleProcesses.count) }
        }
    }

    /// Attach only synthetic work handles; no system polling or port scan is started.
    func installCancellationFixture(task: Task<Void, Never>, timer: Timer) {
        precondition(telemetryToken == nil)
        portsFetchTask = task
        portsRefreshTimer = timer
        isFetchingPorts = true
    }
    var cancellationFixtureIdle: Bool {
        telemetryToken == nil && portsFetchTask == nil && portsRefreshTimer == nil
            && !isFetchingPorts && allProcesses.isEmpty && allPorts.isEmpty && latestSnapshot == nil
    }

    var motionFixtureRowCount: Int {
        tableMode == .ports ? visiblePorts.count : visibleProcesses.count
    }
    var motionFixturePorts: [ListeningPortEntry] { visiblePorts }
    var motionFixtureProcesses: [SystemProcessUsage] { visibleProcesses }
    func selectMotionFixtureRow(_ row: Int) {
        let table = tableMode == .ports ? portsTable : procTable
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    }
    var selectedMotionFixtureRow: Int { tableMode == .ports ? portsTable.selectedRow : procTable.selectedRow }

    /// Scroll-bounds fixture: the table currently shown by the process/ports mode.
    var scrollFixtureScrollView: NSScrollView { tableMode == .ports ? portsScroll : procScroll }
    var scrollFixtureTable: NSTableView { tableMode == .ports ? portsTable : procTable }

    /// Same path as a user click on a column header, without the benchmark's later scrollRowToVisible.
    func clickSortHeaderForScrollFixture(_ identifier: String) {
        precondition(telemetryToken == nil)
        let table = scrollFixtureTable
        guard let column = table.tableColumns.first(where: { $0.identifier.rawValue == identifier }) else {
            preconditionFailure("Unknown column \(identifier)")
        }
        tableView(table, didClick: column)
    }

    #endif

    private func render(_ s: SystemTelemetrySnapshot) {
        if tableMode == .developerLoad,
           latestSnapshot?.allProcesses != s.allProcesses || latestSnapshot?.topCPUProcesses != s.topCPUProcesses
            || latestSnapshot?.topMemoryProcesses != s.topMemoryProcesses || latestSnapshot?.totalProcessCount != s.totalProcessCount {
            developerLoadView.setSummary(DeveloperLoadSummary(snapshot: s))
        }
        latestSnapshot = s

        // 1. Health
        healthChipLabel.stringValue = "\(s.chipModel) · \(s.osVersionString)"
        healthScoreLabel.textColor = s.healthScore >= 80 ? .systemGreen : (s.healthScore >= 60 ? .systemOrange : .systemRed)
        healthScoreLabel.setText("\(s.healthScore)  \(s.healthLabel)", animated: true)
        healthStatusLabel.stringValue = s.healthHint
        healthFooterLabel.stringValue = L(
            "已运行 \(SystemTelemetrySnapshot.formatUptime(s.uptimeSeconds))",
            "Up \(SystemTelemetrySnapshot.formatUptime(s.uptimeSeconds))"
        )

        // 2. CPU
        cpuTempLabel.stringValue = s.cpuTempCelsius.map { String(format: "%.0f°C", $0) } ?? ""
        cpuValueLabel.textColor = s.cpuPercent >= 80 ? .systemRed : (s.cpuPercent >= 55 ? .systemOrange : .labelColor)
        cpuValueLabel.setText(String(format: "%.0f%%", s.cpuPercent), animated: true)
        cpuCoreBars.coreUsages = s.perCoreCPUUsage
        cpuFooterLabel.stringValue = L(
            String(format: "%d 核 · 用户 %.0f%% · 负载 %.2f", s.cpuCoreCount, s.cpuUserPercent, s.loadAverage1m),
            String(format: "%d cores · User %.0f%% · Load %.2f", s.cpuCoreCount, s.cpuUserPercent, s.loadAverage1m)
        )

        // 3. GPU
        gpuTempLabel.stringValue = s.gpuTempCelsius.map { String(format: "%.0f°C", $0) } ?? ""
        if let gpu = s.gpuPercent {
            gpuValueLabel.setText(String(format: "%.0f%%", gpu), animated: true)
            gpuFooterLabel.stringValue = gpu < 15 ? L("低负载", "Low load") : (gpu < 60 ? L("中等负载", "Moderate") : L("高负载", "Heavy load"))
        } else {
            gpuValueLabel.setText("—", animated: false)
            gpuFooterLabel.stringValue = L("等待采样", "Sampling…")
        }
        gpuSparkline.values = s.gpuHistory

        // 4. Memory
        memPressureLabel.stringValue = s.memoryPressure.title
        memPressureLabel.textColor = s.memoryPressure == .critical ? .systemRed : (s.memoryPressure == .warning ? .systemOrange : .systemGreen)
        let memPct = Int(round(s.memoryFraction * 100))
        memValueLabel.setText("\(memPct)%", animated: true)
        memSparkline.values = s.memoryHistory
        let usedStr = SystemTelemetrySnapshot.formatMemoryBytes(s.memoryUsedBytes)
        let totalStr = SystemTelemetrySnapshot.formatMemoryBytes(s.memoryTotalBytes)
        let swapPart = s.swapUsedBytes > 64 * 1024 * 1024 ? " · Swap \(SystemTelemetrySnapshot.formatMemoryBytes(s.swapUsedBytes))" : ""
        memFooterLabel.stringValue = "\(usedStr) / \(totalStr)\(swapPart)"

        // 5. Battery
        if let pct = s.batteryPercent {
            let bolt = (s.isCharging || s.isExternalPowerConnected) ? " ⚡" : ""
            let wattsPart: String
            if let bw = s.batteryPowerWatts {
                wattsPart = String(format: " · %.1fW", bw)
            } else if let adp = s.adapterWatts {
                wattsPart = " · \(adp)W"
            } else {
                wattsPart = ""
            }
            batteryValueLabel.setText("\(pct)%\(bolt)\(wattsPart)", animated: true)
            batteryBar.fraction = Double(pct) / 100.0
            let healthStr = s.batteryHealthPercent.map { L("健康 \($0)%", "Health \($0)%") } ?? ""
            batteryHealthLabel.stringValue = healthStr
            var footParts: [String] = []
            if let c = s.batteryCycleCount { footParts.append(L("循环 \(c) 次", "\(c) cycles")) }
            if s.isCharging {
                footParts.append(L("充电中", "Charging"))
            } else if s.isExternalPowerConnected {
                footParts.append(L("已接电", "Plugged in"))
            } else {
                footParts.append(L("使用电池", "On battery"))
            }
            let guardStatus = BatteryGuardService.shared.currentStatus
            if guardStatus.isSMCChargeInhibited {
                footParts.append(L("限充守护中", "Limit Guard"))
            } else if guardStatus.isLowBatteryProtectionActive {
                footParts.append(L("低电休眠保护", "Low-Batt Protect"))
            } else if guardStatus.isSleepAssertionActive {
                footParts.append(L("防休眠", "Awake"))
            }
            if let sysW = s.systemPowerWatts {
                footParts.append(L(String(format: "整机 %.1fW", sysW), String(format: "Sys %.1fW", sysW)))
            }
            batteryFooterLabel.stringValue = footParts.joined(separator: " · ")
        } else {
            batteryValueLabel.setText(L("交流电源", "AC Power"), animated: false)
            batteryBar.fraction = 1.0
            let guardStatus = BatteryGuardService.shared.currentStatus
            batteryHealthLabel.stringValue = guardStatus.isSleepAssertionActive ? L("防休眠", "Awake") : ""
            batteryFooterLabel.stringValue = L("台式机 / 无内置电池 · 点击设置防休眠", "Desktop / No battery · Click for Keep-Awake")
        }

        // 6. Disk & Health
        if let dh = s.diskHealth {
            let badge = dh.shortBadgeText
            let totalText = FileItem.formattedSize(s.diskTotalBytes)
            diskTotalLabel.stringValue = badge == "—" ? totalText : "\(badge) · \(totalText)"
            switch dh.smartStatus {
            case .failing:
                diskTotalLabel.textColor = .systemRed
            case .warning:
                diskTotalLabel.textColor = .systemOrange
            case .verified:
                if let life = dh.lifeRemainingPercent, life <= 20 {
                    diskTotalLabel.textColor = .systemOrange
                } else {
                    diskTotalLabel.textColor = .systemGreen
                }
            case .notSupported, .unknown:
                diskTotalLabel.textColor = LiquidGlassTokens.readableSecondaryText
            }
            var tipLines: [String] = [
                "\(dh.modelName) · \(dh.smartStatus.title)",
                L("点击查看完整 S.M.A.R.T. 健康详情", "Click for full S.M.A.R.T. health details")
            ]
            if let tbw = dh.totalBytesWritten {
                tipLines.insert(L("累计写入：\(DiskHealthSnapshot.formatDataVolume(tbw))", "TBW: \(DiskHealthSnapshot.formatDataVolume(tbw))"), at: 1)
            }
            diskCard.toolTip = tipLines.joined(separator: "\n")
        } else {
            diskTotalLabel.stringValue = FileItem.formattedSize(s.diskTotalBytes)
            diskTotalLabel.textColor = LiquidGlassTokens.readableSecondaryText
            diskCard.toolTip = L("点击查看硬盘 S.M.A.R.T. 健康详情", "Click to view Disk S.M.A.R.T. health details")
        }
        diskFreeLabel.setText(FileItem.formattedSize(s.diskAvailableBytes), animated: true)
        diskBar.fraction = s.diskUsedFraction
        let ioText = L(
            "读 \(SystemTelemetrySnapshot.formatRate(s.diskReadBytesPerSec)) · 写 \(SystemTelemetrySnapshot.formatRate(s.diskWriteBytesPerSec))",
            "R \(SystemTelemetrySnapshot.formatRate(s.diskReadBytesPerSec)) · W \(SystemTelemetrySnapshot.formatRate(s.diskWriteBytesPerSec))"
        )
        if let temp = s.diskHealth?.temperatureCelsius {
            diskIOLabel.stringValue = String(format: "%.0f°C · %@", temp, ioText)
        } else {
            diskIOLabel.stringValue = ioText
        }
        if diskHealthPopover?.isShown == true {
            diskHealthController?.update(snapshot: s)
        }

        // 7. Network
        netTypeLabel.stringValue = s.networkType
        netDownLabel.setText("↓ \(SystemTelemetrySnapshot.formatRate(s.netDownBytesPerSec))", animated: true)
        netSparkline.values = s.netHistory
        netUpLabel.stringValue = L(
            "上传 \(SystemTelemetrySnapshot.formatRate(s.netUpBytesPerSec))",
            "Up \(SystemTelemetrySnapshot.formatRate(s.netUpBytesPerSec))"
        )

        // 8. Fan & Thermal
        if s.fanCount > 0, let rpm = s.fanRPM {
            if rpm == 0 {
                fanValueLabel.setText(L("0 RPM · 待机", "0 RPM · Idle"), animated: true)
            } else {
                fanValueLabel.setText("\(rpm) RPM", animated: true)
            }
            let peakTemp = [s.cpuTempCelsius, s.gpuTempCelsius, (s.diskHealth?.temperatureCelsius ?? 0) >= 72 ? s.diskHealth?.temperatureCelsius : nil].compactMap { $0 }.max()
            if let pct = s.fanPercent {
                fanBar.fraction = Double(pct) / 100.0
            } else {
                fanBar.fraction = min(1.0, Double(rpm) / 6000.0)
            }
            if let t = peakTemp {
                fanPctLabel.stringValue = String(format: "%@ · %.0f°C", s.fanControlMode.shortBadge, t)
            } else if let pct = s.fanPercent {
                fanPctLabel.stringValue = "\(s.fanControlMode.shortBadge) · \(pct)%"
            } else {
                fanPctLabel.stringValue = "\(s.fanControlMode.shortBadge)"
            }
            fanPctLabel.textColor = s.fanControlMode == .auto ? .secondaryLabelColor : .controlAccentColor

            if s.fanControlAuthRequired || (s.fanControlMode != .auto && !s.fanHelperInstalled) {
                fanFooterLabel.textColor = .systemOrange
                fanFooterLabel.stringValue = L("未安装控速助手 · 点击安装授权", "Fan helper not installed · Click to install")
            } else {
                fanFooterLabel.textColor = .secondaryLabelColor
                if s.fanControlMode == .smartCool {
                    let hasIdleFloor = s.fans.contains { $0.minRPM > 0 }
                    if let targetPct = s.fanTargetPercent, targetPct > 0 {
                        if let tgRPM = s.fans.first?.targetRPM, tgRPM > 0 {
                            fanFooterLabel.stringValue = L("目标转速 \(tgRPM) RPM · 助手就绪", "Target \(tgRPM) RPM · Helper Ready")
                        } else {
                            fanFooterLabel.stringValue = L("目标转速 \(targetPct)% · 助手就绪", "Target \(targetPct)% · Helper Ready")
                        }
                    } else {
                        fanFooterLabel.stringValue = hasIdleFloor
                            ? L("低温静音怠速 · 助手就绪", "Quiet Idle · Helper Ready")
                            : L("低温零转静音 · 助手就绪", "Silent Idle · Helper Ready")
                    }
                } else if s.fanControlMode == .maxCool {
                    fanFooterLabel.stringValue = L("强力全速降温 · 助手就绪", "Max Cooling · Helper Ready")
                } else {
                    let helperTag = s.fanHelperInstalled ? L("助手已安装", "Helper Ready") : L("点击配置", "Click to configure")
                    fanFooterLabel.stringValue = L("\(s.fanCount) 风扇 · \(helperTag)", "\(s.fanCount) fan(s) · \(helperTag)")
                }
            }
        } else {
            fanValueLabel.setText(L("静音 / 无风扇", "Silent"), animated: false)
            fanPctLabel.stringValue = ""
            fanPctLabel.textColor = .secondaryLabelColor
            fanBar.fraction = 0
            switch s.thermalState {
            case .nominal: fanFooterLabel.stringValue = L("散热状态：正常", "Thermal: Nominal")
            case .fair: fanFooterLabel.stringValue = L("散热状态：偏温", "Thermal: Fair")
            case .serious: fanFooterLabel.stringValue = L("散热状态：较热", "Thermal: Serious")
            case .critical: fanFooterLabel.stringValue = L("散热状态：过热", "Thermal: Critical")
            @unknown default: fanFooterLabel.stringValue = L("散热状态：正常", "Thermal: Nominal")
            }
        }
        if fanControlPopover?.isShown == true {
            fanControlController?.update(snapshot: s)
        }

        // Semantic warning tints only when a real threshold is exceeded; normal states stay clean neutral glass
        if s.healthScore < 60 {
            healthCard.setAmbientTint(.systemRed, intensity: 0.80)
        } else if s.healthScore < 80 {
            healthCard.setAmbientTint(.systemOrange, intensity: 0.65)
        } else {
            healthCard.setAmbientTint(nil)
        }

        if s.cpuPercent >= 80 {
            cpuCard.setAmbientTint(.systemRed, intensity: 0.80)
        } else if s.cpuPercent >= 75 {
            cpuCard.setAmbientTint(.systemOrange, intensity: 0.65)
        } else {
            cpuCard.setAmbientTint(nil)
        }

        if let gpu = s.gpuPercent, gpu >= 85 {
            gpuCard.setAmbientTint(.systemRed, intensity: 0.80)
        } else if let gpu = s.gpuPercent, gpu >= 80 {
            gpuCard.setAmbientTint(.systemOrange, intensity: 0.65)
        } else {
            gpuCard.setAmbientTint(nil)
        }

        switch s.memoryPressure {
        case .critical: memCard.setAmbientTint(.systemRed, intensity: 0.80)
        case .warning: memCard.setAmbientTint(.systemOrange, intensity: 0.65)
        case .normal: memCard.setAmbientTint(nil)
        }

        if let pct = s.batteryPercent, pct <= 20, !s.isCharging {
            batteryCard.setAmbientTint(.systemRed, intensity: 0.80)
        } else {
            batteryCard.setAmbientTint(nil)
        }

        if let dh = s.diskHealth {
            switch dh.smartStatus {
            case .failing: diskCard.setAmbientTint(.systemRed, intensity: 0.80)
            case .warning: diskCard.setAmbientTint(.systemOrange, intensity: 0.65)
            case .verified:
                if let life = dh.lifeRemainingPercent, life <= 20 {
                    diskCard.setAmbientTint(.systemOrange, intensity: 0.65)
                } else {
                    diskCard.setAmbientTint(nil)
                }
            case .notSupported, .unknown:
                diskCard.setAmbientTint(nil)
            }
        } else {
            diskCard.setAmbientTint(nil)
        }

        netCard.setAmbientTint(nil)

        switch s.thermalState {
        case .critical: fanCard.setAmbientTint(.systemRed, intensity: 0.85)
        case .serious: fanCard.setAmbientTint(.systemOrange, intensity: 0.65)
        case .fair, .nominal: fanCard.setAmbientTint(nil)
        @unknown default: fanCard.setAmbientTint(nil)
        }

        // Long localized secondary values should still be available when
        // the document is extremely narrow, without enlarging the window.
        for label in [healthChipLabel, healthStatusLabel, healthFooterLabel, cpuTempLabel, cpuFooterLabel,
                      gpuTempLabel, gpuFooterLabel, memPressureLabel, memFooterLabel, batteryHealthLabel,
                      batteryFooterLabel, diskTotalLabel, diskIOLabel, netTypeLabel, netUpLabel,
                      fanPctLabel, fanFooterLabel] {
            let text = label.stringValue.isEmpty ? nil : label.stringValue
            if label.toolTip != text { label.toolTip = text }
        }
        for label in [healthScoreLabel,cpuValueLabel,gpuValueLabel,memValueLabel,batteryValueLabel,
                      diskFreeLabel,netDownLabel,fanValueLabel] {
            let text = label.stringValue.isEmpty ? nil : label.stringValue
            if label.toolTip != text { label.toolTip = text }
        }

        // Processes
        if allProcesses != s.allProcesses {
            allProcesses = s.allProcesses
            if tableMode == .processes { rebuildVisibleProcesses() }
            else { processesNeedsRebuild = true }
        }
    }

    private func rebuildVisibleProcesses(resetScroll: Bool = false) {
        processesNeedsRebuild = false
        processesResetScrollOnRebuild = false
        var list = allProcesses
        if !filterText.isEmpty {
            list = list.filter {
                $0.name.localizedCaseInsensitiveContains(filterText)
                    || "\($0.pid)".contains(filterText)
                    || $0.executablePath.localizedCaseInsensitiveContains(filterText)
            }
        }
        switch sortColumn {
        case .cpu:
            list.sort { a, b in a.cpuPercent == b.cpuPercent ? a.pid < b.pid : (sortAscending ? a.cpuPercent < b.cpuPercent : a.cpuPercent > b.cpuPercent) }
        case .memory:
            list.sort { a, b in a.memoryBytes == b.memoryBytes ? a.pid < b.pid : (sortAscending ? a.memoryBytes < b.memoryBytes : a.memoryBytes > b.memoryBytes) }
        case .name:
            list.sort {
                let cmp = $0.name.localizedStandardCompare($1.name)
                return cmp == .orderedSame ? $0.pid < $1.pid : (sortAscending ? (cmp == .orderedAscending) : (cmp == .orderedDescending))
            }
        case .pid:
            list.sort { sortAscending ? ($0.pid < $1.pid) : ($0.pid > $1.pid) }
        }
        applyProcessRows(list, resetScroll: resetScroll)
        if tableMode == .processes {
            updateTableHeaderCount()
            updateProcessPathFooter()
        }
    }

    /// Stable identities keep selection and the scroll anchor even when usage sorting changes.
    /// Updating unchanged positions only reloads the affected rows, not the entire table.
    /// Keeps a restored anchor inside the scrollable range. After the row count
    /// shrinks or the anchored row moves toward the end, an unclamped origin
    /// scrolls past the document and leaves a blank viewport.
    private func clampTableScroll(_ scroll: NSScrollView, to origin: NSPoint) {
        let clip = scroll.contentView
        let clamped = clip.constrainBoundsRect(NSRect(origin: origin, size: clip.bounds.size)).origin
        guard abs(clamped.x - clip.bounds.minX) > 0.5 || abs(clamped.y - clip.bounds.minY) > 0.5 else { return }
        clip.scroll(to: clamped)
        scroll.reflectScrolledClipView(clip)
    }

    /// User-initiated sort/filter shows the new ordering from its first row.
    private func scrollTableToTop(_ scroll: NSScrollView, table: NSTableView) {
        table.layoutSubtreeIfNeeded()
        scroll.layoutSubtreeIfNeeded()
        let clip = scroll.contentView
        clampTableScroll(scroll, to: NSPoint(x: clip.bounds.minX, y: -clip.contentInsets.top))
    }

    private func applyProcessRows(_ list: [SystemProcessUsage], resetScroll: Bool = false) {
        let previous = visibleProcesses
        guard previous != list || procTable.numberOfRows != list.count else {
            if resetScroll { scrollTableToTop(procScroll, table: procTable) }
            return
        }
        let oldIDs = previous.map(ProcessRowID.init)
        let newIDs = list.map(ProcessRowID.init)
        let anchorRow = procTable.row(at: procTable.visibleRect.origin)
        let anchorID = oldIDs.indices.contains(anchorRow) ? oldIDs[anchorRow] : nil
        let anchorOffset = oldIDs.indices.contains(anchorRow) ? procTable.visibleRect.minY - procTable.rect(ofRow: anchorRow).minY : 0
        let selection = selectedProcessID
        restoringProcessSelection = true
        defer { restoringProcessSelection = false }
        visibleProcesses = list
        if previous.count == list.count, procTable.numberOfRows == list.count {
            // Updating cells at the same positions avoids an edit-distance
            // calculation and remove/insert churn when usage ranking reshuffles.
            let wholeRows = IndexSet(list.indices.filter { i in
                oldIDs[i] != newIDs[i] || previous[i].name != list[i].name
                    || previous[i].executablePath != list[i].executablePath
            })
            if !wholeRows.isEmpty {
                procTable.reloadData(forRowIndexes: wholeRows, columnIndexes: IndexSet(integersIn: 0..<procTable.numberOfColumns))
            }
            let cpuRows = IndexSet(list.indices.filter { !wholeRows.contains($0) && previous[$0].cpuPercent != list[$0].cpuPercent })
            let memoryRows = IndexSet(list.indices.filter { !wholeRows.contains($0) && previous[$0].memoryBytes != list[$0].memoryBytes })
            for (id, rows) in [("pCPU", cpuRows), ("pMem", memoryRows)] where !rows.isEmpty {
                let column = procTable.column(withIdentifier: NSUserInterfaceItemIdentifier(id))
                if column >= 0 { procTable.reloadData(forRowIndexes: rows, columnIndexes: IndexSet(integer: column)) }
            }
        } else if procTable.numberOfRows == previous.count, Set(oldIDs).count == oldIDs.count, Set(newIDs).count == newIDs.count {
            // Diff the stable keys; no moving-row animation that could invite a click on the wrong process.
            let difference = newIDs.difference(from: oldIDs)
            let removals = IndexSet(difference.removals.compactMap { if case .remove(let offset, _, _) = $0 { return offset }; return nil })
            let insertions = IndexSet(difference.insertions.compactMap { if case .insert(let offset, _, _) = $0 { return offset }; return nil })
            procTable.beginUpdates()
            if !removals.isEmpty { procTable.removeRows(at: removals, withAnimation: []) }
            if !insertions.isEmpty { procTable.insertRows(at: insertions, withAnimation: []) }
            procTable.endUpdates()
            let oldByID = Dictionary(uniqueKeysWithValues: zip(oldIDs, previous))
            let changed = IndexSet(list.indices.filter { index in oldByID[newIDs[index]].map { $0 != list[index] } ?? false })
            if !changed.isEmpty { procTable.reloadData(forRowIndexes: changed, columnIndexes: IndexSet(integersIn: 0..<procTable.numberOfColumns)) }
        } else {
            procTable.reloadData()
        }
        if let selection, let idx = newIDs.firstIndex(of: selection) {
            if procTable.selectedRow != idx { procTable.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false) }
        } else {
            selectedProcessID = nil
            procTable.deselectAll(nil)
        }
        if resetScroll {
            scrollTableToTop(procScroll, table: procTable)
        } else {
            // Background refresh keeps the anchored row, but never past either end.
            procTable.layoutSubtreeIfNeeded()
            procScroll.layoutSubtreeIfNeeded()
            let clip = procScroll.contentView
            var y = clip.bounds.minY
            if let anchorID, let idx = newIDs.firstIndex(of: anchorID) {
                y = procTable.rect(ofRow: idx).minY + anchorOffset
            }
            clampTableScroll(procScroll, to: NSPoint(x: clip.bounds.minX, y: y))
        }
    }

    private func rebuildVisiblePorts(resetScroll: Bool = false) {
        portsNeedsRebuild = false
        portsResetScrollOnRebuild = false
        var list = allPorts
        if !filterText.isEmpty {
            list = list.filter {
                "\($0.port)".contains(filterText)
                    || $0.endpointDisplay.localizedCaseInsensitiveContains(filterText)
                    || $0.processName.localizedCaseInsensitiveContains(filterText)
                    || $0.userName.localizedCaseInsensitiveContains(filterText)
                    || "\($0.pid)".contains(filterText)
                    || $0.executablePath.localizedCaseInsensitiveContains(filterText)
            }
        }
        let ascending = portSortAscending
        func tie(_ a: ListeningPortEntry, _ b: ListeningPortEntry) -> Bool { a.id < b.id }
        switch portSortColumn {
        case .port:
            list.sort { $0.port == $1.port ? tie($0, $1) : (ascending ? $0.port < $1.port : $0.port > $1.port) }
        case .process:
            list.sort {
                let cmp = $0.processName.localizedStandardCompare($1.processName)
                return cmp == .orderedSame ? tie($0, $1) : (ascending ? cmp == .orderedAscending : cmp == .orderedDescending)
            }
        case .address:
            list.sort {
                let cmp = $0.endpointDisplay.localizedStandardCompare($1.endpointDisplay)
                return cmp == .orderedSame ? tie($0, $1) : (ascending ? cmp == .orderedAscending : cmp == .orderedDescending)
            }
        case .user:
            list.sort {
                let cmp = $0.userName.localizedStandardCompare($1.userName)
                return cmp == .orderedSame ? tie($0, $1) : (ascending ? cmp == .orderedAscending : cmp == .orderedDescending)
            }
        case .pid:
            list.sort { $0.pid == $1.pid ? tie($0, $1) : (ascending ? $0.pid < $1.pid : $0.pid > $1.pid) }
        }
        applyPortRows(list, resetScroll: resetScroll)
        if tableMode == .ports {
            updateTableHeaderCount()
            updateProcessPathFooter()
        }
    }

    private func applyPortRows(_ list: [ListeningPortEntry], resetScroll: Bool = false) {
        let previous = visiblePorts
        guard previous != list || portsTable.numberOfRows != list.count else {
            if resetScroll { scrollTableToTop(portsScroll, table: portsTable) }
            return
        }
        let oldIDs = previous.map(PortRowID.init)
        let newIDs = list.map(PortRowID.init)
        let anchorRow = portsTable.rows(in: portsScroll.contentView.bounds).location
        let anchor = oldIDs.indices.contains(anchorRow) ? oldIDs[anchorRow] : nil
        let offset = oldIDs.indices.contains(anchorRow) ? portsScroll.contentView.bounds.minY - portsTable.rect(ofRow: anchorRow).minY : 0
        let selection = selectedPortID
        restoringPortSelection = true
        defer { restoringPortSelection = false }
        visiblePorts = list
        if previous.count == list.count, portsTable.numberOfRows == list.count {
            let changed = IndexSet(list.indices.filter { previous[$0] != list[$0] })
            if !changed.isEmpty {
                portsTable.reloadData(forRowIndexes: changed, columnIndexes: IndexSet(integersIn: 0..<portsTable.numberOfColumns))
            }
        } else {
            portsTable.reloadData()
        }
        if let selection, let idx = newIDs.firstIndex(of: selection) {
            if portsTable.selectedRow != idx { portsTable.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false) }
        } else {
            selectedPortID = nil
            if portsTable.selectedRow >= 0 { portsTable.deselectAll(nil) }
        }
        if resetScroll {
            scrollTableToTop(portsScroll, table: portsTable)
        } else {
            // Background refresh keeps the anchored row, but never past either end.
            portsTable.layoutSubtreeIfNeeded()
            portsScroll.layoutSubtreeIfNeeded()
            let clip = portsScroll.contentView
            var y = clip.bounds.minY
            if let anchor, let idx = newIDs.firstIndex(of: anchor) {
                y = portsTable.rect(ofRow: idx).minY + offset
            }
            clampTableScroll(portsScroll, to: NSPoint(x: clip.bounds.minX, y: y))
        }
    }

    private func updateTableHeaderCount() {
        switch tableMode {
        case .processes:
            procHeaderLabel.stringValue = "(\(visibleProcesses.count)/\(allProcesses.count))"
        case .developerLoad:
            procHeaderLabel.stringValue = ""
        case .ports:
            if isFetchingPorts && allPorts.isEmpty {
                procHeaderLabel.stringValue = L("正在扫描监听端口…", "Scanning ports…")
            } else {
                procHeaderLabel.stringValue = L(
                    "\(visiblePorts.count)/\(allPorts.count) 个 TCP 监听",
                    "\(visiblePorts.count)/\(allPorts.count) TCP listening"
                )
            }
        }
    }

    private func updateProcessPathFooter() {
        switch tableMode {
        case .processes:
            let row = procTable.selectedRow
            if visibleProcesses.indices.contains(row) {
                procPathFooterBar.setPath(visibleProcesses[row].executablePath)
            } else {
                procPathFooterBar.setPath(nil)
            }
        case .developerLoad:
            procPathFooterBar.setPath(nil)
        case .ports:
            let row = portsTable.selectedRow
            if visiblePorts.indices.contains(row) {
                let entry = visiblePorts[row]
                procPathFooterBar.setPath(entry.executablePath.isEmpty ? entry.endpointDisplay : entry.executablePath)
            } else {
                procPathFooterBar.setPath(nil)
            }
        }
    }

    private func updateSortHeaderTitles() {
        let arrow = sortAscending ? " ↑" : " ↓"
        let specs: [(id: String, col: SortColumn, base: String)] = [
            ("pName", .name, L("进程名称", "Process Name")),
            ("pMem", .memory, L("内存", "Memory")),
            ("pCPU", .cpu, "% CPU"),
            ("pPID", .pid, "PID")
        ]
        for spec in specs {
            if let tc = procTable.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(spec.id)) {
                tc.title = (sortColumn == spec.col) ? (spec.base + arrow) : spec.base
            }
        }
    }

    private func updatePortSortHeaderTitles() {
        let arrow = portSortAscending ? " ↑" : " ↓"
        let specs: [(id: String, col: PortSortColumn, base: String)] = [
            ("ptPort", .port, L("端口", "Port")),
            ("ptProc", .process, L("进程名称", "Process Name")),
            ("ptAddr", .address, L("监听地址", "Bind Address")),
            ("ptUser", .user, L("用户", "User")),
            ("ptPID", .pid, "PID")
        ]
        for spec in specs {
            if let tc = portsTable.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(spec.id)) {
                tc.title = (portSortColumn == spec.col) ? (spec.base + arrow) : spec.base
            }
        }
    }

    private func refreshPortsNow() {
        guard telemetryToken != nil, tableMode == .ports, !isFetchingPorts else { return }
        isFetchingPorts = true
        if tableMode == .ports {
            updateTableHeaderCount()
        }
        portsFetchTask = Task { [weak self] in
            let entries = await PortManagerService.fetchListeningPorts()
            guard !Task.isCancelled, let self else { return }
            self.isFetchingPorts = false
            self.lastPortsFetchAt = Date()
            self.allPorts = entries
            if self.tableMode == .ports {
                self.rebuildVisiblePorts()
            } else {
                self.portsNeedsRebuild = true
            }
        }
    }

    private func stopPortsPolling(cancelInFlight: Bool) {
        portsRefreshTimer?.invalidate()
        portsRefreshTimer = nil
        if cancelInFlight {
            portsFetchTask?.cancel()
            portsFetchTask = nil
            isFetchingPorts = false
        }
    }

    private func startPortsAutoRefreshIfNeeded() {
        portsRefreshTimer?.invalidate()
        guard tableMode == .ports, telemetryToken != nil else {
            portsRefreshTimer = nil
            return
        }
        portsRefreshTimer = Timer.scheduledTimer(withTimeInterval: 6.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.tableMode == .ports, self.telemetryToken != nil, !self.isFetchingPorts else { return }
                self.refreshPortsNow()
            }
        }
        portsRefreshTimer?.tolerance = 1.0
    }

    // MARK: - Actions & Context Menu

    private func switchTableMode(_ mode: TableMode, animated: Bool) {
        let changed = (mode != tableMode)
        tableMode = mode
        if modeTabBar.selectedIndex != mode.rawValue {
            modeTabBar.select(index: mode.rawValue, animated: animated)
        }

        let isProcesses = (mode == .processes)
        procScroll.isHidden = !isProcesses
        portsScroll.isHidden = mode != .ports
        activityBtn.isHidden = !isProcesses
        portsRefreshBtn.isHidden = mode != .ports
        developerLoadView.isHidden = mode != .developerLoad
        procPathFooterBar.isHidden = mode == .developerLoad
        if mode == .developerLoad {
            developerLoadView.setSummary(latestSnapshot.map { DeveloperLoadSummary(snapshot: $0) })
            developerLoadView.applySearchFilter(filterText)
            developerLoadView.syncAppearanceAndLanguage()
        } else {
            developerLoadView.setSummary(nil)
        }

        if isProcesses {
            stopPortsPolling(cancelInFlight: true)
            if processesNeedsRebuild {
                rebuildVisibleProcesses(resetScroll: processesResetScrollOnRebuild)
            }
        } else if mode == .ports {
            if portsNeedsRebuild {
                rebuildVisiblePorts(resetScroll: portsResetScrollOnRebuild)
            }
            if telemetryToken != nil {
                let isStale = allPorts.isEmpty || (lastPortsFetchAt.map { Date().timeIntervalSince($0) >= 3.0 } ?? true)
                if isStale && !isFetchingPorts {
                    refreshPortsNow()
                }
                startPortsAutoRefreshIfNeeded()
            }
        } else {
            stopPortsPolling(cancelInFlight: true)
        }

        updateTableHeaderCount()
        updateProcessPathFooter()
        _ = changed
    }

    @objc private func refreshPortsClicked() {
        refreshPortsNow()
    }

    @objc private func openActivityMonitorClicked() {
        SystemMonitorService.openActivityMonitor()
    }

    @objc private func diskCardClicked() {
        if let existing = diskHealthPopover, existing.isShown {
            existing.performClose(nil)
            return
        }
        let controller = diskHealthController ?? DiskHealthDetailPopoverController()
        diskHealthController = controller
        let popover = diskHealthPopover ?? {
            let p = NSPopover()
            p.behavior = .transient
            p.animates = true
            p.contentViewController = controller
            return p
        }()
        diskHealthPopover = popover
        popover.contentViewController = controller
        popover.show(relativeTo: diskCard.bounds, of: diskCard, preferredEdge: .minY)
        if let snap = latestSnapshot {
            controller.update(snapshot: snap)
        }
        SystemMonitorService.shared.refreshDiskHealthNow()
    }

    @objc private func fanCardClicked() {
        if let existing = fanControlPopover, existing.isShown {
            existing.performClose(nil)
            return
        }
        let controller = fanControlController ?? FanControlPopoverController()
        fanControlController = controller
        let popover = fanControlPopover ?? {
            let p = NSPopover()
            p.behavior = .transient
            p.animates = true
            p.contentViewController = controller
            return p
        }()
        fanControlPopover = popover
        popover.contentViewController = controller
        controller.onPreferredSizeChanged = { [weak popover] size in
            guard let popover else { return }
            if abs(popover.contentSize.height - size.height) > 1 || abs(popover.contentSize.width - size.width) > 1 {
                popover.contentSize = size
            }
        }
        SystemMonitorService.shared.refreshFanHelperStatus()
        _ = controller.view
        if let snap = SystemMonitorService.shared.latest ?? latestSnapshot {
            controller.update(snapshot: snap)
        }
        if controller.preferredContentSize.height > 80 {
            popover.contentSize = controller.preferredContentSize
        }
        popover.show(relativeTo: fanCard.bounds, of: fanCard, preferredEdge: .minY)
    }

    @objc private func batteryCardClicked() {
        if let existing = batteryGuardPopover, existing.isShown {
            existing.performClose(nil)
            return
        }
        let controller = batteryGuardController ?? BatteryGuardPopoverController()
        batteryGuardController = controller
        let popover = batteryGuardPopover ?? {
            let p = NSPopover()
            p.behavior = .transient
            p.animates = true
            p.contentViewController = controller
            return p
        }()
        batteryGuardPopover = popover
        popover.contentViewController = controller
        BatteryGuardService.shared.refreshNow()
        _ = controller.view
        controller.syncUI()
        popover.show(relativeTo: batteryCard.bounds, of: batteryCard, preferredEdge: .minY)
    }

    private func buildProcessContextMenu(for proc: SystemProcessUsage) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let reveal = NSMenuItem(title: L("在新标签页中定位", "Reveal in New Tab"), action: #selector(contextReveal(_:)), keyEquivalent: "")
        reveal.target = self
        reveal.representedObject = proc
        menu.addItem(reveal)

        let copyPID = NSMenuItem(title: L("复制 PID (\(proc.pid))", "Copy PID (\(proc.pid))"), action: #selector(contextCopyPID(_:)), keyEquivalent: "")
        copyPID.target = self
        copyPID.representedObject = proc
        menu.addItem(copyPID)

        let copyPath = NSMenuItem(title: L("复制路径", "Copy Path"), action: #selector(contextCopyPath(_:)), keyEquivalent: "")
        copyPath.target = self
        copyPath.representedObject = proc
        menu.addItem(copyPath)

        menu.addItem(.separator())
        if proc.isSystemCritical {
            let locked = NSMenuItem(title: L("系统核心进程（已保护）", "System Critical Process (Protected)"), action: nil, keyEquivalent: "")
            locked.isEnabled = false
            menu.addItem(locked)
        } else {
            let quit = NSMenuItem(title: L("退出进程", "Quit Process"), action: #selector(contextQuit(_:)), keyEquivalent: "")
            quit.target = self
            quit.representedObject = proc
            menu.addItem(quit)

            let force = NSMenuItem(title: L("强制结束…", "Force Quit…"), action: #selector(contextForceQuit(_:)), keyEquivalent: "")
            force.target = self
            force.representedObject = proc
            menu.addItem(force)
        }
        return menu
    }

    @objc private func contextReveal(_ sender: NSMenuItem) {
        guard let proc = sender.representedObject as? SystemProcessUsage else { return }
        let url = proc.revealURL.standardizedFileURL
        onOpenInNewTab?(url.deletingLastPathComponent(), [url])
    }

    @objc private func contextCopyPID(_ sender: NSMenuItem) {
        guard let proc = sender.representedObject as? SystemProcessUsage else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString("\(proc.pid)", forType: .string)
    }

    @objc private func contextCopyPath(_ sender: NSMenuItem) {
        guard let proc = sender.representedObject as? SystemProcessUsage else { return }
        FileOperations.copyPathsToPasteboard([proc.revealURL], namesOnly: false)
    }

    @objc private func contextQuit(_ sender: NSMenuItem) {
        guard let proc = sender.representedObject as? SystemProcessUsage else { return }
        SystemMonitorService.terminateProcess(proc, force: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            SystemMonitorService.shared.refreshProcessesNow()
        }
    }

    @objc private func contextForceQuit(_ sender: NSMenuItem) {
        guard let proc = sender.representedObject as? SystemProcessUsage else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("确定强制结束进程“\(proc.name)”？", "Force Quit “\(proc.name)”?")
        alert.informativeText = L("PID \(proc.pid) 将立即终止，未保存的数据可能会丢失。", "PID \(proc.pid) will terminate immediately.")
        alert.addButton(withTitle: L("强制结束", "Force Quit"))
        alert.addButton(withTitle: L("取消", "Cancel"))
        if alert.runModal() == .alertFirstButtonReturn {
            SystemMonitorService.terminateProcess(proc, force: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                SystemMonitorService.shared.refreshProcessesNow()
            }
        }
    }

    private func buildPortContextMenu(for entry: ListeningPortEntry) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let copyEndpoint = NSMenuItem(title: L("复制地址 (\(entry.endpointDisplay))", "Copy Address (\(entry.endpointDisplay))"), action: #selector(contextCopyPortEndpoint(_:)), keyEquivalent: "")
        copyEndpoint.target = self
        copyEndpoint.representedObject = entry
        menu.addItem(copyEndpoint)

        let copyPort = NSMenuItem(title: L("复制端口号 (\(entry.port))", "Copy Port (\(entry.port))"), action: #selector(contextCopyPortNumber(_:)), keyEquivalent: "")
        copyPort.target = self
        copyPort.representedObject = entry
        menu.addItem(copyPort)

        let reveal = NSMenuItem(title: L("在新标签页中定位程序", "Reveal Executable in New Tab"), action: #selector(contextRevealPort(_:)), keyEquivalent: "")
        reveal.target = self
        reveal.representedObject = entry
        menu.addItem(reveal)

        let copyPID = NSMenuItem(title: L("复制 PID (\(entry.pid))", "Copy PID (\(entry.pid))"), action: #selector(contextCopyPortPID(_:)), keyEquivalent: "")
        copyPID.target = self
        copyPID.representedObject = entry
        menu.addItem(copyPID)

        if !entry.executablePath.isEmpty {
            let copyPath = NSMenuItem(title: L("复制可执行文件路径", "Copy Executable Path"), action: #selector(contextCopyPortPath(_:)), keyEquivalent: "")
            copyPath.target = self
            copyPath.representedObject = entry
            menu.addItem(copyPath)
        }

        menu.addItem(.separator())
        if entry.isSystemCritical {
            let locked = NSMenuItem(title: L("系统核心进程（已保护）", "System Critical Process (Protected)"), action: nil, keyEquivalent: "")
            locked.isEnabled = false
            menu.addItem(locked)
        } else {
            let quit = NSMenuItem(title: L("退出占用进程 (释放 :\(entry.port))", "Quit Process (Free :\(entry.port))"), action: #selector(contextQuitPort(_:)), keyEquivalent: "")
            quit.target = self
            quit.representedObject = entry
            menu.addItem(quit)

            let force = NSMenuItem(title: L("强制结束…", "Force Quit…"), action: #selector(contextForceQuitPort(_:)), keyEquivalent: "")
            force.target = self
            force.representedObject = entry
            menu.addItem(force)
        }
        return menu
    }

    @objc private func contextCopyPortEndpoint(_ sender: NSMenuItem) {
        guard let entry = sender.representedObject as? ListeningPortEntry else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(entry.endpointDisplay, forType: .string)
    }

    @objc private func contextCopyPortNumber(_ sender: NSMenuItem) {
        guard let entry = sender.representedObject as? ListeningPortEntry else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString("\(entry.port)", forType: .string)
    }

    @objc private func contextRevealPort(_ sender: NSMenuItem) {
        guard let entry = sender.representedObject as? ListeningPortEntry else { return }
        let url = entry.revealURL.standardizedFileURL
        onOpenInNewTab?(url.deletingLastPathComponent(), [url])
    }

    @objc private func contextCopyPortPID(_ sender: NSMenuItem) {
        guard let entry = sender.representedObject as? ListeningPortEntry else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString("\(entry.pid)", forType: .string)
    }

    @objc private func contextCopyPortPath(_ sender: NSMenuItem) {
        guard let entry = sender.representedObject as? ListeningPortEntry else { return }
        let targetURL = entry.executablePath.isEmpty ? entry.revealURL : URL(fileURLWithPath: entry.executablePath)
        FileOperations.copyPathsToPasteboard([targetURL], namesOnly: false)
    }

    @objc private func contextQuitPort(_ sender: NSMenuItem) {
        guard let entry = sender.representedObject as? ListeningPortEntry else { return }
        PortManagerService.terminateProcess(entry, force: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            self?.refreshPortsNow()
        }
    }

    @objc private func contextForceQuitPort(_ sender: NSMenuItem) {
        guard let entry = sender.representedObject as? ListeningPortEntry else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("确定强制结束占用端口 :\(entry.port) 的进程“\(entry.processName)”？", "Force Quit “\(entry.processName)” on :\(entry.port)?")
        alert.informativeText = L("PID \(entry.pid) 将立即终止，监听端口 :\(entry.port) 会随之释放。", "PID \(entry.pid) will terminate immediately and release port :\(entry.port).")
        alert.addButton(withTitle: L("强制结束", "Force Quit"))
        alert.addButton(withTitle: L("取消", "Cancel"))
        if alert.runModal() == .alertFirstButtonReturn {
            PortManagerService.terminateProcess(entry, force: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.refreshPortsNow()
            }
        }
    }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        if tableView === portsTable {
            return visiblePorts.count
        }
        return visibleProcesses.count
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if let tv = notification.object as? NSTableView, tv === portsTable {
            let row = portsTable.selectedRow
            if !restoringPortSelection {
                selectedPortID = visiblePorts.indices.contains(row) ? PortRowID(visiblePorts[row]) : nil
            }
        } else {
            let row = procTable.selectedRow
            if !restoringProcessSelection { selectedProcessID = visibleProcesses.indices.contains(row) ? ProcessRowID(visibleProcesses[row]) : nil }
        }
        updateProcessPathFooter()
    }

    func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) {
        if tableView === portsTable {
            let clicked: PortSortColumn
            switch tableColumn.identifier.rawValue {
            case "ptPort": clicked = .port
            case "ptProc": clicked = .process
            case "ptAddr": clicked = .address
            case "ptUser": clicked = .user
            case "ptPID": clicked = .pid
            default: return
            }
            if portSortColumn == clicked {
                portSortAscending.toggle()
            } else {
                portSortColumn = clicked
                portSortAscending = true
            }
            updatePortSortHeaderTitles()
            rebuildVisiblePorts(resetScroll: true)
            return
        }

        let clicked: SortColumn
        switch tableColumn.identifier.rawValue {
        case "pName": clicked = .name
        case "pMem": clicked = .memory
        case "pCPU": clicked = .cpu
        case "pPID": clicked = .pid
        default: return
        }
        if sortColumn == clicked {
            sortAscending.toggle()
        } else {
            sortColumn = clicked
            sortAscending = (clicked == .name)
        }
        AppStorage.processSortColumnRaw = sortColumn.rawValue
        AppStorage.processSortAscending = sortAscending
        updateSortHeaderTitles()
        rebuildVisibleProcesses(resetScroll: true)
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier else { return nil }

        if tableView === portsTable {
            guard visiblePorts.indices.contains(row) else { return nil }
            let entry = visiblePorts[row]
            switch id.rawValue {
            case "ptPort":
                let tf = (tableView.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
                tf.identifier = id
                tf.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
                tf.alignment = .left
                tf.textColor = entry.port < 1024 ? .systemOrange : .controlAccentColor
                tf.stringValue = ":\(entry.port)"
                tf.toolTip = tf.stringValue
                return tf

            case "ptProc":
                let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                    let v = NSTableCellView()
                    v.identifier = id
                    let iv = NSImageView()
                    iv.translatesAutoresizingMaskIntoConstraints = false
                    let tf = NSTextField(labelWithString: "")
                    tf.font = .systemFont(ofSize: 12, weight: .medium)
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
                cell.imageView?.image = cachedProcessIcon(for: entry.revealURL.path)
                cell.textField?.stringValue = entry.processName
                cell.toolTip = [entry.processName,entry.executablePath].filter{!$0.isEmpty}.joined(separator:"\n")
                return cell

            case "ptAddr":
                let tf = (tableView.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
                tf.identifier = id
                tf.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular)
                tf.lineBreakMode = .byTruncatingTail
                tf.textColor = .secondaryLabelColor
                tf.stringValue = "\(entry.protocolName)  \(entry.endpointDisplay)"
                tf.toolTip = tf.stringValue
                return tf

            case "ptUser":
                let tf = (tableView.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
                tf.identifier = id
                tf.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
                tf.lineBreakMode = .byTruncatingTail
                tf.textColor = .secondaryLabelColor
                tf.stringValue = entry.userName
                tf.toolTip = tf.stringValue
                return tf

            case "ptPID":
                let tf = (tableView.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
                tf.identifier = id
                tf.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular)
                tf.alignment = .right
                tf.textColor = .secondaryLabelColor
                tf.stringValue = "\(entry.pid)"
                tf.toolTip = tf.stringValue
                return tf

            default:
                return nil
            }
        }

        guard visibleProcesses.indices.contains(row) else { return nil }
        let p = visibleProcesses[row]

        switch id.rawValue {
        case "pName":
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                let v = NSTableCellView()
                v.identifier = id
                let iv = NSImageView()
                iv.translatesAutoresizingMaskIntoConstraints = false
                let tf = NSTextField(labelWithString: "")
                tf.font = .systemFont(ofSize: 12, weight: .medium)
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
            let iconKey = ProcessIconKey(row: ProcessRowID(p), path: p.executablePath)
            let iconPath: String
            if let cached = processIconPaths[iconKey] {
                iconPath = cached
            } else {
                // Keep the cache bounded across rapidly short-lived processes.
                if processIconPaths.count >= 1024 { processIconPaths.removeAll(keepingCapacity: true) }
                iconPath = p.revealURL.path
                processIconPaths[iconKey] = iconPath
            }
            cell.imageView?.image = cachedProcessIcon(for: iconPath)
            cell.textField?.stringValue = p.name
            cell.toolTip = [p.name,p.executablePath].filter{!$0.isEmpty}.joined(separator:"\n")
            return cell

        case "pMem":
            let tf = (tableView.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
            tf.identifier = id
            tf.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
            tf.alignment = .right
            tf.textColor = .labelColor
            tf.stringValue = SystemTelemetrySnapshot.formatMemoryBytes(p.memoryBytes)
            tf.toolTip = tf.stringValue
            return tf

        case "pCPU":
            let tf = (tableView.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
            tf.identifier = id
            tf.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
            tf.alignment = .right
            tf.stringValue = String(format: "%.1f%%", p.cpuPercent)
            tf.textColor = p.cpuPercent >= 80 ? LiquidGlassTokens.semanticText(.destructive) : (p.cpuPercent >= 35 ? LiquidGlassTokens.semanticText(.warning) : LiquidGlassTokens.readableSecondaryText)
            tf.toolTip = tf.stringValue
            return tf

        case "pPID":
            let tf = (tableView.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
            tf.identifier = id
            tf.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular)
            tf.alignment = .right
            tf.textColor = .secondaryLabelColor
            tf.stringValue = "\(p.pid)"
            tf.toolTip = tf.stringValue
            return tf

        default:
            return nil
        }
    }
}

// MARK: - Disk S.M.A.R.T. Health Detail Popover

@MainActor
private final class DiskHealthDetailPopoverController: NSViewController {
    private let iconView = NSImageView()
    private let modelLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let statusBadge = NSTextField(labelWithString: "")
    private let lifeBar = VolumeCapacityBar()
    private let lifeSummaryLabel = NSTextField(labelWithString: "")
    private let metricsStack = NSStackView()
    private let refreshButton = SpacePillButton(title: L("刷新", "Refresh"), symbol: "arrow.clockwise", tone: .subtle)
    private let diskUtilityButton = SpacePillButton(title: L("磁盘工具", "Disk Utility"), symbol: "internaldrive", tone: .subtle)

    private var metricTitleLabels: [String: NSTextField] = [:]
    private var metricValueLabels: [String: NSTextField] = [:]
    private var metricRowViews: [String: NSView] = [:]

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 348, height: 300))
        self.view = root
        setupUI()
    }

    private func setupUI() {
        let cfg = NSImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
        iconView.image = NSImage(systemSymbolName: "internaldrive.fill", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        iconView.contentTintColor = .controlAccentColor
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 26).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 26).isActive = true

        modelLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .semibold)
        modelLabel.textColor = .labelColor
        modelLabel.lineBreakMode = .byTruncatingMiddle

        subtitleLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.lineBreakMode = .byTruncatingTail

        let titleCol = NSStackView(views: [modelLabel, subtitleLabel])
        titleCol.orientation = .vertical
        titleCol.alignment = .leading
        titleCol.spacing = 2

        statusBadge.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
        statusBadge.alignment = .right
        statusBadge.setContentHuggingPriority(.required, for: .horizontal)

        let headerSpacer = NSView()
        headerSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let headerRow = NSStackView(views: [iconView, titleCol, headerSpacer, statusBadge])
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 8

        let topSep = SoftSeparatorView(axis: .horizontal)

        lifeSummaryLabel.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        lifeSummaryLabel.textColor = .labelColor
        lifeBar.translatesAutoresizingMaskIntoConstraints = false
        lifeBar.heightAnchor.constraint(equalToConstant: 6).isActive = true

        let lifeStack = NSStackView(views: [lifeSummaryLabel, lifeBar])
        lifeStack.orientation = .vertical
        lifeStack.alignment = .leading
        lifeStack.spacing = 5
        lifeBar.widthAnchor.constraint(equalTo: lifeStack.widthAnchor).isActive = true

        metricsStack.orientation = .vertical
        metricsStack.alignment = .leading
        metricsStack.spacing = 6

        let rows: [(key: String, title: String)] = [
            ("temp", L("硬盘温度", "Temperature")),
            ("spare", L("可用备用空间", "Available Spare")),
            ("written", L("累计写入 (TBW)", "Data Written")),
            ("read", L("累计读取", "Data Read")),
            ("hours", L("通电时长", "Power-On Hours")),
            ("cycles", L("通电次数", "Power Cycles")),
            ("errors", L("读写错误 / 重试", "Errors / Retries")),
            ("trim", L("TRIM 支持", "TRIM Support")),
            ("source", L("数据来源", "Source"))
        ]
        for row in rows {
            let kLbl = NSTextField(labelWithString: row.title)
            kLbl.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
            kLbl.textColor = .secondaryLabelColor
            metricTitleLabels[row.key] = kLbl

            let vLbl = NSTextField(labelWithString: "—")
            vLbl.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
            vLbl.textColor = .labelColor
            vLbl.alignment = .right
            vLbl.lineBreakMode = .byTruncatingTail
            metricValueLabels[row.key] = vLbl

            let sp = NSView()
            sp.setContentHuggingPriority(.defaultLow, for: .horizontal)
            let line = NSStackView(views: [kLbl, sp, vLbl])
            line.orientation = .horizontal
            line.alignment = .centerY
            metricRowViews[row.key] = line
            metricsStack.addArrangedSubview(line)
            line.widthAnchor.constraint(equalTo: metricsStack.widthAnchor).isActive = true
        }

        let bottomSep = SoftSeparatorView(axis: .horizontal)

        refreshButton.target = self
        refreshButton.action = #selector(refreshClicked)

        diskUtilityButton.target = self
        diskUtilityButton.action = #selector(openDiskUtilityClicked)

        let footSpacer = NSView()
        footSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let footerRow = NSStackView(views: [refreshButton, footSpacer, diskUtilityButton])
        footerRow.orientation = .horizontal
        footerRow.alignment = .centerY
        footerRow.spacing = 8

        let mainStack = NSStackView(views: [headerRow, topSep, lifeStack, metricsStack, bottomSep, footerRow])
        mainStack.orientation = .vertical
        mainStack.alignment = .leading
        mainStack.spacing = 10
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(mainStack)

        NSLayoutConstraint.activate([
            mainStack.topAnchor.constraint(equalTo: view.topAnchor, constant: 14),
            mainStack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -14),
            mainStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            mainStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16)
        ])
        for v in mainStack.arrangedSubviews {
            v.widthAnchor.constraint(equalTo: mainStack.widthAnchor).isActive = true
        }
    }

    func update(snapshot: SystemTelemetrySnapshot) {
        _ = view
        if let dh = snapshot.diskHealth {
            modelLabel.stringValue = dh.modelName
            var subParts: [String] = []
            if dh.isSolidState { subParts.append("SSD") }
            if let proto = dh.protocolName, !proto.isEmpty { subParts.append(proto) }
            if let fw = dh.firmwareRevision, !fw.isEmpty { subParts.append(L("固件 \(fw)", "FW \(fw)")) }
            subtitleLabel.stringValue = subParts.isEmpty ? FileItem.formattedSize(snapshot.diskTotalBytes) : subParts.joined(separator: " · ")

            statusBadge.stringValue = dh.smartStatus.title
            switch dh.smartStatus {
            case .verified: statusBadge.textColor = .systemGreen
            case .warning: statusBadge.textColor = .systemOrange
            case .failing: statusBadge.textColor = .systemRed
            case .notSupported, .unknown: statusBadge.textColor = .secondaryLabelColor
            }

            if let life = dh.lifeRemainingPercent, let used = dh.percentageUsed {
                lifeSummaryLabel.stringValue = L("预估剩余寿命 \(life)%（已损耗 \(used)%）", "Estimated Life \(life)% (\(used)% used)")
                lifeBar.semanticMode = .remainingHealth
                lifeBar.fraction = Double(life) / 100.0
            } else {
                let pct = Int(round(snapshot.diskUsedFraction * 100))
                lifeSummaryLabel.stringValue = L(
                    "S.M.A.R.T.：\(dh.smartStatus.title) · 空间已用 \(pct)%",
                    "S.M.A.R.T.: \(dh.smartStatus.title) · \(pct)% used"
                )
                lifeBar.semanticMode = .usage
                lifeBar.fraction = snapshot.diskUsedFraction
            }

            metricValueLabels["temp"]?.stringValue = dh.temperatureCelsius.map { String(format: "%.0f°C", $0) } ?? "—"

            if dh.hasDetailedSMART {
                metricRowViews["spare"]?.isHidden = false
                metricRowViews["hours"]?.isHidden = false
                metricRowViews["cycles"]?.isHidden = false
                metricTitleLabels["written"]?.stringValue = L("累计写入 (TBW)", "Data Written (TBW)")
                metricTitleLabels["read"]?.stringValue = L("累计读取", "Data Read")
                metricTitleLabels["errors"]?.stringValue = L("异常断电 / 介质错误", "Unsafe Shutdowns / Errors")

                if let spare = dh.availableSparePercent {
                    if let thresh = dh.availableSpareThreshold, thresh > 0 {
                        metricValueLabels["spare"]?.stringValue = L("\(spare)%（阈值 \(thresh)%）", "\(spare)% (thresh \(thresh)%)")
                    } else {
                        metricValueLabels["spare"]?.stringValue = "\(spare)%"
                    }
                } else {
                    metricValueLabels["spare"]?.stringValue = "—"
                }
                metricValueLabels["written"]?.stringValue = dh.totalBytesWritten.map { DiskHealthSnapshot.formatDataVolume($0) } ?? "—"
                metricValueLabels["read"]?.stringValue = dh.totalBytesRead.map { DiskHealthSnapshot.formatDataVolume($0) } ?? "—"
                metricValueLabels["hours"]?.stringValue = dh.powerOnHours.map { DiskHealthSnapshot.formatHours($0) } ?? "—"
                metricValueLabels["cycles"]?.stringValue = dh.powerCycles.map { L("\($0) 次", "\($0)") } ?? "—"
                if let unsafe = dh.unsafeShutdowns, let errs = dh.mediaErrors {
                    metricValueLabels["errors"]?.stringValue = L("\(unsafe) 次 / \(errs)", "\(unsafe) / \(errs)")
                    metricValueLabels["errors"]?.textColor = errs > 0 ? .systemRed : .labelColor
                } else {
                    metricValueLabels["errors"]?.stringValue = "—"
                    metricValueLabels["errors"]?.textColor = .labelColor
                }
            } else {
                metricRowViews["spare"]?.isHidden = true
                metricRowViews["hours"]?.isHidden = true
                metricRowViews["cycles"]?.isHidden = true
                metricTitleLabels["written"]?.stringValue = L("本次开机写入", "Session Written")
                metricTitleLabels["read"]?.stringValue = L("本次开机读取", "Session Read")
                metricTitleLabels["errors"]?.stringValue = L("I/O 错误 / 重试", "I/O Errors / Retries")

                metricValueLabels["written"]?.stringValue = dh.sessionBytesWritten.map { DiskHealthSnapshot.formatDataVolume($0) } ?? "—"
                metricValueLabels["read"]?.stringValue = dh.sessionBytesRead.map { DiskHealthSnapshot.formatDataVolume($0) } ?? "—"
                if let rErr = dh.ioReadErrors, let wErr = dh.ioWriteErrors, let ret = dh.ioRetries {
                    let totalErr = rErr + wErr
                    metricValueLabels["errors"]?.stringValue = L("\(totalErr) 次 / \(ret) 次", "\(totalErr) / \(ret)")
                    metricValueLabels["errors"]?.textColor = totalErr > 0 ? .systemRed : .systemGreen
                } else {
                    metricValueLabels["errors"]?.stringValue = "—"
                    metricValueLabels["errors"]?.textColor = .labelColor
                }
            }

            if let trim = dh.trimSupported {
                metricRowViews["trim"]?.isHidden = false
                metricValueLabels["trim"]?.stringValue = trim ? L("已开启", "Enabled") : L("未开启", "Disabled")
            } else {
                metricRowViews["trim"]?.isHidden = true
            }
            metricValueLabels["source"]?.stringValue = dh.dataSource
        } else {
            modelLabel.stringValue = L("内置磁盘", "Internal Disk")
            subtitleLabel.stringValue = FileItem.formattedSize(snapshot.diskTotalBytes)
            statusBadge.stringValue = L("正在读取…", "Reading…")
            statusBadge.textColor = .secondaryLabelColor
            lifeSummaryLabel.stringValue = L("正在采集硬盘 S.M.A.R.T. 健康数据…", "Reading disk S.M.A.R.T. telemetry…")
            lifeBar.fraction = 0
            for lbl in metricValueLabels.values {
                lbl.stringValue = "—"
            }
        }
    }

    @objc private func refreshClicked() {
        SystemMonitorService.shared.refreshDiskHealthNow()
    }

    @objc private func openDiskUtilityClicked() {
        SystemMonitorService.openDiskUtility()
    }
}

// MARK: - Fan & Smart Temperature-Based Cooling Popover

@MainActor
final class FanControlPopoverController: NSViewController {
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: L("风扇与智能控温", "Fan & Smart Cooling"))
    private let tempBadgeLabel = NSTextField(labelWithString: "")
    private let modeSwitch = NSSegmentedControl()
    private let modeDescLabel = NSTextField(wrappingLabelWithString: "")
    private let fansStack = NSStackView()
    private let mainStack = NSStackView()
    private let authRow = NSStackView()
    private let authHintLabel = NSTextField(wrappingLabelWithString: "")
    private let authButton = SpacePillButton(title: L("授权控速", "Authorize"), symbol: "lock.open.fill", tone: .accent)
    private let footerRow = NSStackView()
    private let footerNoteLabel = NSTextField(wrappingLabelWithString: "")
    private let uninstallHelperButton = NSButton(title: L("卸载助手", "Uninstall"), target: nil, action: nil)

    var onPreferredSizeChanged: ((NSSize) -> Void)?
    private var fanViews: [(title: NSTextField, rpm: NSTextField, bar: VolumeCapacityBar, meta: NSTextField)] = []
    private var authRowWidthConstraint: NSLayoutConstraint?
    private var lastFittedHeight: CGFloat = 0

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 344, height: 180))
        root.translatesAutoresizingMaskIntoConstraints = false
        self.view = root
        setupUI()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        lastFittedHeight = 0
        updatePreferredHeight()
    }

    private func setupUI() {
        let cfg = NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        iconView.image = NSImage(systemSymbolName: "fanblades.fill", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        iconView.contentTintColor = .controlAccentColor
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 22).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 22).isActive = true

        titleLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .semibold)
        titleLabel.textColor = .labelColor

        tempBadgeLabel.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
        tempBadgeLabel.textColor = .secondaryLabelColor
        tempBadgeLabel.alignment = .right
        tempBadgeLabel.setContentHuggingPriority(.required, for: .horizontal)

        let sp = NSView()
        sp.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let header = NSStackView(views: [iconView, titleLabel, sp, tempBadgeLabel])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 8

        modeSwitch.segmentStyle = .texturedRounded
        modeSwitch.segmentCount = 3
        modeSwitch.setLabel(FanControlMode.auto.title, forSegment: 0)
        modeSwitch.setLabel(FanControlMode.smartCool.title, forSegment: 1)
        modeSwitch.setLabel(FanControlMode.maxCool.title, forSegment: 2)
        modeSwitch.selectedSegment = 0
        modeSwitch.target = self
        modeSwitch.action = #selector(modeChanged)
        modeSwitch.setAccessibilityLabel(L("散热模式切换", "Cooling mode selector"))

        modeDescLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        modeDescLabel.textColor = .secondaryLabelColor
        modeDescLabel.preferredMaxLayoutWidth = 312

        let sep = SoftSeparatorView(axis: .horizontal)

        fansStack.orientation = .vertical
        fansStack.alignment = .leading
        fansStack.spacing = 8

        authHintLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        authHintLabel.textColor = .systemOrange
        authHintLabel.preferredMaxLayoutWidth = 212
        authHintLabel.stringValue = L("首次控速需一次性管理员授权安装轻量助手（后续重启与更新免弹窗，退出自动恢复系统温控）", "One-time admin authorization installs a lightweight helper (no prompts on future restarts/updates; restores Auto on quit)")
        authButton.target = self
        authButton.action = #selector(authorizeClicked)
        authButton.setContentHuggingPriority(.required, for: .horizontal)
        authButton.setAccessibilityLabel(L("授权并安装风扇控速助手", "Authorize and install fan control helper"))
        authButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        authRow.orientation = .horizontal
        authRow.alignment = .centerY
        authRow.spacing = 8
        authRow.addArrangedSubview(authHintLabel)
        authRow.addArrangedSubview(authButton)

        footerNoteLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        footerNoteLabel.textColor = .secondaryLabelColor
        footerNoteLabel.preferredMaxLayoutWidth = 240
        footerNoteLabel.stringValue = L("零配置温控：退出 Finder X 时自动交还 macOS 原生温控。", "Zero-config: macOS Auto control is restored automatically on quit.")

        uninstallHelperButton.bezelStyle = .inline
        uninstallHelperButton.controlSize = .mini
        uninstallHelperButton.font = .systemFont(ofSize: 10)
        uninstallHelperButton.contentTintColor = .secondaryLabelColor
        uninstallHelperButton.setContentHuggingPriority(.required, for: .horizontal)
        uninstallHelperButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        uninstallHelperButton.target = self
        uninstallHelperButton.action = #selector(uninstallHelperClicked)
        uninstallHelperButton.isHidden = true

        footerRow.orientation = .horizontal
        footerRow.alignment = .centerY
        footerRow.spacing = 8
        footerRow.addArrangedSubview(footerNoteLabel)
        footerRow.addArrangedSubview(uninstallHelperButton)

        mainStack.orientation = .vertical
        mainStack.alignment = .leading
        mainStack.spacing = 10
        mainStack.detachesHiddenViews = true
        mainStack.setHuggingPriority(.required, for: .vertical)
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        for v in [header, modeSwitch, modeDescLabel, sep, fansStack, footerRow] {
            mainStack.addArrangedSubview(v)
        }
        view.addSubview(mainStack)

        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalToConstant: 344),
            mainStack.topAnchor.constraint(equalTo: view.topAnchor, constant: 14),
            mainStack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -14),
            mainStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            mainStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16)
        ])
        for v in mainStack.arrangedSubviews {
            v.widthAnchor.constraint(equalTo: mainStack.widthAnchor).isActive = true
        }
    }

    #if DEBUG
    var layoutFixtureTemperature: NSTextField { tempBadgeLabel }
    var layoutFixtureMode: NSSegmentedControl { modeSwitch }
    var layoutFixtureDescription: NSTextField { modeDescLabel }
    var layoutFixtureAuthorization: NSTextField { authHintLabel }
    var layoutFixtureAuthVisible: Bool { mainStack.arrangedSubviews.contains(authRow) }
    var layoutFixtureFooter: NSTextField { footerNoteLabel }
    #endif

    func update(snapshot s: SystemTelemetrySnapshot) {
        _ = view
        let diskTempForPeak: Double? = (s.diskHealth?.temperatureCelsius ?? 0) >= 72 ? s.diskHealth?.temperatureCelsius : nil
        let peakTemp = [s.cpuTempCelsius, s.gpuTempCelsius, diskTempForPeak].compactMap { $0 }.max()
        if let t = peakTemp {
            tempBadgeLabel.stringValue = L(String(format: "当前 %.0f°C", t), String(format: "Now %.0f°C", t))
            tempBadgeLabel.textColor = t >= 80 ? .systemRed : (t >= 65 ? .systemOrange : .secondaryLabelColor)
        } else {
            tempBadgeLabel.stringValue = ""
        }

        modeSwitch.selectedSegment = s.fanControlMode.rawValue
        modeSwitch.isEnabled = s.fanCount > 0

        if s.fanCount == 0 {
            modeDescLabel.stringValue = L("当前设备为被动散热（无内置风扇），无需手动调速。", "This Mac is fanless (passive cooling).")
        } else {
            switch s.fanControlMode {
            case .auto:
                modeDescLabel.stringValue = L("系统自动：完全交由 macOS 原生温控策略调度。", "Auto: Managed natively by macOS thermal daemon.")
            case .smartCool:
                let hasIdleFloor = s.fans.contains { $0.minRPM > 0 }
                let idlePhrase = hasIdleFloor
                    ? L("保持最低怠速静音", "quiet min-RPM idle")
                    : L("保持零转静音", "0 RPM silent")
                let livePrefix: String
                if let t = peakTemp {
                    let tStr = String(format: "%.0f°C", t)
                    if let targetPct = s.fanTargetPercent, targetPct > 0 {
                        livePrefix = L("当前 \(tStr)（控温中，目标转速 \(targetPct)%）", "Now \(tStr) (cooling, target \(targetPct)%)")
                    } else {
                        livePrefix = L("当前 \(tStr)（低温待机）", "Now \(tStr) (quiet idle)")
                    }
                } else if let targetPct = s.fanTargetPercent, targetPct > 0 {
                    livePrefix = L("控温中（目标转速 \(targetPct)%）", "Cooling (target \(targetPct)%)")
                } else {
                    livePrefix = L("低温待机", "Quiet idle")
                }
                modeDescLabel.stringValue = L(
                    "智能控温 · \(livePrefix)：<76°C \(idlePhrase)，≥76°C 按热模型平顺升速，回落 ≤68°C 自动交还系统（避免瞬时脉冲与频繁起停）。",
                    "Smart Cool · \(livePrefix): \(idlePhrase) <76°C, smooth thermal-model ramp ≥76°C, restores Auto ≤68°C without short-burst flapping."
                )
            case .maxCool:
                modeDescLabel.stringValue = L("强力降温：所有风扇以硬件允许的最大转速全速散热。", "Max Cool: Runs all fans at hardware maximum RPM.")
            }
        }

        rebuildFanRowsIfNeeded(count: s.fans.count)
        for (idx, unit) in s.fans.enumerated() where fanViews.indices.contains(idx) {
            let row = fanViews[idx]
            row.title.stringValue = L("风扇 \(idx + 1)", "Fan \(idx + 1)")
            let pct = unit.loadFraction
            let pctInt = unit.loadPercent
            row.rpm.stringValue = "\(unit.actualRPM) RPM (\(pctInt)%)"
            row.bar.fraction = pct
            var metaParts: [String] = []
            if unit.maxRPM > 0 {
                metaParts.append(L("范围 \(unit.minRPM)–\(unit.maxRPM) RPM", "Range \(unit.minRPM)–\(unit.maxRPM) RPM"))
            }
            if let tg = unit.targetRPM, tg > 0 {
                metaParts.append(L("目标 \(tg) RPM", "Target \(tg) RPM"))
            }
            row.meta.stringValue = metaParts.joined(separator: " · ")
        }

        let needsHelperInstall = s.fanCount > 0 && !s.fanHelperInstalled
        setAuthRowVisible(needsHelperInstall)
        if needsHelperInstall {
            if s.fanControlAuthRequired {
                authHintLabel.stringValue = L(
                    "SMC 写入失败：尚未安装提权控速助手，请点击右侧一次性安装授权（后续免弹窗）。",
                    "SMC write failed: Fan helper not installed. Click to authorize & install once."
                )
            } else if s.fanControlMode != .auto {
                authHintLabel.stringValue = L(
                    "尚未安装控速助手：当前低温待机无需写 SMC，温度达 76°C 时需助手才能接管控速。",
                    "Fan helper not installed: Silent idle now, but required to control fans at ≥76°C."
                )
            } else {
                authHintLabel.stringValue = L(
                    "未检测到控速助手：如需启用智能控温或强力降温，可先一次性安装授权。",
                    "Fan helper not installed. Install once to enable Smart Cool or Max Cool."
                )
            }
        }
        uninstallHelperButton.isHidden = !s.fanHelperInstalled
        footerNoteLabel.preferredMaxLayoutWidth = s.fanHelperInstalled ? 236 : 312
        let helperPrefix = s.fanHelperInstalled ? L("控速助手已安装 · ", "Helper installed · ") : ""
        if let msg = s.fanControlStatusMessage, !msg.isEmpty {
            footerNoteLabel.stringValue = s.fanHelperInstalled && !msg.contains("助手") && !msg.contains("Helper")
                ? (helperPrefix + msg)
                : msg
        } else {
            footerNoteLabel.stringValue = helperPrefix + L("退出 Finder X 时自动交还 macOS 原生温控。", "macOS Auto control is restored automatically on quit.")
        }
        updatePreferredHeight()
    }

    private func setAuthRowVisible(_ visible: Bool) {
        let isCurrentlyAttached = mainStack.arrangedSubviews.contains(authRow)
        if visible {
            guard !isCurrentlyAttached else { return }
            let insertIdx = mainStack.arrangedSubviews.firstIndex(of: footerRow) ?? mainStack.arrangedSubviews.count
            mainStack.insertArrangedSubview(authRow, at: insertIdx)
            let c = authRow.widthAnchor.constraint(equalTo: mainStack.widthAnchor)
            c.isActive = true
            authRowWidthConstraint = c
            lastFittedHeight = 0
        } else {
            guard isCurrentlyAttached else { return }
            authRowWidthConstraint?.isActive = false
            authRowWidthConstraint = nil
            mainStack.removeArrangedSubview(authRow)
            authRow.removeFromSuperview()
            lastFittedHeight = 0
        }
    }

    private func updatePreferredHeight() {
        view.layoutSubtreeIfNeeded()
        let fitted = ceil(view.fittingSize.height)
        guard fitted > 80, abs(fitted - lastFittedHeight) > 1 else { return }
        lastFittedHeight = fitted
        let target = NSSize(width: 344, height: fitted)
        preferredContentSize = target
        onPreferredSizeChanged?(target)
    }

    private func rebuildFanRowsIfNeeded(count: Int) {
        guard fanViews.count != count else { return }
        for v in fansStack.arrangedSubviews {
            fansStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        fanViews.removeAll()

        if count == 0 {
            let empty = NSTextField(labelWithString: L("未检测到硬件风扇", "No hardware fans detected"))
            empty.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
            empty.textColor = .secondaryLabelColor
            fansStack.addArrangedSubview(empty)
            return
        }

        for _ in 0..<count {
            let tLbl = NSTextField(labelWithString: "")
            tLbl.font = .systemFont(ofSize: 12, weight: .semibold)
            let rLbl = NSTextField(labelWithString: "")
            rLbl.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
            rLbl.alignment = .right
            let sp = NSView()
            sp.setContentHuggingPriority(.defaultLow, for: .horizontal)
            let top = NSStackView(views: [tLbl, sp, rLbl])
            top.orientation = .horizontal
            top.alignment = .centerY

            let bar = VolumeCapacityBar()
            bar.semanticMode = .fanLoad
            bar.translatesAutoresizingMaskIntoConstraints = false
            bar.heightAnchor.constraint(equalToConstant: 5).isActive = true

            let mLbl = NSTextField(labelWithString: "")
            mLbl.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular)
            mLbl.textColor = .secondaryLabelColor

            let box = NSStackView(views: [top, bar, mLbl])
            box.orientation = .vertical
            box.alignment = .leading
            box.spacing = 4
            fansStack.addArrangedSubview(box)
            box.widthAnchor.constraint(equalTo: fansStack.widthAnchor).isActive = true
            top.widthAnchor.constraint(equalTo: box.widthAnchor).isActive = true
            bar.widthAnchor.constraint(equalTo: box.widthAnchor).isActive = true

            fanViews.append((tLbl, rLbl, bar, mLbl))
        }
    }

    @objc private func modeChanged() {
        let mode = FanControlMode(rawValue: modeSwitch.selectedSegment) ?? .auto
        SystemMonitorService.shared.setFanControlMode(mode)
    }

    @objc private func authorizeClicked() {
        SystemMonitorService.shared.authorizeFanControl()
    }

    @objc private func uninstallHelperClicked() {
        SystemMonitorService.shared.uninstallFanHelper()
    }
}

// MARK: - Smart Battery Life Guard & Keep-Awake Popover

@MainActor
private final class BatteryGuardPopoverController: NSViewController {
    private let statusBadge = NSTextField(labelWithString: "")
    private let keepAwakeSwitch = NSSwitch()
    private let lowProtectSwitch = NSSwitch()
    private let lowThresholdPopup = NSPopUpButton()
    private let alertsSwitch = NSSwitch()
    private let chargeLimitSwitch = NSSwitch()
    private let chargeLimitPopup = NSPopUpButton()
    private let chargeSummaryLabel = NSTextField(wrappingLabelWithString: "")
    private let helperActionRow = NSStackView()
    private let helperActionBtn = NSButton()
    private var stateObserver: NSObjectProtocol?
    private var settingsObserver: NSObjectProtocol?

    private let lowThresholds = [10, 15, 20, 25, 30, 40]
    private let chargeLimits = [65, 70, 75, 80, 85, 90]

    deinit {
        if let stateObserver { NotificationCenter.default.removeObserver(stateObserver) }
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
    }

    override func loadView() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 356, height: 310))
        view = container

        let titleLbl = NSTextField(labelWithString: L("智能电池寿命守护", "Smart Battery Life Guard"))
        titleLbl.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .semibold)

        statusBadge.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        statusBadge.textColor = .secondaryLabelColor
        statusBadge.alignment = .right

        let header = NSStackView(views: [titleLbl, NSView(), statusBadge])
        header.orientation = .horizontal
        header.alignment = .centerY

        keepAwakeSwitch.controlSize = .small
        keepAwakeSwitch.target = self
        keepAwakeSwitch.action = #selector(keepAwakeChanged)
        keepAwakeSwitch.setAccessibilityLabel(L("防休眠开关", "Keep awake switch"))
        let keepAwakeRow = makeToggleRow(
            title: L("防休眠（保持 Mac 运行）", "Keep Awake (Prevent Idle Sleep)"),
            subtitle: L("适合后台任务、下载或合盖/插电常驻场景", "Keeps Mac awake for background tasks or plugged-in runs"),
            toggle: keepAwakeSwitch
        )

        lowProtectSwitch.controlSize = .small
        lowProtectSwitch.target = self
        lowProtectSwitch.action = #selector(lowProtectChanged)
        lowProtectSwitch.setAccessibilityLabel(L("低电量自动休眠保护开关", "Low-battery sleep protection switch"))
        lowThresholdPopup.controlSize = .small
        lowThresholdPopup.target = self
        lowThresholdPopup.action = #selector(lowThresholdChanged)
        lowThresholdPopup.setAccessibilityLabel(L("低电量保护阈值选择", "Low-battery protection threshold"))
        for t in lowThresholds {
            lowThresholdPopup.addItem(withTitle: "\(t)%")
        }
        let lowProtectRow = makeToggleRow(
            title: L("低电量自动休眠保护", "Low-Battery Sleep Protection"),
            subtitle: L("拔电且电量跌破阈值时自动释放防休眠，防止过放鼓包", "Releases Keep-Awake on battery below threshold to prevent deep discharge"),
            toggle: lowProtectSwitch,
            accessory: lowThresholdPopup
        )

        alertsSwitch.controlSize = .small
        alertsSwitch.target = self
        alertsSwitch.action = #selector(alertsChanged)
        alertsSwitch.setAccessibilityLabel(L("断电与低电量系统提醒开关", "Power and low-battery alerts switch"))
        let alertsRow = makeToggleRow(
            title: L("断电 / 低电量系统提醒", "Power & Low-Battery Alerts"),
            subtitle: L("拔电切换至电池或触发低电保护时发送系统通知", "Notify when AC power disconnects, restores, or low-battery triggers"),
            toggle: alertsSwitch
        )

        let sep = SoftSeparatorView(axis: .horizontal)

        chargeLimitSwitch.controlSize = .small
        chargeLimitSwitch.target = self
        chargeLimitSwitch.action = #selector(chargeLimitChanged)
        chargeLimitSwitch.setAccessibilityLabel(L("插电限充守护开关", "Charge limit guard switch"))
        chargeLimitPopup.controlSize = .small
        chargeLimitPopup.target = self
        chargeLimitPopup.action = #selector(chargeLimitPercentChanged)
        chargeLimitPopup.setAccessibilityLabel(L("充电上限百分比选择", "Charge limit percentage"))
        for lim in chargeLimits {
            chargeLimitPopup.addItem(withTitle: "\(lim)%")
        }
        let chargeLimitRow = makeToggleRow(
            title: L("插电限充守护（防鼓包）", "Charge Limit Guard (Sailing Mode)"),
            subtitle: L("达到上限后通过 SMC 停充，掉电 5% 后再回充", "Pauses charging via SMC at limit; resumes after 5% drop"),
            toggle: chargeLimitSwitch,
            accessory: chargeLimitPopup
        )

        chargeSummaryLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        chargeSummaryLabel.textColor = .secondaryLabelColor
        chargeSummaryLabel.maximumNumberOfLines = 2

        helperActionBtn.title = L("安装 / 升级特权 SMC 助手…", "Install / Update Privileged SMC Helper…")
        helperActionBtn.bezelStyle = .rounded
        helperActionBtn.controlSize = .small
        helperActionBtn.target = self
        helperActionBtn.action = #selector(authorizeHelperClicked)
        helperActionBtn.setAccessibilityLabel(L("安装或升级特权 SMC 助手", "Install or update privileged SMC helper"))

        let helperHint = NSTextField(labelWithString: L("复用风扇特权助手，不修改 sudoers", "Reuses Fan Helper (no sudoers edits)"))
        helperHint.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        helperHint.textColor = LiquidGlassTokens.readableSecondaryText

        helperActionRow.orientation = .horizontal
        helperActionRow.alignment = .centerY
        helperActionRow.spacing = 8
        helperActionRow.addArrangedSubview(helperActionBtn)
        helperActionRow.addArrangedSubview(helperHint)

        let stack = NSStackView(views: [
            header,
            keepAwakeRow,
            lowProtectRow,
            alertsRow,
            sep,
            chargeLimitRow,
            chargeSummaryLabel,
            helperActionRow
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -14),
            header.widthAnchor.constraint(equalTo: stack.widthAnchor),
            keepAwakeRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            lowProtectRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            alertsRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            sep.widthAnchor.constraint(equalTo: stack.widthAnchor),
            chargeLimitRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            chargeSummaryLabel.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])

        preferredContentSize = NSSize(width: 356, height: 318)

        stateObserver = NotificationCenter.default.addObserver(
            forName: BatteryGuardService.stateDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.syncUI() }
        }
        settingsObserver = NotificationCenter.default.addObserver(
            forName: .appSettingsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard notification.affectsSettingsDomain(.battery, .language, .appearance) else { return }
            Task { @MainActor in self?.syncUI() }
        }
        syncUI()
    }

    private func makeToggleRow(title: String, subtitle: String, toggle: NSSwitch, accessory: NSView? = nil) -> NSView {
        SettingsUI.makeToggleRow(title: title, subtitle: subtitle, toggle: toggle, accessory: accessory)
    }

    func syncUI() {
        let s = AppSettings.shared
        let st = BatteryGuardService.shared.currentStatus

        keepAwakeSwitch.state = s.batteryKeepAwakeEnabled ? .on : .off
        lowProtectSwitch.state = s.batteryLowProtectionEnabled ? .on : .off
        alertsSwitch.state = s.batteryPowerAlertsEnabled ? .on : .off
        chargeLimitSwitch.state = s.batteryChargeLimitEnabled ? .on : .off

        if let idx = lowThresholds.firstIndex(of: s.batteryLowProtectionThreshold) {
            lowThresholdPopup.selectItem(at: idx)
        } else {
            lowThresholdPopup.selectItem(at: 2)
        }
        if let idx = chargeLimits.firstIndex(of: s.batteryChargeLimitPercent) {
            chargeLimitPopup.selectItem(at: idx)
        } else {
            chargeLimitPopup.selectItem(at: 3)
        }

        lowProtectSwitch.isEnabled = st.hasBattery
        lowThresholdPopup.isEnabled = st.hasBattery && s.batteryLowProtectionEnabled
        alertsSwitch.isEnabled = st.hasBattery
        chargeLimitSwitch.isEnabled = st.hasBattery
        chargeLimitPopup.isEnabled = st.hasBattery && s.batteryChargeLimitEnabled

        if st.isLowBatteryProtectionActive {
            statusBadge.stringValue = L("低电量保护已触发", "Low-Battery Protected")
            statusBadge.textColor = .systemOrange
        } else if st.isSMCChargeInhibited {
            statusBadge.stringValue = L("已停充守护", "Charge Paused")
            statusBadge.textColor = .systemGreen
        } else if st.isSleepAssertionActive {
            statusBadge.stringValue = L("防休眠运行中", "Keep-Awake On")
            statusBadge.textColor = .systemBlue
        } else {
            statusBadge.stringValue = st.hasBattery ? L("电池 \(st.capacity)%", "Battery \(st.capacity)%") : L("交流供电", "AC Power")
            statusBadge.textColor = .secondaryLabelColor
        }

        chargeSummaryLabel.stringValue = st.chargeLimitSummary
        helperActionRow.isHidden = !(st.hasBattery && s.batteryChargeLimitEnabled && !st.smcHelperSupportsChargeControl)
    }

    @objc private func keepAwakeChanged() {
        AppSettings.shared.batteryKeepAwakeEnabled = (keepAwakeSwitch.state == .on)
    }

    @objc private func lowProtectChanged() {
        AppSettings.shared.batteryLowProtectionEnabled = (lowProtectSwitch.state == .on)
    }

    @objc private func lowThresholdChanged() {
        let idx = lowThresholdPopup.indexOfSelectedItem
        if lowThresholds.indices.contains(idx) {
            AppSettings.shared.batteryLowProtectionThreshold = lowThresholds[idx]
        }
    }

    @objc private func alertsChanged() {
        AppSettings.shared.batteryPowerAlertsEnabled = (alertsSwitch.state == .on)
    }

    @objc private func chargeLimitChanged() {
        AppSettings.shared.batteryChargeLimitEnabled = (chargeLimitSwitch.state == .on)
    }

    @objc private func chargeLimitPercentChanged() {
        let idx = chargeLimitPopup.indexOfSelectedItem
        if chargeLimits.indices.contains(idx) {
            AppSettings.shared.batteryChargeLimitPercent = chargeLimits[idx]
        }
    }

    @objc private func authorizeHelperClicked() {
        SystemMonitorService.shared.authorizeFanControl { _ in
            Task { @MainActor in
                BatteryGuardService.shared.refreshNow()
            }
        }
    }
}

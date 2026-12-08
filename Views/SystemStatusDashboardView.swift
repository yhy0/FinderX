import AppKit
import Foundation

// MARK: - Per-Core CPU Bar Chart View (Mole-Inspired)

private final class PerCoreCPUBarsView: NSView {
    var coreUsages: [Double] = [] { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        guard !coreUsages.isEmpty else { return }
        let count = coreUsages.count
        let gap: CGFloat = count > 16 ? 2 : 3
        let totalGap = gap * CGFloat(max(0, count - 1))
        let barWidth = max(3, (bounds.width - totalGap) / CGFloat(count))
        let maxH = max(4, bounds.height - 2)

        for (idx, rawPct) in coreUsages.enumerated() {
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

// MARK: - Compact Telemetry Sparkline View

private final class DashboardSparklineView: NSView {
    var values: [Double] = [] { didSet { needsDisplay = true } }
    var maxValue: Double? = 100
    var lineColor: NSColor = .controlAccentColor { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        guard values.count >= 2 else { return }
        let ceiling = max(maxValue ?? (values.max() ?? 1), 1)
        let w = bounds.width
        let h = bounds.height
        let stepX = w / CGFloat(values.count - 1)

        let linePath = NSBezierPath()
        let fillPath = NSBezierPath()
        for (idx, val) in values.enumerated() {
            let x = CGFloat(idx) * stepX
            let norm = min(1, max(0, val / ceiling))
            let y = 2 + CGFloat(norm) * max(1, h - 4)
            if idx == 0 {
                linePath.move(to: NSPoint(x: x, y: y))
                fillPath.move(to: NSPoint(x: x, y: 0))
                fillPath.line(to: NSPoint(x: x, y: y))
            } else {
                linePath.line(to: NSPoint(x: x, y: y))
                fillPath.line(to: NSPoint(x: x, y: y))
            }
        }
        fillPath.line(to: NSPoint(x: w, y: 0))
        fillPath.close()

        let gradient = NSGradient(starting: lineColor.withAlphaComponent(0.28), ending: lineColor.withAlphaComponent(0.02))
        gradient?.draw(in: fillPath, angle: -90)

        lineColor.withAlphaComponent(0.92).setStroke()
        linePath.lineWidth = 1.6
        linePath.lineJoinStyle = .round
        linePath.lineCapStyle = .round
        linePath.stroke()
    }
}

// MARK: - Process Table with Right-Click Actions

private final class SystemProcessTableView: NSTableView {
    var menuProvider: ((Int) -> NSMenu?)?

    override func menu(for event: NSEvent) -> NSMenu? {
        window?.makeFirstResponder(self)
        let row = row(at: convert(event.locationInWindow, from: nil))
        if row >= 0, !selectedRowIndexes.contains(row) {
            selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        return menuProvider?(row)
    }
}

// MARK: - Mole-Inspired System Status Dashboard View

@MainActor
final class SystemStatusDashboardView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    var onOpenInNewTab: ((URL, [URL]) -> Void)?

    private enum SortMode: Int {
        case cpuDesc = 0
        case memDesc = 1
        case nameAsc = 2
    }

    private var telemetryToken: UUID?
    private var latestSnapshot: SystemTelemetrySnapshot?
    private var allProcesses: [SystemProcessUsage] = []
    private var visibleProcesses: [SystemProcessUsage] = []
    private var filterText = ""
    private var sortMode: SortMode = .cpuDesc

    // 8 Metric Cards (2 rows x 4 columns)
    private let healthCard = SpaceRoundedCardView(cornerRadius: 10, showsBorder: true)
    private let healthChipLabel = NSTextField(labelWithString: "")
    private let healthScoreLabel = NSTextField(labelWithString: "—")
    private let healthStatusLabel = NSTextField(labelWithString: "")
    private let healthFooterLabel = NSTextField(labelWithString: "")

    private let cpuCard = SpaceRoundedCardView(cornerRadius: 10, showsBorder: true)
    private let cpuTempLabel = NSTextField(labelWithString: "")
    private let cpuValueLabel = NSTextField(labelWithString: "—")
    private let cpuCoreBars = PerCoreCPUBarsView()
    private let cpuFooterLabel = NSTextField(labelWithString: "")

    private let gpuCard = SpaceRoundedCardView(cornerRadius: 10, showsBorder: true)
    private let gpuTempLabel = NSTextField(labelWithString: "")
    private let gpuValueLabel = NSTextField(labelWithString: "—")
    private let gpuSparkline = DashboardSparklineView()
    private let gpuFooterLabel = NSTextField(labelWithString: "")

    private let memCard = SpaceRoundedCardView(cornerRadius: 10, showsBorder: true)
    private let memPressureLabel = NSTextField(labelWithString: "")
    private let memValueLabel = NSTextField(labelWithString: "—")
    private let memSparkline = DashboardSparklineView()
    private let memFooterLabel = NSTextField(labelWithString: "")

    private let batteryCard = SpaceRoundedCardView(cornerRadius: 10, showsBorder: true)
    private let batteryHealthLabel = NSTextField(labelWithString: "")
    private let batteryValueLabel = NSTextField(labelWithString: "—")
    private let batteryBar = VolumeCapacityBar()
    private let batteryFooterLabel = NSTextField(labelWithString: "")

    private let diskCard = SpaceRoundedCardView(cornerRadius: 10, showsBorder: true)
    private let diskTotalLabel = NSTextField(labelWithString: "")
    private let diskFreeLabel = NSTextField(labelWithString: "—")
    private let diskBar = VolumeCapacityBar()
    private let diskIOLabel = NSTextField(labelWithString: "")

    private let netCard = SpaceRoundedCardView(cornerRadius: 10, showsBorder: true)
    private let netTypeLabel = NSTextField(labelWithString: "")
    private let netDownLabel = NSTextField(labelWithString: "—")
    private let netSparkline = DashboardSparklineView()
    private let netUpLabel = NSTextField(labelWithString: "")

    private let fanCard = SpaceRoundedCardView(cornerRadius: 10, showsBorder: true)
    private let fanPctLabel = NSTextField(labelWithString: "")
    private let fanValueLabel = NSTextField(labelWithString: "—")
    private let fanBar = VolumeCapacityBar()
    private let fanFooterLabel = NSTextField(labelWithString: "")

    // Process Table Card
    private let processCard = SpaceRoundedCardView(cornerRadius: 10, showsBorder: true)
    private let procHeaderLabel = NSTextField(labelWithString: "")
    private let sortSwitch = NSSegmentedControl()
    private let activityBtn = SpacePillButton(title: L("活动监视器", "Activity Monitor"), symbol: "waveform.path.ecg", tone: .subtle)
    private let procSeparator = NSBox()
    private let procScroll = NSScrollView()
    private let procTable = SystemProcessTableView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        setupUI()
    }

    required init?(coder: NSCoder) { nil }

    func startMonitoring() {
        guard telemetryToken == nil else { return }
        telemetryToken = SystemMonitorService.shared.subscribe { [weak self] snap in
            self?.render(snap)
        }
        SystemMonitorService.shared.refreshProcessesNow()
    }

    func stopMonitoring() {
        if let token = telemetryToken {
            SystemMonitorService.shared.unsubscribe(token)
            telemetryToken = nil
        }
    }

    func applySearchFilter(_ text: String) {
        filterText = text
        rebuildVisibleProcesses()
    }

    func syncRowHeight() {
        procTable.rowHeight = max(26, AppSettings.shared.listRowHeight + 2)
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
        healthStatusLabel.textColor = .secondaryLabelColor

        configureMetricCard(
            card: cpuCard,
            symbol: "cpu",
            title: "CPU",
            rightLabel: cpuTempLabel,
            bigLabel: cpuValueLabel,
            middleView: cpuCoreBars,
            footerLabel: cpuFooterLabel
        )
        cpuCoreBars.heightAnchor.constraint(equalToConstant: 28).isActive = true

        gpuSparkline.lineColor = .systemOrange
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
        gpuSparkline.heightAnchor.constraint(equalToConstant: 28).isActive = true

        memSparkline.lineColor = .systemYellow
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
        memSparkline.heightAnchor.constraint(equalToConstant: 28).isActive = true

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
        batteryBar.heightAnchor.constraint(equalToConstant: 6).isActive = true

        configureMetricCard(
            card: diskCard,
            symbol: "internaldrive",
            title: L("可用空间", "Storage"),
            rightLabel: diskTotalLabel,
            bigLabel: diskFreeLabel,
            middleView: diskBar,
            footerLabel: diskIOLabel
        )
        diskBar.heightAnchor.constraint(equalToConstant: 6).isActive = true

        netSparkline.lineColor = .systemBlue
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
        netSparkline.heightAnchor.constraint(equalToConstant: 24).isActive = true

        configureMetricCard(
            card: fanCard,
            symbol: "fanblades",
            title: L("风扇与散热", "Fan & Thermal"),
            rightLabel: fanPctLabel,
            bigLabel: fanValueLabel,
            middleView: fanBar,
            footerLabel: fanFooterLabel
        )
        fanBar.heightAnchor.constraint(equalToConstant: 6).isActive = true

        let row1 = NSStackView(views: [healthCard, cpuCard, gpuCard, memCard])
        row1.orientation = .horizontal
        row1.distribution = .fillEqually
        row1.spacing = 10

        let row2 = NSStackView(views: [batteryCard, diskCard, netCard, fanCard])
        row2.orientation = .horizontal
        row2.distribution = .fillEqually
        row2.spacing = 10

        let gridStack = NSStackView(views: [row1, row2])
        gridStack.orientation = .vertical
        gridStack.alignment = .leading
        gridStack.spacing = 10
        row1.widthAnchor.constraint(equalTo: gridStack.widthAnchor).isActive = true
        row2.widthAnchor.constraint(equalTo: gridStack.widthAnchor).isActive = true
        row1.heightAnchor.constraint(equalToConstant: 112).isActive = true
        row2.heightAnchor.constraint(equalToConstant: 106).isActive = true

        setupProcessCard()

        gridStack.translatesAutoresizingMaskIntoConstraints = false
        processCard.translatesAutoresizingMaskIntoConstraints = false
        addSubview(gridStack)
        addSubview(processCard)

        NSLayoutConstraint.activate([
            gridStack.topAnchor.constraint(equalTo: topAnchor),
            gridStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            gridStack.trailingAnchor.constraint(equalTo: trailingAnchor),

            processCard.topAnchor.constraint(equalTo: gridStack.bottomAnchor, constant: 10),
            processCard.leadingAnchor.constraint(equalTo: leadingAnchor),
            processCard.trailingAnchor.constraint(equalTo: trailingAnchor),
            processCard.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    private func configureMetricCard(
        card: NSView,
        symbol: String,
        title: String,
        rightLabel: NSTextField,
        bigLabel: NSTextField,
        middleView: NSView,
        footerLabel: NSTextField
    ) {
        let icon = NSImageView()
        let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        icon.contentTintColor = .secondaryLabelColor
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 14).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 14).isActive = true

        let titleLbl = NSTextField(labelWithString: title)
        titleLbl.font = .systemFont(ofSize: 11.5, weight: .semibold)
        titleLbl.textColor = .secondaryLabelColor

        rightLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        rightLabel.textColor = .secondaryLabelColor
        rightLabel.alignment = .right
        rightLabel.lineBreakMode = .byTruncatingTail

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let topRow = NSStackView(views: [icon, titleLbl, spacer, rightLabel])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 5

        bigLabel.font = .monospacedDigitSystemFont(ofSize: 21, weight: .bold)
        bigLabel.textColor = .labelColor
        bigLabel.lineBreakMode = .byTruncatingTail

        footerLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        footerLabel.textColor = .secondaryLabelColor
        footerLabel.lineBreakMode = .byTruncatingTail

        let vStack = NSStackView(views: [topRow, bigLabel, middleView, footerLabel])
        vStack.orientation = .vertical
        vStack.alignment = .leading
        vStack.spacing = 5
        vStack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(vStack)

        NSLayoutConstraint.activate([
            vStack.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
            vStack.bottomAnchor.constraint(lessThanOrEqualTo: card.bottomAnchor, constant: -10),
            vStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            vStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            topRow.widthAnchor.constraint(equalTo: vStack.widthAnchor),
            middleView.widthAnchor.constraint(equalTo: vStack.widthAnchor),
            footerLabel.widthAnchor.constraint(equalTo: vStack.widthAnchor)
        ])
    }

    private func setupProcessCard() {
        procHeaderLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        procHeaderLabel.stringValue = L("进程列表", "Processes")

        sortSwitch.segmentStyle = .texturedRounded
        sortSwitch.controlSize = .small
        sortSwitch.segmentCount = 3
        sortSwitch.setLabel(L("按 CPU", "By CPU"), forSegment: 0)
        sortSwitch.setLabel(L("按内存", "By RAM"), forSegment: 1)
        sortSwitch.setLabel(L("按名称", "By Name"), forSegment: 2)
        sortSwitch.selectedSegment = 0
        sortSwitch.target = self
        sortSwitch.action = #selector(sortModeChanged)

        activityBtn.target = self
        activityBtn.action = #selector(openActivityMonitorClicked)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let headerRow = NSStackView(views: [procHeaderLabel, spacer, sortSwitch, activityBtn])
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 8
        headerRow.translatesAutoresizingMaskIntoConstraints = false

        procSeparator.boxType = .separator
        procSeparator.translatesAutoresizingMaskIntoConstraints = false

        let nameCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("pName"))
        nameCol.title = L("进程名称", "Process Name")
        nameCol.minWidth = 200
        nameCol.width = 320
        nameCol.resizingMask = [.autoresizingMask, .userResizingMask]

        let memCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("pMem"))
        memCol.title = L("内存", "Memory")
        memCol.minWidth = 86
        memCol.width = 104
        memCol.resizingMask = .userResizingMask

        let cpuCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("pCPU"))
        cpuCol.title = "% CPU"
        cpuCol.minWidth = 86
        cpuCol.width = 104
        cpuCol.resizingMask = .userResizingMask

        let pidCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("pPID"))
        pidCol.title = "PID"
        pidCol.minWidth = 64
        pidCol.width = 76
        pidCol.resizingMask = .userResizingMask

        procTable.addTableColumn(nameCol)
        procTable.addTableColumn(memCol)
        procTable.addTableColumn(cpuCol)
        procTable.addTableColumn(pidCol)
        procTable.allowsColumnResizing = true
        procTable.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        procTable.style = .plain
        procTable.rowHeight = max(26, AppSettings.shared.listRowHeight + 2)
        procTable.backgroundColor = .clear
        procTable.cornerView = NSView()
        procTable.dataSource = self
        procTable.delegate = self
        procTable.menuProvider = { [weak self] row in
            guard let self, self.visibleProcesses.indices.contains(row) else { return nil }
            return self.buildProcessContextMenu(for: self.visibleProcesses[row])
        }

        procScroll.documentView = procTable
        procScroll.drawsBackground = false
        procScroll.hasVerticalScroller = true
        procScroll.autohidesScrollers = true
        procScroll.borderType = .noBorder
        procScroll.translatesAutoresizingMaskIntoConstraints = false

        processCard.addSubview(headerRow)
        processCard.addSubview(procSeparator)
        processCard.addSubview(procScroll)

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
            procScroll.bottomAnchor.constraint(equalTo: processCard.bottomAnchor)
        ])
    }

    // MARK: - Render Live Telemetry

    private func render(_ s: SystemTelemetrySnapshot) {
        latestSnapshot = s

        // 1. Health
        healthChipLabel.stringValue = "\(s.chipModel) · \(s.osVersionString)"
        healthScoreLabel.stringValue = "\(s.healthScore)  \(s.healthLabel)"
        healthScoreLabel.textColor = s.healthScore >= 80 ? .systemGreen : (s.healthScore >= 60 ? .systemOrange : .systemRed)
        healthStatusLabel.stringValue = s.healthHint
        healthFooterLabel.stringValue = L(
            "已运行 \(SystemTelemetrySnapshot.formatUptime(s.uptimeSeconds))",
            "Up \(SystemTelemetrySnapshot.formatUptime(s.uptimeSeconds))"
        )

        // 2. CPU
        cpuTempLabel.stringValue = s.cpuTempCelsius.map { String(format: "%.0f°C", $0) } ?? ""
        cpuValueLabel.stringValue = String(format: "%.0f%%", s.cpuPercent)
        cpuValueLabel.textColor = s.cpuPercent >= 80 ? .systemRed : (s.cpuPercent >= 55 ? .systemOrange : .labelColor)
        cpuCoreBars.coreUsages = s.perCoreCPUUsage
        cpuFooterLabel.stringValue = L(
            String(format: "%d 核 · 用户 %.0f%% · 负载 %.2f", s.cpuCoreCount, s.cpuUserPercent, s.loadAverage1m),
            String(format: "%d cores · User %.0f%% · Load %.2f", s.cpuCoreCount, s.cpuUserPercent, s.loadAverage1m)
        )

        // 3. GPU
        gpuTempLabel.stringValue = s.gpuTempCelsius.map { String(format: "%.0f°C", $0) } ?? ""
        if let gpu = s.gpuPercent {
            gpuValueLabel.stringValue = String(format: "%.0f%%", gpu)
            gpuFooterLabel.stringValue = gpu < 15 ? L("低负载", "Low load") : (gpu < 60 ? L("中等负载", "Moderate") : L("高负载", "Heavy load"))
        } else {
            gpuValueLabel.stringValue = "—"
            gpuFooterLabel.stringValue = L("等待采样", "Sampling…")
        }
        gpuSparkline.values = s.gpuHistory

        // 4. Memory
        memPressureLabel.stringValue = s.memoryPressure.title
        memPressureLabel.textColor = s.memoryPressure == .critical ? .systemRed : (s.memoryPressure == .warning ? .systemOrange : .systemGreen)
        let memPct = Int(round(s.memoryFraction * 100))
        memValueLabel.stringValue = "\(memPct)%"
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
            batteryValueLabel.stringValue = "\(pct)%\(bolt)\(wattsPart)"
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
            if let sysW = s.systemPowerWatts {
                footParts.append(L(String(format: "整机 %.1fW", sysW), String(format: "Sys %.1fW", sysW)))
            }
            batteryFooterLabel.stringValue = footParts.joined(separator: " · ")
        } else {
            batteryValueLabel.stringValue = L("交流电源", "AC Power")
            batteryBar.fraction = 1.0
            batteryHealthLabel.stringValue = ""
            batteryFooterLabel.stringValue = L("台式机 / 无内置电池", "Desktop / No internal battery")
        }

        // 6. Disk
        diskTotalLabel.stringValue = FileItem.formattedSize(s.diskTotalBytes)
        diskFreeLabel.stringValue = FileItem.formattedSize(s.diskAvailableBytes)
        diskBar.fraction = s.diskUsedFraction
        diskIOLabel.stringValue = L(
            "读 \(SystemTelemetrySnapshot.formatRate(s.diskReadBytesPerSec)) · 写 \(SystemTelemetrySnapshot.formatRate(s.diskWriteBytesPerSec))",
            "R \(SystemTelemetrySnapshot.formatRate(s.diskReadBytesPerSec)) · W \(SystemTelemetrySnapshot.formatRate(s.diskWriteBytesPerSec))"
        )

        // 7. Network
        netTypeLabel.stringValue = s.networkType
        netDownLabel.stringValue = "↓ \(SystemTelemetrySnapshot.formatRate(s.netDownBytesPerSec))"
        netSparkline.values = s.netHistory
        netUpLabel.stringValue = L(
            "上传 \(SystemTelemetrySnapshot.formatRate(s.netUpBytesPerSec))",
            "Up \(SystemTelemetrySnapshot.formatRate(s.netUpBytesPerSec))"
        )

        // 8. Fan & Thermal
        if let rpm = s.fanRPM {
            fanValueLabel.stringValue = "\(rpm) RPM"
            if let pct = s.fanPercent {
                fanPctLabel.stringValue = L("转速 \(pct)%", "\(pct)%")
                fanBar.fraction = Double(pct) / 100.0
            } else {
                fanPctLabel.stringValue = ""
                fanBar.fraction = min(1.0, Double(rpm) / 6000.0)
            }
            fanFooterLabel.stringValue = L("由系统自动调节", "Auto controlled by macOS")
        } else {
            fanValueLabel.stringValue = L("静音 / 无风扇", "Silent")
            fanPctLabel.stringValue = ""
            fanBar.fraction = 0
            switch s.thermalState {
            case .nominal: fanFooterLabel.stringValue = L("散热状态：正常", "Thermal: Nominal")
            case .fair: fanFooterLabel.stringValue = L("散热状态：偏温", "Thermal: Fair")
            case .serious: fanFooterLabel.stringValue = L("散热状态：较热", "Thermal: Serious")
            case .critical: fanFooterLabel.stringValue = L("散热状态：过热", "Thermal: Critical")
            @unknown default: fanFooterLabel.stringValue = L("散热状态：正常", "Thermal: Nominal")
            }
        }

        // Processes
        allProcesses = s.allProcesses
        rebuildVisibleProcesses()
    }

    private func rebuildVisibleProcesses() {
        var list = allProcesses
        if !filterText.isEmpty {
            list = list.filter {
                $0.name.localizedCaseInsensitiveContains(filterText)
                    || "\($0.pid)".contains(filterText)
                    || $0.executablePath.localizedCaseInsensitiveContains(filterText)
            }
        }
        switch sortMode {
        case .cpuDesc:
            list.sort { $0.cpuPercent > $1.cpuPercent }
        case .memDesc:
            list.sort { $0.memoryBytes > $1.memoryBytes }
        case .nameAsc:
            list.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        visibleProcesses = list
        procHeaderLabel.stringValue = L(
            "进程列表 (\(visibleProcesses.count)/\(allProcesses.count))",
            "Processes (\(visibleProcesses.count)/\(allProcesses.count))"
        )
        procTable.reloadData()
    }

    // MARK: - Actions & Context Menu

    @objc private func sortModeChanged() {
        sortMode = SortMode(rawValue: sortSwitch.selectedSegment) ?? .cpuDesc
        rebuildVisibleProcesses()
    }

    @objc private func openActivityMonitorClicked() {
        SystemMonitorService.openActivityMonitor()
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

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int { visibleProcesses.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard visibleProcesses.indices.contains(row), let id = tableColumn?.identifier else { return nil }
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
            cell.imageView?.image = NSWorkspace.shared.icon(forFile: p.revealURL.path)
            cell.textField?.stringValue = p.name
            cell.toolTip = p.executablePath
            return cell

        case "pMem":
            let tf = (tableView.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
            tf.identifier = id
            tf.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
            tf.alignment = .right
            tf.textColor = .labelColor
            tf.stringValue = SystemTelemetrySnapshot.formatMemoryBytes(p.memoryBytes)
            return tf

        case "pCPU":
            let tf = (tableView.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
            tf.identifier = id
            tf.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
            tf.alignment = .right
            tf.stringValue = String(format: "%.1f%%", p.cpuPercent)
            tf.textColor = p.cpuPercent >= 80 ? .systemRed : (p.cpuPercent >= 35 ? .systemOrange : .secondaryLabelColor)
            return tf

        case "pPID":
            let tf = (tableView.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
            tf.identifier = id
            tf.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            tf.alignment = .right
            tf.textColor = .secondaryLabelColor
            tf.stringValue = "\(p.pid)"
            return tf

        default:
            return nil
        }
    }
}

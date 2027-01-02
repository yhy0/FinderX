import AppKit
import Foundation

// MARK: - Widget 1: System Monitor Desktop Card

@MainActor
private enum SystemDetailMode: Int {
    case cpu = 0
    case memory = 1
    case disk = 2
}

@MainActor
private final class ProcessMenuActionTarget: NSObject {
    let process: SystemProcessUsage
    let onOpenDirectory: ((URL, [URL]) -> Void)?

    init(process: SystemProcessUsage, onOpenDirectory: ((URL, [URL]) -> Void)?) {
        self.process = process
        self.onOpenDirectory = onOpenDirectory
    }

    @objc func revealInFinderX() {
        let target = process.revealURL.standardizedFileURL
        onOpenDirectory?(target.deletingLastPathComponent(), [target])
    }

    @objc func copyPID() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString("\(process.pid)", forType: .string)
    }

    @objc func copyPath() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(process.revealURL.path, forType: .string)
    }

    @objc func quitProcess() {
        SystemMonitorService.terminateProcess(process, force: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            SystemMonitorService.shared.refreshProcessesNow()
        }
    }

    @objc func forceQuitProcess() {
        NSApp.activate(ignoringOtherApps: true)
        AlertPresenter.confirm(
            title: L("确定强制结束进程“\(process.name)”？", "Force Quit “\(process.name)”?") ,
            message: L("PID \(process.pid) 将立即终止，未保存的数据可能会丢失。", "PID \(process.pid) will terminate immediately and unsaved work may be lost."),
            confirmTitle: L("强制结束", "Force Quit"),
            in: nil
        ) { [process] in
            SystemMonitorService.terminateProcess(process, force: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                SystemMonitorService.shared.refreshProcessesNow()
            }
        }
    }
}

@MainActor
final class SystemMonitorWidgetPanel: DesktopWidgetBasePanel {
    var onOpenSpaceCleanup: (() -> Void)?
    var onOpenDirectory: ((URL, [URL]) -> Void)?

    private var telemetryToken: UUID?
    private var visibilityObserver: NSObjectProtocol?
    private var lastSnapshot: SystemTelemetrySnapshot?
    private var topMode: SystemDetailMode = .cpu
    private var detailPanel: SystemDetailPopoverPanel?
    private var activeProcessMenuTarget: ProcessMenuActionTarget?

    private let titleLabel = NSTextField(labelWithString: "")
    private let healthBadgeLabel = NSTextField(labelWithString: "")
    private let lockButton = NSButton()
    private let spaceButton = NSButton()

    private let cpuTitleLabel = NSTextField(labelWithString: "CPU")
    private let cpuValueLabel = NSTextField(labelWithString: "—")
    private let sparkline = TelemetrySparklineView()
    private let gpuLineLabel = NSTextField(labelWithString: "")

    private let memTitleLabel = NSTextField(labelWithString: "")
    private let memValueLabel = NSTextField(labelWithString: "—")
    private let memBar = VolumeCapacityBar()
    private let swapLabel = NSTextField(labelWithString: "")

    private let diskTitleLabel = NSTextField(labelWithString: "")
    private let diskValueLabel = NSTextField(labelWithString: "—")
    private let diskBar = VolumeCapacityBar()
    private let diskIOLabel = NSTextField(labelWithString: "")

    private let netIconView = NSImageView()
    private let netTitleLabel = NSTextField(labelWithString: "Wi-Fi")
    private let netValueLabel = NSTextField(labelWithString: "↓ 0 B/s  ↑ 0 B/s")

    private let thermalIconView = NSImageView()
    private let thermalTitleLabel = NSTextField(labelWithString: "")
    private let thermalValueLabel = NSTextField(labelWithString: "—")

    private let batteryIconView = NSImageView()
    private let batteryTitleLabel = NSTextField(labelWithString: "")
    private let batteryValueLabel = NSTextField(labelWithString: "—")
    private var batteryRowView: NSView?

    private let uptimeIconView = NSImageView()
    private let uptimeTitleLabel = NSTextField(labelWithString: "")
    private let uptimeValueLabel = NSTextField(labelWithString: "—")

    private let topHeaderLabel = NSTextField(labelWithString: "")
    private let topModeSwitch = NSSegmentedControl()
    private var topRowViews: [NSView] = []
    private var topNameLabels: [NSTextField] = []
    private var topValueLabels: [NSTextField] = []

    private var mainStack: NSStackView?
    private static let topProcessCount = 5

    init() {
        super.init(size: NSSize(width: 308, height: 420))
        setupContent()
        updatePanelHeightToFit(anchorTop: false)
        restoreOrDefaultPosition()
        visibilityObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: self, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reconcileVisibility() }
        }
    }

    func reconcileVisibility() {
        let visible = isVisible && occlusionState.contains(.visible)
        let wantsTelemetry = visible || detailPanel?.isVisible == true
        if wantsTelemetry && telemetryToken == nil {
            telemetryToken = SystemMonitorService.shared.subscribe { [weak self] snap in
                guard let self else { return }
                self.lastSnapshot = snap
                if self.isVisible && self.occlusionState.contains(.visible) { self.render(snap) }
                self.detailPanel?.render(snap)
            }
        } else if !wantsTelemetry, let token = telemetryToken {
            telemetryToken = nil
            SystemMonitorService.shared.unsubscribe(token)
            lastSnapshot = nil
        }
        if visible, let lastSnapshot { render(lastSnapshot) }
    }

    #if DEBUG
    /// Native widget fixture; it does not subscribe to hardware telemetry or restore/save positions.
    static func processTableLayoutFixture(_ snapshot: SystemTelemetrySnapshot) -> NSPanel {
        let panel = SystemDetailPopoverPanel(mode: .cpu)
        panel.render(snapshot)
        return panel
    }

    init(motionFixture snapshot: SystemTelemetrySnapshot) {
        super.init(size: NSSize(width: 308, height: 420))
        setupContent()
        updatePanelHeightToFit(anchorTop: false)
        renderMotionFixture(snapshot)
    }

    func renderMotionFixture(_ snapshot: SystemTelemetrySnapshot) {
        lastSnapshot = snapshot
        render(snapshot)
    }
    #endif

    func stopAndClose() {
        if let visibilityObserver { NotificationCenter.default.removeObserver(visibilityObserver); self.visibilityObserver = nil }
        detailPanel?.dismiss()
        detailPanel = nil
        if let token = telemetryToken {
            SystemMonitorService.shared.unsubscribe(token)
            telemetryToken = nil
        }
        orderOut(nil)
    }

    func applySettings() {
        updateGlassAppearance()
        titleLabel.stringValue = L("系统状态", "System Status")
        memTitleLabel.stringValue = L("内存", "Memory")
        diskTitleLabel.stringValue = L("磁盘", "Disk")
        thermalTitleLabel.stringValue = L("散热", "Thermal")
        batteryTitleLabel.stringValue = L("电池", "Battery")
        uptimeTitleLabel.stringValue = L("系统", "System")
        topHeaderLabel.stringValue = L("占用排行 · Top 5", "Top 5 Processes")
        topModeSwitch.setLabel("CPU", forSegment: 0)
        topModeSwitch.setLabel(L("内存", "RAM"), forSegment: 1)
        updateLockIcon()
        if isVisible && occlusionState.contains(.visible), let lastSnapshot { render(lastSnapshot) }
    }

    private func defaultOrigin() -> NSPoint {
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSPoint(x: visible.maxX - frame.width - 24, y: visible.maxY - frame.height - 24)
    }

    func resetToDefaultPosition() {
        setFrameOrigin(defaultOrigin())
    }

    func ensureVisibleOnCurrentScreens() {
        applyPositionEnsuringVisible(
            savedOrigin: AppSettings.shared.systemMonitorWidgetOrigin,
            fallbackOrigin: { self.defaultOrigin() }
        )
    }

    private func restoreOrDefaultPosition() {
        ensureVisibleOnCurrentScreens()
    }

    override func saveOrigin(_ origin: NSPoint) {
        AppSettings.shared.systemMonitorWidgetOrigin = origin
    }

    private func setupContent() {
        let root = widgetContentView

        let icon = NSImageView(image: NSImage(systemSymbolName: "cpu", accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = .controlAccentColor
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 15).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 15).isActive = true

        titleLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .semibold)
        titleLabel.textColor = .labelColor

        healthBadgeLabel.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
        healthBadgeLabel.textColor = .systemGreen

        configureMiniButton(lockButton, symbol: "lock.open", tooltip: L("锁定 / 解锁位置", "Lock / Unlock Position"), action: #selector(toggleLock))
        configureMiniButton(spaceButton, symbol: "sparkles", tooltip: L("打开 Finder X 中心", "Open Finder X Hub"), action: #selector(openSpaceClicked))

        let headerSpacer = NSView()
        headerSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let header = NSStackView(views: [icon, titleLabel, healthBadgeLabel, headerSpacer, spaceButton, lockButton])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 6

        let headerSep = SoftSeparatorView(axis: .horizontal)

        // CPU row + sparkline + GPU summary line (clickable -> CPU Top 10 detail popover)
        cpuTitleLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
        cpuTitleLabel.textColor = .secondaryLabelColor
        cpuValueLabel.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .bold)
        cpuValueLabel.alignment = .right
        let cpuRow = NSStackView(views: [cpuTitleLabel, NSView(), cpuValueLabel])
        cpuRow.orientation = .horizontal
        cpuRow.alignment = .centerY

        sparkline.translatesAutoresizingMaskIntoConstraints = false
        sparkline.heightAnchor.constraint(equalToConstant: 28).isActive = true

        gpuLineLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        gpuLineLabel.textColor = .secondaryLabelColor

        let cpuContainer = NSStackView(views: [cpuRow, sparkline, gpuLineLabel])
        cpuContainer.orientation = .vertical
        cpuContainer.alignment = .leading
        cpuContainer.spacing = 3
        cpuRow.widthAnchor.constraint(equalTo: cpuContainer.widthAnchor).isActive = true
        sparkline.widthAnchor.constraint(equalTo: cpuContainer.widthAnchor).isActive = true
        cpuContainer.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(cpuSectionClicked)))
        cpuContainer.toolTip = L("点击查看 CPU 详情与 Top 10 进程", "Click to view CPU details & Top 10 processes")

        // Memory + Swap (clickable -> Memory Top 10 detail popover)
        memTitleLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
        memTitleLabel.textColor = .secondaryLabelColor
        memValueLabel.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
        memValueLabel.alignment = .right
        let memRow = NSStackView(views: [memTitleLabel, NSView(), memValueLabel])
        memRow.orientation = .horizontal
        memRow.alignment = .centerY
        memBar.translatesAutoresizingMaskIntoConstraints = false
        memBar.heightAnchor.constraint(equalToConstant: 5).isActive = true

        swapLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        swapLabel.textColor = .secondaryLabelColor
        swapLabel.isHidden = true

        let memContainer = NSStackView(views: [memRow, memBar, swapLabel])
        memContainer.orientation = .vertical
        memContainer.alignment = .leading
        memContainer.spacing = 4
        memRow.widthAnchor.constraint(equalTo: memContainer.widthAnchor).isActive = true
        memBar.widthAnchor.constraint(equalTo: memContainer.widthAnchor).isActive = true
        memContainer.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(memSectionClicked)))
        memContainer.toolTip = L("点击查看内存细分与 Top 10 进程", "Click to view Memory breakdown & Top 10 processes")

        // Disk + Live I/O (clickable -> Space & Cleanup)
        diskTitleLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
        diskTitleLabel.textColor = .secondaryLabelColor
        diskValueLabel.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
        diskValueLabel.alignment = .right
        let diskRow = NSStackView(views: [diskTitleLabel, NSView(), diskValueLabel])
        diskRow.orientation = .horizontal
        diskRow.alignment = .centerY
        diskBar.translatesAutoresizingMaskIntoConstraints = false
        diskBar.heightAnchor.constraint(equalToConstant: 5).isActive = true

        diskIOLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        diskIOLabel.textColor = .secondaryLabelColor

        let diskContainer = NSStackView(views: [diskRow, diskBar, diskIOLabel])
        diskContainer.orientation = .vertical
        diskContainer.alignment = .leading
        diskContainer.spacing = 3
        diskRow.widthAnchor.constraint(equalTo: diskContainer.widthAnchor).isActive = true
        diskBar.widthAnchor.constraint(equalTo: diskContainer.widthAnchor).isActive = true
        diskContainer.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(diskSectionClicked)))
        diskContainer.toolTip = L("点击查看硬盘 S.M.A.R.T. 健康详情", "Click to view Disk S.M.A.R.T. health details")

        let midSep = SoftSeparatorView(axis: .horizontal)

        // Dedicated, clearly separated subsystem rows: Network / Thermal+Fan / Battery / System
        let netRow = makeSubsystemRow(iconView: netIconView, symbol: "wifi", tint: .systemBlue, titleLabel: netTitleLabel, valueLabel: netValueLabel)
        let thermalRow = makeSubsystemRow(iconView: thermalIconView, symbol: "fanblades", tint: .systemTeal, titleLabel: thermalTitleLabel, valueLabel: thermalValueLabel)
        let batteryRow = makeSubsystemRow(iconView: batteryIconView, symbol: "battery.100", tint: .systemGreen, titleLabel: batteryTitleLabel, valueLabel: batteryValueLabel)
        self.batteryRowView = batteryRow
        let uptimeRow = makeSubsystemRow(iconView: uptimeIconView, symbol: "clock", tint: .secondaryLabelColor, titleLabel: uptimeTitleLabel, valueLabel: uptimeValueLabel)

        let subsystemsStack = NSStackView(views: [netRow, thermalRow, batteryRow, uptimeRow])
        subsystemsStack.orientation = .vertical
        subsystemsStack.alignment = .leading
        subsystemsStack.spacing = 5
        for r in [netRow, thermalRow, batteryRow, uptimeRow] {
            r.widthAnchor.constraint(equalTo: subsystemsStack.widthAnchor).isActive = true
        }

        let procSep = SoftSeparatorView(axis: .horizontal)

        // Top 5 Processes (click header -> open Top 10; click row -> process action menu)
        topHeaderLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
        topHeaderLabel.textColor = .secondaryLabelColor
        topHeaderLabel.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(topHeaderClicked)))
        topHeaderLabel.toolTip = L("点击展开 Top 10 进程详情", "Click to expand Top 10 processes")

        topModeSwitch.segmentStyle = .texturedRounded
        topModeSwitch.controlSize = .mini
        topModeSwitch.segmentCount = 2
        topModeSwitch.setLabel("CPU", forSegment: 0)
        topModeSwitch.setLabel(L("内存", "RAM"), forSegment: 1)
        topModeSwitch.selectedSegment = 0
        topModeSwitch.target = self
        topModeSwitch.action = #selector(topModeChanged)

        let topHeaderRow = NSStackView(views: [topHeaderLabel, NSView(), topModeSwitch])
        topHeaderRow.orientation = .horizontal
        topHeaderRow.alignment = .centerY

        var procRows: [NSView] = []
        for idx in 0..<Self.topProcessCount {
            let rank = NSTextField(labelWithString: "\(idx + 1).")
            rank.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
            rank.textColor = LiquidGlassTokens.readableSecondaryText
            rank.setContentHuggingPriority(.required, for: .horizontal)
            rank.widthAnchor.constraint(equalToConstant: 14).isActive = true

            let name = NSTextField(labelWithString: "—")
            name.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
            name.textColor = .labelColor
            name.lineBreakMode = .byTruncatingMiddle
            name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            let val = NSTextField(labelWithString: "")
            val.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
            val.textColor = .secondaryLabelColor
            val.alignment = .right
            val.setContentHuggingPriority(.required, for: .horizontal)

            topNameLabels.append(name)
            topValueLabels.append(val)

            let row = NSStackView(views: [rank, name, NSView(), val])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 4
            row.identifier = NSUserInterfaceItemIdentifier("topRow_\(idx)")
            row.toolTip = L("点击可定位进程路径或结束进程", "Click to reveal path or quit process")
            row.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(topRowClicked(_:))))
            topRowViews.append(row)
            procRows.append(row)
        }

        let stack = NSStackView(views: [
            header, headerSep,
            cpuContainer,
            memContainer,
            diskContainer,
            midSep,
            subsystemsStack,
            procSep,
            topHeaderRow
        ] + procRows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 7
        stack.setCustomSpacing(5, after: topHeaderRow)
        for row in procRows.dropLast() {
            stack.setCustomSpacing(4, after: row)
        }
        stack.translatesAutoresizingMaskIntoConstraints = false
        self.mainStack = stack

        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 13),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 15),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -15)
        ])
        for v in stack.arrangedSubviews {
            v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        applySettings()
    }

    private func makeSubsystemRow(
        iconView: NSImageView,
        symbol: String,
        tint: NSColor,
        titleLabel: NSTextField,
        valueLabel: NSTextField
    ) -> NSView {
        let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        iconView.contentTintColor = tint
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 15).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 14).isActive = true

        titleLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
        titleLabel.textColor = .secondaryLabelColor
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)

        valueLabel.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        valueLabel.textColor = .labelColor
        valueLabel.alignment = .right
        valueLabel.lineBreakMode = .byTruncatingTail
        valueLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let row = NSStackView(views: [iconView, titleLabel, spacer, valueLabel])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 5
        return row
    }

    /// Dynamically resizes panel height to fit content with zero wasted bottom space,
    /// keeping the top edge pinned on the desktop.
    private func updatePanelHeightToFit(anchorTop: Bool = true) {
        guard let mainStack else { return }
        widgetContentView.layoutSubtreeIfNeeded()
        let targetHeight = ceil(mainStack.fittingSize.height + 26)
        guard targetHeight > 120, abs(frame.height - targetHeight) > 1.5 else { return }
        var newFrame = frame
        if anchorTop {
            let topY = frame.maxY
            newFrame.origin.y = topY - targetHeight
        }
        newFrame.size.height = targetHeight
        setFrame(newFrame, display: true, animate: false)
    }

    private func updateLockIcon() {
        let locked = AppSettings.shared.desktopWidgetsLocked
        lockButton.image = NSImage(systemSymbolName: locked ? "lock.fill" : "lock.open", accessibilityDescription: nil)
        lockButton.contentTintColor = locked ? .controlAccentColor : .secondaryLabelColor
    }

    @objc private func toggleLock() {
        AppSettings.shared.desktopWidgetsLocked.toggle()
        updateLockIcon()
        FinderMotion.triggerSymbolFeedback(on: lockButton, kind: .pop)
    }

    @objc private func openSpaceClicked() {
        FinderMotion.triggerSymbolFeedback(on: spaceButton, kind: .bounce)
        onOpenSpaceCleanup?()
    }

    @objc private func topModeChanged() {
        topMode = SystemDetailMode(rawValue: topModeSwitch.selectedSegment) ?? .cpu
        if let lastSnapshot { render(lastSnapshot) }
    }

    @objc private func cpuSectionClicked() {
        toggleDetailPopover(mode: .cpu)
    }

    @objc private func memSectionClicked() {
        toggleDetailPopover(mode: .memory)
    }

    @objc private func diskSectionClicked() {
        toggleDetailPopover(mode: .disk)
    }

    @objc private func topHeaderClicked() {
        toggleDetailPopover(mode: topMode)
    }

    @objc private func topRowClicked(_ gesture: NSClickGestureRecognizer) {
        guard let rowView = gesture.view,
              let idx = topRowViews.firstIndex(of: rowView),
              let snap = lastSnapshot else { return }
        let list = topMode == .cpu ? snap.topCPUProcesses : snap.topMemoryProcesses
        guard list.indices.contains(idx) else { return }
        presentProcessMenu(for: list[idx], anchoredTo: rowView)
    }

    private func toggleDetailPopover(mode: SystemDetailMode) {
        if let existing = detailPanel, existing.isVisible {
            if existing.mode == mode {
                existing.dismiss()
                return
            }
            existing.setMode(mode)
            if let lastSnapshot { existing.render(lastSnapshot) }
            return
        }
        let panel = SystemDetailPopoverPanel(mode: mode)
        panel.onOpenDirectory = onOpenDirectory
        panel.onOpenSpaceCleanup = onOpenSpaceCleanup
        panel.onDismiss = { [weak self] in
            self?.detailPanel = nil
            self?.reconcileVisibility()
        }
        detailPanel = panel
        if let lastSnapshot { panel.render(lastSnapshot) }
        panel.present(relativeTo: self)
        reconcileVisibility()
    }

    private func presentProcessMenu(for process: SystemProcessUsage, anchoredTo view: NSView) {
        let target = ProcessMenuActionTarget(process: process, onOpenDirectory: onOpenDirectory)
        activeProcessMenuTarget = target
        let menu = Self.buildProcessMenu(for: process, target: target)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.height + 2), in: view)
    }

    fileprivate static func buildProcessMenu(for process: SystemProcessUsage, target: ProcessMenuActionTarget) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let header = NSMenuItem(title: "\(process.name)  (PID \(process.pid))", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        let reveal = NSMenuItem(title: L("在 Finder X 中定位", "Reveal in Finder X"), action: #selector(ProcessMenuActionTarget.revealInFinderX), keyEquivalent: "")
        reveal.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
        reveal.target = target
        menu.addItem(reveal)

        let copyPID = NSMenuItem(title: L("复制 PID (\(process.pid))", "Copy PID (\(process.pid))"), action: #selector(ProcessMenuActionTarget.copyPID), keyEquivalent: "")
        copyPID.image = NSImage(systemSymbolName: "number", accessibilityDescription: nil)
        copyPID.target = target
        menu.addItem(copyPID)

        let copyPath = NSMenuItem(title: L("复制路径", "Copy Path"), action: #selector(ProcessMenuActionTarget.copyPath), keyEquivalent: "")
        copyPath.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: nil)
        copyPath.target = target
        menu.addItem(copyPath)

        menu.addItem(.separator())
        if process.isSystemCritical {
            let locked = NSMenuItem(title: L("系统核心进程（已保护）", "System Critical Process (Protected)"), action: nil, keyEquivalent: "")
            locked.isEnabled = false
            menu.addItem(locked)
        } else {
            let quit = NSMenuItem(title: L("退出进程", "Quit Process"), action: #selector(ProcessMenuActionTarget.quitProcess), keyEquivalent: "")
            quit.image = NSImage(systemSymbolName: "xmark.circle", accessibilityDescription: nil)
            quit.target = target
            menu.addItem(quit)

            let forceQuit = NSMenuItem(title: L("强制结束…", "Force Quit…"), action: #selector(ProcessMenuActionTarget.forceQuitProcess), keyEquivalent: "")
            forceQuit.image = NSImage(systemSymbolName: "bolt.slash", accessibilityDescription: nil)
            forceQuit.target = target
            menu.addItem(forceQuit)
        }
        return menu
    }

    private func render(_ s: SystemTelemetrySnapshot) {
        let oldSwapHidden = swapLabel.isHidden
        let oldBatteryHidden = batteryRowView?.isHidden
        healthBadgeLabel.stringValue = "· \(s.healthScore) \(s.healthLabel)"
        healthBadgeLabel.textColor = s.healthScore >= 80 ? .systemGreen : (s.healthScore >= 60 ? .systemOrange : .systemRed)

        cpuValueLabel.stringValue = String(format: "%.0f%%", s.cpuPercent)
        cpuValueLabel.textColor = s.cpuPercent >= 80 ? .systemRed : (s.cpuPercent >= 55 ? .systemOrange : .labelColor)
        sparkline.values = s.cpuHistory

        var gpuParts: [String] = []
        if let gpu = s.gpuPercent {
            gpuParts.append(String(format: "GPU %.0f%%", gpu))
        }
        if let gTemp = s.gpuTempCelsius {
            gpuParts.append(String(format: "%.0f°C", gTemp))
        }
        gpuParts.append(L("\(s.cpuCoreCount)核 · \(s.chipModel)", "\(s.cpuCoreCount)c · \(s.chipModel)"))
        gpuLineLabel.stringValue = gpuParts.joined(separator: " · ")

        let usedStr = SystemTelemetrySnapshot.formatMemoryBytes(s.memoryUsedBytes)
        let totalStr = SystemTelemetrySnapshot.formatMemoryBytes(s.memoryTotalBytes)
        let memPct = Int(round(s.memoryFraction * 100))
        memTitleLabel.stringValue = "\(L("内存", "Memory")) · \(s.memoryPressure.title)"
        memValueLabel.stringValue = "\(usedStr) / \(totalStr) (\(memPct)%)"
        memBar.fraction = s.memoryFraction
        memBar.tintColor = s.memoryFraction >= 0.85 ? .systemRed : (s.memoryFraction >= 0.70 ? .systemOrange : .systemBlue)

        if s.swapUsedBytes > 64 * 1024 * 1024 {
            let swapUsed = SystemTelemetrySnapshot.formatMemoryBytes(s.swapUsedBytes)
            let swapTotal = SystemTelemetrySnapshot.formatMemoryBytes(s.swapTotalBytes)
            swapLabel.stringValue = L("Swap 交换：\(swapUsed) / \(swapTotal)", "Swap: \(swapUsed) / \(swapTotal)")
            swapLabel.isHidden = false
        } else {
            swapLabel.isHidden = true
        }

        let freeStr = FileItem.formattedSize(s.diskAvailableBytes)
        let diskPct = Int(round(s.diskUsedFraction * 100))
        if let dh = s.diskHealth {
            let badge = dh.shortBadgeText
            diskTitleLabel.stringValue = badge == "—"
                ? L("磁盘", "Disk")
                : "\(L("磁盘", "Disk")) · \(badge)"
            switch dh.smartStatus {
            case .failing:
                diskTitleLabel.textColor = .systemRed
            case .warning:
                diskTitleLabel.textColor = .systemOrange
            case .verified:
                diskTitleLabel.textColor = (dh.lifeRemainingPercent ?? 100) <= 20 ? .systemOrange : .systemGreen
            case .notSupported, .unknown:
                diskTitleLabel.textColor = .secondaryLabelColor
            }
            var tipParts: [String] = [dh.modelName, L("S.M.A.R.T.：\(dh.smartStatus.title)", "S.M.A.R.T.: \(dh.smartStatus.title)")]
            if let life = dh.lifeRemainingPercent {
                tipParts.append(L("剩余寿命 \(life)%", "Life \(life)%"))
            }
            if let temp = dh.temperatureCelsius {
                tipParts.append(String(format: "%.0f°C", temp))
            }
            if let tbw = dh.totalBytesWritten {
                tipParts.append(L("累计写入 \(DiskHealthSnapshot.formatDataVolume(tbw))", "TBW \(DiskHealthSnapshot.formatDataVolume(tbw))"))
            } else if let written = dh.sessionBytesWritten {
                tipParts.append(L("本次开机写入 \(DiskHealthSnapshot.formatDataVolume(written))", "Session W \(DiskHealthSnapshot.formatDataVolume(written))"))
            }
            diskTitleLabel.toolTip = tipParts.joined(separator: " · ")
        } else {
            diskTitleLabel.stringValue = L("磁盘", "Disk")
            diskTitleLabel.textColor = .secondaryLabelColor
            diskTitleLabel.toolTip = nil
        }
        diskValueLabel.stringValue = L("可用 \(freeStr) · 已用 \(diskPct)%", "\(freeStr) free · \(diskPct)%")
        diskBar.fraction = s.diskUsedFraction
        diskBar.tintColor = s.diskUsedFraction >= 0.90 ? .systemRed : (s.diskUsedFraction >= 0.80 ? .systemOrange : .systemTeal)
        let ioLine = L(
            "读 \(Self.formatRate(s.diskReadBytesPerSec)) · 写 \(Self.formatRate(s.diskWriteBytesPerSec))",
            "R \(Self.formatRate(s.diskReadBytesPerSec)) · W \(Self.formatRate(s.diskWriteBytesPerSec))"
        )
        if let dTemp = s.diskHealth?.temperatureCelsius {
            diskIOLabel.stringValue = String(format: "%.0f°C · %@", dTemp, ioLine)
        } else {
            diskIOLabel.stringValue = ioLine
        }

        // Network row
        let isEth = s.networkType.localizedCaseInsensitiveContains("eth") || s.networkType.contains("以太")
        let netCfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        netIconView.image = NSImage(systemSymbolName: isEth ? "network" : "wifi", accessibilityDescription: nil)?.withSymbolConfiguration(netCfg)
        netTitleLabel.stringValue = s.networkType
        netValueLabel.stringValue = "↓ \(Self.formatRate(s.netDownBytesPerSec))   ↑ \(Self.formatRate(s.netUpBytesPerSec))"

        // Thermal & Fan row
        var thermalParts: [String] = []
        if let temp = s.cpuTempCelsius {
            thermalParts.append(String(format: "%.0f°C", temp))
            thermalIconView.contentTintColor = temp >= 85 ? .systemRed : (temp >= 68 ? .systemOrange : .systemTeal)
        } else {
            thermalIconView.contentTintColor = .systemTeal
        }
        if let rpm = s.fanRPM {
            if let pct = s.fanPercent {
                thermalParts.append("\(rpm) RPM (\(pct)%)")
            } else {
                thermalParts.append("\(rpm) RPM")
            }
        }
        if thermalParts.isEmpty {
            let stateText: String
            switch s.thermalState {
            case .nominal: stateText = L("正常", "Nominal")
            case .fair: stateText = L("偏温", "Fair")
            case .serious: stateText = L("较热", "Serious")
            case .critical: stateText = L("过热", "Critical")
            @unknown default: stateText = L("正常", "Nominal")
            }
            thermalParts.append(stateText)
        }
        thermalValueLabel.stringValue = thermalParts.joined(separator: " · ")

        // Battery row
        if let pct = s.batteryPercent {
            let plugged = s.isCharging || s.isExternalPowerConnected
            let batSymbol: String = plugged ? "battery.100.bolt" : (pct >= 75 ? "battery.100" : (pct >= 40 ? "battery.50" : "battery.25"))
            batteryIconView.image = NSImage(systemSymbolName: batSymbol, accessibilityDescription: nil)?.withSymbolConfiguration(netCfg)
            batteryIconView.contentTintColor = pct <= 20 ? .systemRed : (plugged ? .systemGreen : .labelColor)

            var batParts = ["\(pct)%"]
            if let watts = s.batteryPowerWatts {
                batParts.append(String(format: "%.0fW", watts))
            } else if let sysW = s.systemPowerWatts {
                batParts.append(String(format: "%.0fW", sysW))
            } else if let adpW = s.adapterWatts {
                batParts.append("\(adpW)W")
            }
            if let health = s.batteryHealthPercent {
                batParts.append(L("健康 \(health)%", "H \(health)%"))
            }
            batteryValueLabel.stringValue = batParts.joined(separator: " · ")
            var tipParts: [String] = []
            if let c = s.batteryCycleCount { tipParts.append(L("循环 \(c) 次", "\(c) cycles")) }
            if let h = s.batteryHealthPercent { tipParts.append(L("健康度 \(h)%", "Health \(h)%")) }
            if let adp = s.adapterWatts { tipParts.append(L("电源适配器 \(adp)W", "Adapter \(adp)W")) }
            if let sysW = s.systemPowerWatts { tipParts.append(L(String(format: "整机功耗 %.1fW", sysW), String(format: "System %.1fW", sysW))) }
            batteryRowView?.toolTip = tipParts.joined(separator: " · ")
            batteryRowView?.isHidden = false
        } else {
            batteryRowView?.isHidden = true
        }

        // System load & uptime row
        uptimeValueLabel.stringValue = L(
            String(format: "负载 %.2f · 运行 %@", s.loadAverage1m, Self.formatUptime(s.uptimeSeconds)),
            String(format: "Load %.2f · Up %@", s.loadAverage1m, Self.formatUptime(s.uptimeSeconds))
        )

        // Top 5 Processes
        let list = topMode == .cpu ? s.topCPUProcesses : s.topMemoryProcesses
        for idx in 0..<Self.topProcessCount {
            if idx < list.count {
                let p = list[idx]
                topNameLabels[idx].stringValue = p.name
                topValueLabels[idx].stringValue = topMode == .cpu
                    ? String(format: "%.1f%%", p.cpuPercent)
                    : SystemTelemetrySnapshot.formatMemoryBytes(p.memoryBytes)
            } else {
                topNameLabels[idx].stringValue = "—"
                topValueLabels[idx].stringValue = ""
            }
        }

        if oldSwapHidden != swapLabel.isHidden || oldBatteryHidden != batteryRowView?.isHidden {
            updatePanelHeightToFit(anchorTop: true)
        }
    }

    private static func formatRate(_ bytesPerSec: Double) -> String {
        if bytesPerSec < 1024 {
            return String(format: "%.0f B/s", bytesPerSec)
        } else if bytesPerSec < 1024 * 1024 {
            return String(format: "%.1f KB/s", bytesPerSec / 1024.0)
        } else {
            return String(format: "%.1f MB/s", bytesPerSec / (1024.0 * 1024.0))
        }
    }

    private static func formatUptime(_ seconds: TimeInterval) -> String {
        let totalMinutes = Int(seconds) / 60
        let days = totalMinutes / (60 * 24)
        let hours = (totalMinutes % (60 * 24)) / 60
        let mins = totalMinutes % 60
        if days > 0 {
            return L("\(days)天 \(hours)时", "\(days)d \(hours)h")
        }
        if hours > 0 {
            return L("\(hours)时 \(mins)分", "\(hours)h \(mins)m")
        }
        return L("\(mins)分钟", "\(mins)m")
    }
}

// MARK: - System Detail Popover (CPU / Memory Top 10 + Disk Health Details)

@MainActor
private final class SystemDetailPopoverPanel: DesktopWidgetBasePanel, NSTableViewDataSource, NSTableViewDelegate {
    private(set) var mode: SystemDetailMode
    var onOpenDirectory: ((URL, [URL]) -> Void)?
    var onOpenSpaceCleanup: (() -> Void)?
    var onDismiss: (() -> Void)?

    private var processes: [SystemProcessUsage] = []
    private var lastSnapshot: SystemTelemetrySnapshot?
    private var activeMenuTarget: ProcessMenuActionTarget?
    private var localMonitor: Any?
    private var globalMonitor: Any?

    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let modeSwitch = NSSegmentedControl()
    private let closeButton = NSButton()
    private let summaryLabel = NSTextField(wrappingLabelWithString: "")
    private let scrollView = ColumnFittingScrollView()
    private let tableView = NSTableView()

    // Disk health detail view (shown when mode == .disk)
    private let diskDetailStack = NSStackView()
    private let diskModelLabel = NSTextField(labelWithString: "")
    private let diskMetaLabel = NSTextField(labelWithString: "")
    private let diskStatusBadge = NSTextField(labelWithString: "")
    private let diskMeterBar = VolumeCapacityBar()
    private var diskRowTitles: [String: NSTextField] = [:]
    private var diskRowValues: [String: NSTextField] = [:]
    private var diskRowViews: [String: NSView] = [:]

    private let activityBtn = SpacePillButton(title: L("打开活动监视器", "Activity Monitor"), symbol: "waveform.path.ecg", tone: .subtle)
    private let diskUtilityBtn = SpacePillButton(title: L("磁盘工具", "Disk Utility"), symbol: "internaldrive", tone: .subtle)
    private let spaceCleanupBtn = SpacePillButton(title: L("空间分析", "Space"), symbol: "chart.bar.xaxis", tone: .subtle)
    private let hintLabel = NSTextField(labelWithString: "")

    init(mode: SystemDetailMode) {
        self.mode = mode
        super.init(size: NSSize(width: 364, height: 408))
        level = .floating
        setupUI()
        setMode(mode)
    }

    func setMode(_ newMode: SystemDetailMode) {
        mode = newMode
        modeSwitch.selectedSegment = newMode.rawValue
        switch newMode {
        case .cpu:
            iconView.image = NSImage(systemSymbolName: "cpu", accessibilityDescription: nil)
            titleLabel.stringValue = L("CPU 详情 · Top 10", "CPU Details · Top 10")
        case .memory:
            iconView.image = NSImage(systemSymbolName: "memorychip", accessibilityDescription: nil)
            titleLabel.stringValue = L("内存详情 · Top 10", "Memory Details · Top 10")
        case .disk:
            iconView.image = NSImage(systemSymbolName: "internaldrive", accessibilityDescription: nil)
            titleLabel.stringValue = L("硬盘健康与存储", "Disk Health & Storage")
        }
        let isDisk = (newMode == .disk)
        scrollView.isHidden = isDisk
        diskDetailStack.isHidden = !isDisk
        hintLabel.isHidden = isDisk
        activityBtn.isHidden = isDisk
        spaceCleanupBtn.isHidden = !isDisk
        diskUtilityBtn.isHidden = !isDisk
        if isDisk {
            SystemMonitorService.shared.refreshDiskHealthNow()
        }
        if let lastSnapshot { render(lastSnapshot) }
    }

    func present(relativeTo anchor: NSWindow) {
        let screenFrame = anchor.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let gap: CGFloat = 12
        var x = anchor.frame.minX - frame.width - gap
        if x < screenFrame.minX + 12 {
            x = min(screenFrame.maxX - frame.width - 12, anchor.frame.maxX + gap)
        }
        let y = max(screenFrame.minY + 12, min(anchor.frame.maxY - frame.height, screenFrame.maxY - frame.height - 12))
        setFrameOrigin(NSPoint(x: x, y: y))
        alphaValue = 1
        orderFront(nil)
        FinderMotion.presentPanelSpring(widgetContentView, scaleFrom: 0.97, yOffset: 4)
        installOutsideClickMonitors(anchor: anchor)
    }

    func dismiss() {
        if let m = localMonitor { NSEvent.removeMonitor(m); localMonitor = nil }
        if let m = globalMonitor { NSEvent.removeMonitor(m); globalMonitor = nil }
        orderOut(nil)
        onDismiss?()
    }

    func render(_ s: SystemTelemetrySnapshot) {
        lastSnapshot = s
        switch mode {
        case .cpu:
            summaryLabel.stringValue = L(
                String(format: "总计 %.0f%% · 用户 %.0f%% · 系统 %.0f%% · 负载 %.2f", s.cpuPercent, s.cpuUserPercent, s.cpuSystemPercent, s.loadAverage1m),
                String(format: "Total %.0f%% · User %.0f%% · Sys %.0f%% · Load %.2f", s.cpuPercent, s.cpuUserPercent, s.cpuSystemPercent, s.loadAverage1m)
            )
            if processes != s.topCPUProcesses { processes = s.topCPUProcesses; tableView.reloadData() }
        case .memory:
            let appStr = SystemTelemetrySnapshot.formatMemoryBytes(s.memoryAppBytes)
            let wiredStr = SystemTelemetrySnapshot.formatMemoryBytes(s.memoryWiredBytes)
            let compStr = SystemTelemetrySnapshot.formatMemoryBytes(s.memoryCompressedBytes)
            var line = L("App \(appStr) · 联动 \(wiredStr) · 压缩 \(compStr)", "App \(appStr) · Wired \(wiredStr) · Compressed \(compStr)")
            if s.swapUsedBytes > 64 * 1024 * 1024 {
                line += " · Swap \(SystemTelemetrySnapshot.formatMemoryBytes(s.swapUsedBytes))"
            }
            summaryLabel.stringValue = line
            if processes != s.topMemoryProcesses { processes = s.topMemoryProcesses; tableView.reloadData() }
        case .disk:
            let freeStr = FileItem.formattedSize(s.diskAvailableBytes)
            let totalStr = FileItem.formattedSize(s.diskTotalBytes)
            let usedPct = Int(round(s.diskUsedFraction * 100))
            summaryLabel.stringValue = L(
                "可用 \(freeStr) / 共 \(totalStr)（已用 \(usedPct)%）· 读 \(SystemTelemetrySnapshot.formatRate(s.diskReadBytesPerSec)) · 写 \(SystemTelemetrySnapshot.formatRate(s.diskWriteBytesPerSec))",
                "\(freeStr) free / \(totalStr) (\(usedPct)% used) · R \(SystemTelemetrySnapshot.formatRate(s.diskReadBytesPerSec)) · W \(SystemTelemetrySnapshot.formatRate(s.diskWriteBytesPerSec))"
            )
            renderDiskDetails(s)
        }
    }

    private func renderDiskDetails(_ s: SystemTelemetrySnapshot) {
        diskMeterBar.fraction = s.diskUsedFraction
        diskMeterBar.tintColor = s.diskUsedFraction >= 0.90 ? .systemRed : (s.diskUsedFraction >= 0.80 ? .systemOrange : .systemTeal)

        guard let dh = s.diskHealth else {
            diskModelLabel.stringValue = L("内置磁盘", "Internal Disk")
            diskMetaLabel.stringValue = FileItem.formattedSize(s.diskTotalBytes)
            diskStatusBadge.stringValue = L("读取中…", "Reading…")
            diskStatusBadge.textColor = .secondaryLabelColor
            for lbl in diskRowValues.values { lbl.stringValue = "—" }
            return
        }

        diskModelLabel.stringValue = dh.modelName
        var metaParts: [String] = []
        if dh.isSolidState { metaParts.append("SSD") }
        if let proto = dh.protocolName, !proto.isEmpty { metaParts.append(proto) }
        if let fw = dh.firmwareRevision, !fw.isEmpty { metaParts.append(L("固件 \(fw)", "FW \(fw)")) }
        diskMetaLabel.stringValue = metaParts.joined(separator: " · ")

        diskStatusBadge.stringValue = dh.smartStatus.title
        switch dh.smartStatus {
        case .verified: diskStatusBadge.textColor = .systemGreen
        case .warning: diskStatusBadge.textColor = .systemOrange
        case .failing: diskStatusBadge.textColor = .systemRed
        case .notSupported, .unknown: diskStatusBadge.textColor = .secondaryLabelColor
        }

        diskRowValues["temp"]?.stringValue = dh.temperatureCelsius.map { String(format: "%.0f°C", $0) } ?? "—"

        if dh.hasDetailedSMART {
            diskRowViews["life"]?.isHidden = false
            diskRowViews["spare"]?.isHidden = false
            diskRowViews["hours"]?.isHidden = false
            diskRowTitles["written"]?.stringValue = L("累计写入 (TBW)", "Data Written (TBW)")
            diskRowTitles["read"]?.stringValue = L("累计读取", "Data Read")
            diskRowTitles["errors"]?.stringValue = L("异常断电 / 介质错误", "Unsafe Shutdowns / Errors")

            if let life = dh.lifeRemainingPercent, let used = dh.percentageUsed {
                diskRowValues["life"]?.stringValue = L("\(life)%（已损耗 \(used)%）", "\(life)% (\(used)% used)")
                diskRowValues["life"]?.textColor = life <= 20 ? .systemOrange : .systemGreen
            } else {
                diskRowValues["life"]?.stringValue = "—"
                diskRowValues["life"]?.textColor = .labelColor
            }
            if let spare = dh.availableSparePercent {
                diskRowValues["spare"]?.stringValue = "\(spare)%"
            } else {
                diskRowValues["spare"]?.stringValue = "—"
            }
            diskRowValues["written"]?.stringValue = dh.totalBytesWritten.map { DiskHealthSnapshot.formatDataVolume($0) } ?? "—"
            diskRowValues["read"]?.stringValue = dh.totalBytesRead.map { DiskHealthSnapshot.formatDataVolume($0) } ?? "—"
            diskRowValues["hours"]?.stringValue = dh.powerOnHours.map { DiskHealthSnapshot.formatHours($0) } ?? "—"
            if let unsafe = dh.unsafeShutdowns, let errs = dh.mediaErrors {
                diskRowValues["errors"]?.stringValue = L("\(unsafe) 次 / \(errs)", "\(unsafe) / \(errs)")
                diskRowValues["errors"]?.textColor = errs > 0 ? .systemRed : .labelColor
            } else {
                diskRowValues["errors"]?.stringValue = "—"
                diskRowValues["errors"]?.textColor = .labelColor
            }
        } else {
            diskRowViews["life"]?.isHidden = true
            diskRowViews["spare"]?.isHidden = true
            diskRowViews["hours"]?.isHidden = true
            diskRowTitles["written"]?.stringValue = L("本次开机写入", "Session Written")
            diskRowTitles["read"]?.stringValue = L("本次开机读取", "Session Read")
            diskRowTitles["errors"]?.stringValue = L("I/O 错误 / 重试", "I/O Errors / Retries")

            diskRowValues["written"]?.stringValue = dh.sessionBytesWritten.map { DiskHealthSnapshot.formatDataVolume($0) } ?? "—"
            diskRowValues["read"]?.stringValue = dh.sessionBytesRead.map { DiskHealthSnapshot.formatDataVolume($0) } ?? "—"
            if let rErr = dh.ioReadErrors, let wErr = dh.ioWriteErrors, let ret = dh.ioRetries {
                let totalErr = rErr + wErr
                diskRowValues["errors"]?.stringValue = L("\(totalErr) 次 / \(ret) 次", "\(totalErr) / \(ret)")
                diskRowValues["errors"]?.textColor = totalErr > 0 ? .systemRed : .systemGreen
            } else {
                diskRowValues["errors"]?.stringValue = "—"
                diskRowValues["errors"]?.textColor = .labelColor
            }
        }

        if let trim = dh.trimSupported {
            diskRowViews["trim"]?.isHidden = false
            diskRowValues["trim"]?.stringValue = trim ? L("已开启", "Enabled") : L("未开启", "Disabled")
        } else {
            diskRowViews["trim"]?.isHidden = true
        }
        diskRowValues["source"]?.stringValue = dh.dataSource
    }

    private func installOutsideClickMonitors(anchor: NSWindow) {
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, self.isVisible else { return event }
            if event.window === self || event.window === anchor { return event }
            self.dismiss()
            return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isVisible else { return }
                let pt = NSEvent.mouseLocation
                if !self.frame.contains(pt) && !anchor.frame.contains(pt) {
                    self.dismiss()
                }
            }
        }
    }

    private func setupUI() {
        let root = widgetContentView

        iconView.contentTintColor = .controlAccentColor
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 15).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 15).isActive = true

        titleLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .semibold)
        titleLabel.textColor = .labelColor

        modeSwitch.segmentStyle = .texturedRounded
        modeSwitch.controlSize = .mini
        modeSwitch.segmentCount = 3
        modeSwitch.setLabel("CPU", forSegment: 0)
        modeSwitch.setLabel(L("内存", "RAM"), forSegment: 1)
        modeSwitch.setLabel(L("磁盘", "Disk"), forSegment: 2)
        modeSwitch.target = self
        modeSwitch.action = #selector(modeSwitchChanged)

        closeButton.isBordered = false
        closeButton.bezelStyle = .inline
        closeButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: L("关闭", "Close"))
        closeButton.imagePosition = .imageOnly
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.target = self
        closeButton.action = #selector(closeClicked)
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.widthAnchor.constraint(equalToConstant: 18).isActive = true
        closeButton.heightAnchor.constraint(equalToConstant: 18).isActive = true

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let header = NSStackView(views: [iconView, titleLabel, spacer, modeSwitch, closeButton])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 6
        header.translatesAutoresizingMaskIntoConstraints = false

        let topSep = SoftSeparatorView(axis: .horizontal)
        topSep.translatesAutoresizingMaskIntoConstraints = false

        summaryLabel.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        summaryLabel.textColor = .secondaryLabelColor
        summaryLabel.maximumNumberOfLines = 2
        summaryLabel.translatesAutoresizingMaskIntoConstraints = false

        let nameCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("procName"))
        nameCol.width = 236
        nameCol.minWidth = 140
        nameCol.resizingMask = .autoresizingMask

        let valCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("procVal"))
        valCol.width = 84
        valCol.minWidth = 76
        valCol.maxWidth = 90
        valCol.resizingMask = []

        tableView.addTableColumn(nameCol)
        tableView.addTableColumn(valCol)
        tableView.columnAutoresizingStyle = .noColumnAutoresizing
        tableView.intercellSpacing = NSSize(width: 4, height: 0)
        tableView.headerView = nil
        tableView.style = .plain
        tableView.selectionHighlightStyle = .none
        tableView.rowHeight = 27
        tableView.backgroundColor = .clear
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(tableRowClicked)

        scrollView.documentView = tableView
        scrollView.onViewportWidthChange = { [weak self] in
            guard let self else { return }
            MaintenanceTableColumnFit.apply(to:self.tableView,viewport:self.scrollView.contentView.bounds.width,
                primaryID:"procName",primaryMinimum:100,fixed:[
                    .init(id:"procVal",preferred:84,minimum:76)])
        }
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        setupDiskDetailView()
        diskDetailStack.isHidden = true
        diskDetailStack.translatesAutoresizingMaskIntoConstraints = false

        let bottomSep = SoftSeparatorView(axis: .horizontal)
        bottomSep.translatesAutoresizingMaskIntoConstraints = false

        activityBtn.target = self
        activityBtn.action = #selector(openActivityMonitorClicked)

        spaceCleanupBtn.target = self
        spaceCleanupBtn.action = #selector(openSpaceCleanupClicked)

        diskUtilityBtn.target = self
        diskUtilityBtn.action = #selector(openDiskUtilityClicked)

        hintLabel.font = .systemFont(ofSize: 10)
        hintLabel.textColor = .secondaryLabelColor
        hintLabel.stringValue = L("点击进程可定位或结束", "Click a process for actions")

        let footer = NSStackView(views: [hintLabel, spaceCleanupBtn, NSView(), activityBtn, diskUtilityBtn])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 6
        footer.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(header)
        root.addSubview(topSep)
        root.addSubview(summaryLabel)
        root.addSubview(scrollView)
        root.addSubview(diskDetailStack)
        root.addSubview(bottomSep)
        root.addSubview(footer)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),

            topSep.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 8),
            topSep.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            topSep.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            topSep.heightAnchor.constraint(equalToConstant: 1),

            summaryLabel.topAnchor.constraint(equalTo: topSep.bottomAnchor, constant: 7),
            summaryLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            summaryLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),

            scrollView.topAnchor.constraint(equalTo: summaryLabel.bottomAnchor, constant: 6),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            scrollView.bottomAnchor.constraint(equalTo: bottomSep.topAnchor, constant: -6),

            diskDetailStack.topAnchor.constraint(equalTo: summaryLabel.bottomAnchor, constant: 10),
            diskDetailStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            diskDetailStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            diskDetailStack.bottomAnchor.constraint(lessThanOrEqualTo: bottomSep.topAnchor, constant: -8),

            bottomSep.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            bottomSep.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            bottomSep.heightAnchor.constraint(equalToConstant: 1),
            bottomSep.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -8),

            footer.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            footer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            footer.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -11)
        ])
    }

    private func setupDiskDetailView() {
        diskModelLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .semibold)
        diskModelLabel.textColor = .labelColor
        diskModelLabel.lineBreakMode = .byTruncatingMiddle

        diskMetaLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        diskMetaLabel.textColor = .secondaryLabelColor
        diskMetaLabel.lineBreakMode = .byTruncatingTail

        let modelCol = NSStackView(views: [diskModelLabel, diskMetaLabel])
        modelCol.orientation = .vertical
        modelCol.alignment = .leading
        modelCol.spacing = 2

        diskStatusBadge.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
        diskStatusBadge.alignment = .right
        diskStatusBadge.setContentHuggingPriority(.required, for: .horizontal)

        let sp = NSView()
        sp.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let modelRow = NSStackView(views: [modelCol, sp, diskStatusBadge])
        modelRow.orientation = .horizontal
        modelRow.alignment = .centerY

        diskMeterBar.translatesAutoresizingMaskIntoConstraints = false
        diskMeterBar.heightAnchor.constraint(equalToConstant: 6).isActive = true

        let midSep = SoftSeparatorView(axis: .horizontal)

        diskDetailStack.orientation = .vertical
        diskDetailStack.alignment = .leading
        diskDetailStack.spacing = 8
        diskDetailStack.addArrangedSubview(modelRow)
        diskDetailStack.addArrangedSubview(diskMeterBar)
        diskDetailStack.addArrangedSubview(midSep)

        let rows: [(key: String, title: String)] = [
            ("life", L("预估剩余寿命", "Estimated Life")),
            ("temp", L("硬盘温度", "Temperature")),
            ("spare", L("可用备用空间", "Available Spare")),
            ("written", L("累计写入 (TBW)", "Data Written")),
            ("read", L("累计读取", "Data Read")),
            ("hours", L("通电时长", "Power-On Hours")),
            ("errors", L("I/O 错误 / 重试", "I/O Errors / Retries")),
            ("trim", L("TRIM 支持", "TRIM Support")),
            ("source", L("数据来源", "Source"))
        ]
        for row in rows {
            let kLbl = NSTextField(labelWithString: row.title)
            kLbl.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
            kLbl.textColor = .secondaryLabelColor
            diskRowTitles[row.key] = kLbl

            let vLbl = NSTextField(labelWithString: "—")
            vLbl.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
            vLbl.textColor = .labelColor
            vLbl.alignment = .right
            diskRowValues[row.key] = vLbl

            let rSp = NSView()
            rSp.setContentHuggingPriority(.defaultLow, for: .horizontal)
            let line = NSStackView(views: [kLbl, rSp, vLbl])
            line.orientation = .horizontal
            line.alignment = .centerY
            diskRowViews[row.key] = line
            diskDetailStack.addArrangedSubview(line)
        }

        for v in diskDetailStack.arrangedSubviews {
            v.widthAnchor.constraint(equalTo: diskDetailStack.widthAnchor).isActive = true
        }
    }

    @objc private func modeSwitchChanged() {
        setMode(SystemDetailMode(rawValue: modeSwitch.selectedSegment) ?? .cpu)
    }

    @objc private func closeClicked() {
        dismiss()
    }

    @objc private func openActivityMonitorClicked() {
        SystemMonitorService.openActivityMonitor()
        dismiss()
    }

    @objc private func openSpaceCleanupClicked() {
        dismiss()
        onOpenSpaceCleanup?()
    }

    @objc private func openDiskUtilityClicked() {
        SystemMonitorService.openDiskUtility()
        dismiss()
    }

    @objc private func tableRowClicked() {
        let row = tableView.clickedRow
        guard processes.indices.contains(row) else { return }
        let proc = processes[row]
        let target = ProcessMenuActionTarget(process: proc, onOpenDirectory: onOpenDirectory)
        activeMenuTarget = target
        let menu = SystemMonitorWidgetPanel.buildProcessMenu(for: proc, target: target)
        let rect = tableView.rect(ofRow: row)
        menu.popUp(positioning: nil, at: NSPoint(x: rect.minX + 12, y: rect.maxY), in: tableView)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { processes.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard processes.indices.contains(row), let id = tableColumn?.identifier else { return nil }
        let p = processes[row]

        if id.rawValue == "procName" {
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                let v = NSTableCellView()
                v.identifier = id
                let iv = NSImageView()
                iv.translatesAutoresizingMaskIntoConstraints = false
                let tf = NSTextField(labelWithString: "")
                tf.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
                tf.textColor = .labelColor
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
            cell.imageView?.image = FileIconCache.shared.asyncIcon(forPath: p.revealURL.path, pointSize: 16) { [weak self] in
                self?.scheduleVisibleIconReload()
            }
            cell.textField?.stringValue = p.name
            cell.toolTip = "\(p.name) (PID \(p.pid))\n\(p.revealURL.path)"
            return cell
        }

        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
            let v = NSTableCellView()
            v.identifier = id
            let tf = NSTextField(labelWithString: "")
            tf.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
            tf.textColor = .secondaryLabelColor
            tf.alignment = .right
            tf.lineBreakMode = .byClipping
            tf.translatesAutoresizingMaskIntoConstraints = false
            v.addSubview(tf)
            v.textField = tf
            NSLayoutConstraint.activate([
                tf.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 2),
                tf.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -4),
                tf.centerYAnchor.constraint(equalTo: v.centerYAnchor)
            ])
            return v
        }()
        cell.textField?.stringValue = mode == .cpu
            ? String(format: "%.1f%%", p.cpuPercent)
            : SystemTelemetrySnapshot.formatMemoryBytes(p.memoryBytes)
        return cell
    }

    private var iconReloadScheduled = false

    private func scheduleVisibleIconReload() {
        guard !iconReloadScheduled else { return }
        iconReloadScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in
            guard let self else { return }
            self.iconReloadScheduled = false
            let visible = self.tableView.rows(in: self.tableView.visibleRect)
            guard visible.length > 0 else { return }
            let rows = IndexSet(integersIn: visible.location..<(visible.location + visible.length))
            self.tableView.reloadData(forRowIndexes: rows, columnIndexes: IndexSet(integer: 0))
        }
    }
}

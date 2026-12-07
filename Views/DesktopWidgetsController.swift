import AppKit
import Foundation

// MARK: - Desktop Widgets Manager

@MainActor
final class DesktopWidgetsController {
    static let shared = DesktopWidgetsController()

    var onOpenSpaceCleanup: ((URL) -> Void)?
    var onOpenDirectory: ((URL, [URL]) -> Void)?

    private var monitorPanel: SystemMonitorWidgetPanel?
    private var boxPanel: DesktopBoxWidgetPanel?

    private init() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsDidChange), name: .appSettingsDidChange, object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func refresh() {
        let s = AppSettings.shared
        guard s.desktopWidgetsEnabled else {
            hideAll()
            return
        }

        let shouldHideNativeIcons = s.showDesktopBoxWidget && s.hideNativeDesktopIcons
        NativeDesktopIconsController.sync(shouldHide: shouldHideNativeIcons)

        if s.showSystemMonitorWidget {
            if monitorPanel == nil {
                let panel = SystemMonitorWidgetPanel()
                panel.onOpenSpaceCleanup = { [weak self] in
                    self?.onOpenSpaceCleanup?(URL(fileURLWithPath: "/"))
                }
                panel.onOpenDirectory = { [weak self] dir, sel in
                    self?.onOpenDirectory?(dir, sel)
                }
                monitorPanel = panel
            }
            monitorPanel?.applySettings()
            monitorPanel?.orderFront(nil)
        } else {
            monitorPanel?.stopAndClose()
            monitorPanel = nil
        }

        if s.showDesktopBoxWidget {
            if boxPanel == nil {
                let panel = DesktopBoxWidgetPanel()
                panel.onOpenInFinderX = { [weak self] dir, sel in
                    self?.onOpenDirectory?(dir, sel)
                }
                boxPanel = panel
            }
            boxPanel?.applySettings()
            boxPanel?.orderFront(nil)
        } else {
            boxPanel?.stopAndClose()
            boxPanel = nil
        }
    }

    func hideAll(restoreDesktopIconsSync: Bool = false) {
        monitorPanel?.stopAndClose()
        monitorPanel = nil
        boxPanel?.stopAndClose()
        boxPanel = nil
        if restoreDesktopIconsSync {
            NativeDesktopIconsController.restoreIfHiddenSync()
        } else {
            NativeDesktopIconsController.sync(shouldHide: false)
        }
    }

    func resetPositions() {
        AppSettings.shared.resetDesktopWidgetPositions()
        monitorPanel?.resetToDefaultPosition()
        boxPanel?.resetToDefaultPosition()
    }

    @objc private func settingsDidChange() {
        refresh()
    }
}

// MARK: - Pure Native Liquid Glass Desktop Widget Base Panel

@MainActor
private final class AdaptiveGlassContentView: NSView {
    var onAppearanceChanged: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChanged?()
    }
}

@MainActor
private class DesktopWidgetBasePanel: NSPanel {
    /// Subclasses add all UI views into `widgetContentView`.
    let widgetContentView = AdaptiveGlassContentView()
    private let scrimView = NSView()
    private var glassHostView: NSView?
    private var fallbackVisualEffect: NSVisualEffectView?
    private var dragStartMouseLocation: NSPoint?
    private var dragStartWindowOrigin: NSPoint?
    private static let widgetCornerRadius: CGFloat = 22

    init(size: NSSize) {
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        let desktopLevel = Int(CGWindowLevelForKey(.desktopIconWindow)) + 1
        level = NSWindow.Level(rawValue: desktopLevel)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovable = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false

        let root = NSView(frame: NSRect(origin: .zero, size: size))
        root.wantsLayer = true
        contentView = root

        widgetContentView.translatesAutoresizingMaskIntoConstraints = false
        widgetContentView.wantsLayer = true
        widgetContentView.onAppearanceChanged = { [weak self] in
            self?.updateGlassAppearance()
        }

        scrimView.translatesAutoresizingMaskIntoConstraints = false
        scrimView.wantsLayer = true
        scrimView.layer?.cornerRadius = Self.widgetCornerRadius
        scrimView.layer?.masksToBounds = true
        widgetContentView.addSubview(scrimView)
        NSLayoutConstraint.activate([
            scrimView.topAnchor.constraint(equalTo: widgetContentView.topAnchor),
            scrimView.bottomAnchor.constraint(equalTo: widgetContentView.bottomAnchor),
            scrimView.leadingAnchor.constraint(equalTo: widgetContentView.leadingAnchor),
            scrimView.trailingAnchor.constraint(equalTo: widgetContentView.trailingAnchor)
        ])

        // Use native macOS 26 NSGlassEffectView (.regular adaptive style so dark mode text never washes out
        // on bright wallpapers, nor flashes bright white when clicked); fall back to .hudWindow on macOS 13–15.
        if let nativeGlass = GlassSurfaceView.makeNativeEffect(
            cornerRadius: Self.widgetCornerRadius,
            content: widgetContentView,
            usesClearStyle: false
        ) {
            nativeGlass.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(nativeGlass)
            NSLayoutConstraint.activate([
                nativeGlass.topAnchor.constraint(equalTo: root.topAnchor),
                nativeGlass.bottomAnchor.constraint(equalTo: root.bottomAnchor),
                nativeGlass.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                nativeGlass.trailingAnchor.constraint(equalTo: root.trailingAnchor)
            ])
            glassHostView = nativeGlass
        } else {
            let visual = NSVisualEffectView()
            visual.material = .hudWindow
            visual.blendingMode = .behindWindow
            visual.state = .active
            visual.wantsLayer = true
            visual.layer?.cornerRadius = Self.widgetCornerRadius
            visual.layer?.masksToBounds = true
            visual.layer?.borderWidth = 1
            visual.translatesAutoresizingMaskIntoConstraints = false
            visual.addSubview(widgetContentView)
            root.addSubview(visual)
            NSLayoutConstraint.activate([
                visual.topAnchor.constraint(equalTo: root.topAnchor),
                visual.bottomAnchor.constraint(equalTo: root.bottomAnchor),
                visual.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                visual.trailingAnchor.constraint(equalTo: root.trailingAnchor),

                widgetContentView.topAnchor.constraint(equalTo: visual.topAnchor),
                widgetContentView.bottomAnchor.constraint(equalTo: visual.bottomAnchor),
                widgetContentView.leadingAnchor.constraint(equalTo: visual.leadingAnchor),
                widgetContentView.trailingAnchor.constraint(equalTo: visual.trailingAnchor)
            ])
            fallbackVisualEffect = visual
        }
        updateGlassAppearance()
    }

    // Keep non-activating so clicking the widget never illuminates the glass or washes out dark mode text.
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func updateGlassAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            // Subtle dark scrim in Dark Mode guarantees crisp white-text readability even over bright wallpapers
            scrimView.layer?.backgroundColor = (isDark
                ? NSColor.black.withAlphaComponent(0.38)
                : NSColor.white.withAlphaComponent(0.14)).cgColor
            if let fallbackVisualEffect {
                fallbackVisualEffect.layer?.borderColor = (isDark
                    ? NSColor.white.withAlphaComponent(0.20)
                    : NSColor.black.withAlphaComponent(0.12)).cgColor
            }
        }
    }

    func saveOrigin(_ origin: NSPoint) {}

    override func mouseDown(with event: NSEvent) {
        guard !AppSettings.shared.desktopWidgetsLocked else {
            super.mouseDown(with: event)
            return
        }
        let local = contentView?.convert(event.locationInWindow, from: nil) ?? .zero
        let headerHeight: CGFloat = 44
        if let h = contentView?.bounds.height, local.y >= h - headerHeight {
            dragStartMouseLocation = NSEvent.mouseLocation
            dragStartWindowOrigin = frame.origin
            return
        }
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let startMouse = dragStartMouseLocation,
              let startOrigin = dragStartWindowOrigin,
              !AppSettings.shared.desktopWidgetsLocked else {
            super.mouseDragged(with: event)
            return
        }
        let now = NSEvent.mouseLocation
        let nextOrigin = NSPoint(
            x: startOrigin.x + (now.x - startMouse.x),
            y: startOrigin.y + (now.y - startMouse.y)
        )
        setFrameOrigin(nextOrigin)
    }

    override func mouseUp(with event: NSEvent) {
        if dragStartMouseLocation != nil {
            dragStartMouseLocation = nil
            dragStartWindowOrigin = nil
            saveOrigin(frame.origin)
            return
        }
        super.mouseUp(with: event)
    }
}

// MARK: - Sparkline View

private final class CPUSparklineView: NSView {
    var values: [Double] = [] {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard values.count >= 2 else { return }

        let bounds = self.bounds.insetBy(dx: 1, dy: 2)
        guard bounds.width > 4, bounds.height > 4 else { return }

        let linePath = NSBezierPath()
        let fillPath = NSBezierPath()
        let step = bounds.width / CGFloat(max(values.count - 1, 1))

        for (i, val) in values.enumerated() {
            let x = bounds.minX + CGFloat(i) * step
            let clamped = CGFloat(min(100, max(0, val))) / 100.0
            let y = bounds.minY + clamped * bounds.height
            let pt = NSPoint(x: x, y: y)
            if i == 0 {
                linePath.move(to: pt)
                fillPath.move(to: NSPoint(x: x, y: bounds.minY))
                fillPath.line(to: pt)
            } else {
                linePath.line(to: pt)
                fillPath.line(to: pt)
            }
        }
        fillPath.line(to: NSPoint(x: bounds.maxX, y: bounds.minY))
        fillPath.close()

        let accent = NSColor.controlAccentColor
        let gradient = NSGradient(
            starting: accent.withAlphaComponent(0.38),
            ending: accent.withAlphaComponent(0.04)
        )
        gradient?.draw(in: fillPath, angle: 270)

        accent.withAlphaComponent(0.95).setStroke()
        linePath.lineWidth = 1.8
        linePath.lineJoinStyle = .round
        linePath.stroke()
    }
}

// MARK: - Mini Progress Bar

private final class WidgetMeterBar: NSView {
    var fraction: Double = 0 {
        didSet { needsDisplay = true }
    }
    var tintColor: NSColor = .controlAccentColor {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = bounds.height / 2
        let bg = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        NSColor.labelColor.withAlphaComponent(0.14).setFill()
        bg.fill()

        let clamped = CGFloat(min(1, max(0, fraction)))
        let fillWidth = max(bounds.height, bounds.width * clamped)
        if clamped > 0.005 {
            let fillRect = NSRect(x: 0, y: 0, width: min(bounds.width, fillWidth), height: bounds.height)
            let fill = NSBezierPath(roundedRect: fillRect, xRadius: radius, yRadius: radius)
            tintColor.setFill()
            fill.fill()
        }
    }
}

// MARK: - Widget 1: System Monitor Desktop Card

@MainActor
private enum SystemDetailMode: Int {
    case cpu = 0
    case memory = 1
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
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("确定强制结束进程“\(process.name)”？", "Force Quit “\(process.name)”?")
        alert.informativeText = L("PID \(process.pid) 将立即终止，未保存的数据可能会丢失。", "PID \(process.pid) will terminate immediately and unsaved work may be lost.")
        alert.addButton(withTitle: L("强制结束", "Force Quit"))
        alert.addButton(withTitle: L("取消", "Cancel"))
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            SystemMonitorService.terminateProcess(process, force: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                SystemMonitorService.shared.refreshProcessesNow()
            }
        }
    }
}

@MainActor
private final class SystemMonitorWidgetPanel: DesktopWidgetBasePanel {
    var onOpenSpaceCleanup: (() -> Void)?
    var onOpenDirectory: ((URL, [URL]) -> Void)?

    private var telemetryToken: UUID?
    private var lastSnapshot: SystemTelemetrySnapshot?
    private var topMode: SystemDetailMode = .cpu
    private var detailPanel: SystemDetailPopoverPanel?
    private var activeProcessMenuTarget: ProcessMenuActionTarget?

    private let titleLabel = NSTextField(labelWithString: "")
    private let lockButton = NSButton()
    private let spaceButton = NSButton()

    private let cpuTitleLabel = NSTextField(labelWithString: "CPU")
    private let cpuValueLabel = NSTextField(labelWithString: "—")
    private let sparkline = CPUSparklineView()

    private let memTitleLabel = NSTextField(labelWithString: "")
    private let memValueLabel = NSTextField(labelWithString: "—")
    private let memBar = WidgetMeterBar()
    private let swapLabel = NSTextField(labelWithString: "")

    private let diskTitleLabel = NSTextField(labelWithString: "")
    private let diskValueLabel = NSTextField(labelWithString: "—")
    private let diskBar = WidgetMeterBar()

    private let netLabel = NSTextField(labelWithString: "↓ 0 KB/s   ↑ 0 KB/s")
    private let thermalPill = NSTextField(labelWithString: "")
    private let batteryPill = NSTextField(labelWithString: "")
    private let uptimeLoadLabel = NSTextField(labelWithString: "")

    private let topHeaderLabel = NSTextField(labelWithString: "")
    private let topModeSwitch = NSSegmentedControl()
    private var topRowViews: [NSView] = []
    private var topNameLabels: [NSTextField] = []
    private var topValueLabels: [NSTextField] = []

    init() {
        super.init(size: NSSize(width: 288, height: 344))
        setupContent()
        restoreOrDefaultPosition()
        telemetryToken = SystemMonitorService.shared.subscribe { [weak self] snap in
            self?.lastSnapshot = snap
            self?.render(snap)
            self?.detailPanel?.render(snap)
        }
    }

    func stopAndClose() {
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
        topHeaderLabel.stringValue = L("占用排行", "Top Processes")
        topModeSwitch.setLabel("CPU", forSegment: 0)
        topModeSwitch.setLabel(L("内存", "RAM"), forSegment: 1)
        updateLockIcon()
        if let lastSnapshot { render(lastSnapshot) }
    }

    func resetToDefaultPosition() {
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = NSPoint(x: visible.maxX - frame.width - 24, y: visible.maxY - frame.height - 24)
        setFrameOrigin(origin)
    }

    private func restoreOrDefaultPosition() {
        if let saved = AppSettings.shared.systemMonitorWidgetOrigin {
            setFrameOrigin(saved)
        } else {
            resetToDefaultPosition()
        }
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

        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor

        configureMiniButton(lockButton, symbol: "lock.open", tooltip: L("锁定 / 解锁位置", "Lock / Unlock Position"), action: #selector(toggleLock))
        configureMiniButton(spaceButton, symbol: "chart.bar.xaxis", tooltip: L("打开空间与清理", "Open Space & Cleanup"), action: #selector(openSpaceClicked))

        let headerSpacer = NSView()
        headerSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let header = NSStackView(views: [icon, titleLabel, headerSpacer, spaceButton, lockButton])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 6

        let headerSep = NSBox()
        headerSep.boxType = .separator

        // CPU row + sparkline (clickable -> CPU Top 10 detail popover)
        cpuTitleLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        cpuTitleLabel.textColor = .secondaryLabelColor
        cpuValueLabel.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .bold)
        cpuValueLabel.alignment = .right
        let cpuRow = NSStackView(views: [cpuTitleLabel, NSView(), cpuValueLabel])
        cpuRow.orientation = .horizontal
        cpuRow.alignment = .centerY

        sparkline.translatesAutoresizingMaskIntoConstraints = false
        sparkline.heightAnchor.constraint(equalToConstant: 30).isActive = true

        let cpuContainer = NSStackView(views: [cpuRow, sparkline])
        cpuContainer.orientation = .vertical
        cpuContainer.alignment = .leading
        cpuContainer.spacing = 3
        cpuRow.widthAnchor.constraint(equalTo: cpuContainer.widthAnchor).isActive = true
        sparkline.widthAnchor.constraint(equalTo: cpuContainer.widthAnchor).isActive = true
        cpuContainer.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(cpuSectionClicked)))
        cpuContainer.toolTip = L("点击查看 CPU 详情与 Top 10 进程", "Click to view CPU details & Top 10 processes")

        // Memory + Swap (clickable -> Memory Top 10 detail popover)
        memTitleLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        memTitleLabel.textColor = .secondaryLabelColor
        memValueLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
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

        // Disk (clickable -> Space & Cleanup)
        diskTitleLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        diskTitleLabel.textColor = .secondaryLabelColor
        diskValueLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        diskValueLabel.alignment = .right
        let diskRow = NSStackView(views: [diskTitleLabel, NSView(), diskValueLabel])
        diskRow.orientation = .horizontal
        diskRow.alignment = .centerY
        diskBar.translatesAutoresizingMaskIntoConstraints = false
        diskBar.heightAnchor.constraint(equalToConstant: 5).isActive = true

        let diskContainer = NSStackView(views: [diskRow, diskBar])
        diskContainer.orientation = .vertical
        diskContainer.alignment = .leading
        diskContainer.spacing = 4
        diskRow.widthAnchor.constraint(equalTo: diskContainer.widthAnchor).isActive = true
        diskBar.widthAnchor.constraint(equalTo: diskContainer.widthAnchor).isActive = true
        diskContainer.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(openSpaceClicked)))
        diskContainer.toolTip = L("点击打开空间与清理", "Click to open Space & Cleanup")

        let midSep = NSBox()
        midSep.boxType = .separator

        // Network + Thermal/Fan + Battery + Load/Uptime
        netLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        netLabel.textColor = .labelColor

        thermalPill.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        thermalPill.textColor = .labelColor

        batteryPill.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
        batteryPill.textColor = .labelColor
        batteryPill.alignment = .right

        let bottomBadges = NSStackView(views: [thermalPill, NSView(), batteryPill])
        bottomBadges.orientation = .horizontal
        bottomBadges.alignment = .centerY

        uptimeLoadLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        uptimeLoadLabel.textColor = .secondaryLabelColor

        let procSep = NSBox()
        procSep.boxType = .separator

        // Top 3 Processes (click header -> open Top 10; click row -> process action menu)
        topHeaderLabel.font = .systemFont(ofSize: 11, weight: .semibold)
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
        for idx in 0..<3 {
            let name = NSTextField(labelWithString: "—")
            name.font = .systemFont(ofSize: 11, weight: .medium)
            name.textColor = .labelColor
            name.lineBreakMode = .byTruncatingMiddle
            name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            let val = NSTextField(labelWithString: "")
            val.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
            val.textColor = .secondaryLabelColor
            val.alignment = .right
            val.setContentHuggingPriority(.required, for: .horizontal)

            topNameLabels.append(name)
            topValueLabels.append(val)

            let row = NSStackView(views: [name, NSView(), val])
            row.orientation = .horizontal
            row.alignment = .centerY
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
            netLabel, bottomBadges, uptimeLoadLabel,
            procSep,
            topHeaderRow
        ] + procRows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.setCustomSpacing(3, after: netLabel)
        stack.setCustomSpacing(3, after: bottomBadges)
        stack.setCustomSpacing(4, after: topHeaderRow)
        stack.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor, constant: -14),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 15),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -15)
        ])
        for v in stack.arrangedSubviews {
            v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        applySettings()
    }

    private func configureMiniButton(_ btn: NSButton, symbol: String, tooltip: String, action: Selector) {
        btn.isBordered = false
        btn.bezelStyle = .inline
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        btn.imagePosition = .imageOnly
        btn.contentTintColor = .secondaryLabelColor
        btn.toolTip = tooltip
        btn.target = self
        btn.action = action
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.widthAnchor.constraint(equalToConstant: 18).isActive = true
        btn.heightAnchor.constraint(equalToConstant: 18).isActive = true
    }

    private func updateLockIcon() {
        let locked = AppSettings.shared.desktopWidgetsLocked
        lockButton.image = NSImage(systemSymbolName: locked ? "lock.fill" : "lock.open", accessibilityDescription: nil)
        lockButton.contentTintColor = locked ? .controlAccentColor : .secondaryLabelColor
    }

    @objc private func toggleLock() {
        AppSettings.shared.desktopWidgetsLocked.toggle()
        updateLockIcon()
    }

    @objc private func openSpaceClicked() {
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
        panel.onDismiss = { [weak self] in
            self?.detailPanel = nil
        }
        detailPanel = panel
        if let lastSnapshot { panel.render(lastSnapshot) }
        panel.present(relativeTo: self)
    }

    private func presentProcessMenu(for process: SystemProcessUsage, anchoredTo view: NSView) {
        let target = ProcessMenuActionTarget(process: process, onOpenDirectory: onOpenDirectory)
        activeProcessMenuTarget = target
        let menu = Self.buildProcessMenu(for: process, target: target)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.height + 2), in: view)
    }

    static func buildProcessMenu(for process: SystemProcessUsage, target: ProcessMenuActionTarget) -> NSMenu {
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
        cpuValueLabel.stringValue = String(format: "%.0f%%", s.cpuPercent)
        cpuValueLabel.textColor = s.cpuPercent >= 80 ? .systemRed : (s.cpuPercent >= 55 ? .systemOrange : .labelColor)
        sparkline.values = s.cpuHistory

        let usedStr = SystemTelemetrySnapshot.formatMemoryBytes(s.memoryUsedBytes)
        let totalStr = SystemTelemetrySnapshot.formatMemoryBytes(s.memoryTotalBytes)
        let memPct = Int(round(s.memoryFraction * 100))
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
        diskValueLabel.stringValue = L("可用 \(freeStr) · 已用 \(diskPct)%", "\(freeStr) free · \(diskPct)%")
        diskBar.fraction = s.diskUsedFraction
        diskBar.tintColor = s.diskUsedFraction >= 0.90 ? .systemRed : (s.diskUsedFraction >= 0.80 ? .systemOrange : .systemTeal)

        netLabel.stringValue = "↓ \(Self.formatRate(s.netDownBytesPerSec))   ↑ \(Self.formatRate(s.netUpBytesPerSec))"

        var thermalParts: [String] = []
        if let temp = s.cpuTempCelsius {
            thermalParts.append(String(format: "%.0f°C", temp))
        }
        if let rpm = s.fanRPM {
            thermalParts.append("\(rpm) RPM")
        }
        if thermalParts.isEmpty {
            let stateText: String
            switch s.thermalState {
            case .nominal: stateText = L("温度 正常", "Thermal Nominal")
            case .fair: stateText = L("温度 偏温", "Thermal Fair")
            case .serious: stateText = L("温度 较热", "Thermal Serious")
            case .critical: stateText = L("温度 过热", "Thermal Critical")
            @unknown default: stateText = L("温度 正常", "Thermal Nominal")
            }
            thermalParts.append(stateText)
        }
        thermalPill.stringValue = thermalParts.joined(separator: " · ")

        if let pct = s.batteryPercent {
            let prefix = s.isCharging ? "⚡" : ""
            batteryPill.stringValue = "\(prefix)\(pct)%"
            batteryPill.isHidden = false
        } else {
            batteryPill.isHidden = true
        }

        uptimeLoadLabel.stringValue = L(
            String(format: "负载 %.2f · 已运行 %@", s.loadAverage1m, Self.formatUptime(s.uptimeSeconds)),
            String(format: "Load %.2f · Up %@", s.loadAverage1m, Self.formatUptime(s.uptimeSeconds))
        )

        let list = topMode == .cpu ? s.topCPUProcesses : s.topMemoryProcesses
        for idx in 0..<3 {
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

// MARK: - System Detail Popover (CPU / Memory Breakdown + Top 10 Processes)

@MainActor
private final class SystemDetailPopoverPanel: DesktopWidgetBasePanel, NSTableViewDataSource, NSTableViewDelegate {
    private(set) var mode: SystemDetailMode
    var onOpenDirectory: ((URL, [URL]) -> Void)?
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
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private let activityBtn = SpacePillButton(title: L("打开活动监视器", "Activity Monitor"), symbol: "waveform.path.ecg", tone: .subtle)
    private let hintLabel = NSTextField(labelWithString: "")

    init(mode: SystemDetailMode) {
        self.mode = mode
        super.init(size: NSSize(width: 320, height: 396))
        level = .floating
        setupUI()
        setMode(mode)
    }

    func setMode(_ newMode: SystemDetailMode) {
        mode = newMode
        modeSwitch.selectedSegment = newMode.rawValue
        let symbol = newMode == .cpu ? "cpu" : "memorychip"
        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        titleLabel.stringValue = newMode == .cpu
            ? L("CPU 详情 · Top 10", "CPU Details · Top 10")
            : L("内存详情 · Top 10", "Memory Details · Top 10")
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
        alphaValue = 0
        orderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
        }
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
        if mode == .cpu {
            summaryLabel.stringValue = L(
                String(format: "总计 %.0f%% · 用户 %.0f%% · 系统 %.0f%% · 负载 %.2f", s.cpuPercent, s.cpuUserPercent, s.cpuSystemPercent, s.loadAverage1m),
                String(format: "Total %.0f%% · User %.0f%% · Sys %.0f%% · Load %.2f", s.cpuPercent, s.cpuUserPercent, s.cpuSystemPercent, s.loadAverage1m)
            )
            processes = s.topCPUProcesses
        } else {
            let appStr = SystemTelemetrySnapshot.formatMemoryBytes(s.memoryAppBytes)
            let wiredStr = SystemTelemetrySnapshot.formatMemoryBytes(s.memoryWiredBytes)
            let compStr = SystemTelemetrySnapshot.formatMemoryBytes(s.memoryCompressedBytes)
            var line = L("App \(appStr) · 联动 \(wiredStr) · 压缩 \(compStr)", "App \(appStr) · Wired \(wiredStr) · Compressed \(compStr)")
            if s.swapUsedBytes > 64 * 1024 * 1024 {
                line += " · Swap \(SystemTelemetrySnapshot.formatMemoryBytes(s.swapUsedBytes))"
            }
            summaryLabel.stringValue = line
            processes = s.topMemoryProcesses
        }
        tableView.reloadData()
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

        titleLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        titleLabel.textColor = .labelColor

        modeSwitch.segmentStyle = .texturedRounded
        modeSwitch.controlSize = .mini
        modeSwitch.segmentCount = 2
        modeSwitch.setLabel("CPU", forSegment: 0)
        modeSwitch.setLabel(L("内存", "RAM"), forSegment: 1)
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

        let topSep = NSBox()
        topSep.boxType = .separator
        topSep.translatesAutoresizingMaskIntoConstraints = false

        summaryLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        summaryLabel.textColor = .secondaryLabelColor
        summaryLabel.maximumNumberOfLines = 2
        summaryLabel.translatesAutoresizingMaskIntoConstraints = false

        let nameCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("procName"))
        nameCol.width = 212
        nameCol.minWidth = 140
        nameCol.resizingMask = .autoresizingMask

        let valCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("procVal"))
        valCol.width = 72
        valCol.minWidth = 56

        tableView.addTableColumn(nameCol)
        tableView.addTableColumn(valCol)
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
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        let bottomSep = NSBox()
        bottomSep.boxType = .separator
        bottomSep.translatesAutoresizingMaskIntoConstraints = false

        activityBtn.target = self
        activityBtn.action = #selector(openActivityMonitorClicked)

        hintLabel.font = .systemFont(ofSize: 10)
        hintLabel.textColor = .secondaryLabelColor
        hintLabel.stringValue = L("点击进程可定位或结束", "Click a process for actions")

        let footer = NSStackView(views: [hintLabel, NSView(), activityBtn])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(header)
        root.addSubview(topSep)
        root.addSubview(summaryLabel)
        root.addSubview(scrollView)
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
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 8),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -8),
            scrollView.bottomAnchor.constraint(equalTo: bottomSep.topAnchor, constant: -6),

            bottomSep.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            bottomSep.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            bottomSep.heightAnchor.constraint(equalToConstant: 1),
            bottomSep.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -8),

            footer.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            footer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            footer.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -11)
        ])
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
                tf.font = .systemFont(ofSize: 11.5, weight: .medium)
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
            cell.imageView?.image = NSWorkspace.shared.icon(forFile: p.revealURL.path)
            cell.textField?.stringValue = p.name
            cell.toolTip = "\(p.name) (PID \(p.pid))\n\(p.revealURL.path)"
            return cell
        }

        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? {
            let tf = NSTextField(labelWithString: "")
            tf.identifier = id
            tf.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
            tf.textColor = .secondaryLabelColor
            tf.alignment = .right
            return tf
        }()
        cell.stringValue = mode == .cpu
            ? String(format: "%.1f%%", p.cpuPercent)
            : SystemTelemetrySnapshot.formatMemoryBytes(p.memoryBytes)
        return cell
    }
}

// MARK: - Widget 2: Desktop Organizer Box Card

private final class DropTargetView: NSView {
    var onDropURLs: (([URL], Bool) -> Bool)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { nil }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let isCopy = NSEvent.modifierFlags.contains(.option)
        return isCopy ? .copy : .move
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
              !urls.isEmpty else { return false }
        let isCopy = NSEvent.modifierFlags.contains(.option)
        return onDropURLs?(urls, isCopy) ?? false
    }
}

@MainActor
private final class DesktopBoxWidgetPanel: DesktopWidgetBasePanel, NSTableViewDataSource, NSTableViewDelegate {
    var onOpenInFinderX: ((URL, [URL]) -> Void)?

    private enum FilterKind: Int, CaseIterable {
        case all, images, docs, archives, folders

        var title: String {
            switch self {
            case .all: return L("全部", "All")
            case .images: return L("图片", "Images")
            case .docs: return L("文稿", "Docs")
            case .archives: return L("压缩包", "Archives")
            case .folders: return L("文件夹", "Folders")
            }
        }
    }

    private var directoryURL: URL
    private var observation: (url: URL, token: UUID)?
    private var allItems: [FileItem] = []
    private var visibleItems: [FileItem] = []
    private var filterKind: FilterKind = .all
    private var isCollapsed = false
    private let expandedHeight: CGFloat = 340
    private let collapsedHeight: CGFloat = 46

    private let folderPopup = NSPopUpButton()
    private let organizeButton = SpacePillButton(title: L("整理", "Tidy"), symbol: "sparkles", tone: .accent)
    private let undoButton = NSButton()
    private let hideDesktopButton = NSButton()
    private let openButton = NSButton()
    private let collapseButton = NSButton()

    private let filterSegment = NSSegmentedControl()
    private let bodyContainer = DropTargetView()
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private let footerLabel = NSTextField(labelWithString: "")

    init() {
        self.directoryURL = URL(fileURLWithPath: AppSettings.shared.desktopBoxDirectoryPath).standardizedFileURL
        super.init(size: NSSize(width: 316, height: 340))
        setupContent()
        restoreOrDefaultPosition()
        startObserving()
    }

    func stopAndClose() {
        stopObserving()
        orderOut(nil)
    }

    func applySettings() {
        updateGlassAppearance()
        let configured = URL(fileURLWithPath: AppSettings.shared.desktopBoxDirectoryPath).standardizedFileURL
        if configured != directoryURL {
            directoryURL = configured
            startObserving()
        }
        rebuildFolderPopup()
        organizeButton.title = L("整理", "Tidy")
        updateHideDesktopIcon()
        for (idx, kind) in FilterKind.allCases.enumerated() {
            filterSegment.setLabel(kind.title, forSegment: idx)
        }
        updateFooter()
    }

    func resetToDefaultPosition() {
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = NSPoint(x: visible.maxX - frame.width - 24, y: visible.maxY - 344 - frame.height - 38)
        setFrameOrigin(origin)
    }

    private func restoreOrDefaultPosition() {
        if let saved = AppSettings.shared.desktopBoxWidgetOrigin {
            setFrameOrigin(saved)
        } else {
            resetToDefaultPosition()
        }
    }

    override func saveOrigin(_ origin: NSPoint) {
        AppSettings.shared.desktopBoxWidgetOrigin = origin
    }

    private func setupContent() {
        let root = widgetContentView

        folderPopup.isBordered = false
        folderPopup.font = .systemFont(ofSize: 12.5, weight: .semibold)
        folderPopup.target = self
        folderPopup.action = #selector(folderPopupChanged)
        folderPopup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        organizeButton.toolTip = L("按文件类型一键整理当前目录散落文件（支持撤销）", "Organize loose files by category (undoable)")
        organizeButton.target = self
        organizeButton.action = #selector(organizeClicked)

        configureMiniButton(undoButton, symbol: "arrow.uturn.backward", tooltip: L("撤销上次整理", "Undo Last Organize"), action: #selector(undoClicked))
        undoButton.isHidden = true

        configureMiniButton(hideDesktopButton, symbol: "eye", tooltip: L("隐藏 / 显示原生桌面图标", "Hide / Show Native Desktop Icons"), action: #selector(toggleHideNativeDesktop))
        configureMiniButton(openButton, symbol: "arrow.up.forward.square", tooltip: L("在 Finder X 中打开", "Open in Finder X"), action: #selector(openInFinderXClicked))
        configureMiniButton(collapseButton, symbol: "chevron.up", tooltip: L("折叠 / 展开", "Collapse / Expand"), action: #selector(toggleCollapse))

        let headerSpacer = NSView()
        headerSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let header = NSStackView(views: [folderPopup, headerSpacer, undoButton, organizeButton, hideDesktopButton, openButton, collapseButton])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 6
        header.translatesAutoresizingMaskIntoConstraints = false

        filterSegment.segmentStyle = .texturedRounded
        filterSegment.controlSize = .mini
        filterSegment.segmentCount = FilterKind.allCases.count
        for (idx, kind) in FilterKind.allCases.enumerated() {
            filterSegment.setLabel(kind.title, forSegment: idx)
        }
        filterSegment.selectedSegment = 0
        filterSegment.target = self
        filterSegment.action = #selector(filterChanged)
        filterSegment.translatesAutoresizingMaskIntoConstraints = false

        let nameCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        nameCol.width = 210
        nameCol.minWidth = 120
        nameCol.resizingMask = .autoresizingMask

        let sizeCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("size"))
        sizeCol.width = 66
        sizeCol.minWidth = 50

        tableView.addTableColumn(nameCol)
        tableView.addTableColumn(sizeCol)
        tableView.headerView = nil
        tableView.style = .plain
        tableView.selectionHighlightStyle = .none
        tableView.rowHeight = 26
        tableView.backgroundColor = .clear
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

        footerLabel.font = .systemFont(ofSize: 10.5)
        footerLabel.textColor = .secondaryLabelColor
        footerLabel.lineBreakMode = .byTruncatingTail
        footerLabel.translatesAutoresizingMaskIntoConstraints = false

        let sep = NSBox()
        sep.boxType = .separator
        sep.translatesAutoresizingMaskIntoConstraints = false

        bodyContainer.translatesAutoresizingMaskIntoConstraints = false
        bodyContainer.onDropURLs = { [weak self] urls, isCopy in
            self?.handleDroppedURLs(urls, copy: isCopy) ?? false
        }
        bodyContainer.addSubview(sep)
        bodyContainer.addSubview(filterSegment)
        bodyContainer.addSubview(scrollView)
        bodyContainer.addSubview(footerLabel)

        root.addSubview(header)
        root.addSubview(bodyContainer)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            header.heightAnchor.constraint(equalToConstant: 26),

            bodyContainer.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 6),
            bodyContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bodyContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bodyContainer.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            sep.topAnchor.constraint(equalTo: bodyContainer.topAnchor),
            sep.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor, constant: 14),
            sep.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor, constant: -14),
            sep.heightAnchor.constraint(equalToConstant: 1),

            filterSegment.topAnchor.constraint(equalTo: sep.bottomAnchor, constant: 8),
            filterSegment.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor, constant: 14),
            filterSegment.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor, constant: -14),

            scrollView.topAnchor.constraint(equalTo: filterSegment.bottomAnchor, constant: 6),
            scrollView.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor, constant: 8),
            scrollView.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor, constant: -8),
            scrollView.bottomAnchor.constraint(equalTo: footerLabel.topAnchor, constant: -6),

            footerLabel.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor, constant: 14),
            footerLabel.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor, constant: -14),
            footerLabel.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor, constant: -11)
        ])

        applySettings()
    }

    private func configureMiniButton(_ btn: NSButton, symbol: String, tooltip: String, action: Selector) {
        btn.isBordered = false
        btn.bezelStyle = .inline
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        btn.imagePosition = .imageOnly
        btn.contentTintColor = .secondaryLabelColor
        btn.toolTip = tooltip
        btn.target = self
        btn.action = action
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.widthAnchor.constraint(equalToConstant: 18).isActive = true
        btn.heightAnchor.constraint(equalToConstant: 18).isActive = true
    }

    private func updateHideDesktopIcon() {
        let hidden = AppSettings.shared.hideNativeDesktopIcons
        hideDesktopButton.image = NSImage(systemSymbolName: hidden ? "eye.slash.fill" : "eye", accessibilityDescription: nil)
        hideDesktopButton.contentTintColor = hidden ? .controlAccentColor : .secondaryLabelColor
        hideDesktopButton.toolTip = hidden
            ? L("已隐藏原生桌面图标（点击恢复显示）", "Native desktop icons hidden (click to show)")
            : L("隐藏原生桌面图标，保持桌面整洁", "Hide native desktop icons for a clean desktop")
    }

    private func rebuildFolderPopup() {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let desktop = fm.urls(for: .desktopDirectory, in: .userDomainMask).first ?? home.appendingPathComponent("Desktop")
        let downloads = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? home.appendingPathComponent("Downloads")
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first ?? home.appendingPathComponent("Documents")

        var presets: [(title: String, url: URL)] = [
            (L("桌面收纳盒", "Desktop Box"), desktop.standardizedFileURL),
            (L("下载", "Downloads"), downloads.standardizedFileURL),
            (L("文稿", "Documents"), docs.standardizedFileURL)
        ]
        if !presets.contains(where: { $0.url == directoryURL }) {
            presets.insert((directoryURL.lastPathComponent, directoryURL), at: 0)
        }

        folderPopup.removeAllItems()
        for preset in presets {
            let item = NSMenuItem(title: preset.title, action: nil, keyEquivalent: "")
            item.representedObject = preset.url
            folderPopup.menu?.addItem(item)
        }
        folderPopup.menu?.addItem(.separator())
        let choose = NSMenuItem(title: L("选择其他文件夹…", "Choose Folder…"), action: nil, keyEquivalent: "")
        choose.representedObject = "choose"
        folderPopup.menu?.addItem(choose)

        if let idx = presets.firstIndex(where: { $0.url == directoryURL }) {
            folderPopup.selectItem(at: idx)
        }
    }

    private func startObserving() {
        stopObserving()
        let url = directoryURL
        let token = DirectoryContents.shared.observe(url) { [weak self] snapshot in
            guard let self, self.directoryURL == url else { return }
            if case .success(let items) = snapshot {
                self.allItems = items.filter { !$0.isHidden }
                self.applyFilter()
            }
        }
        observation = (url, token)
    }

    private func stopObserving() {
        if let obs = observation {
            DirectoryContents.shared.removeObserver(obs.token, from: obs.url)
            observation = nil
        }
    }

    private func applyFilter() {
        let filtered: [FileItem]
        switch filterKind {
        case .all:
            filtered = allItems
        case .images:
            filtered = allItems.filter { !$0.isDirectory && DesktopOrganizer.Category.classify(url: $0.url) == .images }
        case .docs:
            filtered = allItems.filter { !$0.isDirectory && DesktopOrganizer.Category.classify(url: $0.url) == .documents }
        case .archives:
            filtered = allItems.filter { !$0.isDirectory && DesktopOrganizer.Category.classify(url: $0.url) == .archives }
        case .folders:
            filtered = allItems.filter { $0.isNavigableFolder }
        }
        visibleItems = FileItem.sort(filtered, by: .dateModified, ascending: false, foldersFirst: true)
        tableView.reloadData()
        updateFooter()
    }

    private func updateFooter(_ customStatus: String? = nil) {
        if let customStatus {
            footerLabel.stringValue = customStatus
            footerLabel.textColor = .controlAccentColor
            return
        }
        footerLabel.textColor = .secondaryLabelColor
        let looseCount = allItems.filter { !$0.isDirectory && !$0.isPackage }.count
        footerLabel.stringValue = L(
            "共 \(visibleItems.count) 项 · 散落文件 \(looseCount) 个 · 可拖入文件",
            "\(visibleItems.count) items · \(looseCount) loose files · Drop files here"
        )
    }

    // MARK: - Actions

    @objc private func toggleHideNativeDesktop() {
        AppSettings.shared.hideNativeDesktopIcons.toggle()
        updateHideDesktopIcon()
    }

    @objc private func folderPopupChanged() {
        guard let rep = folderPopup.selectedItem?.representedObject else { return }
        if let url = rep as? URL {
            AppSettings.shared.desktopBoxDirectoryPath = url.path
            directoryURL = url.standardizedFileURL
            undoButton.isHidden = true
            startObserving()
        } else if (rep as? String) == "choose" {
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.directoryURL = directoryURL
            NSApp.activate(ignoringOtherApps: true)
            if panel.runModal() == .OK, let picked = panel.url {
                AppSettings.shared.desktopBoxDirectoryPath = picked.path
                directoryURL = picked.standardizedFileURL
                undoButton.isHidden = true
                rebuildFolderPopup()
                startObserving()
            } else {
                rebuildFolderPopup()
            }
        }
    }

    @objc private func filterChanged() {
        filterKind = FilterKind(rawValue: filterSegment.selectedSegment) ?? .all
        applyFilter()
    }

    @objc private func organizeClicked() {
        do {
            let moved = try DesktopOrganizer.organizeByCategory(in: directoryURL)
            if moved > 0 {
                undoButton.isHidden = false
                updateFooter(L("已按类型整理 \(moved) 个文件（可点撤销还原）", "Organized \(moved) files (click undo to restore)"))
            } else {
                updateFooter(L("当前目录没有需要整理的散落文件", "No loose files to organize"))
            }
        } catch {
            updateFooter(L("整理失败：\(error.localizedDescription)", "Organize failed: \(error.localizedDescription)"))
        }
    }

    @objc private func undoClicked() {
        FileUndoHistory.shared.undo(in: nil)
        undoButton.isHidden = true
        DirectoryContents.shared.refresh(directoryURL)
        updateFooter(L("已撤销上次整理", "Undid last organize"))
    }

    @objc private func openInFinderXClicked() {
        onOpenInFinderX?(directoryURL, [])
    }

    @objc private func toggleCollapse() {
        isCollapsed.toggle()
        bodyContainer.isHidden = isCollapsed
        collapseButton.image = NSImage(systemSymbolName: isCollapsed ? "chevron.down" : "chevron.up", accessibilityDescription: nil)
        let targetHeight = isCollapsed ? collapsedHeight : expandedHeight
        let topY = frame.maxY
        let newFrame = NSRect(x: frame.minX, y: topY - targetHeight, width: frame.width, height: targetHeight)
        setFrame(newFrame, display: true, animate: true)
    }

    @objc private func rowDoubleClicked() {
        let row = tableView.clickedRow
        guard visibleItems.indices.contains(row) else { return }
        let item = visibleItems[row]
        if item.isNavigableFolder {
            onOpenInFinderX?(item.url, [])
        } else {
            NSWorkspace.shared.open(item.url)
        }
    }

    private func handleDroppedURLs(_ urls: [URL], copy: Bool) -> Bool {
        let valid = urls.filter { $0.deletingLastPathComponent().standardizedFileURL != directoryURL }
        guard !valid.isEmpty else { return false }
        let request = FileTransferRequest(urls: valid, destination: directoryURL, copy: copy)
        let center = TransferWindowController.shared
        let row = TransferWindowController.Row(request: request)
        let started = FileOperations.runTransfer(request, control: row.control, resolveConflict: {
            center.resolve($0, for: row)
        }, onProgress: { progress in
            row.update(progress)
        }, completion: { [weak self] result in
            center.complete(row, result: result)
            if let self {
                DirectoryContents.shared.refresh(self.directoryURL)
            }
        })
        if started { center.add(row) }
        return started
    }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int { visibleItems.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard visibleItems.indices.contains(row), let id = tableColumn?.identifier else { return nil }
        let item = visibleItems[row]

        if id.rawValue == "name" {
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
            cell.imageView?.image = item.icon
            cell.textField?.stringValue = item.name
            cell.toolTip = item.url.path
            return cell
        }

        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? {
            let tf = NSTextField(labelWithString: "")
            tf.identifier = id
            tf.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
            tf.textColor = .secondaryLabelColor
            tf.alignment = .right
            return tf
        }()
        cell.stringValue = item.isDirectory && !item.isPackage ? "—" : FileItem.formattedSize(item.fileSize)
        return cell
    }
}

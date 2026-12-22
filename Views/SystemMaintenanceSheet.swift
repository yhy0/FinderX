import AppKit
import Foundation

// MARK: - System Maintenance & Admin Cleanup Sheet (Mole Optimize Parity)

@MainActor
final class SystemMaintenanceSheetController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    private enum RowEntry {
        case sectionHeader(MaintenanceTaskGroup)
        case task(MaintenanceTaskKind)
    }

    private let rows: [RowEntry]
    private var runningTasks = Set<MaintenanceTaskKind>()
    private var resultsByTask: [MaintenanceTaskKind: MaintenanceTaskResult] = [:]

    private let headerTitle = NSTextField(labelWithString: L("系统维护与高级清理工具箱", "System Maintenance & Admin Cleanup"))
    private let headerSubtitle = NSTextField(labelWithString: L("用户态维护无需密码；系统级清理会弹出 macOS 原生管理员授权窗口。", "User tasks need no password; system tasks prompt for macOS administrator authorization."))
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let closeButton = NSButton(title: L("完成", "Done"), target: nil, action: nil)

    init() {
        var built: [RowEntry] = []
        for group in MaintenanceTaskGroup.allCases {
            built.append(.sectionHeader(group))
            for task in MaintenanceTaskKind.allCases where task.group == group {
                built.append(.task(task))
            }
        }
        self.rows = built

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 560),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = L("系统维护工具箱", "System Maintenance")
        win.minSize = NSSize(width: 620, height: 460)
        win.isOpaque = false
        win.backgroundColor = .clear
        win.isReleasedWhenClosed = false
        super.init(window: win)
        setupUI(in: win)
    }

    required init?(coder: NSCoder) { nil }

    static func present(from parentWindow: NSWindow?) {
        let controller = SystemMaintenanceSheetController()
        if let parentWindow, let sheetWin = controller.window {
            // Retain controller for duration of sheet
            parentWindow.beginSheet(sheetWin) { _ in
                _ = controller
            }
        } else {
            controller.showWindow(nil)
            controller.window?.center()
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func setupUI(in win: NSWindow) {
        let backdrop = GlassSurfaceView(role: .workspaceBackdrop)
        win.contentView = backdrop
        let root = backdrop.contentContainer

        headerTitle.font = .systemFont(ofSize: 15, weight: .semibold)
        headerTitle.textColor = .labelColor

        headerSubtitle.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        headerSubtitle.textColor = .secondaryLabelColor
        headerSubtitle.lineBreakMode = .byTruncatingTail

        let headerStack = NSStackView(views: [headerTitle, headerSubtitle])
        headerStack.orientation = .vertical
        headerStack.alignment = .leading
        headerStack.spacing = 3
        headerStack.translatesAutoresizingMaskIntoConstraints = false

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("maintRow"))
        col.width = 660
        col.minWidth = 420
        col.resizingMask = .autoresizingMask
        tableView.addTableColumn(col)
        tableView.headerView = nil
        tableView.style = .plain
        tableView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        tableView.floatsGroupRows = false
        tableView.intercellSpacing = NSSize(width: 0, height: 2)
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .none
        tableView.dataSource = self
        tableView.delegate = self

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        let listCard = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true)
        listCard.translatesAutoresizingMaskIntoConstraints = false
        listCard.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: listCard.topAnchor, constant: 6),
            scrollView.bottomAnchor.constraint(equalTo: listCard.bottomAnchor, constant: -6),
            scrollView.leadingAnchor.constraint(equalTo: listCard.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: listCard.trailingAnchor)
        ])

        statusLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        closeButton.bezelStyle = .rounded
        closeButton.keyEquivalent = "\r"
        closeButton.target = self
        closeButton.action = #selector(closeClicked)

        let footerSpacer = NSView()
        footerSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let footerStack = NSStackView(views: [statusLabel, footerSpacer, closeButton])
        footerStack.orientation = .horizontal
        footerStack.alignment = .centerY
        footerStack.spacing = 10
        footerStack.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(headerStack)
        root.addSubview(listCard)
        root.addSubview(footerStack)

        NSLayoutConstraint.activate([
            headerStack.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            headerStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 18),
            headerStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -18),

            listCard.topAnchor.constraint(equalTo: headerStack.bottomAnchor, constant: 12),
            listCard.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 18),
            listCard.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -18),
            listCard.bottomAnchor.constraint(equalTo: footerStack.topAnchor, constant: -12),

            footerStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 18),
            footerStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -18),
            footerStack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14)
        ])
    }

    @objc private func closeClicked() {
        guard let win = window else { return }
        if let parent = win.sheetParent {
            parent.endSheet(win)
        } else {
            win.close()
        }
    }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        rows.count
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        switch rows[row] {
        case .sectionHeader: return 32
        case .task(let task):
            return resultsByTask[task] != nil ? 66 : 54
        }
    }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        false
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .sectionHeader(let group):
            let v = NSTableCellView()
            let lbl = NSTextField(labelWithString: group.title)
            lbl.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
            lbl.textColor = .secondaryLabelColor
            lbl.translatesAutoresizingMaskIntoConstraints = false
            v.addSubview(lbl)

            let sep = SoftSeparatorView(axis: .horizontal)
            sep.translatesAutoresizingMaskIntoConstraints = false
            v.addSubview(sep)

            NSLayoutConstraint.activate([
                lbl.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 14),
                lbl.trailingAnchor.constraint(lessThanOrEqualTo: v.trailingAnchor, constant: -14),
                lbl.centerYAnchor.constraint(equalTo: v.centerYAnchor, constant: 1),
                sep.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 12),
                sep.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -12),
                sep.bottomAnchor.constraint(equalTo: v.bottomAnchor),
                sep.heightAnchor.constraint(equalToConstant: 1)
            ])
            return v

        case .task(let task):
            let cell = NSTableCellView()

            let iconView = NSImageView()
            let cfg = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
            iconView.image = NSImage(systemSymbolName: task.symbolName, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
            iconView.contentTintColor = task.requiresAdmin ? .systemOrange : .controlAccentColor
            iconView.translatesAutoresizingMaskIntoConstraints = false

            let titleLbl = NSTextField(labelWithString: task.title)
            titleLbl.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .medium)
            titleLbl.textColor = .labelColor
            titleLbl.lineBreakMode = .byTruncatingTail
            titleLbl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            let subLbl = NSTextField(labelWithString: task.subtitle)
            subLbl.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
            subLbl.textColor = .secondaryLabelColor
            subLbl.lineBreakMode = .byTruncatingTail
            subLbl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            let textStack = NSStackView(views: [titleLbl, subLbl])
            textStack.orientation = .vertical
            textStack.alignment = .leading
            textStack.spacing = 2
            textStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
            textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            if let res = resultsByTask[task] {
                let firstLine = res.message.components(separatedBy: .newlines).first ?? res.message
                let resLbl = NSTextField(labelWithString: (res.success ? "✓ " : "✕ ") + firstLine)
                resLbl.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
                resLbl.textColor = res.success ? .systemGreen : .systemRed
                resLbl.lineBreakMode = .byTruncatingTail
                resLbl.toolTip = res.message
                textStack.addArrangedSubview(resLbl)
            }

            let rightBox = NSStackView()
            rightBox.orientation = .horizontal
            rightBox.alignment = .centerY
            rightBox.spacing = 8
            rightBox.setContentHuggingPriority(.required, for: .horizontal)
            rightBox.setContentCompressionResistancePriority(.required, for: .horizontal)

            if task.requiresAdmin {
                let pill = NSView()
                pill.wantsLayer = true
                pill.layer?.cornerRadius = 5
                pill.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.14).cgColor
                pill.translatesAutoresizingMaskIntoConstraints = false
                let badgeLbl = NSTextField(labelWithString: L("需管理员", "Admin"))
                badgeLbl.font = .systemFont(ofSize: 10.5, weight: .medium)
                badgeLbl.textColor = .systemOrange
                badgeLbl.translatesAutoresizingMaskIntoConstraints = false
                pill.addSubview(badgeLbl)
                NSLayoutConstraint.activate([
                    badgeLbl.topAnchor.constraint(equalTo: pill.topAnchor, constant: 2),
                    badgeLbl.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -2),
                    badgeLbl.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 6),
                    badgeLbl.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -6)
                ])
                rightBox.addArrangedSubview(pill)
            }

            let isRunning = runningTasks.contains(task)
            if isRunning {
                let spinner = NSProgressIndicator()
                spinner.style = .spinning
                spinner.controlSize = .small
                spinner.startAnimation(nil)
                rightBox.addArrangedSubview(spinner)
            } else {
                let btnTitle = (task.group == .readOnlyAudit)
                    ? L("检查", "Audit")
                    : L("执行", "Run")
                let runBtn = NSButton(title: btnTitle, target: self, action: #selector(runTaskClicked(_:)))
                runBtn.bezelStyle = .rounded
                runBtn.controlSize = .small
                runBtn.tag = row
                runBtn.setContentHuggingPriority(.required, for: .horizontal)
                runBtn.setContentCompressionResistancePriority(.required, for: .horizontal)
                rightBox.addArrangedSubview(runBtn)
            }

            let spacer = NSView()
            spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
            spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            let hStack = NSStackView(views: [iconView, textStack, spacer, rightBox])
            hStack.orientation = .horizontal
            hStack.alignment = .centerY
            hStack.spacing = 10
            hStack.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(hStack)

            NSLayoutConstraint.activate([
                iconView.widthAnchor.constraint(equalToConstant: 20),
                iconView.heightAnchor.constraint(equalToConstant: 20),
                hStack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 14),
                hStack.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -14),
                hStack.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
            return cell
        }
    }

    @objc private func runTaskClicked(_ sender: NSButton) {
        let row = sender.tag
        guard rows.indices.contains(row), case .task(let task) = rows[row] else { return }
        guard !runningTasks.contains(task) else { return }

        let startExecution = { [weak self] in
            guard let self else { return }
            self.runningTasks.insert(task)
            self.statusLabel.stringValue = L("正在执行：\(task.title)…", "Running: \(task.title)…")
            self.tableView.reloadData()

            SystemMaintenanceService.run(task: task) { [weak self] result in
                guard let self else { return }
                self.runningTasks.remove(task)
                self.resultsByTask[task] = result
                self.statusLabel.stringValue = "\(task.title)：\(result.message.components(separatedBy: .newlines).first ?? result.message)"
                self.tableView.reloadData()

                // Show full multi-line reports or failures cleanly (informational for success, warning for failure)
                if result.message.contains("\n") || !result.success {
                    if result.success {
                        let infoAlert = NSAlert()
                        infoAlert.alertStyle = .informational
                        infoAlert.messageText = task.title
                        infoAlert.informativeText = result.message
                        infoAlert.addButton(withTitle: L("好的", "OK"))
                        if let win = self.window {
                            infoAlert.beginSheetModal(for: win)
                        } else {
                            infoAlert.runModal()
                        }
                    } else {
                        AlertPresenter.showWarning(
                            title: task.title,
                            message: result.message,
                            in: self.window
                        )
                    }
                }
            }
        }

        if task.requiresConfirmation {
            let alert = NSAlert()
            alert.alertStyle = task.requiresAdmin ? .warning : .informational
            alert.messageText = L("确认执行「\(task.title)」？", "Run \"\(task.title)\"?")
            let suffix = task.requiresAdmin
                ? "\n\n" + L("此操作需要 macOS 管理员授权。", "This action requires macOS administrator privileges.")
                : ""
            alert.informativeText = task.subtitle + suffix
            alert.addButton(withTitle: task.requiresAdmin ? L("继续并授权", "Continue") : L("确认执行", "Run"))
            alert.addButton(withTitle: L("取消", "Cancel"))
            if let win = window {
                alert.beginSheetModal(for: win) { resp in
                    if resp == .alertFirstButtonReturn { startExecution() }
                }
            } else if alert.runModal() == .alertFirstButtonReturn {
                startExecution()
            }
        } else {
            startExecution()
        }
    }
}

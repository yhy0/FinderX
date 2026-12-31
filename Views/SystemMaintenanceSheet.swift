import AppKit
import Foundation

/// Single-column maintenance table must follow the actual clip viewport;
/// the initial 660pt column is otherwise retained at the 620pt window minimum.
private final class MaintenanceTableScrollView: GlassScrollView {
    private var updatingColumn = false
    override func tile() {
        super.tile()
        guard !updatingColumn, let table = documentView as? NSTableView,
              let column = table.tableColumns.first, contentView.bounds.width > 0 else { return }
        let width = contentView.bounds.width
        guard abs(column.width - width) > 0.5 else { return }
        updatingColumn = true
        column.width = width
        table.sizeToFit()
        updatingColumn = false
    }
}

// MARK: - System Maintenance & Admin Cleanup Sheet (Mole Optimize Parity)

@MainActor
final class SystemMaintenanceSheetController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    private enum RowEntry {
        case sectionHeader(MaintenanceTaskGroup)
        case task(MaintenanceTaskKind)
    }

    private let rows: [RowEntry]
    private var runningTasks = Set<MaintenanceTaskKind>()
    private var resultsByTask: [MaintenanceTaskKind: MaintenanceTaskResult] = [:]
    private var reviewingPlists = false

    private let headerTitle = NSTextField(labelWithString: L("系统维护与高级清理工具箱", "System Maintenance & Admin Cleanup"))
    private let headerSubtitle = NSTextField(labelWithString: L("用户态维护无需密码；系统级清理会弹出 macOS 原生管理员授权窗口。", "User tasks need no password; system tasks prompt for macOS administrator authorization."))
    private let tableView = NSTableView()
    private let scrollView = MaintenanceTableScrollView()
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
        win.delegate = self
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

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // Closing a sheet must not imply that an already authorized mutation was cancelled.
        !runningTasks.contains { $0.group != .readOnlyAudit || $0 == .lintAndRepairCorruptPlists && reviewingPlists } && !reviewingPlists
    }

    @objc private func closeClicked() {
        guard let win = window, windowShouldClose(win) else { return }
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
            titleLbl.toolTip = task.title
            titleLbl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            let subLbl = NSTextField(labelWithString: task.subtitle)
            subLbl.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
            subLbl.textColor = .secondaryLabelColor
            subLbl.lineBreakMode = .byTruncatingTail
            subLbl.toolTip = task.subtitle
            subLbl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            let textStack = NSStackView(views: [titleLbl, subLbl])
            textStack.orientation = .vertical
            textStack.alignment = .leading
            textStack.spacing = 2
            textStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
            textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            if let res = resultsByTask[task] {
                let firstLine = res.message.components(separatedBy: .newlines).first ?? res.message
                let appearance: (String, NSColor)
                switch res.outcome {
                case .completed: appearance = ("✓ ", .systemGreen)
                case .audit: appearance = ("ⓘ ", .secondaryLabelColor)
                case .skipped: appearance = ("– ", .secondaryLabelColor)
                case .partial: appearance = ("⚠ ", .systemOrange)
                case .failed: appearance = ("✕ ", .systemRed)
                }
                let resLbl = NSTextField(labelWithString: appearance.0 + firstLine)
                resLbl.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
                resLbl.textColor = appearance.1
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
                pill.layer?.cornerCurve = .continuous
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
                runBtn.isEnabled = runningTasks.isEmpty && !reviewingPlists
                runBtn.setContentHuggingPriority(.required, for: .horizontal)
                runBtn.setContentCompressionResistancePriority(.required, for: .horizontal)
                rightBox.addArrangedSubview(runBtn)
                if task == .lintAndRepairCorruptPlists, let result = resultsByTask[task], !result.plistCandidates.isEmpty {
                    let review = NSButton(title: L("复核候选", "Review"), target: self, action: #selector(reviewPlistsClicked))
                    review.bezelStyle = .rounded; review.controlSize = .small
                    review.isEnabled = runningTasks.isEmpty && !reviewingPlists
                    rightBox.addArrangedSubview(review)
                }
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

    private func finishTask(_ result: MaintenanceTaskResult) {
        runningTasks.remove(result.task)
        resultsByTask[result.task] = result
        statusLabel.stringValue = "\(result.task.title)：\(result.message.components(separatedBy: .newlines).first ?? result.message)"
        statusLabel.toolTip = result.message
        closeButton.isEnabled = window.map { windowShouldClose($0) } ?? true
        tableView.reloadData()
    }

    @objc private func reviewPlistsClicked() {
        guard let result = resultsByTask[.lintAndRepairCorruptPlists] else { return }
        reviewPlists(result)
    }

    /// Audit completion never starts a mutation. Even candidates corroborated by two
    /// independent parsers are all unselected, then a separate confirmation is required.
    private func reviewPlists(_ result: MaintenanceTaskResult) {
        guard !reviewingPlists, runningTasks.isEmpty, !result.plistCandidates.isEmpty,
              let win = window, win.isVisible else { return }
        reviewingPlists = true
        closeButton.isEnabled = false; tableView.reloadData()
        let candidates = result.plistCandidates
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L("复核明确损坏的偏好文件", "Review confirmed corrupt preferences")
        alert.informativeText = L("只读检查未修改文件。勾选要移入废纸篓的项目；默认均不选。移走偏好设置可能导致应用重置设置，可从废纸篓手动还原至 Preferences 原位置。",
                                  "The audit changed nothing. Select individual files to move to Trash; none are preselected. Moving preferences can reset application settings. Restore originals manually from Trash to their Preferences location.")
        // Cancel is the default, not Continue or a destructive action.
        alert.addButton(withTitle: L("取消", "Cancel"))
        alert.addButton(withTitle: L("复核选中项…", "Review selected…"))
        let checks: [NSButton] = candidates.map { item in
            let box = NSButton(checkboxWithTitle: item.url.lastPathComponent, target: nil, action: nil)
            box.state = .off
            box.toolTip = item.url.path + "\n" + item.reason
            return box
        }
        let document = NSStackView(views: checks)
        document.orientation = .vertical; document.alignment = .leading; document.spacing = 7
        let contentHeight = max(38, CGFloat(checks.count) * 24)
        document.frame = NSRect(x: 0, y: 0, width: 425, height: contentHeight)
        document.autoresizingMask = [.width]
        let scroll = GlassScrollView(frame: NSRect(x: 0, y: 0, width: 440, height: min(260, contentHeight)))
        scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        scroll.documentView = document
        alert.accessoryView = scroll
        alert.beginSheetModal(for: win) { [weak self] response in
            guard let self else { return }
            if response != .alertSecondButtonReturn {
                self.endPlistReview(); return
            }
            let selected = zip(candidates, checks).compactMap { $0.1.state == .on ? $0.0 : nil }
            guard !selected.isEmpty else { self.endPlistReview(); return }
            self.confirmPlistRepair(selected)
        }
    }

    private func endPlistReview() {
        reviewingPlists = false
        closeButton.isEnabled = window.map { windowShouldClose($0) } ?? true
        tableView.reloadData()
    }

    private func confirmPlistRepair(_ selected: [PlistRepairCandidate]) {
        guard let win = window, win.isVisible, reviewingPlists else { endPlistReview(); return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("将选中的 \(selected.count) 个偏好文件移入废纸篓？", "Move \(selected.count) selected preference file(s) to Trash?")
        alert.informativeText = L("将再次检查文件身份与解析结果。已变化、运行中、无法确认的文件一律跳过。此操作可能重置对应应用设置；原文件保留在废纸篓，可手动恢复。\n\n",
                                  "File identity and both parser results will be checked again. Changed, running or inconclusive files will be skipped. This may reset application preferences; originals remain in Trash.\n\n")
            + selected.prefix(12).map { $0.url.lastPathComponent }.joined(separator: "\n")
        alert.addButton(withTitle: L("取消", "Cancel"))
        alert.addButton(withTitle: L("确认并移入废纸篓", "Confirm and move to Trash"))
        alert.beginSheetModal(for: win) { [weak self] response in
            guard let self else { return }
            guard response == .alertSecondButtonReturn else { self.endPlistReview(); return }
            let task = MaintenanceTaskKind.lintAndRepairCorruptPlists
            self.runningTasks.insert(task)
            self.statusLabel.stringValue = L("正在复检并处理已确认的偏好文件…", "Revalidating selected preferences…")
            self.tableView.reloadData()
            SystemMaintenanceService.repairSelectedPreferences(selected, explicitlyConfirmed: true) { [weak self] outcome in
                guard let self else { return }
                self.reviewingPlists = false
                self.finishTask(outcome)
                if !outcome.success { AlertPresenter.showWarning(title: task.title, message: outcome.message, in: self.window) }
            }
        }
    }

    @objc private func runTaskClicked(_ sender: NSButton) {
        let row = sender.tag
        guard rows.indices.contains(row), case .task(let task) = rows[row] else { return }
        guard runningTasks.isEmpty, !reviewingPlists else { return }

        let startExecution = { [weak self] in
            guard let self, self.runningTasks.isEmpty, !self.reviewingPlists else { return }
            self.runningTasks.insert(task)
            self.statusLabel.stringValue = L("正在执行：\(task.title)…", "Running: \(task.title)…")
            self.closeButton.isEnabled = self.window.map { self.windowShouldClose($0) } ?? false
            self.tableView.reloadData()

            SystemMaintenanceService.run(task: task) { [weak self] result in
                guard let self else { return }
                self.finishTask(result)
                if task == .lintAndRepairCorruptPlists && !result.plistCandidates.isEmpty {
                    self.reviewPlists(result)
                    return
                }

                // Show full multi-line reports or failures cleanly (informational for success, warning for failure)
                if self.window?.isVisible == true && (result.message.contains("\n") || !result.success) {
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

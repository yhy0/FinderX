import AppKit
import Foundation

/// Preserve the PID and destructive-action columns at the minimum window
/// width. Let the two path/name columns truncate with their full tooltips.
private final class LockInspectorTableScrollView: GlassScrollView {
    private var updatingColumns = false
    private var previousViewport: CGFloat = 0
    override func tile() {
        super.tile()
        guard !updatingColumns, let table = documentView as? NSTableView,
              table.tableColumns.count == 4 else { return }
        let width = contentView.bounds.width
        guard width > 0, abs(width - previousViewport) > 0.5 else { return }
        previousViewport = width
        updatingColumns = true
        defer { updatingColumns = false }
        let columns = table.tableColumns
        let pidWidth: CGFloat = 66, actionWidth: CGFloat = 112
        let available = max(0, width - pidWidth - actionWidth - table.intercellSpacing.width * CGFloat(columns.count))
        columns[0].width = max(columns[0].minWidth, floor(available * 0.5))
        columns[1].width = pidWidth
        columns[2].width = max(columns[2].minWidth, available - columns[0].width)
        columns[3].width = actionWidth
        table.sizeToFit()
    }
}

@MainActor
final class FileLockInspectorWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private static var activeController: FileLockInspectorWindowController?

    private let target: LockInspectionTarget
    private let onWillEjectVolume: ((URL) -> Void)?
    private let onDidEjectVolume: (() -> Void)?

    private var holders: [FileLockHolder] = []
    private var isScanning = false
    private var scanTask: Task<Void, Never>?

    private let targetIconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let pathLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()
    private let tableView = NSTableView()
    private let scrollView = LockInspectorTableScrollView()
    private let emptyHintLabel = NSTextField(wrappingLabelWithString: "")

    private let rescanButton = NSButton()
    private let primaryActionButton = NSButton()
    private let secondaryActionButton = NSButton()
    private let closeButton = NSButton()

    static func present(
        for target: LockInspectionTarget,
        relativeTo parentWindow: NSWindow? = nil,
        onWillEjectVolume: ((URL) -> Void)? = nil,
        onDidEjectVolume: (() -> Void)? = nil
    ) {
        activeController?.close()
        let controller = FileLockInspectorWindowController(
            target: target,
            onWillEjectVolume: onWillEjectVolume,
            onDidEjectVolume: onDidEjectVolume
        )
        activeController = controller
        if let parentWindow, let win = controller.window {
            let parentFrame = parentWindow.frame
            let size = win.frame.size
            let origin = NSPoint(
                x: parentFrame.midX - size.width / 2,
                y: parentFrame.midY - size.height / 2
            )
            win.setFrameOrigin(origin)
        } else {
            controller.window?.center()
        }
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        controller.startScan()
    }

    private init(
        target: LockInspectionTarget,
        onWillEjectVolume: ((URL) -> Void)?,
        onDidEjectVolume: (() -> Void)?
    ) {
        self.target = target
        self.onWillEjectVolume = onWillEjectVolume
        self.onDidEjectVolume = onDidEjectVolume

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 580, height: 390),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = target.isVolume
            ? L("外接盘占用检测与解锁", "Volume Lock Inspector & Unlocker")
            : L("文件占用进程检测", "File Lock Inspector")
        window.minSize = NSSize(width: 500, height: 320)
        window.isReleasedWhenClosed = false

        super.init(window: window)
        window.delegate = self
        setupUI()
    }

    #if DEBUG
    /// Construct the actual production window without presenting it or scanning real processes.
    static func layoutAuditFixture(target: LockInspectionTarget) -> FileLockInspectorWindowController {
        FileLockInspectorWindowController(target: target, onWillEjectVolume: nil, onDidEjectVolume: nil)
    }
    func layoutAuditRender(holders: [FileLockHolder], scanning: Bool) {
        self.holders = holders
        isScanning = scanning
        statusLabel.stringValue = scanning
            ? L("正在扫描占用进程…", "Scanning open handles…")
            : L("发现 \(holders.count) 个占用进程（扫描超时，结果可能不完整）", "\(holders.count) process(es) (timed out, partial)")
        updateActionButtons()
        tableView.reloadData()
    }
    #endif

    required init?(coder: NSCoder) { nil }

    func windowWillClose(_ notification: Notification) {
        scanTask?.cancel()
        scanTask = nil
        if Self.activeController === self {
            Self.activeController = nil
        }
    }

    // MARK: - UI Setup

    private func setupUI() {
        guard let contentView = window?.contentView else { return }

        targetIconView.image = FileIconCache.shared.icon(forPath: target.url.path, pointSize: 34)
        targetIconView.translatesAutoresizingMaskIntoConstraints = false
        targetIconView.widthAnchor.constraint(equalToConstant: 34).isActive = true
        targetIconView.heightAnchor.constraint(equalToConstant: 34).isActive = true

        titleLabel.stringValue = target.displayName
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        SettingsUI.configureTruncatingLabel(titleLabel, mode: .byTruncatingMiddle)
        titleLabel.toolTip = target.displayName

        pathLabel.stringValue = target.url.path
        pathLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        pathLabel.textColor = .secondaryLabelColor
        SettingsUI.configureTruncatingLabel(pathLabel, mode: .byTruncatingMiddle)
        pathLabel.toolTip = target.url.path

        let titleStack = NSStackView(views: [titleLabel, pathLabel])
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 2
        titleStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        for label in [titleLabel, pathLabel] {
            label.widthAnchor.constraint(equalTo: titleStack.widthAnchor).isActive = true
        }

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.alignment = .left
        // A long filename and a partial/timeout result must not compete for
        // the same row. Keep the filename/path compact and give feedback
        // the full width on its own line.
        SettingsUI.configureWrappingLabel(statusLabel)
        titleStack.addArrangedSubview(statusLabel)
        titleStack.setCustomSpacing(5, after: pathLabel)
        statusLabel.widthAnchor.constraint(equalTo: titleStack.widthAnchor).isActive = true

        let headerRow = NSStackView(views: [targetIconView, titleStack, spinner])
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 10
        headerRow.translatesAutoresizingMaskIntoConstraints = false

        let topSep = SoftSeparatorView(axis: .horizontal)
        topSep.translatesAutoresizingMaskIntoConstraints = false

        let procCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("lockProc"))
        procCol.title = L("占用进程", "Process")
        procCol.minWidth = 120
        procCol.width = 185
        procCol.resizingMask = [.autoresizingMask, .userResizingMask]

        let pidCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("lockPID"))
        pidCol.title = "PID"
        pidCol.minWidth = 56
        pidCol.width = 66
        pidCol.resizingMask = .userResizingMask

        let handleCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("lockHandle"))
        handleCol.title = L("占用文件 / 句柄", "Open Handle")
        handleCol.minWidth = 100
        handleCol.width = 185
        handleCol.resizingMask = [.autoresizingMask, .userResizingMask]

        let actionCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("lockAction"))
        actionCol.title = L("操作", "Action")
        actionCol.minWidth = 108
        actionCol.width = 112
        actionCol.resizingMask = []

        tableView.addTableColumn(procCol)
        tableView.addTableColumn(pidCol)
        tableView.addTableColumn(handleCol)
        tableView.addTableColumn(actionCol)
        tableView.rowHeight = 32
        tableView.style = .plain
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.columnAutoresizingStyle = .noColumnAutoresizing
        tableView.dataSource = self
        tableView.delegate = self

        let menu = NSMenu()
        menu.delegate = self
        tableView.menu = menu

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .bezelBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        emptyHintLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body)
        emptyHintLabel.textColor = .secondaryLabelColor
        emptyHintLabel.alignment = .center
        emptyHintLabel.isHidden = true
        emptyHintLabel.translatesAutoresizingMaskIntoConstraints = false

        rescanButton.title = L("重新扫描", "Re-scan")
        rescanButton.bezelStyle = .rounded
        rescanButton.target = self
        rescanButton.action = #selector(rescanClicked)

        if target.isVolume {
            primaryActionButton.title = L("结束占用并安全推出", "Unlock & Eject")
            primaryActionButton.bezelStyle = .rounded
            primaryActionButton.keyEquivalent = "\r"
            primaryActionButton.target = self
            primaryActionButton.action = #selector(unlockAndEjectClicked)

            secondaryActionButton.title = L("直接重试推出", "Retry Eject")
            secondaryActionButton.bezelStyle = .rounded
            secondaryActionButton.target = self
            secondaryActionButton.action = #selector(retryEjectClicked)
            secondaryActionButton.isHidden = false
        } else {
            primaryActionButton.title = L("全部结束", "Quit All")
            primaryActionButton.bezelStyle = .rounded
            primaryActionButton.target = self
            primaryActionButton.action = #selector(terminateAllClicked)

            secondaryActionButton.isHidden = true
        }

        closeButton.title = L("关闭", "Close")
        closeButton.bezelStyle = .rounded
        closeButton.keyEquivalent = "\u{1b}"
        closeButton.target = self
        closeButton.action = #selector(closeClicked)

        let footerSpacer = NSView()
        footerSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let footerViews: [NSView] = target.isVolume
            ? [rescanButton, footerSpacer, secondaryActionButton, primaryActionButton, closeButton]
            : [rescanButton, footerSpacer, primaryActionButton, closeButton]
        let footerRow = NSStackView(views: footerViews)
        footerRow.orientation = .horizontal
        footerRow.alignment = .centerY
        footerRow.spacing = 8
        footerRow.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(headerRow)
        contentView.addSubview(topSep)
        contentView.addSubview(scrollView)
        contentView.addSubview(emptyHintLabel)
        contentView.addSubview(footerRow)

        NSLayoutConstraint.activate([
            headerRow.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 14),
            headerRow.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            headerRow.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),

            topSep.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 12),
            topSep.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            topSep.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            topSep.heightAnchor.constraint(equalToConstant: 1),

            scrollView.topAnchor.constraint(equalTo: topSep.bottomAnchor, constant: 12),
            scrollView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            scrollView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            scrollView.bottomAnchor.constraint(equalTo: footerRow.topAnchor, constant: -12),

            emptyHintLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyHintLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
            emptyHintLabel.widthAnchor.constraint(lessThanOrEqualTo: scrollView.widthAnchor, constant: -48),

            footerRow.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            footerRow.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            footerRow.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -14)
        ])

        updateActionButtons()
    }

    // MARK: - Scanning & Actions

    private func startScan() {
        scanTask?.cancel()
        isScanning = true
        spinner.startAnimation(nil)
        statusLabel.stringValue = L("正在扫描占用进程…", "Scanning open handles…")
        emptyHintLabel.isHidden = true
        updateActionButtons()

        let currentTarget = target
        scanTask = Task { [weak self] in
            let result = await FileLockInspectorService.inspectLocks(for: currentTarget)
            guard !Task.isCancelled, let self else { return }
            let found = result.holders
            self.holders = found
            self.isScanning = false
            self.spinner.stopAnimation(nil)
            self.tableView.reloadData()

            if found.isEmpty {
                if result.timedOut {
                    self.statusLabel.stringValue = L("扫描超时", "Scan timed out")
                    self.statusLabel.textColor = .systemOrange
                    self.emptyHintLabel.stringValue = L(
                        "目标目录文件过多，占用扫描在 6 秒内未能完成。\n建议进入子目录或针对具体文件重新检测。",
                        "The target directory is too large and lock inspection timed out after 6s.\nTry inspecting a narrower subfolder or specific file."
                    )
                } else {
                    self.statusLabel.stringValue = L("未发现占用进程", "No locks found")
                    self.statusLabel.textColor = .systemGreen
                    self.emptyHintLabel.stringValue = currentTarget.isVolume
                        ? L("当前没有用户进程占用此卷宗，可以直接点击下方「直接重试推出」。\n（注：部分 root 权限系统进程如 Spotlight 索引可能需要稍候几秒）",
                            "No user processes are holding open files on this volume. You can retry ejecting now.\n(Note: root system services like Spotlight may finish momentarily.)")
                        : L("当前没有检测到进程占用此文件或文件夹。",
                            "No processes are currently holding open handles on this item.")
                }
                self.emptyHintLabel.isHidden = false
            } else {
                self.statusLabel.stringValue = result.timedOut
                    ? L("发现 \(found.count) 个占用进程（扫描超时，结果可能不完整）", "\(found.count) process(es) (timed out, partial)")
                    : L("发现 \(found.count) 个占用进程", "\(found.count) process(es) locking")
                self.statusLabel.textColor = .systemOrange
                self.emptyHintLabel.isHidden = true
            }
            self.updateActionButtons()
        }
    }

    private func updateActionButtons() {
        let killableCount = holders.filter { !$0.isSystemCritical && !$0.isCurrentApp }.count
        rescanButton.isEnabled = !isScanning
        if target.isVolume {
            primaryActionButton.isEnabled = !isScanning && killableCount > 0
            secondaryActionButton.isEnabled = !isScanning
        } else {
            primaryActionButton.isEnabled = !isScanning && killableCount > 0
        }
    }

    @objc private func rescanClicked() {
        startScan()
    }

    @objc private func closeClicked() {
        close()
    }

    @objc private func terminateAllClicked() {
        let killable = holders.filter { !$0.isSystemCritical && !$0.isCurrentApp }
        guard !killable.isEmpty else { return }
        _ = FileLockInspectorService.terminateAll(killable, force: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
            self?.startScan()
        }
    }

    @objc private func unlockAndEjectClicked() {
        let killable = holders.filter { !$0.isSystemCritical && !$0.isCurrentApp }
        if !killable.isEmpty {
            _ = FileLockInspectorService.terminateAll(killable, force: false)
        }
        statusLabel.stringValue = L("正在释放占用并推出…", "Releasing locks & ejecting…")
        statusLabel.textColor = .secondaryLabelColor
        spinner.startAnimation(nil)
        primaryActionButton.isEnabled = false
        secondaryActionButton.isEnabled = false

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { [weak self] in
            self?.performEjectAttempt()
        }
    }

    @objc private func retryEjectClicked() {
        statusLabel.stringValue = L("正在推出…", "Ejecting…")
        spinner.startAnimation(nil)
        primaryActionButton.isEnabled = false
        secondaryActionButton.isEnabled = false
        performEjectAttempt()
    }

    private func performEjectAttempt() {
        let url = target.url
        let name = target.displayName
        onWillEjectVolume?(url)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                try NSWorkspace.shared.unmountAndEjectDevice(at: url)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.spinner.stopAnimation(nil)
                    self.onDidEjectVolume?()
                    self.close()
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.spinner.stopAnimation(nil)
                    let alert = NSAlert()
                    alert.alertStyle = .warning
                    alert.messageText = L("仍无法推出“\(name)”", "Still Couldn’t Eject “\(name)”")
                    alert.informativeText = L(
                        "\(error.localizedDescription)\n\n如果进程未响应普通退出，可尝试点击对应行的「强杀」后再重试推出。",
                        "\(error.localizedDescription)\n\nIf a process ignored Quit, try Force Kill on that row and retry."
                    )
                    if let win = self.window {
                        alert.beginSheetModal(for: win) { _ in
                            self.startScan()
                        }
                    } else {
                        alert.runModal()
                        self.startScan()
                    }
                }
            }
        }
    }

    @objc private func quitRowClicked(_ sender: NSButton) {
        let row = tableView.row(for: sender)
        guard holders.indices.contains(row) else { return }
        let holder = holders[row]
        FileLockInspectorService.terminateHolder(holder, force: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.startScan()
        }
    }

    @objc private func forceKillRowClicked(_ sender: NSButton) {
        let row = tableView.row(for: sender)
        guard holders.indices.contains(row) else { return }
        let holder = holders[row]
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("确定强制结束“\(holder.processName)”？", "Force Kill “\(holder.processName)”?")
        alert.informativeText = L("PID \(holder.pid) 将立即终止，未保存的数据可能会丢失。", "PID \(holder.pid) will terminate immediately.")
        alert.addButton(withTitle: L("强制结束", "Force Kill"))
        alert.addButton(withTitle: L("取消", "Cancel"))
        let runKill: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard resp == .alertFirstButtonReturn else { return }
            FileLockInspectorService.terminateHolder(holder, force: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                self?.startScan()
            }
        }
        if let win = window {
            alert.beginSheetModal(for: win, completionHandler: runKill)
        } else {
            runKill(alert.runModal())
        }
    }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        holders.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard holders.indices.contains(row), let id = tableColumn?.identifier else { return nil }
        let holder = holders[row]

        switch id.rawValue {
        case "lockProc":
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
                    iv.widthAnchor.constraint(equalToConstant: 18),
                    iv.heightAnchor.constraint(equalToConstant: 18),
                    tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 6),
                    tf.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -4),
                    tf.centerYAnchor.constraint(equalTo: v.centerYAnchor)
                ])
                return v
            }()
            cell.imageView?.image = FileIconCache.shared.icon(forPath: holder.revealURL.path, pointSize: 18)
            cell.textField?.stringValue = holder.processName
            cell.toolTip = [holder.processName,holder.executablePath].filter{!$0.isEmpty}.joined(separator:"\n")
            return cell

        case "lockPID":
            let tf = (tableView.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
            tf.identifier = id
            tf.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular)
            tf.textColor = .secondaryLabelColor
            tf.alignment = .right
            tf.stringValue = "\(holder.pid)"
            return tf

        case "lockHandle":
            let tf = (tableView.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
            tf.identifier = id
            tf.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
            tf.textColor = .secondaryLabelColor
            tf.lineBreakMode = .byTruncatingMiddle
            tf.stringValue = holder.primaryOpenPathSummary
            tf.toolTip = holder.openPaths.prefix(12).joined(separator: "\n")
            return tf

        case "lockAction":
            let container = NSView()
            if holder.isSystemCritical || holder.isCurrentApp {
                let lbl = NSTextField(labelWithString: holder.isCurrentApp ? L("当前应用", "This App") : L("系统保护", "Protected"))
                lbl.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
                lbl.textColor = LiquidGlassTokens.readableSecondaryText
                lbl.translatesAutoresizingMaskIntoConstraints = false
                container.addSubview(lbl)
                NSLayoutConstraint.activate([
                    lbl.centerXAnchor.constraint(equalTo: container.centerXAnchor),
                    lbl.centerYAnchor.constraint(equalTo: container.centerYAnchor)
                ])
                return container
            }

            let quitBtn = NSButton(title: L("结束", "Quit"), target: self, action: #selector(quitRowClicked(_:)))
            quitBtn.bezelStyle = .rounded
            quitBtn.controlSize = .mini

            let forceBtn = NSButton(title: L("强杀", "Kill"), target: self, action: #selector(forceKillRowClicked(_:)))
            forceBtn.bezelStyle = .rounded
            forceBtn.controlSize = .mini
            forceBtn.contentTintColor = .systemRed

            let stack = NSStackView(views: [quitBtn, forceBtn])
            stack.orientation = .horizontal
            stack.alignment = .centerY
            stack.spacing = 4
            stack.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -4),
                stack.centerYAnchor.constraint(equalTo: container.centerYAnchor)
            ])
            return container

        default:
            return nil
        }
    }
}

extension FileLockInspectorWindowController: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = tableView.clickedRow
        guard holders.indices.contains(row) else { return }
        let holder = holders[row]

        let reveal = NSMenuItem(title: L("在访达中显示程序", "Reveal App in Finder"), action: #selector(menuRevealApp(_:)), keyEquivalent: "")
        reveal.target = self
        reveal.representedObject = holder
        menu.addItem(reveal)

        let copyPID = NSMenuItem(title: L("复制 PID (\(holder.pid))", "Copy PID (\(holder.pid))"), action: #selector(menuCopyPID(_:)), keyEquivalent: "")
        copyPID.target = self
        copyPID.representedObject = holder
        menu.addItem(copyPID)

        if let firstPath = holder.openPaths.first {
            let copyHandle = NSMenuItem(title: L("复制占用路径", "Copy Locked Path"), action: #selector(menuCopyHandle(_:)), keyEquivalent: "")
            copyHandle.target = self
            copyHandle.representedObject = firstPath
            menu.addItem(copyHandle)
        }
    }

    @objc private func menuRevealApp(_ sender: NSMenuItem) {
        guard let holder = sender.representedObject as? FileLockHolder else { return }
        NSWorkspace.shared.activateFileViewerSelecting([holder.revealURL])
    }

    @objc private func menuCopyPID(_ sender: NSMenuItem) {
        guard let holder = sender.representedObject as? FileLockHolder else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("\(holder.pid)", forType: .string)
    }

    @objc private func menuCopyHandle(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(path, forType: .string)
    }
}

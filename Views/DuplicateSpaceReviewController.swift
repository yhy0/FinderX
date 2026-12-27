import AppKit
import Foundation

/// A dedicated review sheet keeps expensive content comparison separate from
/// Space Analysis's fast metadata scan, and keeps all selections out of its
/// ordinary large-file/cleanup actions.
@MainActor
final class DuplicateSpaceReviewController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private enum Row {
        case group(Int)
        case file(group: Int, file: Int)
    }

    private let requested: URL
    private let policy: DuplicateSpacePolicy
    private var report: DuplicateSpaceReport?
    private var rows: [Row] = []
    private var selected: Set<URL> = []
    // Session-local verified Trash receipts survive closing/reopening the
    // sheet. No generic redo (which would bypass retained-copy proof).
    private static var sessionReceipts: [String: [DuplicateSpaceScanner.TrashReceipt]] = [:]
    private var receipts: [DuplicateSpaceScanner.TrashReceipt] = []
    private var receiptKey: String { requested.path }
    private func updateSessionReceipts() {
        if receipts.isEmpty { Self.sessionReceipts.removeValue(forKey: receiptKey) }
        else { Self.sessionReceipts[receiptKey] = receipts }
    }
    private var control: FileOperationCancellation?
    private var mutating = false
    private var closed = false
    private var waitingForConfirmation = false
    private let onRemoved: ([URL], Set<String>, Bool) -> Void
    private let onRestored: ([URL]) -> Void

    private let subtitle = NSTextField(wrappingLabelWithString: "")
    private let summary = NSTextField(labelWithString: "")
    private let status = NSTextField(wrappingLabelWithString: "")
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")
    private let scanButton = SpacePillButton(title: L("开始检测", "Find Duplicates"), symbol: "magnifyingglass", tone: .accent)
    private let closeButton = NSButton(title: L("完成", "Done"), target: nil, action: nil)
    private let revealButton = SpacePillButton(title: L("定位文件", "Reveal"), symbol: "arrow.forward.square", tone: .subtle)
    private let clearButton = SpacePillButton(title: L("取消勾选", "Clear Selection"), symbol: "xmark", tone: .subtle)
    private let restoreButton = SpacePillButton(title: L("还原", "Restore"), symbol: "arrow.uturn.backward", tone: .subtle)
    private let trashButton = SpacePillButton(title: L("移到废纸篓", "Move to Trash"), symbol: "trash", tone: .destructive)
    private let progress = NSProgressIndicator()
    private let table = NSTableView()
    private let scroll = GlassScrollView()

    init(directory: URL, policy: DuplicateSpacePolicy = .init(),
         onRemoved: @escaping ([URL], Set<String>, Bool) -> Void,
         onRestored: @escaping ([URL]) -> Void) {
        requested = directory
        self.policy = policy
        self.onRemoved = onRemoved
        self.onRestored = onRestored
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 565),
                           styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        win.title = L("重复文件", "Duplicate Files")
        win.minSize = NSSize(width: 660, height: 420)
        win.isOpaque = false
        win.backgroundColor = .clear
        win.isReleasedWhenClosed = false
        super.init(window: win)
        win.delegate = self
        setup(win)
        receipts = Self.sessionReceipts[receiptKey] ?? []
        status.stringValue = L("只检测至少 4 KB 的独立普通文件。跳过系统、云同步、隐藏目录、应用包及 Git 项目；文件名相同不代表内容重复。",
                               "Checks independent regular files of at least 4 KB. Skips system, cloud, hidden, package and Git paths; matching names are not enough.")
        emptyLabel.stringValue = L("准备就绪 · 点击「开始检测」", "Ready · Click Find Duplicates")
        updateActions()
    }

    required init?(coder: NSCoder) { nil }

    static func present(from owner: NSWindow, directory: URL,
                        onRemoved: @escaping ([URL], Set<String>, Bool) -> Void,
                        onRestored: @escaping ([URL]) -> Void) {
        guard owner.attachedSheet == nil else { return }
        let controller = Self(directory: directory, onRemoved: onRemoved, onRestored: onRestored)
        guard let sheet = controller.window else { return }
        owner.beginSheet(sheet) { _ in
            // Retain until the native sheet has ended.
            controller.didEnd()
        }
    }

    private func setup(_ win: NSWindow) {
        let backdrop = GlassSurfaceView(role: .workspaceBackdrop)
        win.contentView = backdrop
        let root = backdrop.contentContainer

        let heading = NSTextField(labelWithString: L("查找内容相同的文件", "Find Files With Identical Content"))
        heading.font = .systemFont(ofSize: 20, weight: .semibold)
        heading.textColor = .labelColor
        let displayedPath = requested.path == "/" || requested.path == "/System/Volumes/Data" ? policy.home.path : requested.path
        subtitle.stringValue = L("检测范围：\(displayedPath)", "Scope: \(displayedPath)")
        subtitle.font = .systemFont(ofSize: 11)
        subtitle.textColor = LiquidGlassTokens.readableSecondaryText
        subtitle.lineBreakMode = .byTruncatingMiddle
        subtitle.maximumNumberOfLines = 1
        subtitle.toolTip = displayedPath
        let headerText = NSStackView(views: [heading, subtitle])
        headerText.orientation = .vertical
        headerText.alignment = .leading
        headerText.spacing = 4
        headerText.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        progress.style = .spinning
        progress.controlSize = .small
        progress.isIndeterminate = true
        progress.isDisplayedWhenStopped = false
        progress.setContentHuggingPriority(.required, for: .horizontal)

        scanButton.target = self; scanButton.action = #selector(scanPressed)
        let headerSpacer = NSView()
        headerSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let header = NSStackView(views: [headerText, headerSpacer, progress, scanButton])
        header.orientation = .horizontal; header.alignment = .centerY; header.spacing = 8

        summary.font = .systemFont(ofSize: 13, weight: .semibold)
        summary.textColor = .labelColor
        summary.lineBreakMode = .byTruncatingTail

        status.font = .systemFont(ofSize: 11)
        status.textColor = LiquidGlassTokens.readableSecondaryText
        status.maximumNumberOfLines = 3

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("duplicateRow"))
        col.minWidth = 360
        col.resizingMask = .autoresizingMask
        table.addTableColumn(col)
        table.headerView = nil
        table.style = .plain
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.backgroundColor = .clear
        table.intercellSpacing = NSSize(width: 0, height: 1)
        table.selectionHighlightStyle = .regular
        table.allowsMultipleSelection = false
        table.allowsEmptySelection = true
        table.dataSource = self; table.delegate = self
        table.target = self; table.doubleAction = #selector(revealSelected)

        scroll.documentView = table
        scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        scroll.hasHorizontalScroller = false; scroll.drawsBackground = false
        scroll.borderType = .noBorder

        let card = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true)
        emptyLabel.font = .systemFont(ofSize: 13, weight: .medium)
        emptyLabel.textColor = LiquidGlassTokens.readableSecondaryText
        emptyLabel.alignment = .center
        emptyLabel.maximumNumberOfLines = 3
        for child in [scroll, emptyLabel] {
            child.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(child)
        }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: card.topAnchor, constant: 5),
            scroll.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -5),
            scroll.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 3),
            scroll.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -3),
            emptyLabel.centerXAnchor.constraint(equalTo: card.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: card.leadingAnchor, constant: 18),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -18),
        ])

        revealButton.target = self; revealButton.action = #selector(revealSelected)
        clearButton.target = self; clearButton.action = #selector(clearSelection)
        restoreButton.target = self; restoreButton.action = #selector(restorePressed)
        trashButton.target = self; trashButton.action = #selector(trashPressed)
        closeButton.bezelStyle = .rounded
        closeButton.keyEquivalent = "\u{1b}"
        closeButton.target = self; closeButton.action = #selector(closePressed)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let footer = NSStackView(views: [revealButton, clearButton, restoreButton, spacer, trashButton, closeButton])
        footer.orientation = .horizontal; footer.alignment = .centerY; footer.spacing = 8

        for child in [header, summary, status, card, footer] {
            child.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(child)
            child.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 18).isActive = true
            child.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -18).isActive = true
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.topAnchor, constant: 17),
            summary.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 14),
            status.topAnchor.constraint(equalTo: summary.bottomAnchor, constant: 5),
            card.topAnchor.constraint(equalTo: status.bottomAnchor, constant: 12),
            card.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -12),
            footer.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -15)
        ])
    }

    private func setReport(_ report: DuplicateSpaceReport?) {
        self.report = report
        rows.removeAll(keepingCapacity: true)
        selected.removeAll()
        if let report {
            for (index, group) in report.groups.enumerated() {
                rows.append(.group(index))
                for file in group.files.indices { rows.append(.file(group: index, file: file)) }
            }
        }
        table.deselectAll(nil)
        table.reloadData()
        updateActions()
    }

    private func updateActions() {
        let busy = control != nil
        let groups = report?.groups ?? []
        let count = groups.count
        let logical = report?.logicalDuplicateBytes ?? 0
        if let report, report.state == .complete || report.state == .partial {
            let chosenBytes = groups.lazy.flatMap(\.files).filter { self.selected.contains($0.url) }
                .reduce(Int64(0)) { DuplicateSpaceScanner.saturatingAdd($0, $1.bytes) }
            let chosenSize = selected.isEmpty ? "" : " (\(FileItem.formattedSize(chosenBytes)))"
            summary.stringValue = L("\(count) 组 · 重复内容逻辑大小 \(FileItem.formattedSize(logical)) · 已选 \(selected.count) 项\(chosenSize)",
                                     "\(count) groups · \(FileItem.formattedSize(logical)) logical duplicate size · \(selected.count) selected\(chosenSize)")
        } else {
            summary.stringValue = L("不自动选择文件，每组至少保留一份", "Nothing is selected automatically; keep at least one copy in each group")
        }
        trashButton.isEnabled = !busy && !waitingForConfirmation && !selected.isEmpty
        clearButton.isEnabled = !busy && !selected.isEmpty
        restoreButton.isHidden = receipts.isEmpty
        restoreButton.isEnabled = !busy && !waitingForConfirmation
        restoreButton.title = L("还原 (\(receipts.count))", "Restore (\(receipts.count))")
        restoreButton.toolTip = L("还原本次应用运行期间在此范围移入废纸篓的已核验项目", "Restore verified Trash moves from this scope during this app session")
        closeButton.isEnabled = !mutating
        revealButton.isEnabled = !busy && selectedFileRow() != nil
        scanButton.isEnabled = !waitingForConfirmation
        scanButton.title = busy ? (mutating ? L("取消操作", "Cancel Operation") : L("取消检测", "Cancel Scan")) : report == nil ? L("开始检测", "Find Duplicates") : L("重新检测", "Scan Again")
        scanButton.setSymbol(busy ? "xmark" : "magnifyingglass")
        scanButton.tone = busy ? .subtle : .accent
        emptyLabel.isHidden = !rows.isEmpty
    }

    @objc private func scanPressed() {
        if let control { control.cancel(); status.stringValue = L("正在取消…", "Cancelling…"); return }
        guard !mutating, !waitingForConfirmation else { return }

        let token = FileOperationCancellation()
        control = token
        setReport(nil)
        status.stringValue = L("等待磁盘扫描空闲…", "Waiting for disk scan slot…")
        emptyLabel.stringValue = L("正在检测，请稍候", "Searching for duplicates…")
        progress.startAnimation(nil)
        updateActions()
        let target = requested, safety = policy
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let value = HeavyScanCoordinator.shared.run(name: "DuplicateSpace", control: token) {
                DuplicateSpaceScanner.scan(target, policy: safety, control: token) { update in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.control === token, !self.closed, !token.isCancelled else { return }
                        switch update.phase {
                        case .discovering:
                            self.status.stringValue = L("正在收集候选文件 · 已检查 \(update.visited) 项", "Discovering files · \(update.visited) entries checked")
                        case .verifying:
                            self.status.stringValue = L("正在逐字节核验 · 已读取 \(FileItem.formattedSize(update.bytesRead))", "Verifying bytes · \(FileItem.formattedSize(update.bytesRead)) read")
                        }
                    }
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.control === token, !self.closed else { return }
                self.control = nil
                self.progress.stopAnimation(nil)
                if token.isCancelled || value?.state == .cancelled {
                    self.setReport(nil)
                    self.emptyLabel.stringValue = L("检测已取消，可重新开始", "Scan cancelled. Start again when ready.")
                    self.status.stringValue = L("未移动任何文件。", "No files moved.")
                } else if let value {
                    self.setReport(value)
                    switch value.state {
                    case .unavailable:
                        self.emptyLabel.stringValue = L("该目录受保护、不可读或不是本地可写卷", "Protected, unreadable or not a writable local volume")
                        self.status.stringValue = L("请选择用户目录或本地卷后重试。", "Select a user folder or a local volume and try again.")
                    case .partial, .complete:
                        self.emptyLabel.stringValue = value.state == .partial
                            ? L("已核验范围内未找到重复文件", "No duplicates found in the verified subset")
                            : L("未找到符合条件的重复文件", "No matching duplicate files")
                        self.status.stringValue = self.resultExplanation(value)
                    case .cancelled: break
                    }
                }
                self.updateActions()
            }
        }
    }

    private func resultExplanation(_ report: DuplicateSpaceReport) -> String {
        let note = report.state == .partial
            ? L("部分结果（达到扫描预算或有不可读项目）。", "Partial results (scan budget or inaccessible items).")
            : L("检测完成。", "Scan complete.")
        return note + L(" 每组保留一份。仅检测 ≥4 KB 的普通文件数据内容；已排除或保护 \(report.protected) 项。逻辑大小并非实际释放量（APFS 共享块），位置与元数据用途可能不同。",
                        " Keep one copy per group. Regular file data ≥4 KB only; \(report.protected) entries excluded or protected. Logical size is not reclaimable disk space (APFS shared blocks); paths and metadata may differ.")
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard rows.indices.contains(row) else { return 40 }
        switch rows[row] { case .group: return 31; case .file: return 51 }
    }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        guard rows.indices.contains(row) else { return false }
        if case .file = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row), let report else { return nil }
        let cell = NSView()
        let horizontal: NSStackView
        switch rows[row] {
        case .group(let groupIndex):
            let group = report.groups[groupIndex]
            let title = NSTextField(labelWithString: L("第 \(groupIndex + 1) 组 · \(group.files.count) 份数据内容相同", "Group \(groupIndex + 1) · \(group.files.count) byte-identical copies"))
            title.font = .systemFont(ofSize: 11.5, weight: .semibold)
            title.textColor = LiquidGlassTokens.readableSecondaryText
            let size = NSTextField(labelWithString: L("额外逻辑大小 \(FileItem.formattedSize(group.logicalDuplicateBytes))", "Extra logical size \(FileItem.formattedSize(group.logicalDuplicateBytes))"))
            size.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            size.textColor = LiquidGlassTokens.readableSecondaryText
            size.setContentCompressionResistancePriority(.required, for: .horizontal)
            let spacer = NSView(); spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
            horizontal = NSStackView(views: [title, spacer, size])
        case .file(let groupIndex, let fileIndex):
            let group = report.groups[groupIndex]
            let file = group.files[fileIndex]
            let check = NSButton(checkboxWithTitle: "", target: self, action: #selector(checkToggled(_:)))
            check.tag = row
            check.state = selected.contains(file.url) ? .on : .off
            let selectedInGroup = group.files.lazy.filter { self.selected.contains($0.url) }.count
            check.isEnabled = control == nil && (check.state == .on || selectedInGroup < group.files.count - 1)
            check.toolTip = check.isEnabled ? L("勾选后移到废纸篓", "Select to move to Trash") : L("每组必须保留一份", "Keep at least one copy in this group")
            check.setAccessibilityLabel(L("选择 \(file.url.lastPathComponent)", "Select \(file.url.lastPathComponent)"))
            check.setContentHuggingPriority(.required, for: .horizontal)
            let name = NSTextField(labelWithString: file.url.lastPathComponent)
            name.font = .systemFont(ofSize: 13, weight: .medium)
            name.lineBreakMode = .byTruncatingMiddle
            name.toolTip = file.url.lastPathComponent
            let parentPath = file.url.deletingLastPathComponent().path
            let scopePath = report.scope?.path ?? requested.path
            let displayPath: String
            if parentPath == scopePath { displayPath = L("当前检测目录", "Scan folder") }
            else if DuplicateSpacePolicy.contains(parentPath, in: scopePath) {
                displayPath = String(parentPath.dropFirst(scopePath.count + 1))
            } else { displayPath = parentPath }
            let path = NSTextField(labelWithString: displayPath)
            path.font = .systemFont(ofSize: 11)
            path.textColor = LiquidGlassTokens.readableSecondaryText
            path.lineBreakMode = .byTruncatingMiddle
            path.toolTip = file.url.path
            let date = file.modified.formatted(date: .abbreviated, time: .omitted)
            let kept = check.state == .off && selectedInGroup == group.files.count - 1
            let fileDate = NSTextField(labelWithString: kept ? L("保留 · \(date)", "Keep · \(date)") : date)
            fileDate.font = .systemFont(ofSize: 10.5)
            fileDate.textColor = LiquidGlassTokens.readableSecondaryText
            let fileSize = NSTextField(labelWithString: FileItem.formattedSize(file.bytes))
            fileSize.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)

            let text = NSStackView(views: [name, path])
            text.orientation = .vertical; text.alignment = .leading; text.spacing = 3
            let info = NSStackView(views: [fileSize, fileDate])
            info.orientation = .vertical; info.alignment = .trailing; info.spacing = 3
            for v in [name, path, text] {
                v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                v.setContentHuggingPriority(.defaultHigh, for: .horizontal)
            }
            info.setContentCompressionResistancePriority(.required, for: .horizontal)
            info.setContentHuggingPriority(.required, for: .horizontal)
            let spacer = NSView()
            spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
            spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            // A fixed trailing column keeps every size/date aligned, even
            // when names and relative folder paths have different lengths.
            horizontal = NSStackView(views: [check, text, spacer, info])
        }
        horizontal.orientation = .horizontal; horizontal.alignment = .centerY; horizontal.spacing = 9
        horizontal.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(horizontal)
        NSLayoutConstraint.activate([
            horizontal.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 12),
            horizontal.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -12),
            horizontal.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) { updateActions() }
    private func selectedFileRow() -> DuplicateSpaceFile? {
        let selectedRow = table.selectedRow
        guard rows.indices.contains(selectedRow), let report,
              case .file(let group, let file) = rows[selectedRow] else { return nil }
        return report.groups[group].files[file]
    }

    @objc private func revealSelected() {
        guard control == nil, let file = selectedFileRow() else { return }
        NSWorkspace.shared.activateFileViewerSelecting([file.url])
    }

    @objc private func checkToggled(_ sender: NSButton) {
        guard control == nil, rows.indices.contains(sender.tag), let report,
              case .file(let groupIndex, let fileIndex) = rows[sender.tag] else { return }
        let file = report.groups[groupIndex].files[fileIndex]
        if sender.state == .on {
            var proposed = selected; proposed.insert(file.url)
            guard DuplicateSpaceScanner.canSelect(proposed, in: report.groups) else {
                sender.state = .off; NSSound.beep(); return
            }
            selected = proposed
        } else {
            selected.remove(file.url)
        }
        // Reload only affected rows, preserving the scroll position and the
        // user's ability to deselect any already-checked copy.
        let indexes = IndexSet(rows.indices.filter { index in
            if case .file(let group, _) = rows[index] { return group == groupIndex }
            return false
        })
        table.reloadData(forRowIndexes: indexes, columnIndexes: IndexSet(integer: 0))
        updateActions()
    }

    @objc private func clearSelection() {
        selected.removeAll()
        table.reloadData()
        updateActions()
    }

    @objc private func trashPressed() {
        guard control == nil, !waitingForConfirmation, let report, !selected.isEmpty,
              DuplicateSpaceScanner.canSelect(selected, in: report.groups), let win = window else { return }
        waitingForConfirmation = true
        updateActions()
        let chosen = selected
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("将选中的 \(chosen.count) 个文件移到废纸篓？", "Move the \(chosen.count) selected files to Trash?")
        alert.informativeText = L("将重新核验内容和保留副本，发生变动的文件会跳过。不会永久删除。此窗口可还原本次已确认移入废纸篓的文件。",
                                  "Content and the retained copies will be rechecked. Changed items are skipped. Nothing is permanently deleted. Verified Trash moves can be restored in this window.")
        alert.addButton(withTitle: L("移到废纸篓", "Move to Trash"))
        alert.addButton(withTitle: L("取消", "Cancel"))
        alert.beginSheetModal(for: win) { [weak self] response in
            guard let self else { return }
            self.waitingForConfirmation = false
            if response == .alertFirstButtonReturn { self.performTrash(chosen, report: report) }
            else { self.updateActions() }
        }
    }

    private func performTrash(_ chosen: Set<URL>, report: DuplicateSpaceReport) {
        let token = FileOperationCancellation()
        control = token; mutating = true
        progress.startAnimation(nil)
        status.stringValue = L("正在重新确认保留副本与文件内容，请稍候…", "Rechecking retained copies and file content…")
        table.reloadData(); updateActions()
        let safety = policy
        FileOperations.performMutation({
            // Keep content reads in the same bulk-I/O lane.
            HeavyScanCoordinator.shared.run(name: "DuplicateSpaceTrash", control: token) {
                DuplicateSpaceScanner.trashSelected(chosen, report: report, policy: safety, control: token)
            }
        }, completion: { [weak self] result in
            guard let self else { return }
            self.control = nil; self.mutating = false
            self.progress.stopAnimation(nil)
            self.setReport(nil)
            switch result {
            case .success(let value):
                if let value {
                    self.receipts.append(contentsOf: value.receipts)
                    self.updateSessionReceipts()
                    // The parent updates its existing space tree and cache
                    // only for confirmed removals, even after partial success.
                    self.onRemoved(value.moved, value.removedPaths,
                                   !value.errors.isEmpty || value.moved.count != chosen.count)
                    self.status.stringValue = L("已移到废纸篓 \(value.moved.count) 项 · 跳过或未确认 \(max(0, chosen.count - value.moved.count)) 项。请重新检测。",
                                                "Moved \(value.moved.count) items to Trash · \(max(0, chosen.count - value.moved.count)) skipped or unconfirmed. Scan again.")
                    if !value.errors.isEmpty {
                        let alert = NSAlert()
                        alert.alertStyle = .warning
                        alert.messageText = L("请检查部分清理结果", "Review cleanup results")
                        alert.informativeText = value.errors.prefix(5).joined(separator: "\n")
                        if let win = self.window { alert.beginSheetModal(for: win) }
                    }
                } else { self.status.stringValue = L("操作已取消。", "Operation cancelled.") }
            case .failure(let error): self.status.stringValue = error.localizedDescription
            }
            self.emptyLabel.stringValue = L("文件状态已变化，需要重新检测", "File state has changed. Scan again.")
            self.updateActions()
        })
    }

    @objc private func restorePressed() {
        guard control == nil, !receipts.isEmpty, !waitingForConfirmation else { return }
        let token = FileOperationCancellation()
        control = token; mutating = true
        progress.startAnimation(nil)
        let saved = receipts, safety = policy
        status.stringValue = L("正在还原已核验的文件…", "Restoring verified files…")
        updateActions()
        FileOperations.performMutation({
            DuplicateSpaceScanner.restore(saved, policy: safety, control: token)
        }, completion: { [weak self] result in
            guard let self else { return }
            self.control = nil; self.mutating = false
            self.progress.stopAnimation(nil)
            self.setReport(nil)
            switch result {
            case .success(let restored):
                self.receipts = restored.remaining
                self.updateSessionReceipts()
                self.onRestored(restored.restored)
                self.status.stringValue = L("已还原 \(restored.restored.count) 项 · 未还原 \(restored.remaining.count) 项（不会覆盖新文件）。",
                                            "Restored \(restored.restored.count) · \(restored.remaining.count) not restored (no overwrites).")
                if !restored.errors.isEmpty {
                    let alert = NSAlert()
                    alert.alertStyle = .warning
                    alert.messageText = L("部分文件仍保留在废纸篓", "Some files remain in Trash")
                    alert.informativeText = restored.errors.prefix(5).joined(separator: "\n")
                    if let win = self.window { alert.beginSheetModal(for: win) }
                }
            case .failure(let error): self.status.stringValue = error.localizedDescription
            }
            self.emptyLabel.stringValue = L("文件状态已变化，需要重新检测", "File state has changed. Scan again.")
            self.updateActions()
        })
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { !mutating && !waitingForConfirmation }
    func windowWillClose(_ notification: Notification) { didEnd() }

    @objc private func closePressed() {
        guard let win = window, windowShouldClose(win) else { return }
        didEnd()
        if let parent = win.sheetParent { parent.endSheet(win) } else { win.close() }
    }

    private func didEnd() {
        closed = true
        control?.cancel()
        control = nil
    }

    #if DEBUG
    /// Isolated native fixture entry; never scans or trashes real user files.
    func testingApplyReport(_ value: DuplicateSpaceReport) {
        setReport(value)
        status.stringValue = resultExplanation(value)
    }
    var testingSelectedCount: Int { selected.count }
    var testingRowCount: Int { rows.count }
    var testingTrashEnabled: Bool { trashButton.isEnabled }
    var testingBusy: Bool { control != nil }
    func testingScan() { scanPressed() }
    func testingToggleRow(_ row: Int) {
        guard let view = tableView(table, viewFor: nil, row: row) else { return }
        func find(_ view: NSView) -> NSButton? {
            if let button = view as? NSButton { return button }
            return view.subviews.lazy.compactMap(find).first
        }
        if let button = find(view), button.isEnabled {
            button.state = button.state == .on ? .off : .on
            checkToggled(button)
        }
    }
    #endif
}

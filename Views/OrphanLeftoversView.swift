import AppKit
import Foundation

// MARK: - Orphaned Leftovers View (~/Library + ~/ Hidden Dotfiles with Strict Whitelist)

@MainActor
final class OrphanLeftoversView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    enum GroupFilter: Int {
        case all = 0
        case libraryOnly = 1
        case homeHiddenOnly = 2
    }

    var onOpenInNewTab: ((URL, [URL]) -> Void)?
    var onTrashCompleted: ((String) -> Void)?

    private let actionBar = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true)
    private let summaryLabel = NSTextField(labelWithString: "")
    private let groupFilterBtn = SpacePillButton(title: L("分组：全部", "Group: All"), symbol: "line.3.horizontal.decrease.circle", tone: .subtle)
    private let selectLibraryBtn = SpacePillButton(title: L("勾选安全残留", "Select Safe"), symbol: "checkmark.circle", tone: .accent)
    private let clearBtn = SpacePillButton(title: L("清空勾选", "Clear"), symbol: "xmark.circle", tone: .subtle)
    private let revealBtn = SpacePillButton(title: L("新标签页定位", "Reveal in New Tab"), symbol: "plus.rectangle.on.folder", tone: .subtle)
    private let trashBtn = SpacePillButton(title: L("移到废纸篓", "Move to Trash"), symbol: "trash", tone: .destructive)

    private let tableCard = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true)
    private let scrollView = ColumnFittingScrollView()
    private let tableView = ContextMenuTableView()
    private let pathFooterBar = SpacePathFooterBar()
    private let statusOverlay = NSTextField(labelWithString: "")
    private let startScanButton = SpacePillButton(title: L("开始扫描已删应用残留", "Start Leftover Scan"), symbol: "magnifyingglass", tone: .accent)
    private let scanSpinner = NSProgressIndicator()
    private let scanOverlay = ScanProgressOverlayView()
    private let scanMotion = ScanMotionController()

    private var allItems: [OrphanLeftoverItem] = []
    private var visibleItems: [OrphanLeftoverItem] = []
    private var checkedIDs: Set<String> = []
    private var groupFilter: GroupFilter = .all
    private var filterText = ""
    private var scanControl: FileOperationCancellation?
    private var hasLoadedOnce = false
    private var scanDoneCount = 0
    private var scanTotalCount = 0
    private var iconReloadScheduled = false

    var isScanning: Bool { scanControl != nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setupUI()
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        adjustTableColumnWidths()
    }

    private func adjustTableColumnWidths() {
        MaintenanceTableColumnFit.apply(to: tableView, viewport: scrollView.contentView.bounds.width,
            primaryID: "orphanName", primaryMinimum: 80,
            fixed: [.init(id:"orphanAge",preferred:145,minimum:66),
                    .init(id:"orphanGroup",preferred:145,minimum:64),
                    .init(id:"orphanCheck",preferred:28,minimum:28),
                    .init(id:"orphanSize",preferred:106,minimum:92)])
    }

    func ensureLoaded() {
        if !hasLoadedOnce && scanControl == nil {
            updateIdleOverlay()
        }
    }

    private func updateIdleOverlay() {
        let showIdle = !hasLoadedOnce && !isScanning
        statusOverlay.isHidden = !showIdle && (!visibleItems.isEmpty || isScanning)
        startScanButton.isHidden = !showIdle
        if showIdle {
            statusOverlay.stringValue = L(
                "反向比对本机已安装应用，检测 ~/Library 与主目录隐藏残留（系统与常用开发工具已自动保护）",
                "Compares installed apps to find ~/Library & hidden home leftovers (system & dev tools protected)"
            )
        }
    }

    func rescan() {
        scanControl?.cancel()
        let control = FileOperationCancellation()
        scanControl = control
        scanDoneCount = 0
        scanTotalCount = 0
        allItems = []
        checkedIDs.removeAll()
        startScanButton.isHidden = true
        statusOverlay.isHidden = true
        scanMotion.beginScan(
            indeterminate: true,
            emptyMessage: L("正在检索已删除应用的残留目录…", "Discovering orphaned leftover folders…"),
            showEmptyOverlay: true
        )
        applyFilter()
        let ignored = Set(AppSettings.shared.ignoredOrphanPaths)
        AppUninstallerScanner.scanOrphanLeftovers(ignoredPaths: ignored, control: control, progress: { [weak self] done, total, partialItems in
            guard let self, self.scanControl === control else { return }
            self.scanDoneCount = done
            self.scanTotalCount = total
            let frac: Double? = total > 0 ? min(0.98, max(0.05, Double(done) / Double(total))) : nil
            if !partialItems.isEmpty {
                self.scanMotion.hideEmptyOverlay()
                self.scanMotion.updateProgress(fraction: frac)
            } else {
                let progressPart = total > 0 ? " (\(done)/\(total))" : ""
                self.scanMotion.updateProgress(
                    fraction: frac,
                    emptyMessage: L("正在扫描已删除应用的残留目录\(progressPart)…", "Scanning orphaned leftovers\(progressPart)…")
                )
            }
            self.allItems = partialItems
            self.applyFilter()
        }, completion: { [weak self] items in
            guard let self, self.scanControl === control else { return }
            self.scanControl = nil
            self.hasLoadedOnce = true
            self.scanMotion.finishScan()
            self.allItems = items
            self.applyFilter()
        })
    }

    func stopScan() {
        scanControl?.cancel()
        scanControl = nil
        scanMotion.cancelScan()
        updateIdleOverlay()
        updateActionBar()
    }

    func applySearchFilter(_ text: String) {
        filterText = text
        applyFilter()
    }

    func syncRowHeight() {
        tableView.rowHeight = max(28, AppSettings.shared.listRowHeight + 2)
    }

    #if DEBUG
    func installTableLayoutFixture(_ items: [OrphanLeftoverItem]) {
        allItems = items; hasLoadedOnce = true
        applyFilter()
    }
    #endif

    private func applyFilter() {
        let ignored = Set(AppSettings.shared.ignoredOrphanPaths)
        var list = allItems.filter { !ignored.contains($0.id) }
        switch groupFilter {
        case .all: break
        case .libraryOnly: list = list.filter { $0.group == .library }
        case .homeHiddenOnly: list = list.filter { $0.group == .homeHidden }
        }
        if !filterText.isEmpty {
            list = list.filter {
                $0.name.localizedCaseInsensitiveContains(filterText)
                    || $0.url.path.localizedCaseInsensitiveContains(filterText)
                    || $0.locationLabel.localizedCaseInsensitiveContains(filterText)
            }
        }
        visibleItems = list
        statusOverlay.isHidden = !visibleItems.isEmpty || isScanning
        if visibleItems.isEmpty && !isScanning {
            statusOverlay.stringValue = L("未发现疑似孤立残留（已自动保护系统与常用开发工具目录）", "No orphaned leftovers found (system & developer tools protected)")
        }
        tableView.reloadData()
        updateActionBar()
        updatePathFooter()
    }

    private func updatePathFooter() {
        let row = tableView.selectedRow
        if visibleItems.indices.contains(row) {
            pathFooterBar.setURL(visibleItems[row].url)
        } else {
            pathFooterBar.setURL(nil)
        }
    }

    private func updateActionBar() {
        switch groupFilter {
        case .all: groupFilterBtn.title = L("分组：全部", "Group: All")
        case .libraryOnly: groupFilterBtn.title = L("分组：Library", "Group: Library")
        case .homeHiddenOnly: groupFilterBtn.title = L("分组：隐藏目录", "Group: Hidden")
        }

        let checkedItems = visibleItems.filter { checkedIDs.contains($0.id) }
        let checkedBytes = checkedItems.reduce(Int64(0)) { $0 + $1.bytes }
        let selectedRowItems = tableView.selectedRowIndexes.compactMap { visibleItems.indices.contains($0) ? visibleItems[$0] : nil }

        clearBtn.isHidden = checkedItems.isEmpty
        revealBtn.isEnabled = !selectedRowItems.isEmpty
        trashBtn.isEnabled = !checkedItems.isEmpty
        trashBtn.title = !checkedItems.isEmpty
            ? L("移到废纸篓 (\(checkedItems.count) · \(FileItem.formattedSize(checkedBytes)))", "Move to Trash (\(checkedItems.count) · \(FileItem.formattedSize(checkedBytes)))")
            : L("移到废纸篓", "Move to Trash")

        if isScanning {
            let progressPart = scanTotalCount > 0 ? " (\(scanDoneCount)/\(scanTotalCount))" : ""
            summaryLabel.stringValue = L(
                "正在扫描残留\(progressPart) · 已发现 \(visibleItems.count) 项 · 已勾选 \(checkedItems.count) 项 (\(FileItem.formattedSize(checkedBytes)))",
                "Scanning leftovers\(progressPart) · \(visibleItems.count) found · \(checkedItems.count) checked (\(FileItem.formattedSize(checkedBytes)))"
            )
        } else if !checkedItems.isEmpty {
            summaryLabel.stringValue = L(
                "已勾选 \(checkedItems.count) 项 · 预计释放 \(FileItem.formattedSize(checkedBytes))（数据/配置与隐藏项请人工核对）",
                "\(checkedItems.count) checked · ~\(FileItem.formattedSize(checkedBytes)) (review data/config & hidden items)"
            )
        } else {
            let safeCount = visibleItems.filter { $0.isSafeAutoSelect }.count
            let reviewCount = visibleItems.count - safeCount
            summaryLabel.stringValue = L(
                "已勾选 0 项 · 0 B（共 \(visibleItems.count) 项：安全缓存 \(safeCount) · 需核对 \(reviewCount) · 60 天未活跃 · 右键可忽略）",
                "0 checked · 0 B (\(visibleItems.count) total: \(safeCount) safe · \(reviewCount) review · 60d inactive · Right-click to ignore)"
            )
        }
        summaryLabel.toolTip = summaryLabel.stringValue
        if isScanning {
            let progress = scanTotalCount > 0 ? " \(scanDoneCount)/\(scanTotalCount)" : ""
            summaryLabel.stringValue = L("扫描\(progress) · \(visibleItems.count) 项 · 勾选 \(checkedItems.count)", "Scan\(progress) · \(visibleItems.count) found · \(checkedItems.count) checked")
        } else if !checkedItems.isEmpty {
            summaryLabel.stringValue = L("勾选 \(checkedItems.count) · 预计 \(FileItem.formattedSize(checkedBytes))", "\(checkedItems.count) checked · ~\(FileItem.formattedSize(checkedBytes))")
        } else {
            let safe = visibleItems.filter { $0.isSafeAutoSelect }.count
            let review = visibleItems.count - safe
            summaryLabel.stringValue = L("共 \(visibleItems.count) · 安全 \(safe) · 核对 \(review)", "\(visibleItems.count) total · \(safe) safe · \(review) review")
        }
        summaryLabel.toolTip = summaryLabel.stringValue + "\n" + (summaryLabel.toolTip ?? "")
        summaryLabel.setAccessibilityLabel(summaryLabel.toolTip)
    }

    private func setupUI() {
        summaryLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        summaryLabel.textColor = LiquidGlassTokens.readableSecondaryText
        SettingsUI.configureWrappingLabel(summaryLabel)
        summaryLabel.maximumNumberOfLines = 2

        groupFilterBtn.target = self
        groupFilterBtn.action = #selector(showGroupFilterMenu(_:))
        selectLibraryBtn.target = self
        selectLibraryBtn.action = #selector(selectLibraryLeftovers)
        clearBtn.target = self
        clearBtn.action = #selector(clearChecks)
        revealBtn.target = self
        revealBtn.action = #selector(revealSelected)
        trashBtn.target = self
        trashBtn.action = #selector(trashAction)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        scanMotion.bindSpinner(scanSpinner)
        let barStack = NSStackView(views: [scanSpinner, summaryLabel, spacer, groupFilterBtn, selectLibraryBtn, clearBtn, revealBtn, trashBtn])
        barStack.orientation = .horizontal
        barStack.alignment = .centerY
        barStack.spacing = 6
        barStack.translatesAutoresizingMaskIntoConstraints = false
        actionBar.addSubview(barStack)
        NSLayoutConstraint.activate([
            barStack.leadingAnchor.constraint(equalTo: actionBar.leadingAnchor, constant: LiquidGlassTokens.Spacing.related),
            barStack.trailingAnchor.constraint(equalTo: actionBar.trailingAnchor, constant: -LiquidGlassTokens.Spacing.related),
            barStack.centerYAnchor.constraint(equalTo: actionBar.centerYAnchor)
        ])
        scanMotion.attachProgressBar(to: actionBar, edge: .bottom, height: 3)

        let checkCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("orphanCheck"))
        checkCol.title = ""
        checkCol.width = 28
        checkCol.minWidth = 28
        checkCol.maxWidth = 28

        let nameCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("orphanName"))
        nameCol.title = L("疑似残留项", "Orphaned Candidate")
        nameCol.minWidth = 180
        nameCol.width = 260
        nameCol.resizingMask = [.autoresizingMask, .userResizingMask]

        let groupCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("orphanGroup"))
        groupCol.title = L("来源分组", "Location")
        groupCol.minWidth = 115
        groupCol.width = 145
        groupCol.resizingMask = .userResizingMask

        let ageCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("orphanAge"))
        ageCol.title = L("上次修改", "Last Modified")
        ageCol.minWidth = 110
        ageCol.width = 145
        ageCol.resizingMask = .userResizingMask

        let sizeCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("orphanSize"))
        sizeCol.title = L("大小 ↓", "Size ↓")
        sizeCol.minWidth = 92
        sizeCol.width = 106
        sizeCol.headerCell.alignment = .right
        sizeCol.resizingMask = .userResizingMask

        tableView.addTableColumn(checkCol)
        tableView.addTableColumn(nameCol)
        tableView.addTableColumn(groupCol)
        tableView.addTableColumn(ageCol)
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
        tableView.doubleAction = #selector(rowDoubleClicked)
        tableView.menuProvider = { [weak self] row in
            guard let self, row >= 0 else { return nil }
            return self.buildMenu(forRow: row)
        }

        scrollView.documentView = tableView
        scrollView.onViewportWidthChange = { [weak self] in self?.adjustTableColumnWidths() }
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        statusOverlay.font = .systemFont(ofSize: 12, weight: .medium)
        statusOverlay.textColor = .secondaryLabelColor
        statusOverlay.alignment = .center
        statusOverlay.translatesAutoresizingMaskIntoConstraints = false

        startScanButton.target = self
        startScanButton.action = #selector(startScanClicked)
        startScanButton.translatesAutoresizingMaskIntoConstraints = false

        scanOverlay.isHidden = true
        pathFooterBar.translatesAutoresizingMaskIntoConstraints = false
        tableCard.addSubview(scrollView)
        tableCard.addSubview(pathFooterBar)
        tableCard.addSubview(statusOverlay)
        tableCard.addSubview(startScanButton)
        tableCard.addSubview(scanOverlay)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: tableCard.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: pathFooterBar.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: tableCard.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: tableCard.trailingAnchor),
            pathFooterBar.leadingAnchor.constraint(equalTo: tableCard.leadingAnchor),
            pathFooterBar.trailingAnchor.constraint(equalTo: tableCard.trailingAnchor),
            pathFooterBar.bottomAnchor.constraint(equalTo: tableCard.bottomAnchor),
            statusOverlay.centerXAnchor.constraint(equalTo: tableCard.centerXAnchor),
            statusOverlay.centerYAnchor.constraint(equalTo: tableCard.centerYAnchor, constant: -14),
            startScanButton.centerXAnchor.constraint(equalTo: tableCard.centerXAnchor),
            startScanButton.topAnchor.constraint(equalTo: statusOverlay.bottomAnchor, constant: 12),
            scanOverlay.centerXAnchor.constraint(equalTo: tableCard.centerXAnchor),
            scanOverlay.centerYAnchor.constraint(equalTo: tableCard.centerYAnchor),
            scanOverlay.leadingAnchor.constraint(greaterThanOrEqualTo: tableCard.leadingAnchor, constant: 24),
            scanOverlay.trailingAnchor.constraint(lessThanOrEqualTo: tableCard.trailingAnchor, constant: -24),
        ])
        scanMotion.bindEmptyOverlay(scanOverlay)
        scanMotion.attachAura(to: tableCard, height: 42)
        updateIdleOverlay()

        actionBar.translatesAutoresizingMaskIntoConstraints = false
        tableCard.translatesAutoresizingMaskIntoConstraints = false
        addSubview(actionBar)
        addSubview(tableCard)

        NSLayoutConstraint.activate([
            actionBar.topAnchor.constraint(equalTo: topAnchor),
            actionBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            actionBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            actionBar.heightAnchor.constraint(equalToConstant: 38),

            tableCard.topAnchor.constraint(equalTo: actionBar.bottomAnchor, constant: 8),
            tableCard.leadingAnchor.constraint(equalTo: leadingAnchor),
            tableCard.trailingAnchor.constraint(equalTo: trailingAnchor),
            tableCard.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    private func buildMenu(forRow row: Int) -> NSMenu? {
        guard visibleItems.indices.contains(row) else { return nil }
        let item = visibleItems[row]
        let menu = NSMenu()

        let reveal = NSMenuItem(title: L("在新标签页中定位", "Reveal in New Tab"), action: #selector(contextReveal(_:)), keyEquivalent: "")
        reveal.target = self
        reveal.representedObject = item.url
        menu.addItem(reveal)

        let ignore = NSMenuItem(title: L("忽略此项（不再提示）", "Ignore (Never Show Again)"), action: #selector(contextIgnore(_:)), keyEquivalent: "")
        ignore.target = self
        ignore.representedObject = item.url.standardizedFileURL.path
        menu.addItem(ignore)

        let copy = NSMenuItem(title: L("复制路径", "Copy Path"), action: #selector(contextCopy(_:)), keyEquivalent: "")
        copy.target = self
        copy.representedObject = [item.url]
        menu.addItem(copy)

        menu.addItem(.separator())
        let trash = NSMenuItem(title: L("移到废纸篓", "Move to Trash"), action: #selector(contextTrash(_:)), keyEquivalent: "")
        trash.target = self
        trash.representedObject = item
        menu.addItem(trash)
        return menu
    }

    // MARK: - Actions

    @objc private func startScanClicked() {
        rescan()
    }

    @objc private func showGroupFilterMenu(_ sender: NSButton) {
        let menu = NSMenu()
        let options: [(String, GroupFilter)] = [
            (L("全部残留", "All Leftovers"), .all),
            (L("仅 ~/Library 残留", "~/Library Only"), .libraryOnly),
            (L("仅 ~/ 主目录隐藏项", "~/ Hidden Only"), .homeHiddenOnly)
        ]
        for (title, opt) in options {
            let mi = NSMenuItem(title: title, action: #selector(chooseGroupFilter(_:)), keyEquivalent: "")
            mi.target = self
            mi.tag = opt.rawValue
            mi.state = (groupFilter == opt) ? .on : .off
            menu.addItem(mi)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func chooseGroupFilter(_ sender: NSMenuItem) {
        groupFilter = GroupFilter(rawValue: sender.tag) ?? .all
        applyFilter()
    }

    @objc private func selectLibraryLeftovers() {
        // Only one-click select high-confidence cache/log/saved-state/stub items; Application Support, Preferences, LaunchAgents & Home Hidden require manual opt-in.
        checkedIDs = Set(visibleItems.filter { $0.isSafeAutoSelect }.map(\.id))
        tableView.reloadData()
        updateActionBar()
    }

    @objc private func clearChecks() {
        checkedIDs.removeAll()
        tableView.reloadData()
        updateActionBar()
    }

    @objc private func revealSelected() {
        let row = tableView.selectedRow
        guard visibleItems.indices.contains(row) else { return }
        let url = visibleItems[row].url
        onOpenInNewTab?(url.deletingLastPathComponent(), [url])
    }

    @objc private func rowDoubleClicked() {
        let row = tableView.clickedRow
        guard visibleItems.indices.contains(row) else { return }
        let url = visibleItems[row].url
        onOpenInNewTab?(url.deletingLastPathComponent(), [url])
    }

    @objc private func checkToggled(_ sender: NSButton) {
        let row = tableView.row(for: sender)
        guard visibleItems.indices.contains(row) else { return }
        let id = visibleItems[row].id
        if sender.state == .on { checkedIDs.insert(id) }
        else { checkedIDs.remove(id) }
        updateActionBar()
    }

    @objc private func contextReveal(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        onOpenInNewTab?(url.deletingLastPathComponent(), [url])
    }

    @objc private func contextIgnore(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        AppSettings.shared.addIgnoredOrphanPath(path)
        checkedIDs.remove(path)
        applyFilter()
    }

    @objc private func contextCopy(_ sender: NSMenuItem) {
        guard let urls = sender.representedObject as? [URL] else { return }
        FileOperations.copyPathsToPasteboard(urls, namesOnly: false)
    }

    @objc private func contextTrash(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? OrphanLeftoverItem else { return }
        trashItems([item])
    }

    @objc private func trashAction() {
        let checked = visibleItems.filter { checkedIDs.contains($0.id) }
        trashItems(checked)
    }

    private func trashItems(_ targets: [OrphanLeftoverItem]) {
        guard !targets.isEmpty else { return }
        let totalBytes = targets.reduce(Int64(0)) { $0 + $1.bytes }
        let hasHiddenHome = targets.contains { $0.group == .homeHidden }
        let messageText = targets.count == 1
            ? L("确定要将“\(targets[0].name)”移到废纸篓吗？", "Move “\(targets[0].name)” to Trash?")
            : L("确定要将这 \(targets.count) 项残留移到废纸篓吗？", "Move \(targets.count) leftover items to Trash?")
        let extraWarn = hasHiddenHome
            ? L("\n注意：包含主目录隐藏项，请确认不是你仍在使用的命令行工具配置。", "\nNote: Includes hidden home items. Confirm they aren't used by CLI tools.")
            : ""
        let informativeText = L(
            "约 \(FileItem.formattedSize(totalBytes)) 将移入系统废纸篓，可在废纸篓中还原。\(extraWarn)",
            "~\(FileItem.formattedSize(totalBytes)) will be moved to Trash and can be restored.\(extraWarn)"
        )

        AlertPresenter.confirmTrash(
            messageText: messageText,
            informativeText: informativeText,
            in: window,
            alwaysConfirm: hasHiddenHome || targets.contains { !$0.isSafeAutoSelect }
        ) { [weak self] in
            guard let self else { return }
            var validTargets: [OrphanLeftoverItem] = []
            var skippedCount = 0
            for target in targets {
                if AppUninstallerScanner.validateOrphanBeforeTrash(url: target.url, expectedIsDirectory: target.isDirectory) != nil {
                    skippedCount += 1
                    continue
                }
                AppUninstallerScanner.bootoutLaunchAgentIfNeeded(at: target.url)
                validTargets.append(target)
            }
            guard !validTargets.isEmpty else {
                if skippedCount > 0 {
                    let msg = L("出于安全保护，已跳过 \(skippedCount) 项残留（目标已变更、为符号链接或应用正在运行）", "Safely skipped \(skippedCount) item(s) (changed, symlink, or app running)")
                    self.onTrashCompleted?(msg)
                }
                return
            }
            let batch = validTargets.map { AlertPresenter.TrashBatchItem(id: $0.id, url: $0.url, bytes: $0.bytes) }
            let outcome = AlertPresenter.moveBatchToTrash(batch, in: self.window)
            self.allItems.removeAll { outcome.removedIDs.contains($0.id) }
            self.checkedIDs.subtract(outcome.removedIDs)
            self.applyFilter()
            if !outcome.removedIDs.isEmpty || skippedCount > 0 {
                let skipSuffix = skippedCount > 0
                    ? L("，安全跳过 \(skippedCount) 项", ", safely skipped \(skippedCount)")
                    : ""
                let msg = L(
                    "已移到废纸篓：\(outcome.removedIDs.count) 项残留（约 \(FileItem.formattedSize(outcome.removedBytes))）\(skipSuffix)",
                    "Moved \(outcome.removedIDs.count) leftover item(s) to Trash (~\(FileItem.formattedSize(outcome.removedBytes)))\(skipSuffix)"
                )
                self.onTrashCompleted?(msg)
            }
        }
    }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int { visibleItems.count }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateActionBar()
        updatePathFooter()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard visibleItems.indices.contains(row), let id = tableColumn?.identifier else { return nil }
        let item = visibleItems[row]

        switch id.rawValue {
        case "orphanCheck":
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                let v = NSTableCellView()
                v.identifier = id
                let cb = NSButton(checkboxWithTitle: "", target: self, action: #selector(checkToggled(_:)))
                cb.translatesAutoresizingMaskIntoConstraints = false
                v.addSubview(cb)
                NSLayoutConstraint.activate([
                    cb.centerXAnchor.constraint(equalTo: v.centerXAnchor),
                    cb.centerYAnchor.constraint(equalTo: v.centerYAnchor)
                ])
                return v
            }()
            if let cb = cell.subviews.first as? NSButton {
                cb.state = checkedIDs.contains(item.id) ? .on : .off
                cb.setAccessibilityLabel(L("选择", "Select") + " " + item.name)
            }
            return cell

        case "orphanName":
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                let v = NSTableCellView()
                v.identifier = id
                let iv = NSImageView()
                iv.translatesAutoresizingMaskIntoConstraints = false
                let tf = NSTextField(labelWithString: "")
                tf.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body)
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
            cell.imageView?.image = FileIconCache.shared.asyncIcon(forPath: item.url.path, pointSize: 16) { [weak self] in
                self?.scheduleVisibleIconReload()
            }
            cell.textField?.stringValue = item.name
            cell.toolTip = item.name + "\n" + item.url.path
            return cell

        case "orphanGroup":
            let badgeID = NSUserInterfaceItemIdentifier("orphanGroupBadge")
            let badge = (tableView.makeView(withIdentifier: badgeID, owner: self) as? SpaceStatusBadgeCell) ?? SpaceStatusBadgeCell()
            badge.identifier = badgeID
            let color: NSColor = (item.group == .homeHidden) ? .systemOrange : .systemTeal
            badge.configure(text: item.locationLabel, color: color, tooltip: nil)
            return badge

        case "orphanAge":
            let tf = (tableView.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
            tf.identifier = id
            tf.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
            tf.textColor = .secondaryLabelColor
            tf.lineBreakMode = .byTruncatingTail
            if let mod = item.modified, let days = item.daysAgo() {
                tf.stringValue = "\(FileItem.formattedDate(mod)) · \(DirectorySpaceReport.Entry.formattedDaysAgo(days))"
            } else {
                tf.stringValue = "—"
            }
            tf.toolTip = tf.stringValue
            return tf

        case "orphanSize":
            let tf = (tableView.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
            tf.identifier = id
            tf.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
            tf.alignment = .right
            tf.textColor = .labelColor
            tf.stringValue = FileItem.formattedSize(item.bytes)
            tf.toolTip = tf.stringValue
            return tf

        default:
            return nil
        }
    }

    private func scheduleVisibleIconReload() {
        guard !iconReloadScheduled else { return }
        iconReloadScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in
            guard let self else { return }
            self.iconReloadScheduled = false
            let visible = self.tableView.rows(in: self.tableView.visibleRect)
            guard visible.length > 0 else { return }
            let rows = IndexSet(integersIn: visible.location..<(visible.location + visible.length))
            self.tableView.reloadData(forRowIndexes: rows, columnIndexes: IndexSet(integer: 1))
        }
    }
}

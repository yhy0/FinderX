import AppKit
import Foundation

// MARK: - 系统开机启动项与后台服务管理视图

@MainActor
final class StartupItemsView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    enum FilterMode: Int, CaseIterable {
        case all = 0
        case runningOnly = 1
        case brokenOnly = 2
        case userAgents = 3
        case globalAgents = 4
        case systemDaemons = 5
        case appEmbedded = 6

        var title: String {
            switch self {
            case .all: return L("筛选：全部", "Filter: All")
            case .runningOnly: return L("筛选：运行中", "Filter: Running")
            case .brokenOnly: return L("筛选：失效残留", "Filter: Broken")
            case .userAgents: return L("筛选：用户代理", "Filter: User Agents")
            case .globalAgents: return L("筛选：全局代理", "Filter: Global Agents")
            case .systemDaemons: return L("筛选：系统守护", "Filter: Daemons")
            case .appEmbedded: return L("筛选：应用内嵌", "Filter: Embedded")
            }
        }

        var menuTitle: String {
            switch self {
            case .all: return L("全部启动项", "All Startup Items")
            case .runningOnly: return L("仅显示运行中", "Running Only")
            case .brokenOnly: return L("仅显示失效残留", "Broken Leftovers Only")
            case .userAgents: return L("用户代理 (~/Library/LaunchAgents)", "User Agents (~/Library/LaunchAgents)")
            case .globalAgents: return L("全局代理 (/Library/LaunchAgents)", "Global Agents (/Library/LaunchAgents)")
            case .systemDaemons: return L("系统守护 (/Library/LaunchDaemons)", "System Daemons (/Library/LaunchDaemons)")
            case .appEmbedded: return L("应用内嵌服务 (LoginItems / SMAppService)", "App Embedded Services")
            }
        }
    }

    var onOpenInNewTab: ((URL, [URL]) -> Void)?
    var onOperationCompleted: ((String) -> Void)?

    private let actionBar = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true)
    private let summaryLabel = NSTextField(labelWithString: "")
    private let filterBtn = SpacePillButton(title: L("筛选：全部", "Filter: All"), symbol: "line.3.horizontal.decrease.circle", tone: .subtle)
    private let selectBrokenBtn = SpacePillButton(title: L("勾选失效残留", "Select Broken"), symbol: "exclamationmark.triangle", tone: .accent)
    private let clearChecksBtn = SpacePillButton(title: L("清空勾选", "Clear"), symbol: "xmark.circle", tone: .subtle)
    private let sysSettingsBtn = SpacePillButton(title: L("系统登录项设置", "System Login Items"), symbol: "gearshape", tone: .subtle)
    private let refreshBtn = SpacePillButton(title: L("刷新", "Refresh"), symbol: "arrow.clockwise", tone: .subtle)
    private let trashBtn = SpacePillButton(title: L("移到废纸篓", "Move to Trash"), symbol: "trash", tone: .destructive)

    private let tableCard = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true)
    private let scrollView = ColumnFittingScrollView()
    private let tableView = ContextMenuTableView()
    private let pathFooterBar = SpacePathFooterBar()
    private let statusOverlay = NSTextField(labelWithString: "")
    private let scanSpinner = NSProgressIndicator()
    private let scanOverlay = ScanProgressOverlayView()
    private let scanMotion = ScanMotionController()

    private var allItems: [StartupItem] = []
    private var visibleItems: [StartupItem] = []
    private var checkedIDs: Set<String> = []
    private var busyIDs: Set<String> = []
    private var filterMode: FilterMode = .all
    private var searchText = ""
    private var hasLoadedOnce = false
    private(set) var isScanning = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        setupUI()
    }

    required init?(coder: NSCoder) { nil }

    func ensureLoaded() {
        if !hasLoadedOnce && !isScanning {
            rescan()
        }
    }

    func rescan() {
        guard !isScanning, busyIDs.isEmpty else { return }
        isScanning = true
        if !hasLoadedOnce {
            statusOverlay.isHidden = true
        }
        scanMotion.beginScan(
            indeterminate: true,
            emptyMessage: L("正在扫描系统启动项与后台服务…", "Scanning startup items & background services…"),
            showEmptyOverlay: !hasLoadedOnce
        )
        updateActionBar()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let scanned = StartupItemsScanner.scanAll()
            DispatchQueue.main.async {
                guard let self else { return }
                self.isScanning = false
                self.hasLoadedOnce = true
                self.scanMotion.finishScan()
                self.allItems = scanned
                let validIDs = Set(scanned.map(\.id))
                self.checkedIDs = self.checkedIDs.intersection(validIDs)
                self.applyFilter()
            }
        }
    }

    func applySearchFilter(_ text: String) {
        searchText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        applyFilter()
    }

    func syncRowHeight() {
        tableView.rowHeight = max(36, AppSettings.shared.listRowHeight + 12)
    }

    // MARK: - UI 搭建

    private func setupUI() {
        summaryLabel.font = .systemFont(ofSize: 12, weight: .medium)
        summaryLabel.textColor = LiquidGlassTokens.readableSecondaryText
        SettingsUI.configureWrappingLabel(summaryLabel)
        summaryLabel.maximumNumberOfLines = 2

        filterBtn.target = self
        filterBtn.action = #selector(showFilterMenu)

        selectBrokenBtn.target = self
        selectBrokenBtn.action = #selector(selectBrokenClicked)

        clearChecksBtn.target = self
        clearChecksBtn.action = #selector(clearChecksClicked)

        sysSettingsBtn.target = self
        sysSettingsBtn.action = #selector(openSystemLoginItemsClicked)

        refreshBtn.target = self
        refreshBtn.action = #selector(refreshClicked)

        trashBtn.target = self
        trashBtn.action = #selector(trashCheckedClicked)

        scanMotion.bindSpinner(scanSpinner)
        let barStack = NSStackView(views: [
            scanSpinner, summaryLabel, NSView(), filterBtn, selectBrokenBtn, clearChecksBtn, sysSettingsBtn, refreshBtn, trashBtn
        ])
        barStack.orientation = .horizontal
        barStack.alignment = .centerY
        barStack.spacing = 6
        barStack.translatesAutoresizingMaskIntoConstraints = false
        actionBar.addSubview(barStack)
        actionBar.translatesAutoresizingMaskIntoConstraints = false
        scanMotion.attachProgressBar(to: actionBar, edge: .bottom, height: 3)

        setupTable()

        scrollView.documentView = tableView
        scrollView.onViewportWidthChange = { [weak self] in self?.fitTableColumns() }
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        statusOverlay.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .medium)
        statusOverlay.textColor = .secondaryLabelColor
        statusOverlay.alignment = .center
        statusOverlay.translatesAutoresizingMaskIntoConstraints = false

        scanOverlay.isHidden = true
        tableCard.addSubview(scrollView)
        tableCard.addSubview(pathFooterBar)
        tableCard.addSubview(statusOverlay)
        tableCard.addSubview(scanOverlay)
        tableCard.translatesAutoresizingMaskIntoConstraints = false

        addSubview(actionBar)
        addSubview(tableCard)

        NSLayoutConstraint.activate([
            actionBar.topAnchor.constraint(equalTo: topAnchor),
            actionBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            actionBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            actionBar.heightAnchor.constraint(equalToConstant: 42),

            barStack.leadingAnchor.constraint(equalTo: actionBar.leadingAnchor, constant: 12),
            barStack.trailingAnchor.constraint(equalTo: actionBar.trailingAnchor, constant: -12),
            barStack.centerYAnchor.constraint(equalTo: actionBar.centerYAnchor),

            tableCard.topAnchor.constraint(equalTo: actionBar.bottomAnchor, constant: 8),
            tableCard.leadingAnchor.constraint(equalTo: leadingAnchor),
            tableCard.trailingAnchor.constraint(equalTo: trailingAnchor),
            tableCard.bottomAnchor.constraint(equalTo: bottomAnchor),

            scrollView.topAnchor.constraint(equalTo: tableCard.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: tableCard.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: tableCard.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: pathFooterBar.topAnchor),

            pathFooterBar.leadingAnchor.constraint(equalTo: tableCard.leadingAnchor),
            pathFooterBar.trailingAnchor.constraint(equalTo: tableCard.trailingAnchor),
            pathFooterBar.bottomAnchor.constraint(equalTo: tableCard.bottomAnchor),

            statusOverlay.centerXAnchor.constraint(equalTo: tableCard.centerXAnchor),
            statusOverlay.centerYAnchor.constraint(equalTo: tableCard.centerYAnchor),

            scanOverlay.centerXAnchor.constraint(equalTo: tableCard.centerXAnchor),
            scanOverlay.centerYAnchor.constraint(equalTo: tableCard.centerYAnchor),
            scanOverlay.leadingAnchor.constraint(greaterThanOrEqualTo: tableCard.leadingAnchor, constant: 24),
            scanOverlay.trailingAnchor.constraint(lessThanOrEqualTo: tableCard.trailingAnchor, constant: -24),
        ])
        scanMotion.bindEmptyOverlay(scanOverlay)
        scanMotion.attachAura(to: tableCard, height: 42)

        updateActionBar()
    }

    private func setupTable() {
        let cols: [(id: String, title: String, width: CGFloat, minW: CGFloat, maxW: CGFloat?)] = [
            ("check", "", 30, 30, 30),
            ("name", L("服务名称 / Label", "Service / Label"), 230, 160, 360),
            ("scope", L("类型", "Scope"), 90, 82, 110),
            ("trigger", L("触发方式", "Trigger"), 130, 100, 180),
            ("target", L("目标可执行程序 / 参数", "Target Executable / Arguments"), 280, 160, nil),
            ("status", L("运行状态", "Status"), 140, 115, 175),
            ("toggle", L("启用", "Enable"), 58, 54, 68),
        ]

        for spec in cols {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(spec.id))
            col.title = spec.title
            col.width = spec.width
            col.minWidth = spec.minW
            if let maxW = spec.maxW {
                col.maxWidth = maxW
            }
            col.resizingMask = spec.maxW == spec.minW ? [] : [.userResizingMask, .autoresizingMask]
            tableView.addTableColumn(col)
        }

        tableView.style = .inset
        tableView.backgroundColor = .clear
        tableView.usesAlternatingRowBackgroundColors = false
        tableView.allowsMultipleSelection = true
        tableView.columnAutoresizingStyle = .noColumnAutoresizing
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(doubleClickedRow)
        syncRowHeight()

        tableView.onKeyDown = { [weak self] event in
            self?.handleKeyDown(event) ?? false
        }
        tableView.menuProvider = { [weak self] clickedRow in
            self?.buildContextMenu(clickedRow: clickedRow)
        }
    }

    /// Preserve the selectable row, scope, running state and Enable action.
    /// At compact widths the command and trigger remain in the full row
    /// tooltip instead of forcing the actual action column offscreen.
    private func fitTableColumns() {
        let width = scrollView.contentView.bounds.width
        guard width > 80 else { return }
        func setHidden(_ id: String, _ hidden: Bool) {
            let col = tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(id))
            if col?.isHidden != hidden { col?.isHidden = hidden }
        }
        setHidden("target", width < 820)
        setHidden("trigger", width < 690)
        var fixed: [MaintenanceTableColumnFit.Fixed] = [
            .init(id:"check",preferred:30,minimum:30),
            .init(id:"scope",preferred:106,minimum:66),
            .init(id:"status",preferred:126,minimum:88),
            .init(id:"toggle",preferred:58,minimum:54)
        ]
        if width >= 690 { fixed.insert(.init(id:"trigger",preferred:130,minimum:74),at:0) }
        if width >= 820 { fixed.insert(.init(id:"target",preferred:280,minimum:114),at:0) }
        // The name is the flexible primary, not the status/enable control.
        MaintenanceTableColumnFit.apply(to: tableView, viewport: width, primaryID:"name",
                                       primaryMinimum:114,fixed:fixed)
    }

    #if DEBUG
    func installTableLayoutFixture(_ items: [StartupItem]) {
        allItems = items; hasLoadedOnce = true
        applyFilter()
    }
    #endif

    // MARK: - 筛选与状态栏更新

    private func applyFilter() {
        var filtered = allItems
        switch filterMode {
        case .all:
            break
        case .runningOnly:
            filtered = filtered.filter { $0.state.isRunning }
        case .brokenOnly:
            filtered = filtered.filter { $0.state.isBroken }
        case .userAgents:
            filtered = filtered.filter { $0.scope == .userAgent }
        case .globalAgents:
            filtered = filtered.filter { $0.scope == .globalAgent }
        case .systemDaemons:
            filtered = filtered.filter { $0.scope == .systemDaemon }
        case .appEmbedded:
            filtered = filtered.filter { $0.scope == .appEmbedded }
        }

        if !searchText.isEmpty {
            filtered = filtered.filter {
                $0.displayName.localizedCaseInsensitiveContains(searchText)
                    || $0.label.localizedCaseInsensitiveContains(searchText)
                    || $0.commandSummary.localizedCaseInsensitiveContains(searchText)
                    || $0.itemURL.path.localizedCaseInsensitiveContains(searchText)
            }
        }

        visibleItems = filtered
        statusOverlay.isHidden = !visibleItems.isEmpty || isScanning
        if visibleItems.isEmpty && !isScanning {
            statusOverlay.stringValue = L("当前筛选条件下没有匹配的启动项", "No startup items match the current filter")
        }
        tableView.reloadData()
        updateActionBar()
        updatePathFooter()
    }

    private func updatePathFooter() {
        let row = tableView.selectedRow
        if visibleItems.indices.contains(row) {
            pathFooterBar.setURL(visibleItems[row].itemURL)
        } else {
            pathFooterBar.setPath(nil)
        }
    }

    private func updateActionBar() {
        filterBtn.title = filterMode.title

        let total = allItems.count
        let runningCount = allItems.filter { $0.state.isRunning }.count
        let brokenCount = allItems.filter { $0.state.isBroken }.count
        let checkedCount = checkedIDs.count
        let hiddenCheckedCount = checkedIDs.subtracting(visibleItems.map(\.id)).count

        if checkedCount > 0 {
            summaryLabel.stringValue = L(
                "已勾选 \(checkedCount) 项 · 共 \(total) 项（运行中 \(runningCount) · 失效残留 \(brokenCount)）",
                "Checked \(checkedCount) · Total \(total) (Running \(runningCount) · Broken \(brokenCount))"
            )
        } else {
            summaryLabel.stringValue = L(
                "共 \(total) 个启动项 · 运行中 \(runningCount) · 失效残留 \(brokenCount)",
                "\(total) startup items · \(runningCount) running · \(brokenCount) broken"
            )
        }

        summaryLabel.toolTip = summaryLabel.stringValue
        summaryLabel.stringValue = checkedCount > 0
            ? L("选 \(checkedCount)/\(total) · 运行 \(runningCount) · 失效 \(brokenCount)", "\(checkedCount)/\(total) · \(runningCount) running · \(brokenCount) broken")
            : L("共 \(total) · 运行 \(runningCount) · 失效 \(brokenCount)", "\(total) total · \(runningCount) running · \(brokenCount) broken")
        if hiddenCheckedCount > 0 {
            let hiddenNote = L("当前筛选隐藏 \(hiddenCheckedCount) 个已勾选项；清理仍包含这些项目。",
                               "\(hiddenCheckedCount) checked item(s) are hidden by the current filter and remain selected for cleanup.")
            summaryLabel.stringValue = L("选 \(checkedCount) · 隐藏 \(hiddenCheckedCount)",
                                         "\(checkedCount) checked · \(hiddenCheckedCount) hidden")
            summaryLabel.toolTip = [summaryLabel.toolTip, hiddenNote].compactMap { $0 }.joined(separator: "\n")
        }
        summaryLabel.toolTip = summaryLabel.stringValue + "\n" + (summaryLabel.toolTip ?? "")
        summaryLabel.setAccessibilityLabel(summaryLabel.toolTip)
        selectBrokenBtn.isHidden = (brokenCount == 0)
        clearChecksBtn.isHidden = (checkedCount == 0)
        trashBtn.isEnabled = checkedCount > 0 && !isScanning && busyIDs.isEmpty
        refreshBtn.isEnabled = !isScanning && busyIDs.isEmpty
    }

    // MARK: - 工具栏与交互动作

    @objc private func showFilterMenu() {
        let menu = NSMenu()
        for mode in FilterMode.allCases {
            let mi = NSMenuItem(title: mode.menuTitle, action: #selector(selectFilterMode(_:)), keyEquivalent: "")
            mi.target = self
            mi.tag = mode.rawValue
            mi.state = (mode == filterMode) ? .on : .off
            menu.addItem(mi)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: filterBtn.bounds.height + 4), in: filterBtn)
    }

    @objc private func selectFilterMode(_ sender: NSMenuItem) {
        guard let next = FilterMode(rawValue: sender.tag) else { return }
        filterMode = next
        applyFilter()
    }

    @objc private func selectBrokenClicked() {
        for item in allItems where item.state.isBroken && item.canDeleteFile {
            checkedIDs.insert(item.id)
        }
        if filterMode != .all && filterMode != .brokenOnly {
            filterMode = .brokenOnly
        }
        applyFilter()
    }

    @objc private func clearChecksClicked() {
        checkedIDs.removeAll()
        tableView.reloadData()
        updateActionBar()
    }

    @objc private func openSystemLoginItemsClicked() {
        LaunchAtLoginManager.openLoginItemsSettings()
    }

    @objc private func refreshClicked() {
        rescan()
    }

    @objc private func trashCheckedClicked() {
        let targets = allItems.filter { checkedIDs.contains($0.id) && $0.canDeleteFile }
        guard !targets.isEmpty else { return }
        confirmAndTrash(targets)
    }

    private func confirmAndTrash(_ targets: [StartupItem]) {
        guard !isScanning, busyIDs.isEmpty, !targets.isEmpty else { return }
        let names = targets.prefix(6).map { "• \($0.label)" }.joined(separator: "\n")
        let more = targets.count > 6 ? L("\n…等共 \(targets.count) 项", "\n…and \(targets.count - 6) more") : ""
        let needAdmin = targets.contains(where: \.requiresAdminForTrash)
        let adminNote = needAdmin
            ? L("\n\n包含系统目录启动项，移入废纸篓时将请求管理员授权。", "\n\nIncludes system items; administrator permission will be requested.")
            : ""

        let visibleIDs = Set(visibleItems.map(\.id))
        let hiddenCount = targets.filter { !visibleIDs.contains($0.id) }.count
        let hiddenNote = hiddenCount > 0
            ? L("\n\n其中 \(hiddenCount) 项被当前筛选隐藏，仍会执行清理。",
                "\n\nIncludes \(hiddenCount) item(s) hidden by the current filter.")
            : ""

        AlertPresenter.confirmTrash(
            messageText: L("确定将 \(targets.count) 个启动项移到废纸篓？", "Move \(targets.count) startup item(s) to Trash?"),
            informativeText: L(
                "将先停止对应的后台服务，再把配置文件移到废纸篓：\n\(names)\(more)\(hiddenNote)\(adminNote)",
                "Services will be unloaded before moving their plist files to Trash:\n\(names)\(more)\(hiddenNote)\(adminNote)"
            ),
            in: window,
            alwaysConfirm: true
        ) { [weak self] in
            guard let self, !self.isScanning, self.busyIDs.isEmpty else { return }
            self.busyIDs.formUnion(targets.map(\.id))
            self.tableView.reloadData()
            self.updateActionBar()
            DispatchQueue.global(qos: .userInitiated).async {
                let report = StartupItemsScanner.moveItemsToTrash(targets)
                DispatchQueue.main.async {
                    self.busyIDs.subtract(targets.map(\.id))
                    self.checkedIDs.subtract(report.removedIDs)
                    let count = report.removedIDs.count
                    if count > 0 || report.cancelled {
                        let summary = report.cancelled
                            ? L("已移除 \(count) 项；管理员授权已取消", "Removed \(count); admin authorization cancelled")
                            : L("已核实移除 \(count) 个启动项", "Verified removal of \(count) startup item(s)")
                        self.onOperationCompleted?(summary)
                    }
                    if !report.failures.isEmpty {
                        let detail = L("已移除 \(count) 项，以下操作未成功或无法核实：", "Removed \(count); the following failed or could not be verified:") + "\n" + report.failures.prefix(8).joined(separator: "\n")
                        AlertPresenter.showError(title: L("部分启动项未清理", "Some Startup Items Were Not Removed"),
                                                 error: NSError(domain: "FinderX.StartupItems", code: 1, userInfo: [NSLocalizedDescriptionKey: detail]),
                                                 in: self.window)
                    }
                    self.updateActionBar()
                    self.rescan()
                }
            }
        }
    }

    @objc private func rowCheckClicked(_ sender: NSButton) {
        let row = tableView.row(for: sender)
        guard visibleItems.indices.contains(row) else { return }
        let item = visibleItems[row]
        guard item.canDeleteFile else { return }
        if sender.state == .on {
            checkedIDs.insert(item.id)
        } else {
            checkedIDs.remove(item.id)
        }
        updateActionBar()
    }

    @objc private func rowSwitchToggled(_ sender: NSSwitch) {
        let row = tableView.row(for: sender)
        guard visibleItems.indices.contains(row) else { return }
        let item = visibleItems[row]
        let desiredOn = (sender.state == .on)
        toggleItemState(item, enabled: desiredOn)
    }

    private func toggleItemState(_ item: StartupItem, enabled: Bool) {
        guard busyIDs.isEmpty, !isScanning, item.canToggleState else { return }
        busyIDs.insert(item.id)
        tableView.reloadData()
        updateActionBar()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try StartupItemsScanner.setEnabled(item, enabled: enabled) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.busyIDs.remove(item.id)
                switch result {
                case .success(let report):
                    if let warning = report.warning {
                        AlertPresenter.showError(title: L("配置已核实，服务状态需确认", "Configuration Verified; Service State Needs Attention"),
                                                 error: NSError(domain: "FinderX.StartupItems", code: 1, userInfo: [NSLocalizedDescriptionKey: warning]), in: self.window)
                    }
                case .failure(let error):
                    if (error as NSError).code != -128 {
                        AlertPresenter.showError(title: L("无法切换「\(item.displayName)」状态", "Could Not Toggle “\(item.displayName)”"), error: error, in: self.window)
                    }
                }
                self.updateActionBar()
                self.rescan()
            }
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        // 空格键预览选中的 plist 配置文件源码
        if flags.isEmpty && event.keyCode == 49 {
            let selected = selectedItems()
            if let first = selected.first {
                FilePreviewController.shared.toggle([first.itemURL], relativeTo: window)
                return true
            }
        }
        return false
    }

    private func selectedItems() -> [StartupItem] {
        tableView.selectedRowIndexes.compactMap { visibleItems.indices.contains($0) ? visibleItems[$0] : nil }
    }

    @objc private func doubleClickedRow() {
        let row = tableView.clickedRow
        guard visibleItems.indices.contains(row) else { return }
        let item = visibleItems[row]
        FilePreviewController.shared.toggle([item.itemURL], relativeTo: window)
    }

    // MARK: - 右键上下文菜单

    private func buildContextMenu(clickedRow: Int) -> NSMenu? {
        let selected = selectedItems()
        guard let primary = (visibleItems.indices.contains(clickedRow) ? visibleItems[clickedRow] : selected.first) else {
            return nil
        }

        let menu = NSMenu()

        if primary.canToggleState {
            let nextEnable = !primary.state.isEnabledOrRunning
            let toggleItem = NSMenuItem(
                title: nextEnable ? L("启用此启动项", "Enable Startup Item") : L("停用此启动项", "Disable Startup Item"),
                action: #selector(ctxTogglePrimary(_:)),
                keyEquivalent: ""
            )
            toggleItem.target = self
            toggleItem.representedObject = primary
            menu.addItem(toggleItem)
            menu.addItem(.separator())
        }

        let previewItem = NSMenuItem(
            title: L("预览配置文件 (.plist)", "Quick Look Configuration"),
            action: #selector(ctxPreviewPlist(_:)),
            keyEquivalent: " "
        )
        previewItem.keyEquivalentModifierMask = []
        previewItem.target = self
        previewItem.representedObject = primary
        menu.addItem(previewItem)

        let revealPlist = NSMenuItem(
            title: L("在新标签页定位配置文件", "Reveal Config in New Tab"),
            action: #selector(ctxRevealConfig(_:)),
            keyEquivalent: ""
        )
        revealPlist.target = self
        revealPlist.representedObject = primary
        menu.addItem(revealPlist)

        if let execPath = primary.executablePath, FileManager.default.fileExists(atPath: execPath) {
            let revealBin = NSMenuItem(
                title: L("在新标签页定位目标程序", "Reveal Target Binary in New Tab"),
                action: #selector(ctxRevealBinary(_:)),
                keyEquivalent: ""
            )
            revealBin.target = self
            revealBin.representedObject = URL(fileURLWithPath: execPath)
            menu.addItem(revealBin)
        }

        menu.addItem(.separator())

        let copyLabel = NSMenuItem(
            title: L("复制服务 Label", "Copy Label"),
            action: #selector(ctxCopyString(_:)),
            keyEquivalent: ""
        )
        copyLabel.target = self
        copyLabel.representedObject = primary.label
        menu.addItem(copyLabel)

        let copyCmd = NSMenuItem(
            title: L("复制执行命令路径", "Copy Command Path"),
            action: #selector(ctxCopyString(_:)),
            keyEquivalent: ""
        )
        copyCmd.target = self
        copyCmd.representedObject = primary.commandSummary
        menu.addItem(copyCmd)

        let deletableTargets = (selected.isEmpty ? [primary] : selected).filter(\.canDeleteFile)
        if !deletableTargets.isEmpty {
            menu.addItem(.separator())
            let trashItem = NSMenuItem(
                title: deletableTargets.count > 1
                    ? L("将所选 \(deletableTargets.count) 项移到废纸篓…", "Move \(deletableTargets.count) Items to Trash…")
                    : L("移到废纸篓…", "Move to Trash…"),
                action: #selector(ctxTrashItems(_:)),
                keyEquivalent: ""
            )
            trashItem.target = self
            trashItem.representedObject = deletableTargets
            menu.addItem(trashItem)
        }

        return menu
    }

    @objc private func ctxTogglePrimary(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? StartupItem else { return }
        toggleItemState(item, enabled: !item.state.isEnabledOrRunning)
    }

    @objc private func ctxPreviewPlist(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? StartupItem else { return }
        FilePreviewController.shared.toggle([item.itemURL], relativeTo: window)
    }

    @objc private func ctxRevealConfig(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? StartupItem else { return }
        onOpenInNewTab?(item.itemURL.deletingLastPathComponent(), [item.itemURL])
    }

    @objc private func ctxRevealBinary(_ sender: NSMenuItem) {
        guard let binURL = sender.representedObject as? URL else { return }
        onOpenInNewTab?(binURL.deletingLastPathComponent(), [binURL])
    }

    @objc private func ctxCopyString(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc private func ctxTrashItems(_ sender: NSMenuItem) {
        guard let list = sender.representedObject as? [StartupItem] else { return }
        confirmAndTrash(list)
    }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        visibleItems.count
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updatePathFooter()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard visibleItems.indices.contains(row), let colID = tableColumn?.identifier.rawValue else {
            return nil
        }
        let item = visibleItems[row]

        switch colID {
        case "check":
            let id = NSUserInterfaceItemIdentifier("StartupCheckCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? StartupCheckCell) ?? StartupCheckCell(identifier: id)
            cell.checkbox.target = self
            cell.checkbox.action = #selector(rowCheckClicked(_:))
            cell.checkbox.isEnabled = item.canDeleteFile && busyIDs.isEmpty && !isScanning
            cell.checkbox.state = checkedIDs.contains(item.id) ? .on : .off
            cell.checkbox.toolTip = nil
            return cell

        case "name":
            let id = NSUserInterfaceItemIdentifier("StartupNameCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? StartupNameCell) ?? StartupNameCell(identifier: id)
            cell.configure(item: item, icon: resolvedIcon(for: item))
            return cell

        case "scope":
            let id = NSUserInterfaceItemIdentifier("StartupScopeBadge")
            let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? SpaceStatusBadgeCell) ?? {
                let c = SpaceStatusBadgeCell()
                c.identifier = id
                return c
            }()
            cell.configure(text: item.scope.title, color: item.scope.badgeColor, tooltip: item.scope.title)
            return cell

        case "trigger":
            let id = NSUserInterfaceItemIdentifier("StartupTriggerCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? StartupTextCell) ?? StartupTextCell(identifier: id)
            cell.label.stringValue = item.triggerSummary
            cell.label.textColor = .secondaryLabelColor
            cell.toolTip = item.triggerSummary
            return cell

        case "target":
            let id = NSUserInterfaceItemIdentifier("StartupTargetCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? StartupTextCell) ?? StartupTextCell(identifier: id)
            cell.label.stringValue = item.commandSummary
            cell.label.font = .monospacedSystemFont(ofSize: max(10.5, AppSettings.shared.fontSize - 1.5), weight: .regular)
            cell.label.textColor = item.state.isBroken ? .systemRed : .secondaryLabelColor
            cell.toolTip = item.commandSummary
            return cell

        case "status":
            let id = NSUserInterfaceItemIdentifier("StartupStatusBadge")
            let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? SpaceStatusBadgeCell) ?? {
                let c = SpaceStatusBadgeCell()
                c.identifier = id
                return c
            }()
            cell.configure(text: item.state.badgeText, color: item.state.badgeColor, tooltip: item.state.badgeText)
            return cell

        case "toggle":
            let id = NSUserInterfaceItemIdentifier("StartupToggleCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? StartupSwitchCell) ?? StartupSwitchCell(identifier: id)
            cell.toggle.target = self
            cell.toggle.action = #selector(rowSwitchToggled(_:))
            cell.toggle.state = item.state.isEnabledOrRunning ? .on : .off
            cell.toggle.isEnabled = item.canToggleState && busyIDs.isEmpty && !isScanning
            cell.toggle.toolTip = item.itemURL.pathExtension.lowercased() != "plist"
                ? L("现代登录项请在系统设置中管理", "Manage modern login items in System Settings")
                : item.requiresAdminForToggle
                    ? L("系统守护服务（切换需要管理员授权）", "System daemon (requires administrator authorization)")
                    : L("启用或停用此启动项", "Enable or disable startup item")
            return cell

        default:
            return nil
        }
    }

    private func resolvedIcon(for item: StartupItem) -> NSImage {
        if item.state.isBroken {
            return NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)
                ?? FileIconCache.shared.icon(forPath: item.itemURL.path, pointSize: 22)
        }
        let iconPath = item.hostAppURL?.path ?? item.executablePath ?? item.itemURL.path
        return FileIconCache.shared.icon(forPath: iconPath, pointSize: 22)
    }
}

// MARK: - 专用轻量表格单元格

private final class StartupCheckCell: NSTableCellView {
    let checkbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        checkbox.translatesAutoresizingMaskIntoConstraints = false
        addSubview(checkbox)
        NSLayoutConstraint.activate([
            checkbox.centerXAnchor.constraint(equalTo: centerXAnchor),
            checkbox.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { nil }
}

private final class StartupSwitchCell: NSTableCellView {
    let toggle = NSSwitch()

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        toggle.controlSize = .mini
        toggle.translatesAutoresizingMaskIntoConstraints = false
        addSubview(toggle)
        NSLayoutConstraint.activate([
            toggle.centerXAnchor.constraint(equalTo: centerXAnchor),
            toggle.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { nil }
}

private final class StartupTextCell: NSTableCellView {
    let label = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        label.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        label.lineBreakMode = .byTruncatingMiddle
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { nil }
}

private final class StartupNameCell: NSTableCellView {
    private let iconView = NSImageView()
    private let primaryLabel = NSTextField(labelWithString: "")
    private let secondaryLabel = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 22).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 22).isActive = true

        primaryLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .semibold)
        primaryLabel.lineBreakMode = .byTruncatingTail

        secondaryLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        secondaryLabel.textColor = .secondaryLabelColor
        secondaryLabel.lineBreakMode = .byTruncatingMiddle

        let textCol = NSStackView(views: [primaryLabel, secondaryLabel])
        textCol.orientation = .vertical
        textCol.alignment = .leading
        textCol.spacing = 1

        let row = NSStackView(views: [iconView, textCol])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { nil }

    func configure(item: StartupItem, icon: NSImage) {
        iconView.image = icon
        iconView.contentTintColor = item.state.isBroken ? .systemRed : nil
        primaryLabel.stringValue = item.displayName
        secondaryLabel.stringValue = item.label
        toolTip = [item.displayName, item.label, item.scope.title, item.state.badgeText,
                   item.triggerSummary, item.commandSummary, item.itemURL.path].joined(separator:"\n")
    }
}

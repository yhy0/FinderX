import AppKit
import Foundation
import QuartzCore

// MARK: - App Uninstaller View (Pearcleaner & Mole Inspired)

@MainActor
final class AppUninstallerView: NSView, NSTableViewDataSource, NSTableViewDelegate, NSSplitViewDelegate {
    var onOpenInNewTab: ((URL, [URL]) -> Void)?
    var onTrashCompleted: ((String) -> Void)?

    private let splitView = NSSplitView()
    private let leftCard = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true)
    private let leftScroll = ColumnFittingScrollView()
    private let appsTable = NSTableView()

    private let rightCard = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true)
    private let appIconView = NSImageView()
    private let appTitleLabel = NSTextField(labelWithString: "")
    private let appMetaLabel = NSTextField(labelWithString: "")
    private let selectAllBtn = SpacePillButton(title: L("全选", "All"), symbol: "checkmark.circle", tone: .subtle)
    private let selectLeftoversOnlyBtn = SpacePillButton(title: L("仅选残留", "Leftovers Only"), symbol: "sparkles", tone: .accent)
    private let revealAppBtn = SpacePillButton(title: L("新标签页定位", "Reveal"), symbol: "plus.rectangle.on.folder", tone: .subtle)
    private let uninstallBtn = SpacePillButton(title: L("彻底卸载", "Uninstall"), symbol: "trash", tone: .destructive)
    private let rightSeparator = SoftSeparatorView(axis: .horizontal)
    private let rightScroll = ColumnFittingScrollView()
    private let assocTable = NSTableView()
    private let pathFooterBar = SpacePathFooterBar()
    private let rightEmptyLabel = NSTextField(wrappingLabelWithString: "")
    private let loadingOverlay = ScanProgressOverlayView()
    private let scanMotion = ScanMotionController()

    private var allApps: [InstalledAppInfo] = []
    private var visibleApps: [InstalledAppInfo] = []
    private var filterText = ""
    private var selectedApp: InstalledAppInfo?
    private var checkedItemIDs: Set<String> = []
    private var scanControl: FileOperationCancellation?
    private var focusControl: FileOperationCancellation?
    private var presentationActive = true
    private var selectionRefreshInProgress = false
    private var savedChecks: [String: Set<String>] = [:]

    func setPresentationActive(_ active: Bool) {
        guard presentationActive != active else { return }
        presentationActive = active
        if !active {
            scanMotion.cancelScan()
            return
        }
        if isScanning { scanMotion.beginScan(indeterminate: true, emptyMessage: L("正在读取已安装应用…", "Reading installed apps…"), showEmptyOverlay: visibleApps.isEmpty) }
        updateAppsColumnHeader(done: allApps.count, total: allApps.count, scanning: isScanning)
        applyFilter(preservingSelection: true)
        if let target = pendingFocusAppURL { selectApp(at: target) }
    }

    private func rememberChecks() {
        if let app = selectedApp { savedChecks[app.id] = checkedItemIDs }
    }
    private var hasLoadedOnce = false
    private var pendingFocusAppURL: URL?
    private var appsIconReloadScheduled = false
    private var assocIconReloadScheduled = false

    var isScanning: Bool { scanControl != nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setupUI()
    }

    required init?(coder: NSCoder) { nil }

    private var hasAppliedInitialSplit = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            DispatchQueue.main.async { [weak self] in
                self?.ensureBalancedSplitIfNeeded()
            }
        }
    }

    func ensureLoaded() {
        if !hasLoadedOnce && scanControl == nil {
            rescan()
        }
        DispatchQueue.main.async { [weak self] in
            self?.ensureBalancedSplitIfNeeded()
        }
    }

    func rescan() {
        scanControl?.cancel()
        let control = FileOperationCancellation()
        scanControl = control
        if presentationActive {
            scanMotion.beginScan(
                indeterminate: true,
                emptyMessage: L("正在读取已安装应用…", "Reading installed apps…"),
                showEmptyOverlay: visibleApps.isEmpty
            )
        }
        updateAppsColumnHeader(done: 0, total: 0, scanning: true)
        let startedAt = ProcessInfo.processInfo.systemUptime
        let startMemMB = DebugLog.isEnabled ? DebugLog.currentFootprintMB() : 0
        AppUninstallerScanner.scanInstalledApps(control: control, progress: { [weak self] done, total, partialApps in
            guard let self, self.scanControl === control else { return }
            if !partialApps.isEmpty { self.allApps = partialApps }
            guard self.presentationActive else { return }
            self.updateAppsColumnHeader(done: done, total: total, scanning: true)
            let frac: Double? = total > 0 ? min(0.98, max(0.05, Double(done) / Double(total))) : nil
            if !partialApps.isEmpty {
                self.scanMotion.hideEmptyOverlay()
                self.scanMotion.updateProgress(fraction: frac)
                self.allApps = partialApps
                self.applyFilter(preservingSelection: true)
                if let pending = self.pendingFocusAppURL {
                    self.selectApp(at: pending)
                }
            } else {
                self.scanMotion.updateProgress(
                    fraction: frac,
                    emptyMessage: L("正在分析应用关联目录… (\(done)/\(total))", "Analyzing app leftovers… (\(done)/\(total))")
                )
            }
        }, completion: { [weak self] apps in
            guard let self, self.scanControl === control else { return }
            self.scanControl = nil
            self.hasLoadedOnce = true
            if self.presentationActive { self.scanMotion.finishScan() } else { self.scanMotion.cancelScan() }
            self.allApps = apps
            if DebugLog.isEnabled {
                let elapsedMs = Int((ProcessInfo.processInfo.systemUptime - startedAt) * 1000)
                let endMemMB = DebugLog.currentFootprintMB()
                DebugLog.info("AppUninstaller", "Scanned installed apps: count=\(apps.count), elapsed=\(elapsedMs)ms, mem=\(DebugLog.formatMemDelta(startMB: startMemMB, endMB: endMemMB))")
            }
            guard self.presentationActive else { return }
            self.updateAppsColumnHeader(done: apps.count, total: apps.count, scanning: false)
            self.applyFilter(preservingSelection: true)
            if let pending = self.pendingFocusAppURL {
                self.selectApp(at: pending)
                if self.selectedApp?.url.standardizedFileURL == pending {
                    self.pendingFocusAppURL = nil
                    self.focusControl?.cancel(); self.focusControl = nil
                }
            } else if self.selectedApp == nil, !self.visibleApps.isEmpty {
                self.appsTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
                self.selectAppRow(0)
            }
        })
    }

    private func updateAppsColumnHeader(done: Int, total: Int, scanning: Bool) {
        guard let col = appsTable.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("appName")) else { return }
        if scanning {
            col.title = total > 0
                ? L("已安装应用 (\(done)/\(total) · 分析中…)", "Installed Apps (\(done)/\(total) · Scanning…)")
                : L("已安装应用 (扫描中…)", "Installed Apps (Scanning…)")
        } else {
            col.title = done > 0
                ? L("已安装应用 (\(done))", "Installed Apps (\(done))")
                : L("已安装应用", "Installed Apps")
        }
    }

    func stopScan() {
        scanControl?.cancel()
        scanControl = nil
        focusControl?.cancel(); focusControl = nil; pendingFocusAppURL = nil
        scanMotion.cancelScan()
        updateAppsColumnHeader(done: allApps.count, total: allApps.count, scanning: false)
    }

    func applySearchFilter(_ text: String) {
        filterText = text
        applyFilter(preservingSelection: true)
    }

    func focusApp(at appURL: URL) {
        let target = appURL.standardizedFileURL
        focusControl?.cancel(); focusControl = nil
        pendingFocusAppURL = target
        if visibleApps.contains(where: { $0.url.standardizedFileURL == target }) {
            selectApp(at: target)
            pendingFocusAppURL = nil
            return
        }
        // Only the newest explicit focus request may update selection and model.
        let control = FileOperationCancellation()
        focusControl = control
        AppUninstallerScanner.inspectSingleApp(at: target, control: control) { [weak self] info in
            guard let self, self.focusControl === control, self.pendingFocusAppURL == target else { return }
            self.focusControl = nil
            if !self.allApps.contains(where: { $0.id == info.id }) { self.allApps.insert(info, at: 0) }
            guard self.presentationActive else { return }
            self.applyFilter(preservingSelection: true)
            self.selectApp(at: target)
        }
        if !hasLoadedOnce && scanControl == nil { rescan() }
    }

    func syncRowHeight() {
        appsTable.rowHeight = max(32, AppSettings.shared.listRowHeight + 4)
        assocTable.rowHeight = max(28, AppSettings.shared.listRowHeight + 2)
    }

    private func selectApp(at url: URL) {
        let target = url.standardizedFileURL
        if let idx = visibleApps.firstIndex(where: { $0.url.standardizedFileURL == target }) {
            selectionRefreshInProgress = true
            defer { selectionRefreshInProgress = false }
            appsTable.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
            appsTable.scrollRowToVisible(idx)
            selectAppRow(idx)
        }
    }

    private func applyFilter(preservingSelection: Bool) {
        rememberChecks()
        guard presentationActive else { return }
        selectionRefreshInProgress = true
        defer { selectionRefreshInProgress = false }
        let prevApp = preservingSelection ? selectedApp : nil
        if filterText.isEmpty {
            visibleApps = allApps
        } else {
            visibleApps = allApps.filter {
                $0.name.localizedCaseInsensitiveContains(filterText)
                    || ($0.bundleID?.localizedCaseInsensitiveContains(filterText) ?? false)
            }
        }
        appsTable.reloadData()
        if let prevApp, let row = visibleApps.firstIndex(where: { $0.id == prevApp.id }) {
            appsTable.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            let updated = visibleApps[row]
            if updated.appBytes == prevApp.appBytes
                && updated.associatedItems.count == prevApp.associatedItems.count
                && updated.associatedBytes == prevApp.associatedBytes
                && Set(updated.associatedItems.map(\.id)) == Set(prevApp.associatedItems.map(\.id)) {
                selectedApp = updated
                checkedItemIDs.formIntersection(updated.associatedItems.map(\.id))
                return
            }
            selectAppRow(row)
        } else if !visibleApps.isEmpty {
            appsTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            selectAppRow(0)
        } else {
            selectedApp = nil
            checkedItemIDs.removeAll()
            refreshDetailPanel()
        }
    }

    #if DEBUG
    /// Layout fixture: render a disposable report through the real list and
    /// detail selection path; never enumerate installed apps or trash files.
    func installTableLayoutFixture(_ apps: [InstalledAppInfo]) {
        allApps = apps
        hasLoadedOnce = true
        updateAppsColumnHeader(done: apps.count, total: apps.count, scanning: false)
        applyFilter(preservingSelection: false)
    }
    #endif

    private func selectAppRow(_ row: Int) {
        rememberChecks()
        guard visibleApps.indices.contains(row) else {
            selectedApp = nil
            checkedItemIDs.removeAll()
            refreshDetailPanel()
            return
        }
        let app = visibleApps[row]
        selectedApp = app
        // Default check .app bundle + ~/Library leftovers (never auto-check ~/ hidden dotfiles for safety)
        checkedItemIDs = Self.reconciledChecks(saved: savedChecks[app.id], items: app.associatedItems)
        refreshDetailPanel()
    }

    static func reconciledChecks(saved: Set<String>?, items: [AppAssociatedItem]) -> Set<String> {
        // Never silently reselect a deselected item or newly discovered path.
        if let saved { return saved.intersection(Set(items.map(\.id))) }
        return Set(items.filter { $0.category != .homeHidden }.map(\.id))
    }

    private func refreshDetailPanel() {
        guard let app = selectedApp else {
            appIconView.image = NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil)
            appTitleLabel.stringValue = L("应用卸载", "App Uninstaller")
            appMetaLabel.stringValue = ""
            selectAllBtn.isHidden = true
            selectLeftoversOnlyBtn.isHidden = true
            revealAppBtn.isHidden = true
            uninstallBtn.isHidden = true
            rightScroll.isHidden = true
            rightEmptyLabel.stringValue = L("选择左侧任意应用，即可查看其本体与 ~/Library 关联目录及占用大小", "Select an app to inspect its bundle and associated files")
            rightEmptyLabel.isHidden = false
            assocTable.reloadData()
            return
        }

        appIconView.image = FileIconCache.shared.icon(forPath: app.url.path, pointSize: 32)
        let assocCount = max(0, app.associatedItems.count - 1)
        appMetaLabel.toolTip = nil

        selectAllBtn.isHidden = false
        selectLeftoversOnlyBtn.isHidden = (assocCount == 0)
        revealAppBtn.isHidden = false
        uninstallBtn.isHidden = false
        rightScroll.isHidden = false
        rightEmptyLabel.isHidden = true
        assocTable.reloadData()
        updateUninstallButton()
        updatePathFooter()
    }

    private func updatePathFooter() {
        guard let app = selectedApp else {
            pathFooterBar.setPath(nil)
            return
        }
        let row = assocTable.selectedRow
        if app.associatedItems.indices.contains(row) {
            pathFooterBar.setURL(app.associatedItems[row].url)
        } else {
            pathFooterBar.setURL(app.url)
        }
    }

    private func updateUninstallButton() {
        guard let app = selectedApp else { return }
        let checked = app.associatedItems.filter { checkedItemIDs.contains($0.id) }
        let totalBytes = checked.reduce(Int64(0)) { $0 + $1.bytes }
        let verStr = app.version.map { " v\($0)" } ?? ""
        let bid = app.bundleID ?? app.url.lastPathComponent
        let checkedBundleBytes = checked.filter { $0.category == .appBundle }.reduce(Int64(0)) { $0 + $1.bytes }
        let checkedAssoc = checked.filter { $0.category != .appBundle }
        let checkedAssocBytes = checkedAssoc.reduce(Int64(0)) { $0 + $1.bytes }

        if checked.isEmpty {
            appTitleLabel.stringValue = "\(app.name)\(verStr)  ·  \(L("未勾选", "None Selected"))"
            appMetaLabel.stringValue = L(
                "\(bid) · 未勾选任何项（共 \(app.associatedItems.count) 项）",
                "\(bid) · 0 of \(app.associatedItems.count) selected"
            )
        } else {
            appTitleLabel.stringValue = "\(app.name)\(verStr)  ·  \(L("已选", "Selected")) \(FileItem.formattedSize(totalBytes))"
            if checkedBundleBytes > 0 {
                appMetaLabel.stringValue = L(
                    "\(bid) · 已选本体 \(FileItem.formattedSize(checkedBundleBytes)) + \(checkedAssoc.count) 项关联数据 (\(FileItem.formattedSize(checkedAssocBytes)))",
                    "\(bid) · Selected App \(FileItem.formattedSize(checkedBundleBytes)) + \(checkedAssoc.count) related (\(FileItem.formattedSize(checkedAssocBytes)))"
                )
            } else {
                appMetaLabel.stringValue = L(
                    "\(bid) · 已选 \(checkedAssoc.count) 项关联数据 (\(FileItem.formattedSize(checkedAssocBytes)))",
                    "\(bid) · \(checkedAssoc.count) related selected (\(FileItem.formattedSize(checkedAssocBytes)))"
                )
            }
        }

        uninstallBtn.isEnabled = !checked.isEmpty
        if checked.isEmpty {
            uninstallBtn.title = L("移到废纸篓", "Move to Trash")
        } else {
            let includesBundle = checked.contains { $0.category == .appBundle }
            let verb = includesBundle ? L("彻底卸载", "Uninstall") : L("清理残留", "Clean")
            uninstallBtn.title = "\(verb) (\(checked.count) · \(FileItem.formattedSize(totalBytes)))"
        }
    }

    // MARK: - UI Setup

    private func setupUI() {
        // Left apps table
        let appNameCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("appName"))
        appNameCol.title = L("已安装应用", "Installed Apps")
        appNameCol.minWidth = 170
        appNameCol.width = 240
        appNameCol.resizingMask = []

        let appSizeCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("appSize"))
        appSizeCol.title = L("总占用 ↓", "Total Size ↓")
        appSizeCol.minWidth = 85
        appSizeCol.width = 105
        appSizeCol.headerCell.alignment = .right
        appSizeCol.resizingMask = .userResizingMask

        appsTable.addTableColumn(appNameCol)
        appsTable.addTableColumn(appSizeCol)
        appsTable.allowsColumnResizing = false
        appsTable.columnAutoresizingStyle = .noColumnAutoresizing
        appsTable.style = .plain
        appsTable.rowHeight = max(32, AppSettings.shared.listRowHeight + 4)
        appsTable.backgroundColor = .clear
        appsTable.cornerView = NSView()
        appsTable.dataSource = self
        appsTable.delegate = self

        leftScroll.documentView = appsTable
        leftScroll.onViewportWidthChange = { [weak self] in self?.adjustMaintenanceColumns() }
        leftScroll.drawsBackground = false
        leftScroll.hasVerticalScroller = true
        leftScroll.autohidesScrollers = true
        leftScroll.borderType = .noBorder
        leftScroll.translatesAutoresizingMaskIntoConstraints = false

        loadingOverlay.isHidden = true

        leftCard.addSubview(leftScroll)
        leftCard.addSubview(loadingOverlay)
        NSLayoutConstraint.activate([
            leftScroll.topAnchor.constraint(equalTo: leftCard.topAnchor),
            leftScroll.bottomAnchor.constraint(equalTo: leftCard.bottomAnchor),
            leftScroll.leadingAnchor.constraint(equalTo: leftCard.leadingAnchor),
            leftScroll.trailingAnchor.constraint(equalTo: leftCard.trailingAnchor),
            loadingOverlay.centerXAnchor.constraint(equalTo: leftCard.centerXAnchor),
            loadingOverlay.centerYAnchor.constraint(equalTo: leftCard.centerYAnchor),
            loadingOverlay.leadingAnchor.constraint(greaterThanOrEqualTo: leftCard.leadingAnchor, constant: 16),
            loadingOverlay.trailingAnchor.constraint(lessThanOrEqualTo: leftCard.trailingAnchor, constant: -16),
        ])
        scanMotion.bindEmptyOverlay(loadingOverlay)
        scanMotion.attachProgressBar(to: leftCard, edge: .top, height: 3)

        // Right detail card
        appIconView.translatesAutoresizingMaskIntoConstraints = false
        appIconView.widthAnchor.constraint(equalToConstant: 32).isActive = true
        appIconView.heightAnchor.constraint(equalToConstant: 32).isActive = true

        appTitleLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .semibold)
        appTitleLabel.lineBreakMode = .byTruncatingMiddle
        appTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        appMetaLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        appMetaLabel.textColor = .secondaryLabelColor
        appMetaLabel.lineBreakMode = .byTruncatingMiddle
        appMetaLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let titleStack = NSStackView(views: [appTitleLabel, appMetaLabel])
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 2

        let topHeader = NSStackView(views: [appIconView, titleStack])
        topHeader.orientation = .horizontal
        topHeader.alignment = .centerY
        topHeader.spacing = 10

        selectAllBtn.target = self
        selectAllBtn.action = #selector(selectAllAssociated)
        selectLeftoversOnlyBtn.target = self
        selectLeftoversOnlyBtn.action = #selector(selectLeftoversOnly)
        revealAppBtn.target = self
        revealAppBtn.action = #selector(revealSelectedApp)
        uninstallBtn.target = self
        uninstallBtn.action = #selector(uninstallCheckedItems)

        let actionSpacer = NSView()
        actionSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let actionRow = NSStackView(views: [selectAllBtn, selectLeftoversOnlyBtn, actionSpacer, revealAppBtn, uninstallBtn])
        actionRow.orientation = .horizontal
        actionRow.alignment = .centerY
        actionRow.spacing = 6

        let headerContainer = NSStackView(views: [topHeader, actionRow])
        headerContainer.orientation = .vertical
        headerContainer.alignment = .leading
        headerContainer.spacing = 8
        headerContainer.translatesAutoresizingMaskIntoConstraints = false
        topHeader.widthAnchor.constraint(equalTo: headerContainer.widthAnchor).isActive = true
        actionRow.widthAnchor.constraint(equalTo: headerContainer.widthAnchor).isActive = true

        rightSeparator.translatesAutoresizingMaskIntoConstraints = false

        // Associated items table
        let checkCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("assocCheck"))
        checkCol.title = ""
        checkCol.width = 28
        checkCol.minWidth = 28
        checkCol.maxWidth = 28

        let pathCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("assocPath"))
        pathCol.title = L("关联文件与目录", "Related Files & Folders")
        pathCol.minWidth = 180
        pathCol.width = 260
        pathCol.resizingMask = []

        let catCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("assocCat"))
        catCol.title = L("类型", "Category")
        catCol.minWidth = 100
        catCol.width = 130
        catCol.resizingMask = .userResizingMask

        let sizeCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("assocSize"))
        sizeCol.title = L("大小", "Size")
        sizeCol.minWidth = 80
        sizeCol.width = 96
        sizeCol.headerCell.alignment = .right
        sizeCol.resizingMask = .userResizingMask

        assocTable.addTableColumn(checkCol)
        assocTable.addTableColumn(pathCol)
        assocTable.addTableColumn(catCol)
        assocTable.addTableColumn(sizeCol)
        assocTable.allowsColumnResizing = false
        assocTable.columnAutoresizingStyle = .noColumnAutoresizing
        assocTable.style = .plain
        assocTable.rowHeight = max(28, AppSettings.shared.listRowHeight + 2)
        assocTable.backgroundColor = .clear
        assocTable.cornerView = NSView()
        assocTable.dataSource = self
        assocTable.delegate = self
        assocTable.target = self
        assocTable.doubleAction = #selector(assocDoubleClicked)

        rightScroll.documentView = assocTable
        rightScroll.onViewportWidthChange = { [weak self] in self?.adjustMaintenanceColumns() }
        rightScroll.drawsBackground = false
        rightScroll.hasVerticalScroller = true
        rightScroll.autohidesScrollers = true
        rightScroll.borderType = .noBorder
        rightScroll.translatesAutoresizingMaskIntoConstraints = false

        rightEmptyLabel.font = .systemFont(ofSize: 12)
        rightEmptyLabel.textColor = .secondaryLabelColor
        rightEmptyLabel.alignment = .center
        rightEmptyLabel.translatesAutoresizingMaskIntoConstraints = false

        rightCard.addSubview(headerContainer)
        rightCard.addSubview(rightSeparator)
        rightCard.addSubview(rightScroll)
        rightCard.addSubview(pathFooterBar)
        rightCard.addSubview(rightEmptyLabel)

        NSLayoutConstraint.activate([
            headerContainer.topAnchor.constraint(equalTo: rightCard.topAnchor, constant: 12),
            headerContainer.leadingAnchor.constraint(equalTo: rightCard.leadingAnchor, constant: 12),
            headerContainer.trailingAnchor.constraint(equalTo: rightCard.trailingAnchor, constant: -12),

            rightSeparator.topAnchor.constraint(equalTo: headerContainer.bottomAnchor, constant: 10),
            rightSeparator.leadingAnchor.constraint(equalTo: rightCard.leadingAnchor),
            rightSeparator.trailingAnchor.constraint(equalTo: rightCard.trailingAnchor),
            rightSeparator.heightAnchor.constraint(equalToConstant: 1),

            rightScroll.topAnchor.constraint(equalTo: rightSeparator.bottomAnchor),
            rightScroll.leadingAnchor.constraint(equalTo: rightCard.leadingAnchor),
            rightScroll.trailingAnchor.constraint(equalTo: rightCard.trailingAnchor),
            rightScroll.bottomAnchor.constraint(equalTo: pathFooterBar.topAnchor),

            pathFooterBar.leadingAnchor.constraint(equalTo: rightCard.leadingAnchor),
            pathFooterBar.trailingAnchor.constraint(equalTo: rightCard.trailingAnchor),
            pathFooterBar.bottomAnchor.constraint(equalTo: rightCard.bottomAnchor),

            rightEmptyLabel.centerXAnchor.constraint(equalTo: rightCard.centerXAnchor),
            rightEmptyLabel.centerYAnchor.constraint(equalTo: rightCard.centerYAnchor),
            rightEmptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: rightCard.leadingAnchor, constant: 24),
            rightEmptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: rightCard.trailingAnchor, constant: -24)
        ])

        leftCard.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        rightCard.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.delegate = self
        splitView.addArrangedSubview(leftCard)
        splitView.addArrangedSubview(rightCard)
        splitView.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        splitView.setHoldingPriority(.defaultLow, forSubviewAt: 1)
        splitView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(splitView)

        NSLayoutConstraint.activate([
            splitView.topAnchor.constraint(equalTo: topAnchor),
            splitView.bottomAnchor.constraint(equalTo: bottomAnchor),
            splitView.leadingAnchor.constraint(equalTo: leadingAnchor),
            splitView.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
        scanMotion.attachAura(to: self, height: 42)

        refreshDetailPanel()
    }

    override func layout() {
        super.layout()
        ensureBalancedSplitIfNeeded()
        adjustMaintenanceColumns()
    }

    private func adjustMaintenanceColumns() {
        MaintenanceTableColumnFit.apply(to: appsTable, viewport: leftScroll.contentView.bounds.width,
            primaryID: "appName", primaryMinimum: 70,
            fixed: [.init(id:"appSize",preferred:105,minimum:85)])
        MaintenanceTableColumnFit.apply(to: assocTable, viewport: rightScroll.contentView.bounds.width,
            primaryID: "assocPath", primaryMinimum: 64,
            fixed: [.init(id:"assocCat",preferred:130,minimum:54),
                    .init(id:"assocCheck",preferred:28,minimum:28),
                    .init(id:"assocSize",preferred:96,minimum:80)])
    }

    func splitViewDidResizeSubviews(_ notification: Notification) {
        adjustMaintenanceColumns()
    }

    private func ensureBalancedSplitIfNeeded() {
        let w = splitView.bounds.width
        guard w > 300 else { return }
        if !hasAppliedInitialSplit || leftCard.isHidden || splitView.isSubviewCollapsed(leftCard) || leftCard.frame.width < 180 || leftCard.frame.width > w - 260 {
            hasAppliedInitialSplit = true
            leftCard.isHidden = false
            splitView.setPosition(round(w * 0.36), ofDividerAt: 0)
        }
    }

    // MARK: - NSSplitViewDelegate

    func splitView(_ splitView: NSSplitView, canCollapseSubview subview: NSView) -> Bool {
        false
    }

    nonisolated func splitView(_ splitView: NSSplitView, shouldCollapseSubview subview: NSView, forDoubleClickOnDividerAt dividerIndex: Int) -> Bool {
        false
    }

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        200
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        max(220, splitView.bounds.width - 300)
    }

    // MARK: - Actions

    @objc private func selectAllAssociated() {
        guard let app = selectedApp else { return }
        checkedItemIDs = Set(app.associatedItems.map(\.id))
        assocTable.reloadData()
        updateUninstallButton()
    }

    @objc private func selectLeftoversOnly() {
        guard let app = selectedApp else { return }
        checkedItemIDs = Set(app.associatedItems.filter { $0.category != .appBundle }.map(\.id))
        assocTable.reloadData()
        updateUninstallButton()
    }

    @objc private func revealSelectedApp() {
        guard let app = selectedApp else { return }
        let row = assocTable.selectedRow
        if row >= 0, app.associatedItems.indices.contains(row) {
            let url = app.associatedItems[row].url
            onOpenInNewTab?(url.deletingLastPathComponent(), [url])
        } else {
            onOpenInNewTab?(app.url.deletingLastPathComponent(), [app.url])
        }
    }

    @objc private func assocDoubleClicked() {
        guard let app = selectedApp else { return }
        let row = assocTable.clickedRow
        guard app.associatedItems.indices.contains(row) else { return }
        let url = app.associatedItems[row].url
        onOpenInNewTab?(url.deletingLastPathComponent(), [url])
    }

    @objc private func assocCheckToggled(_ sender: NSButton) {
        guard let app = selectedApp else { return }
        let row = assocTable.row(for: sender)
        guard app.associatedItems.indices.contains(row) else { return }
        let id = app.associatedItems[row].id
        if sender.state == .on {
            checkedItemIDs.insert(id)
        } else {
            checkedItemIDs.remove(id)
        }
        updateUninstallButton()
    }

    @objc private func uninstallCheckedItems() {
        guard let app = selectedApp else { return }
        let targets = app.associatedItems.filter { checkedItemIDs.contains($0.id) }
        guard !targets.isEmpty else { return }
        let totalBytes = targets.reduce(Int64(0)) { $0 + $1.bytes }
        let includesBundle = targets.contains { $0.category == .appBundle }

        let messageText = includesBundle
            ? L("确定要彻底卸载“\(app.name)”吗？", "Uninstall “\(app.name)”?")
            : L("确定要清理“\(app.name)”的 \(targets.count) 项关联数据吗？", "Clean \(targets.count) related items for “\(app.name)”?")
        let informativeText = L(
            "共 \(targets.count) 项（约 \(FileItem.formattedSize(totalBytes))）将移入系统废纸篓，可随时在废纸篓中还原。",
            "\(targets.count) item(s) (~\(FileItem.formattedSize(totalBytes))) will be moved to Trash and can be restored anytime."
        )

        AlertPresenter.confirmTrash(
            messageText: messageText,
            informativeText: informativeText,
            in: window,
            alwaysConfirm: includesBundle
        ) { [weak self] in
            guard let self else { return }
            if includesBundle {
                AppUninstallerScanner.terminateRunningApp(bundleID: app.bundleID)
            }
            let batch = targets.map { AlertPresenter.TrashBatchItem(id: $0.id, url: $0.url, bytes: $0.bytes) }
            let outcome = AlertPresenter.moveBatchToTrash(batch, in: self.window)
            DebugLog.info("AppUninstaller", "\(includesBundle ? "Uninstall" : "Clean") app=\(app.name) requested=\(targets.count) removed=\(outcome.removedIDs.count) bytes=\(outcome.removedBytes)")
            if includesBundle && outcome.removedIDs.contains(app.id) {
                self.allApps.removeAll { $0.id == app.id }
                self.selectedApp = nil
            } else if let idx = self.allApps.firstIndex(where: { $0.id == app.id }) {
                self.allApps[idx].associatedItems.removeAll { outcome.removedIDs.contains($0.id) }
                self.selectedApp = self.allApps[idx]
            }
            self.checkedItemIDs.subtract(outcome.removedIDs)
            self.rememberChecks()
            self.applyFilter(preservingSelection: true)
            if !outcome.removedIDs.isEmpty {
                let msg = L(
                    "已移到废纸篓：\(outcome.removedIDs.count) 项（约 \(FileItem.formattedSize(outcome.removedBytes))）",
                    "Moved \(outcome.removedIDs.count) item(s) to Trash (~\(FileItem.formattedSize(outcome.removedBytes)))"
                )
                self.onTrashCompleted?(msg)
            }
        }
    }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        if tableView === appsTable { return visibleApps.count }
        return selectedApp?.associatedItems.count ?? 0
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard let tv = notification.object as? NSTableView else { return }
        if tv === appsTable {
            guard !selectionRefreshInProgress else { return }
            if let target = pendingFocusAppURL, visibleApps.indices.contains(appsTable.selectedRow),
               visibleApps[appsTable.selectedRow].url.standardizedFileURL != target {
                focusControl?.cancel(); focusControl = nil; pendingFocusAppURL = nil
            }
            selectAppRow(appsTable.selectedRow)
        } else if tv === assocTable {
            updatePathFooter()
        }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier else { return nil }

        if tableView === appsTable {
            guard visibleApps.indices.contains(row) else { return nil }
            let app = visibleApps[row]
            if id.rawValue == "appName" {
                let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                    let v = NSTableCellView()
                    v.identifier = id
                    let iv = NSImageView()
                    iv.translatesAutoresizingMaskIntoConstraints = false
                    let tf = NSTextField(labelWithString: "")
                    tf.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .medium)
                    tf.lineBreakMode = .byTruncatingMiddle
                    tf.translatesAutoresizingMaskIntoConstraints = false
                    v.addSubview(iv)
                    v.addSubview(tf)
                    v.imageView = iv
                    v.textField = tf
                    NSLayoutConstraint.activate([
                        iv.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 6),
                        iv.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                        iv.widthAnchor.constraint(equalToConstant: 20),
                        iv.heightAnchor.constraint(equalToConstant: 20),
                        tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 8),
                        tf.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -4),
                        tf.centerYAnchor.constraint(equalTo: v.centerYAnchor)
                    ])
                    return v
                }()
                cell.imageView?.image = FileIconCache.shared.asyncIcon(forPath: app.url.path, pointSize: 20) { [weak self] in
                    self?.scheduleAppsIconReload()
                }
                let extra = max(0, app.associatedItems.count - 1)
                cell.textField?.stringValue = extra > 0 ? "\(app.name)  (\(extra))" : app.name
                cell.toolTip = "\(cell.textField?.stringValue ?? app.name)\n\(app.url.path)"
                return cell
            } else {
                let tf = (tableView.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
                tf.identifier = id
                tf.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
                tf.alignment = .right
                tf.textColor = .secondaryLabelColor
                tf.stringValue = FileItem.formattedSize(app.totalBytes)
                tf.toolTip = tf.stringValue
                return tf
            }
        }

        // Associated items table
        guard let app = selectedApp, app.associatedItems.indices.contains(row) else { return nil }
        let item = app.associatedItems[row]
        switch id.rawValue {
        case "assocCheck":
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                let v = NSTableCellView()
                v.identifier = id
                let cb = NSButton(checkboxWithTitle: "", target: self, action: #selector(assocCheckToggled(_:)))
                cb.translatesAutoresizingMaskIntoConstraints = false
                v.addSubview(cb)
                NSLayoutConstraint.activate([
                    cb.centerXAnchor.constraint(equalTo: v.centerXAnchor),
                    cb.centerYAnchor.constraint(equalTo: v.centerYAnchor)
                ])
                return v
            }()
            if let cb = cell.subviews.first as? NSButton {
                cb.state = checkedItemIDs.contains(item.id) ? .on : .off
                cb.setAccessibilityLabel(L("选择", "Select") + " " + item.url.lastPathComponent)
            }
            return cell

        case "assocPath":
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                let v = NSTableCellView()
                v.identifier = id
                let iv = NSImageView()
                iv.translatesAutoresizingMaskIntoConstraints = false
                let tf = NSTextField(labelWithString: "")
                tf.font = .systemFont(ofSize: 12)
                tf.lineBreakMode = .byTruncatingMiddle
                tf.translatesAutoresizingMaskIntoConstraints = false
                v.addSubview(iv)
                v.addSubview(tf)
                v.imageView = iv
                v.textField = tf
                NSLayoutConstraint.activate([
                    iv.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 4),
                    iv.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                    iv.widthAnchor.constraint(equalToConstant: 15),
                    iv.heightAnchor.constraint(equalToConstant: 15),
                    tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 6),
                    tf.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -4),
                    tf.centerYAnchor.constraint(equalTo: v.centerYAnchor)
                ])
                return v
            }()
            cell.imageView?.image = FileIconCache.shared.asyncIcon(forPath: item.url.path, pointSize: 16) { [weak self] in
                self?.scheduleAssocIconReload()
            }
            cell.textField?.stringValue = item.url.lastPathComponent
            cell.toolTip = item.url.path
            return cell

        case "assocCat":
            let badgeID = NSUserInterfaceItemIdentifier("assocCatBadge")
            let badge = (tableView.makeView(withIdentifier: badgeID, owner: self) as? SpaceStatusBadgeCell) ?? SpaceStatusBadgeCell()
            badge.identifier = badgeID
            let color: NSColor
            switch item.category {
            case .appBundle: color = .controlAccentColor
            case .homeHidden: color = .systemOrange
            case .launchAgents: color = .systemPurple
            default: color = .systemTeal
            }
            badge.configure(text: item.category.title, color: color, tooltip: item.category.title)
            return badge

        case "assocSize":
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

    private func scheduleAppsIconReload() {
        guard !appsIconReloadScheduled else { return }
        appsIconReloadScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in
            guard let self else { return }
            self.appsIconReloadScheduled = false
            let rows = self.appsTable.rows(in: self.appsTable.visibleRect)
            guard rows.length > 0 else { return }
            let colIdx = self.appsTable.column(withIdentifier: NSUserInterfaceItemIdentifier("appName"))
            guard colIdx >= 0 else { return }
            self.appsTable.reloadData(forRowIndexes: IndexSet(integersIn: rows.location..<(rows.location + rows.length)), columnIndexes: IndexSet(integer: colIdx))
        }
    }

    private func scheduleAssocIconReload() {
        guard !assocIconReloadScheduled else { return }
        assocIconReloadScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in
            guard let self else { return }
            self.assocIconReloadScheduled = false
            let rows = self.assocTable.rows(in: self.assocTable.visibleRect)
            guard rows.length > 0 else { return }
            let colIdx = self.assocTable.column(withIdentifier: NSUserInterfaceItemIdentifier("assocPath"))
            guard colIdx >= 0 else { return }
            self.assocTable.reloadData(forRowIndexes: IndexSet(integersIn: rows.location..<(rows.location + rows.length)), columnIndexes: IndexSet(integer: colIdx))
        }
    }
}

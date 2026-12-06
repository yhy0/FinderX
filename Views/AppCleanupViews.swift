import AppKit
import Foundation
import QuartzCore

// MARK: - App Uninstaller View (Pearcleaner & Mole Inspired)

@MainActor
final class AppUninstallerView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    var onOpenInNewTab: ((URL, [URL]) -> Void)?
    var onTrashCompleted: ((String) -> Void)?

    private let splitView = NSSplitView()
    private let leftCard = SpaceRoundedCardView(cornerRadius: 10, showsBorder: true)
    private let leftScroll = NSScrollView()
    private let appsTable = NSTableView()

    private let rightCard = SpaceRoundedCardView(cornerRadius: 10, showsBorder: true)
    private let appIconView = NSImageView()
    private let appTitleLabel = NSTextField(labelWithString: "")
    private let appMetaLabel = NSTextField(labelWithString: "")
    private let selectAllBtn = SpacePillButton(title: L("全选", "All"), symbol: "checkmark.circle", tone: .subtle)
    private let selectLeftoversOnlyBtn = SpacePillButton(title: L("仅选残留", "Leftovers Only"), symbol: "sparkles", tone: .accent)
    private let revealAppBtn = SpacePillButton(title: L("新标签页定位", "Reveal"), symbol: "plus.rectangle.on.folder", tone: .subtle)
    private let uninstallBtn = SpacePillButton(title: L("彻底卸载", "Uninstall"), symbol: "trash", tone: .destructive)
    private let rightSeparator = NSBox()
    private let rightScroll = NSScrollView()
    private let assocTable = NSTableView()
    private let rightEmptyLabel = NSTextField(wrappingLabelWithString: "")
    private let loadingLabel = NSTextField(labelWithString: "")

    private var allApps: [InstalledAppInfo] = []
    private var visibleApps: [InstalledAppInfo] = []
    private var filterText = ""
    private var selectedApp: InstalledAppInfo?
    private var checkedItemIDs: Set<String> = []
    private var scanControl: FileOperationCancellation?
    private var hasLoadedOnce = false
    private var pendingFocusAppURL: URL?

    var isScanning: Bool { scanControl != nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setupUI()
    }

    required init?(coder: NSCoder) { nil }

    func ensureLoaded() {
        if !hasLoadedOnce && scanControl == nil {
            rescan()
        }
    }

    func rescan() {
        scanControl?.cancel()
        let control = FileOperationCancellation()
        scanControl = control
        loadingLabel.stringValue = L("正在扫描已安装应用及关联目录…", "Scanning installed apps and associated files…")
        loadingLabel.isHidden = false
        AppUninstallerScanner.scanInstalledApps(control: control, progress: { [weak self] done, total in
            guard let self, self.scanControl === control else { return }
            self.loadingLabel.stringValue = L("正在分析应用关联目录… (\(done)/\(total))", "Analyzing app leftovers… (\(done)/\(total))")
        }, completion: { [weak self] apps in
            guard let self, self.scanControl === control else { return }
            self.scanControl = nil
            self.hasLoadedOnce = true
            self.loadingLabel.isHidden = true
            self.allApps = apps
            self.applyFilter(preservingSelection: true)
            if let pending = self.pendingFocusAppURL {
                self.pendingFocusAppURL = nil
                self.selectApp(at: pending)
            } else if self.selectedApp == nil, !self.visibleApps.isEmpty {
                self.appsTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
                self.selectAppRow(0)
            }
        })
    }

    func stopScan() {
        scanControl?.cancel()
        scanControl = nil
    }

    func applySearchFilter(_ text: String) {
        filterText = text
        applyFilter(preservingSelection: true)
    }

    func focusApp(at appURL: URL) {
        let target = appURL.standardizedFileURL
        if let idx = visibleApps.firstIndex(where: { $0.url.standardizedFileURL == target }) {
            appsTable.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
            appsTable.scrollRowToVisible(idx)
            selectAppRow(idx)
            return
        }
        // Immediately inspect this single app so right-click uninstall feels instant!
        pendingFocusAppURL = target
        let control = FileOperationCancellation()
        AppUninstallerScanner.inspectSingleApp(at: target, control: control) { [weak self] info in
            guard let self else { return }
            if !self.allApps.contains(where: { $0.id == info.id }) {
                self.allApps.insert(info, at: 0)
            }
            self.applyFilter(preservingSelection: false)
            self.selectApp(at: target)
        }
        if !hasLoadedOnce && scanControl == nil {
            rescan()
        }
    }

    func syncRowHeight() {
        appsTable.rowHeight = max(32, AppSettings.shared.listRowHeight + 4)
        assocTable.rowHeight = max(28, AppSettings.shared.listRowHeight + 2)
    }

    private func selectApp(at url: URL) {
        let target = url.standardizedFileURL
        if let idx = visibleApps.firstIndex(where: { $0.url.standardizedFileURL == target }) {
            appsTable.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
            appsTable.scrollRowToVisible(idx)
            selectAppRow(idx)
        }
    }

    private func applyFilter(preservingSelection: Bool) {
        let prevID = preservingSelection ? selectedApp?.id : nil
        if filterText.isEmpty {
            visibleApps = allApps
        } else {
            visibleApps = allApps.filter {
                $0.name.localizedCaseInsensitiveContains(filterText)
                    || ($0.bundleID?.localizedCaseInsensitiveContains(filterText) ?? false)
            }
        }
        appsTable.reloadData()
        if let prevID, let row = visibleApps.firstIndex(where: { $0.id == prevID }) {
            appsTable.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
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

    private func selectAppRow(_ row: Int) {
        guard visibleApps.indices.contains(row) else {
            selectedApp = nil
            checkedItemIDs.removeAll()
            refreshDetailPanel()
            return
        }
        let app = visibleApps[row]
        selectedApp = app
        // Default check .app bundle + ~/Library leftovers (never auto-check ~/ hidden dotfiles for safety)
        checkedItemIDs = Set(app.associatedItems.filter { $0.category != .homeHidden }.map(\.id))
        refreshDetailPanel()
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

        appIconView.image = NSWorkspace.shared.icon(forFile: app.url.path)
        let verStr = app.version.map { " v\($0)" } ?? ""
        appTitleLabel.stringValue = "\(app.name)\(verStr)  ·  \(FileItem.formattedSize(app.totalBytes))"
        let assocCount = max(0, app.associatedItems.count - 1)
        let bid = app.bundleID ?? app.url.path
        appMetaLabel.stringValue = L(
            "\(bid) · 本体 \(FileItem.formattedSize(app.appBytes)) + \(assocCount) 项关联数据 (\(FileItem.formattedSize(app.associatedBytes)))",
            "\(bid) · App \(FileItem.formattedSize(app.appBytes)) + \(assocCount) related (\(FileItem.formattedSize(app.associatedBytes)))"
        )
        appMetaLabel.toolTip = app.url.path

        selectAllBtn.isHidden = false
        selectLeftoversOnlyBtn.isHidden = (assocCount == 0)
        revealAppBtn.isHidden = false
        uninstallBtn.isHidden = false
        rightScroll.isHidden = false
        rightEmptyLabel.isHidden = true
        assocTable.reloadData()
        updateUninstallButton()
    }

    private func updateUninstallButton() {
        guard let app = selectedApp else { return }
        let checked = app.associatedItems.filter { checkedItemIDs.contains($0.id) }
        let totalBytes = checked.reduce(Int64(0)) { $0 + $1.bytes }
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
        appNameCol.resizingMask = [.autoresizingMask, .userResizingMask]

        let appSizeCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("appSize"))
        appSizeCol.title = L("总占用 ↓", "Total Size ↓")
        appSizeCol.minWidth = 85
        appSizeCol.width = 105
        appSizeCol.resizingMask = .userResizingMask

        appsTable.addTableColumn(appNameCol)
        appsTable.addTableColumn(appSizeCol)
        appsTable.allowsColumnResizing = true
        appsTable.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        appsTable.style = .plain
        appsTable.rowHeight = max(32, AppSettings.shared.listRowHeight + 4)
        appsTable.backgroundColor = .clear
        appsTable.cornerView = NSView()
        appsTable.dataSource = self
        appsTable.delegate = self

        leftScroll.documentView = appsTable
        leftScroll.drawsBackground = false
        leftScroll.hasVerticalScroller = true
        leftScroll.autohidesScrollers = true
        leftScroll.borderType = .noBorder
        leftScroll.translatesAutoresizingMaskIntoConstraints = false

        loadingLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        loadingLabel.textColor = .secondaryLabelColor
        loadingLabel.alignment = .center
        loadingLabel.isHidden = true
        loadingLabel.translatesAutoresizingMaskIntoConstraints = false

        leftCard.addSubview(leftScroll)
        leftCard.addSubview(loadingLabel)
        NSLayoutConstraint.activate([
            leftScroll.topAnchor.constraint(equalTo: leftCard.topAnchor),
            leftScroll.bottomAnchor.constraint(equalTo: leftCard.bottomAnchor),
            leftScroll.leadingAnchor.constraint(equalTo: leftCard.leadingAnchor),
            leftScroll.trailingAnchor.constraint(equalTo: leftCard.trailingAnchor),
            loadingLabel.centerXAnchor.constraint(equalTo: leftCard.centerXAnchor),
            loadingLabel.centerYAnchor.constraint(equalTo: leftCard.centerYAnchor)
        ])

        // Right detail card
        appIconView.translatesAutoresizingMaskIntoConstraints = false
        appIconView.widthAnchor.constraint(equalToConstant: 32).isActive = true
        appIconView.heightAnchor.constraint(equalToConstant: 32).isActive = true

        appTitleLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        appTitleLabel.lineBreakMode = .byTruncatingMiddle
        appTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        appMetaLabel.font = .systemFont(ofSize: 11)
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

        rightSeparator.boxType = .separator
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
        pathCol.resizingMask = [.autoresizingMask, .userResizingMask]

        let catCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("assocCat"))
        catCol.title = L("类型", "Category")
        catCol.minWidth = 100
        catCol.width = 130
        catCol.resizingMask = .userResizingMask

        let sizeCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("assocSize"))
        sizeCol.title = L("大小", "Size")
        sizeCol.minWidth = 80
        sizeCol.width = 96
        sizeCol.resizingMask = .userResizingMask

        assocTable.addTableColumn(checkCol)
        assocTable.addTableColumn(pathCol)
        assocTable.addTableColumn(catCol)
        assocTable.addTableColumn(sizeCol)
        assocTable.allowsColumnResizing = true
        assocTable.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        assocTable.style = .plain
        assocTable.rowHeight = max(28, AppSettings.shared.listRowHeight + 2)
        assocTable.backgroundColor = .clear
        assocTable.cornerView = NSView()
        assocTable.dataSource = self
        assocTable.delegate = self
        assocTable.target = self
        assocTable.doubleAction = #selector(assocDoubleClicked)

        rightScroll.documentView = assocTable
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
            rightScroll.bottomAnchor.constraint(equalTo: rightCard.bottomAnchor),

            rightEmptyLabel.centerXAnchor.constraint(equalTo: rightCard.centerXAnchor),
            rightEmptyLabel.centerYAnchor.constraint(equalTo: rightCard.centerYAnchor),
            rightEmptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: rightCard.leadingAnchor, constant: 24),
            rightEmptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: rightCard.trailingAnchor, constant: -24)
        ])

        splitView.isVertical = true
        splitView.dividerStyle = .thin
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

        refreshDetailPanel()
    }

    override func layout() {
        super.layout()
        let w = splitView.bounds.width
        if w > 300 && (leftCard.frame.width < 180 || leftCard.frame.width > w - 260) {
            splitView.setPosition(round(w * 0.36), ofDividerAt: 0)
        }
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

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = includesBundle
            ? L("确定要彻底卸载“\(app.name)”吗？", "Uninstall “\(app.name)”?")
            : L("确定要清理“\(app.name)”的 \(targets.count) 项关联数据吗？", "Clean \(targets.count) related items for “\(app.name)”?")
        alert.informativeText = L(
            "共 \(targets.count) 项（约 \(FileItem.formattedSize(totalBytes))）将移入系统废纸篓，可随时在废纸篓中还原。",
            "\(targets.count) item(s) (~\(FileItem.formattedSize(totalBytes))) will be moved to Trash and can be restored anytime."
        )
        alert.addButton(withTitle: L("移到废纸篓", "Move to Trash"))
        alert.addButton(withTitle: L("取消", "Cancel"))

        let execute: () -> Void = { [weak self] in
            guard let self else { return }
            if includesBundle {
                AppUninstallerScanner.terminateRunningApp(bundleID: app.bundleID)
            }
            var removedIDs = Set<String>()
            var errors: [String] = []
            for item in targets {
                do {
                    try FileOperations.moveToTrash(urls: [item.url])
                    removedIDs.insert(item.id)
                } catch {
                    errors.append("\(item.url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            if includesBundle && removedIDs.contains(app.id) {
                self.allApps.removeAll { $0.id == app.id }
                self.selectedApp = nil
            } else if let idx = self.allApps.firstIndex(where: { $0.id == app.id }) {
                self.allApps[idx].associatedItems.removeAll { removedIDs.contains($0.id) }
                self.selectedApp = self.allApps[idx]
            }
            self.checkedItemIDs.subtract(removedIDs)
            self.applyFilter(preservingSelection: true)
            let msg = L(
                "已移到废纸篓：\(removedIDs.count) 项（约 \(FileItem.formattedSize(totalBytes))）",
                "Moved \(removedIDs.count) item(s) to Trash (~\(FileItem.formattedSize(totalBytes)))"
            )
            self.onTrashCompleted?(msg)
            if !errors.isEmpty {
                let errAlert = NSAlert()
                errAlert.alertStyle = .warning
                errAlert.messageText = L("部分项目无法移到废纸篓", "Some Items Couldn’t Be Moved to Trash")
                errAlert.informativeText = errors.prefix(5).joined(separator: "\n")
                if let win = self.window, win.attachedSheet == nil {
                    errAlert.beginSheetModal(for: win, completionHandler: nil)
                } else {
                    errAlert.runModal()
                }
            }
        }

        if let win = window, win.attachedSheet == nil {
            alert.beginSheetModal(for: win) { response in
                if response == .alertFirstButtonReturn { execute() }
            }
        } else if alert.runModal() == .alertFirstButtonReturn {
            execute()
        }
    }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        if tableView === appsTable { return visibleApps.count }
        return selectedApp?.associatedItems.count ?? 0
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard let tv = notification.object as? NSTableView, tv === appsTable else { return }
        selectAppRow(appsTable.selectedRow)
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
                    tf.font = .systemFont(ofSize: 12.5, weight: .medium)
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
                cell.imageView?.image = NSWorkspace.shared.icon(forFile: app.url.path)
                let extra = max(0, app.associatedItems.count - 1)
                cell.textField?.stringValue = extra > 0 ? "\(app.name)  (\(extra))" : app.name
                cell.toolTip = "\(app.url.path)\n\(app.bundleID ?? "")"
                return cell
            } else {
                let tf = (tableView.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
                tf.identifier = id
                tf.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
                tf.alignment = .right
                tf.textColor = .secondaryLabelColor
                tf.stringValue = FileItem.formattedSize(app.totalBytes)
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
            cell.imageView?.image = NSWorkspace.shared.icon(forFile: item.url.path)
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
            badge.configure(text: item.category.title, color: color, tooltip: item.url.path)
            return badge

        case "assocSize":
            let tf = (tableView.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
            tf.identifier = id
            tf.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
            tf.alignment = .right
            tf.textColor = .labelColor
            tf.stringValue = FileItem.formattedSize(item.bytes)
            return tf

        default:
            return nil
        }
    }
}

// MARK: - Orphaned Leftovers View (~/Library + ~/ Hidden Dotfiles with Strict Whitelist)

private final class OrphanLeftoverTableView: NSTableView {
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

@MainActor
final class OrphanLeftoversView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    enum GroupFilter: Int {
        case all = 0
        case libraryOnly = 1
        case homeHiddenOnly = 2
    }

    var onOpenInNewTab: ((URL, [URL]) -> Void)?
    var onTrashCompleted: ((String) -> Void)?

    private let actionBar = SpaceRoundedCardView(cornerRadius: 10, showsBorder: true)
    private let summaryLabel = NSTextField(labelWithString: "")
    private let groupFilterBtn = SpacePillButton(title: L("分组：全部", "Group: All"), symbol: "line.3.horizontal.decrease.circle", tone: .subtle)
    private let selectLibraryBtn = SpacePillButton(title: L("勾选 Library 残留", "Select Library"), symbol: "checkmark.circle", tone: .accent)
    private let clearBtn = SpacePillButton(title: L("清空勾选", "Clear"), symbol: "xmark.circle", tone: .subtle)
    private let revealBtn = SpacePillButton(title: L("新标签页定位", "Reveal in New Tab"), symbol: "plus.rectangle.on.folder", tone: .subtle)
    private let trashBtn = SpacePillButton(title: L("移到废纸篓", "Move to Trash"), symbol: "trash", tone: .destructive)

    private let tableCard = SpaceRoundedCardView(cornerRadius: 10, showsBorder: true)
    private let scrollView = NSScrollView()
    private let tableView = OrphanLeftoverTableView()
    private let statusOverlay = NSTextField(labelWithString: "")

    private var allItems: [OrphanLeftoverItem] = []
    private var visibleItems: [OrphanLeftoverItem] = []
    private var checkedIDs: Set<String> = []
    private var groupFilter: GroupFilter = .all
    private var filterText = ""
    private var scanControl: FileOperationCancellation?
    private var hasLoadedOnce = false

    var isScanning: Bool { scanControl != nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setupUI()
    }

    required init?(coder: NSCoder) { nil }

    func ensureLoaded() {
        if !hasLoadedOnce && scanControl == nil {
            rescan()
        }
    }

    func rescan() {
        scanControl?.cancel()
        let control = FileOperationCancellation()
        scanControl = control
        statusOverlay.stringValue = L("正在扫描已删除应用的 Library 与主目录隐藏残留…", "Scanning Library & hidden home leftovers…")
        statusOverlay.isHidden = false
        let ignored = Set(AppSettings.shared.ignoredOrphanPaths)
        AppUninstallerScanner.scanOrphanLeftovers(ignoredPaths: ignored, control: control, progress: { [weak self] done in
            guard let self, self.scanControl === control else { return }
            self.statusOverlay.stringValue = L("正在测量疑似残留体积… 已检查 \(done) 项", "Measuring leftover candidates… \(done) checked")
        }, completion: { [weak self] items in
            guard let self, self.scanControl === control else { return }
            self.scanControl = nil
            self.hasLoadedOnce = true
            self.allItems = items
            self.checkedIDs.removeAll()
            self.applyFilter()
        })
    }

    func stopScan() {
        scanControl?.cancel()
        scanControl = nil
    }

    func applySearchFilter(_ text: String) {
        filterText = text
        applyFilter()
    }

    func syncRowHeight() {
        tableView.rowHeight = max(28, AppSettings.shared.listRowHeight + 2)
    }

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
        statusOverlay.isHidden = !visibleItems.isEmpty
        if visibleItems.isEmpty && !isScanning {
            statusOverlay.stringValue = L("未发现疑似孤立残留（已自动保护系统与常用开发工具目录）", "No orphaned leftovers found (system & developer tools protected)")
        }
        tableView.reloadData()
        updateActionBar()
    }

    private func updateActionBar() {
        switch groupFilter {
        case .all: groupFilterBtn.title = L("分组：全部", "Group: All")
        case .libraryOnly: groupFilterBtn.title = L("分组：Library", "Group: Library")
        case .homeHiddenOnly: groupFilterBtn.title = L("分组：隐藏目录", "Group: Hidden")
        }

        let checkedItems = visibleItems.filter { checkedIDs.contains($0.id) }
        let selectedRowItems = tableView.selectedRowIndexes.compactMap { visibleItems.indices.contains($0) ? visibleItems[$0] : nil }
        let actionTargets = checkedItems.isEmpty ? selectedRowItems : checkedItems
        let totalBytes = actionTargets.reduce(Int64(0)) { $0 + $1.bytes }

        clearBtn.isHidden = checkedItems.isEmpty
        revealBtn.isEnabled = !selectedRowItems.isEmpty
        trashBtn.isEnabled = !actionTargets.isEmpty
        trashBtn.title = actionTargets.count > 1
            ? L("移到废纸篓 (\(actionTargets.count))", "Move to Trash (\(actionTargets.count))")
            : L("移到废纸篓", "Move to Trash")

        if !checkedItems.isEmpty {
            summaryLabel.stringValue = L(
                "已勾选 \(checkedItems.count) 项 · 约 \(FileItem.formattedSize(totalBytes))（主目录隐藏项需手动核对勾选）",
                "\(checkedItems.count) checked · ~\(FileItem.formattedSize(totalBytes)) (hidden home items require manual check)"
            )
        } else {
            let libCount = visibleItems.filter { $0.group == .library }.count
            let hiddenCount = visibleItems.filter { $0.group == .homeHidden }.count
            let allBytes = visibleItems.reduce(Int64(0)) { $0 + $1.bytes }
            summaryLabel.stringValue = L(
                "共 \(visibleItems.count) 项（Library \(libCount) · 主目录隐藏 \(hiddenCount)）· 合计 \(FileItem.formattedSize(allBytes)) · 右键可忽略",
                "\(visibleItems.count) items (Library \(libCount) · Hidden \(hiddenCount)) · \(FileItem.formattedSize(allBytes)) · Right-click to ignore"
            )
        }
    }

    private func setupUI() {
        summaryLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        summaryLabel.textColor = .secondaryLabelColor
        summaryLabel.lineBreakMode = .byTruncatingTail
        summaryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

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
        let barStack = NSStackView(views: [summaryLabel, spacer, groupFilterBtn, selectLibraryBtn, clearBtn, revealBtn, trashBtn])
        barStack.orientation = .horizontal
        barStack.alignment = .centerY
        barStack.spacing = 6
        barStack.translatesAutoresizingMaskIntoConstraints = false
        actionBar.addSubview(barStack)
        NSLayoutConstraint.activate([
            barStack.leadingAnchor.constraint(equalTo: actionBar.leadingAnchor, constant: 10),
            barStack.trailingAnchor.constraint(equalTo: actionBar.trailingAnchor, constant: -10),
            barStack.centerYAnchor.constraint(equalTo: actionBar.centerYAnchor)
        ])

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
        sizeCol.minWidth = 85
        sizeCol.width = 105
        sizeCol.resizingMask = .userResizingMask

        tableView.addTableColumn(checkCol)
        tableView.addTableColumn(nameCol)
        tableView.addTableColumn(groupCol)
        tableView.addTableColumn(ageCol)
        tableView.addTableColumn(sizeCol)
        tableView.allowsColumnResizing = true
        tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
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
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        statusOverlay.font = .systemFont(ofSize: 12, weight: .medium)
        statusOverlay.textColor = .secondaryLabelColor
        statusOverlay.alignment = .center
        statusOverlay.translatesAutoresizingMaskIntoConstraints = false

        tableCard.addSubview(scrollView)
        tableCard.addSubview(statusOverlay)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: tableCard.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: tableCard.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: tableCard.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: tableCard.trailingAnchor),
            statusOverlay.centerXAnchor.constraint(equalTo: tableCard.centerXAnchor),
            statusOverlay.centerYAnchor.constraint(equalTo: tableCard.centerYAnchor)
        ])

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
        // Strictly only auto-check ~/Library leftovers — NEVER auto-check ~/ hidden dotfiles!
        checkedIDs = Set(visibleItems.filter { $0.group == .library }.map(\.id))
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
        let targets = checked.isEmpty
            ? tableView.selectedRowIndexes.compactMap { visibleItems.indices.contains($0) ? visibleItems[$0] : nil }
            : checked
        trashItems(targets)
    }

    private func trashItems(_ targets: [OrphanLeftoverItem]) {
        guard !targets.isEmpty else { return }
        let totalBytes = targets.reduce(Int64(0)) { $0 + $1.bytes }
        let hasHiddenHome = targets.contains { $0.group == .homeHidden }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = targets.count == 1
            ? L("确定要将“\(targets[0].name)”移到废纸篓吗？", "Move “\(targets[0].name)” to Trash?")
            : L("确定要将这 \(targets.count) 项残留移到废纸篓吗？", "Move \(targets.count) leftover items to Trash?")
        let extraWarn = hasHiddenHome
            ? L("\n注意：包含主目录隐藏项，请确认不是你仍在使用的命令行工具配置。", "\nNote: Includes hidden home items. Confirm they aren't used by CLI tools.")
            : ""
        alert.informativeText = L(
            "约 \(FileItem.formattedSize(totalBytes)) 将移入系统废纸篓，可在废纸篓中还原。\(extraWarn)",
            "~\(FileItem.formattedSize(totalBytes)) will be moved to Trash and can be restored.\(extraWarn)"
        )
        alert.addButton(withTitle: L("移到废纸篓", "Move to Trash"))
        alert.addButton(withTitle: L("取消", "Cancel"))

        let execute: () -> Void = { [weak self] in
            guard let self else { return }
            var removed = Set<String>()
            for item in targets {
                if (try? FileOperations.moveToTrash(urls: [item.url])) != nil {
                    removed.insert(item.id)
                }
            }
            self.allItems.removeAll { removed.contains($0.id) }
            self.checkedIDs.subtract(removed)
            self.applyFilter()
            let msg = L(
                "已移到废纸篓：\(removed.count) 项残留（约 \(FileItem.formattedSize(totalBytes))）",
                "Moved \(removed.count) leftover item(s) to Trash (~\(FileItem.formattedSize(totalBytes)))"
            )
            self.onTrashCompleted?(msg)
        }

        if let win = window, win.attachedSheet == nil {
            alert.beginSheetModal(for: win) { response in
                if response == .alertFirstButtonReturn { execute() }
            }
        } else if alert.runModal() == .alertFirstButtonReturn {
            execute()
        }
    }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int { visibleItems.count }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateActionBar()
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
            }
            return cell

        case "orphanName":
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                let v = NSTableCellView()
                v.identifier = id
                let iv = NSImageView()
                iv.translatesAutoresizingMaskIntoConstraints = false
                let tf = NSTextField(labelWithString: "")
                tf.font = .systemFont(ofSize: 12.5)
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
            cell.imageView?.image = NSWorkspace.shared.icon(forFile: item.url.path)
            cell.textField?.stringValue = item.name
            cell.toolTip = item.url.path
            return cell

        case "orphanGroup":
            let badgeID = NSUserInterfaceItemIdentifier("orphanGroupBadge")
            let badge = (tableView.makeView(withIdentifier: badgeID, owner: self) as? SpaceStatusBadgeCell) ?? SpaceStatusBadgeCell()
            badge.identifier = badgeID
            let color: NSColor = (item.group == .homeHidden) ? .systemOrange : .systemTeal
            badge.configure(text: item.locationLabel, color: color, tooltip: item.url.path)
            return badge

        case "orphanAge":
            let tf = (tableView.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
            tf.identifier = id
            tf.font = .systemFont(ofSize: 11, weight: .medium)
            tf.textColor = .secondaryLabelColor
            tf.lineBreakMode = .byTruncatingTail
            if let mod = item.modified, let days = item.daysAgo() {
                tf.stringValue = "\(FileItem.formattedDate(mod)) · \(DirectorySpaceReport.Entry.formattedDaysAgo(days))"
            } else {
                tf.stringValue = "—"
            }
            return tf

        case "orphanSize":
            let tf = (tableView.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
            tf.identifier = id
            tf.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
            tf.alignment = .right
            tf.textColor = .labelColor
            tf.stringValue = FileItem.formattedSize(item.bytes)
            return tf

        default:
            return nil
        }
    }
}

import AppKit
import Foundation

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
final class DesktopBoxWidgetPanel: DesktopWidgetBasePanel, NSTableViewDataSource, NSTableViewDelegate {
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
    private var visibilityObserver: NSObjectProtocol?
    private var isOrganizing = false
    private var allItems: [FileItem] = []
    private var visibleItems: [FileItem] = []
    private var filterKind: FilterKind = .all
    private var isCollapsed = AppStorage.desktopBoxCollapsed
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
    private let scrollView = ColumnFittingScrollView()
    private let tableView = NSTableView()
    private let footerLabel = NSTextField(labelWithString: "")

    init() {
        self.directoryURL = URL(fileURLWithPath: AppSettings.shared.desktopBoxDirectoryPath).standardizedFileURL
        super.init(size: NSSize(width: 316, height: isCollapsed ? collapsedHeight : expandedHeight))
        setupContent()
        bodyContainer.isHidden = isCollapsed
        collapseButton.image = NSImage(systemSymbolName: isCollapsed ? "chevron.down" : "chevron.up", accessibilityDescription: nil)
        restoreOrDefaultPosition()
        visibilityObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: self, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reconcileVisibility() }
        }
    }

    #if DEBUG
    init(tableLayoutFixture items: [FileItem], directory: URL) {
        self.directoryURL = directory
        super.init(size: NSSize(width:316,height:340))
        isCollapsed = false
        setupContent()
        bodyContainer.isHidden = false
        allItems = items; visibleItems = items
        tableView.reloadData()
    }
    #endif

    func stopAndClose() {
        if let visibilityObserver { NotificationCenter.default.removeObserver(visibilityObserver); self.visibilityObserver = nil }
        stopObserving()
        allItems = []; visibleItems = []
        tableView.reloadData()
        orderOut(nil)
    }

    func reconcileVisibility() {
        let active = isVisible && occlusionState.contains(.visible) && !isCollapsed
        if active, observation == nil { startObserving() }
        else if !active, observation != nil {
            stopObserving()
            allItems = []; visibleItems = []
            tableView.reloadData()
        }
    }

    func applySettings() {
        updateGlassAppearance()
        let configured = URL(fileURLWithPath: AppSettings.shared.desktopBoxDirectoryPath).standardizedFileURL
        if configured != directoryURL {
            directoryURL = configured
            stopObserving()
            reconcileVisibility()
        }
        rebuildFolderPopup()
        organizeButton.title = L("整理", "Tidy")
        updateHideDesktopIcon()
        for (idx, kind) in FilterKind.allCases.enumerated() {
            filterSegment.setLabel(kind.title, forSegment: idx)
        }
        updateFooter()
    }

    private func defaultOrigin() -> NSPoint {
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSPoint(x: visible.maxX - frame.width - 24, y: max(visible.minY + 16, visible.maxY - 344 - frame.height - 38))
    }

    func resetToDefaultPosition() {
        setFrameOrigin(defaultOrigin())
    }

    func ensureVisibleOnCurrentScreens() {
        applyPositionEnsuringVisible(
            savedOrigin: AppSettings.shared.desktopBoxWidgetOrigin,
            fallbackOrigin: { self.defaultOrigin() }
        )
    }

    private func restoreOrDefaultPosition() {
        ensureVisibleOnCurrentScreens()
    }

    override func saveOrigin(_ origin: NSPoint) {
        AppSettings.shared.desktopBoxWidgetOrigin = origin
    }

    private func setupContent() {
        let root = widgetContentView

        folderPopup.isBordered = false
        folderPopup.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .semibold)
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
        nameCol.width = 214
        nameCol.minWidth = 120
        nameCol.resizingMask = .autoresizingMask

        let sizeCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("size"))
        sizeCol.width = 70
        sizeCol.minWidth = 58
        sizeCol.maxWidth = 78
        sizeCol.resizingMask = []

        tableView.addTableColumn(nameCol)
        tableView.addTableColumn(sizeCol)
        tableView.columnAutoresizingStyle = .noColumnAutoresizing
        tableView.intercellSpacing = NSSize(width: 4, height: 0)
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
        scrollView.onViewportWidthChange = { [weak self] in
            guard let self else { return }
            MaintenanceTableColumnFit.apply(to:self.tableView,viewport:self.scrollView.contentView.bounds.width,
                primaryID:"name",primaryMinimum:90,fixed:[
                    .init(id:"size",preferred:70,minimum:58)])
        }
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        footerLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        footerLabel.textColor = .secondaryLabelColor
        footerLabel.lineBreakMode = .byTruncatingTail
        footerLabel.translatesAutoresizingMaskIntoConstraints = false

        let sep = SoftSeparatorView(axis: .horizontal)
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
            stopObserving()
            reconcileVisibility()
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
                stopObserving()
                reconcileVisibility()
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
        guard !isOrganizing else { return }
        isOrganizing = true
        organizeButton.isEnabled = false
        let target = directoryURL
        updateFooter(L("正在整理文件…", "Organizing files…"))
        DesktopOrganizer.organizeByCategory(in: target) { [weak self] result in
            guard let self else { return }
            self.isOrganizing = false
            self.organizeButton.isEnabled = true
            switch result {
            case .success(let report):
                let moved = report.changes.count
                if moved > 0 { self.undoButton.isHidden = false }
                if report.failedCount > 0 {
                    self.updateFooter(L("已整理 \(moved) 项，失败 \(report.failedCount) 项（成功项可撤销）", "Organized \(moved), failed \(report.failedCount) (successful moves undoable)"))
                    self.footerLabel.toolTip = report.failures.joined(separator: "\n")
                } else if moved > 0 {
                    self.updateFooter(L("已按类型整理 \(moved) 个文件（可点撤销还原）", "Organized \(moved) files (click undo to restore)"))
                    self.footerLabel.toolTip = nil
                } else {
                    self.updateFooter(L("当前目录没有需要整理的散落文件", "No loose files to organize"))
                    self.footerLabel.toolTip = nil
                }
            case .failure(let error):
                self.updateFooter(L("整理失败：\(error.localizedDescription)", "Organize failed: \(error.localizedDescription)"))
            }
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
        AppStorage.desktopBoxCollapsed = isCollapsed
        if !isCollapsed { bodyContainer.isHidden = false }
        collapseButton.image = NSImage(systemSymbolName: isCollapsed ? "chevron.down" : "chevron.up", accessibilityDescription: nil)
        let targetHeight = isCollapsed ? collapsedHeight : expandedHeight
        let topY = frame.maxY
        let newFrame = NSRect(x: frame.minX, y: topY - targetHeight, width: frame.width, height: targetHeight)
        setFrame(newFrame, display: true, animate: !FinderMotion.shouldReduceMotion)
        bodyContainer.isHidden = isCollapsed
        reconcileVisibility()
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

        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
            let v = NSTableCellView()
            v.identifier = id
            let tf = NSTextField(labelWithString: "")
            tf.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular)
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
        cell.textField?.stringValue = item.isDirectory && !item.isPackage ? "—" : FileItem.formattedSize(item.fileSize)
        return cell
    }
}

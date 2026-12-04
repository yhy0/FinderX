import AppKit
import Foundation

final class MainWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, NSMenuDelegate {
    private let rootSplitVC = NSSplitViewController()
    private let sidebarVC = SidebarViewController()
    private let workspaceInspector = WorkspaceInspector(dockMinimumWidth: 1310)
    let quadGridVC: QuadGridViewController
    private lazy var spotlightPanel = SpotlightSearchPanel()

    private let navSegmented = NSSegmentedControl()
    private let titleLabel = NSTextField(labelWithString: "Finder X")
    private var layoutToolbarItem: NSMenuToolbarItem?
    private var hiddenToolbarItem: NSToolbarItem?

    private enum ToolbarID {
        static let inspector = NSToolbarItem.Identifier("inspector")
        static let toggleSidebar = NSToolbarItem.Identifier("toggleSidebar")
        static let navHistory = NSToolbarItem.Identifier("navHistory")
        static let activeTitle = NSToolbarItem.Identifier("activeTitle")
        static let toggleHiddenGlobal = NSToolbarItem.Identifier("toggleHiddenGlobal")
        static let copyPath = NSToolbarItem.Identifier("copyPath")
        static let openTerminal = NSToolbarItem.Identifier("openTerminal")
        static let openEditor = NSToolbarItem.Identifier("openEditor")
        static let newFolder = NSToolbarItem.Identifier("newFolder")
        static let sortMenu = NSToolbarItem.Identifier("sortMenu")
        static let spotlightSearch = NSToolbarItem.Identifier("spotlightSearch")
        static let trashSelected = NSToolbarItem.Identifier("trashSelected")
        static let equalSplit = NSToolbarItem.Identifier("equalSplit")
        static let settings = NSToolbarItem.Identifier("settings")
    }

    private static let frameAutosaveName = "FinderXMainWindow"

    init() {
        let grid = QuadGridViewController()
        self.quadGridVC = grid
        let initialRect = FileWindowSizing.initialFrame(
            in: FileWindowSizing.launchScreenFrame, layout: .workspace(grid.layout), rowHeight: AppSettings.shared.listRowHeight
        )
        let window = NSWindow(
            contentRect: initialRect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Finder X"
        window.titleVisibility = .hidden
        window.isOpaque = false
        window.backgroundColor = .clear
        window.minSize = NSSize(width: 840, height: 520)
        window.toolbarStyle = .unified
        super.init(window: window)
        window.delegate = self
        setupSplitView()
        setupToolbar()
        syncToolbarWithActivePane(quadGridVC.activePane)
        FileWindowSizing.applyInitialFrame(initialRect, to: window, autosaveName: Self.frameAutosaveName)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupSplitView() {
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebarVC)
        sidebarItem.minimumThickness = 188
        sidebarItem.maximumThickness = FileWindowSizing.maximumSidebarWidth
        sidebarItem.canCollapse = true

        let gridItem = NSSplitViewItem(viewController: quadGridVC)
        gridItem.minimumThickness = 620
        gridItem.titlebarSeparatorStyle = .automatic
        if #available(macOS 26, *),
           gridItem.responds(to: NSSelectorFromString("setAutomaticallyAdjustsSafeAreaInsets:")) {
            gridItem.setValue(true, forKey: "automaticallyAdjustsSafeAreaInsets")
        }

        rootSplitVC.addSplitViewItem(sidebarItem)
        rootSplitVC.addSplitViewItem(gridItem)
        workspaceInspector.attach(to: rootSplitVC)
        sidebarVC.onShowSpace = { [weak self] url in
            self?.quadGridVC.activePane.openSpaceDirectory(url)
        }

        sidebarVC.onSelectURL = { [weak self] url in
            self?.quadGridVC.activePane.navigate(to: url)
            self?.quadGridVC.activePane.focusTable()
        }

        sidebarVC.onSelectRecents = { [weak self] in
            self?.quadGridVC.activePane.showRecents()
            self?.quadGridVC.activePane.focusTable()
        }

        sidebarVC.onSelectTag = { [weak self] tag in
            self?.quadGridVC.activePane.showFinderTag(tag)
            self?.quadGridVC.activePane.focusTable()
        }

        sidebarVC.onOpenAirDrop = {
            if let url = URL(string: "nwnode://domain-AirDrop") {
                NSWorkspace.shared.open(url)
            }
        }

        sidebarVC.onOpenTrash = {
            FileActions.openFinderTrash()
        }
        sidebarVC.onTransfer = { [weak self] request in
            self?.quadGridVC.activePane.startTransfer(request)
        }

        sidebarVC.onWillEjectVolume = { [weak self] volumeURL in
            guard let self else { return }
            let volPath = volumeURL.standardizedFileURL.path
            let prefix = volPath.hasSuffix("/") ? volPath : volPath + "/"
            let home = FileManager.default.homeDirectoryForCurrentUser
            for pane in self.quadGridVC.visiblePanes {
                let cur = pane.currentDirectory.standardizedFileURL.path
                if cur == volPath || cur.hasPrefix(prefix) {
                    pane.navigate(to: home)
                }
            }
        }

        quadGridVC.onActivePaneChanged = { [weak self] pane in
            self?.syncToolbarWithActivePane(pane)
            self?.workspaceInspector.update(for: pane)
        }

        quadGridVC.onLayoutChanged = { [weak self] layout in
            self?.updateLayoutToolbarItem(for: layout)
        }
        window?.contentViewController = rootSplitVC
        quadGridVC.onInspectionChanged = { [weak self] pane in
            self?.workspaceInspector.update(for: pane)
        }
        workspaceInspector.update(for: quadGridVC.activePane)
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        setFullScreenBackdrop(true)
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        setFullScreenBackdrop(false)
    }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        setFullScreenBackdrop(false)
    }

    private func setFullScreenBackdrop(_ fullScreen: Bool) {
        window?.backgroundColor = fullScreen ? .windowBackgroundColor : .clear
        window?.isOpaque = fullScreen
        quadGridVC.setFullScreenBackdrop(fullScreen)
    }

    private func syncToolbarWithActivePane(_ pane: FilePaneViewController) {
        titleLabel.stringValue = pane.paneMode.displayTitle
        titleLabel.toolTip = pane.currentDirectory.path
        navSegmented.setEnabled(pane.canGoBack, forSegment: 0)
        navSegmented.setEnabled(pane.canGoForward, forSegment: 1)
    }

    func windowDidResize(_ notification: Notification) {
        workspaceInspector.windowResized()
    }

    private func setupToolbar() {
        let toolbar = NSToolbar(identifier: "FinderXToolbarV5")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = true
        toolbar.autosavesConfiguration = true
        window?.toolbar = toolbar
    }

    private func updateGlobalHiddenToolbarIcon() {
        let isOn = AppSettings.shared.showHiddenFilesGlobal
        let symbol = isOn ? "eye" : "eye.slash"
        hiddenToolbarItem?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: L("隐藏文件", "Hidden Files"))
        hiddenToolbarItem?.toolTip = isOn
            ? L("全局显示隐藏文件：已开启（点击全局隐藏）", "Show Hidden Files: ON (Click to hide globally)")
            : L("全局显示隐藏文件：已关闭（点击全局显示）", "Show Hidden Files: OFF (Click to show globally)")
    }

    // MARK: - NSToolbarDelegate

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar) + [
            ToolbarID.navHistory, ToolbarID.copyPath, ToolbarID.trashSelected, ToolbarID.openTerminal,
            ToolbarID.openEditor, ToolbarID.toggleHiddenGlobal, ToolbarID.sortMenu, ToolbarID.settings, .space
        ]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [
            ToolbarID.toggleSidebar,
            .sidebarTrackingSeparator,
            ToolbarID.activeTitle,
            .flexibleSpace,
            ToolbarID.newFolder,
            ToolbarID.equalSplit,
            ToolbarID.spotlightSearch,
            ToolbarID.inspector
        ]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let item = makeToolbarItem(itemIdentifier) else { return nil }
        if #available(macOS 26, *) {
            item.isBordered = itemIdentifier != ToolbarID.activeTitle
        }
        if itemIdentifier == ToolbarID.navHistory || itemIdentifier == ToolbarID.spotlightSearch {
            item.visibilityPriority = .high
        }
        return item
    }

    private func makeToolbarItem(_ itemIdentifier: NSToolbarItem.Identifier) -> NSToolbarItem? {
        switch itemIdentifier {
        case ToolbarID.toggleSidebar:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "侧边栏"
            item.toolTip = "显示/隐藏侧边栏"
            item.image = NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: "侧边栏")
            item.target = self
            item.action = #selector(toggleSidebarAction)
            item.isNavigational = true
            return item

        case ToolbarID.navHistory:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "前进/后退"
            navSegmented.segmentCount = 2
            navSegmented.trackingMode = .momentary
            navSegmented.segmentStyle = .automatic
            navSegmented.setImage(NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "后退"), forSegment: 0)
            navSegmented.setImage(NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "前进"), forSegment: 1)
            navSegmented.setWidth(28, forSegment: 0)
            navSegmented.setWidth(28, forSegment: 1)
            navSegmented.setEnabled(false, forSegment: 0)
            navSegmented.setEnabled(false, forSegment: 1)
            navSegmented.target = self
            navSegmented.action = #selector(navHistoryAction(_:))
            item.view = navSegmented
            item.isNavigational = true
            return item

        case ToolbarID.activeTitle:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
            titleLabel.textColor = .labelColor
            titleLabel.lineBreakMode = .byTruncatingMiddle
            titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
            titleLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 190).isActive = true
            item.view = titleLabel
            return item

        case ToolbarID.toggleHiddenGlobal:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "隐藏文件"
            item.target = self
            item.action = #selector(toggleHiddenGlobalAction)
            self.hiddenToolbarItem = item
            updateGlobalHiddenToolbarIcon()
            return item

        case ToolbarID.copyPath:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "复制路径"
            item.toolTip = "复制选中项或当前目录路径 (⌥⌘C)"
            item.image = NSImage(systemSymbolName: "link", accessibilityDescription: "复制路径")
            item.target = self
            item.action = #selector(copyPathAction)
            return item

        case ToolbarID.openTerminal:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "终端"
            item.toolTip = "在终端中打开当前分区目录 (⌘T)"
            item.image = NSImage(systemSymbolName: "terminal", accessibilityDescription: "在终端中打开")
            item.target = self
            item.action = #selector(openTerminalAction)
            return item

        case ToolbarID.openEditor:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "在编辑器打开"
            item.toolTip = "在编辑器中打开选中项或当前目录 (⌘E)"
            item.image = NSImage(systemSymbolName: "square.and.pencil", accessibilityDescription: "在编辑器打开")
            item.target = self
            item.action = #selector(openEditorAction)
            return item

        case ToolbarID.newFolder:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "新建"
            item.toolTip = "在当前分区新建文件夹 (⌘N)"
            item.image = NSImage(systemSymbolName: "folder.badge.plus", accessibilityDescription: "新建文件夹")
            item.target = self
            item.action = #selector(newFolderAction)
            return item

        case ToolbarID.sortMenu:
            let item = NSMenuToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "排序"
            item.toolTip = "当前分区排序方式"
            item.image = NSImage(systemSymbolName: "arrow.up.arrow.down", accessibilityDescription: "排序")
            item.showsIndicator = false
            let menu = NSMenu()
            for col in FileSortColumn.allCases {
                let mi = NSMenuItem(title: "按\(col.title)排序", action: #selector(sortColumnToolbarAction(_:)), keyEquivalent: "")
                mi.target = self
                mi.representedObject = col
                menu.addItem(mi)
            }
            menu.addItem(.separator())
            let toggleDir = NSMenuItem(title: "切换升序 / 降序", action: #selector(toggleSortOrderAction), keyEquivalent: "")
            toggleDir.target = self
            menu.addItem(toggleDir)
            item.menu = menu
            return item

        case ToolbarID.inspector:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = L("检查器", "Inspector")
            item.toolTip = workspaceInspector.button.toolTip
            item.view = workspaceInspector.button
            item.visibilityPriority = .high
            return item

        case ToolbarID.spotlightSearch:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "聚焦搜索"
            item.toolTip = "聚焦搜索（全局或按分区搜索文件名/内容，⇧⌘F）"
            item.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "聚焦搜索")
            item.target = self
            item.action = #selector(openSpotlightSearchAction)
            return item

        case ToolbarID.trashSelected:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "废纸篓"
            item.toolTip = "将选中项移到废纸篓 (⌘⌫)"
            item.image = NSImage(systemSymbolName: "trash", accessibilityDescription: "移到废纸篓")
            item.target = self
            item.action = #selector(trashSelectedAction)
            return item

        case ToolbarID.equalSplit:
            let item = NSMenuToolbarItem(itemIdentifier: itemIdentifier)
            item.label = L("工作区布局", "Workspace Layout")
            item.menu = makeWorkspaceLayoutMenu()
            item.showsIndicator = true
            layoutToolbarItem = item
            updateLayoutToolbarItem(for: quadGridVC.layout)
            return item

        case ToolbarID.settings:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = L("设置", "Settings")
            item.toolTip = L("偏好设置、玻璃材质、快捷启动、字体与权限 (⌘,)", "Preferences, Glass Material, Quick Launch, Fonts & Permissions (⌘,)")
            item.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "Settings")
            item.target = self
            item.action = #selector(openSettingsAction)
            return item

        default:
            return nil
        }
    }

    // MARK: - Toolbar Actions

    @objc func toggleSidebarAction() {
        rootSplitVC.toggleSidebar(nil)
    }

    @objc private func navHistoryAction(_ sender: NSSegmentedControl) {
        if sender.selectedSegment == 0 {
            quadGridVC.activePane.goBack()
        } else {
            quadGridVC.activePane.goForward()
        }
    }

    @objc func toggleHiddenGlobalAction() {
        let next = !AppSettings.shared.showHiddenFilesGlobal
        AppSettings.shared.showHiddenFilesGlobal = next
        quadGridVC.setAllPanesShowHiddenFiles(next)
        updateGlobalHiddenToolbarIcon()
    }

    @objc func copyPathAction() {
        let pane = quadGridVC.activePane
        let selected = pane.selectedFileItems()
        let urls = selected.isEmpty ? [pane.currentDirectory] : selected.map { $0.url }
        pane.copyPaths(urls, namesOnly: false)
    }

    @objc func newFolderAction() {
        let pane = quadGridVC.activePane
        pane.createNewItem(template: .folder, in: pane.currentDirectory)
    }

    @objc func openTerminalAction() {
        let pane = quadGridVC.activePane
        let selected = pane.selectedFileItems()
        FileActions.openTerminal(for: selected.count == 1 ? selected.first : nil, fallback: pane.currentDirectory)
    }

    @objc func openEditorAction() {
        let pane = quadGridVC.activePane
        let selected = pane.selectedFileItems()
        let urls = selected.isEmpty ? [pane.currentDirectory] : selected.map { $0.url }
        FileOperations.openInEditor(urls: urls)
    }

    @objc private func sortColumnToolbarAction(_ sender: NSMenuItem) {
        guard let col = sender.representedObject as? FileSortColumn else { return }
        let pane = quadGridVC.activePane
        let defaultAsc = (col != .dateModified && col != .size)
        let asc = (pane.sortColumn == col) ? !pane.sortAscending : defaultAsc
        pane.setSort(column: col, ascending: asc)
    }

    @objc private func toggleSortOrderAction() {
        let pane = quadGridVC.activePane
        pane.setSort(column: pane.sortColumn, ascending: !pane.sortAscending)
    }

    func makeWorkspaceLayoutMenu() -> NSMenu {
        let menu = NSMenu(title: L("工作区布局", "Workspace Layout"))
        menu.delegate = self
        for layout in WorkspaceLayout.allCases {
            let item = NSMenuItem(title: layout.title, action: #selector(selectWorkspaceLayout(_:)), keyEquivalent: "")
            item.target = self
            item.tag = layout.rawValue
            item.image = layout.image()
            item.state = layout == quadGridVC.layout ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let equalize = NSMenuItem(title: L("均分当前布局", "Equalize Current Layout"), action: #selector(equalSplitAction), keyEquivalent: "")
        equalize.target = self
        menu.addItem(equalize)
        return menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        for item in menu.items where WorkspaceLayout(rawValue: item.tag) != nil {
            item.state = item.tag == quadGridVC.layout.rawValue ? .on : .off
        }
    }

    @objc private func selectWorkspaceLayout(_ sender: NSMenuItem) {
        guard let layout = WorkspaceLayout(rawValue: sender.tag) else { return }
        quadGridVC.setLayout(layout)
    }

    private func updateLayoutToolbarItem(for layout: WorkspaceLayout) {
        layoutToolbarItem?.image = layout.image()
        layoutToolbarItem?.toolTip = L("当前为\(layout.title)。点击切换工作区布局", "Current layout: \(layout.title). Click to change.")
        if let menu = layoutToolbarItem?.menu { menuNeedsUpdate(menu) }
    }

    @objc func openSpotlightSearchAction() {
        if spotlightPanel.isVisible {
            spotlightPanel.orderOut(nil)
            return
        }
        let paneNames = quadGridVC.layout.paneTitles
        let activeDir = quadGridVC.activePane.currentDirectory

        var scopes: [SearchScopeOption] = [
            SearchScopeOption(title: L("全局", "Global"), subtitle: L("Spotlight 已索引的本地位置", "Local locations indexed by Spotlight"), scopeURL: nil),
            SearchScopeOption(
                title: L("当前分区 (\(activeDir.lastPathComponent))", "Current Workspace (\(activeDir.lastPathComponent))"),
                subtitle: activeDir.path,
                scopeURL: activeDir
            )
        ]

        for (idx, pane) in quadGridVC.visiblePanes.enumerated() {
            let dir = pane.currentDirectory
            scopes.append(SearchScopeOption(
                title: "\(paneNames[idx])：\(dir.lastPathComponent)",
                subtitle: dir.path,
                scopeURL: dir
            ))
        }

        let home = FileManager.default.homeDirectoryForCurrentUser
        scopes.append(SearchScopeOption(
            title: L("用户目录 (\(home.lastPathComponent))", "Home (\(home.lastPathComponent))"),
            subtitle: home.path,
            scopeURL: home
        ))

        spotlightPanel.onNavigateToURL = { [weak self] url, isDir in
            guard let self = self else { return }
            let pane = self.quadGridVC.activePane
            if isDir {
                pane.navigate(to: url)
            } else {
                pane.navigate(to: url.deletingLastPathComponent(), selecting: [url])
            }
            pane.focusTable()
        }

        spotlightPanel.present(relativeTo: window, scopes: scopes, defaultScopeIndex: 0)
    }

    @objc private func trashSelectedAction() {
        let pane = quadGridVC.activePane
        let items = pane.selectedFileItems()
        guard !items.isEmpty else {
            NSSound.beep()
            return
        }
        pane.moveToTrashItems(items)
    }

    @objc func toggleHiddenAction() {
        quadGridVC.activePane.toggleHiddenFiles()
    }

    @objc func equalSplitAction() {
        quadGridVC.resetEqualSplits()
    }

    @objc func refreshAllAction() {
        quadGridVC.refreshAllPanes()
    }



    @objc func openSettingsAction() {
        SettingsWindowController.shared.showSettings()
    }
}

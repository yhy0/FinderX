import AppKit
import Foundation

final class MainWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, NSMenuDelegate {
    var onWindowClosed: ((MainWindowController) -> Void)?
    private let rootSplitVC = NSSplitViewController()
    private let sidebarVC = SidebarViewController()
    private let workspaceInspector = WorkspaceInspector(dockMinimumWidth: 1310)
    let tabHostVC: WorkspaceTabHostViewController
    var quadGridVC: QuadGridViewController { tabHostVC.activeWorkspaceGrid }
    private lazy var spotlightPanel = SpotlightSearchPanel()

    private let navSegmented = NSSegmentedControl()
    private let titleLabel = NSTextField(labelWithString: "Finder X")
    private var layoutToolbarItem: NSMenuToolbarItem?
    private var hiddenToolbarItem: NSToolbarItem?
    private var copyPathToolbarItem: NSToolbarItem?
    private var copyPathResetWorkItem: DispatchWorkItem?
    private var languageToolbarItem: NSToolbarItem?
    private var appearanceToolbarItem: NSToolbarItem?
    private let fileShelfBadgeButton = FileShelfBadgeButton()
    private var fileShelfToolbarItem: NSToolbarItem?

    private enum ToolbarID {
        static let inspector = NSToolbarItem.Identifier("inspector")
        static let toggleSidebar = NSToolbarItem.Identifier("toggleSidebar")
        static let navHistory = NSToolbarItem.Identifier("navHistory")
        static let activeTitle = NSToolbarItem.Identifier("activeTitle")
        static let fileShelf = NSToolbarItem.Identifier("fileShelf")
        static let toggleHiddenGlobal = NSToolbarItem.Identifier("toggleHiddenGlobal")
        static let copyPath = NSToolbarItem.Identifier("copyPath")
        static let openTerminal = NSToolbarItem.Identifier("openTerminal")
        static let openEditor = NSToolbarItem.Identifier("openEditor")
        static let newFolder = NSToolbarItem.Identifier("newFolder")
        static let sortMenu = NSToolbarItem.Identifier("sortMenu")
        static let spotlightSearch = NSToolbarItem.Identifier("spotlightSearch")
        static let trashSelected = NSToolbarItem.Identifier("trashSelected")
        static let equalSplit = NSToolbarItem.Identifier("equalSplit")
        static let languageToggle = NSToolbarItem.Identifier("languageToggle")
        static let appearance = NSToolbarItem.Identifier("appearance")
        static let settings = NSToolbarItem.Identifier("settings")
    }

    private static let frameAutosaveName = "FinderXMainWindow"

    init() {
        let tabHost = WorkspaceTabHostViewController()
        self.tabHostVC = tabHost
        let initialRect = FileWindowSizing.initialFrame(
            in: FileWindowSizing.launchScreenFrame, layout: .workspace(tabHost.activeWorkspaceGrid.layout), rowHeight: AppSettings.shared.listRowHeight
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
        syncToolbarTitleForActiveTab()
        FileWindowSizing.applyInitialFrame(initialRect, to: window, autosaveName: Self.frameAutosaveName)
        NotificationCenter.default.addObserver(
            self, selector: #selector(updatePreferenceToolbarItems), name: .appSettingsDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(updatePreferenceToolbarItems), name: .appEffectiveAppearanceDidChange, object: nil
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func setupSplitView() {
        rootSplitVC.addSplitViewItem(WindowChromeHelper.makeSidebarSplitItem(sidebarVC: sidebarVC))
        rootSplitVC.addSplitViewItem(WindowChromeHelper.makeContentSplitItem(viewController: tabHostVC, minimumThickness: 620))
        workspaceInspector.attach(to: rootSplitVC)
        WindowChromeHelper.wireSidebar(
            sidebarVC,
            onShowSpace: { [weak self] url in self?.tabHostVC.showSpaceTab(for: url) },
            prepareForNavigation: { [weak self] in self?.tabHostVC.switchToWorkspace() },
            targetPane: { [weak self] in self?.quadGridVC.activePane },
            allVisiblePanes: { [weak self] in self.map { Array($0.quadGridVC.visiblePanes) } ?? [] }
        )

        tabHostVC.onTabChanged = { [weak self] in
            guard let self else { return }
            self.syncToolbarTitleForActiveTab()
            self.refreshInspectorForActiveTab()
            self.updateLayoutToolbarItem(for: self.quadGridVC.layout)
        }

        tabHostVC.onSpaceDirectoryChanged = { [weak self] _ in
            guard let self, self.tabHostVC.isSpaceTabActive else { return }
            self.syncToolbarTitleForActiveTab()
        }

        tabHostVC.onSpaceSelectionChanged = { [weak self] in
            guard let self, self.tabHostVC.isSpaceTabActive else { return }
            self.refreshInspectorForActiveTab()
        }

        tabHostVC.onFolderPaneChanged = { [weak self] pane in
            self?.syncToolbarWithActivePane(pane)
            self?.refreshInspectorForActiveTab()
        }

        tabHostVC.onWorkspaceActivePaneChanged = { [weak self] pane in
            self?.syncToolbarWithActivePane(pane)
            self?.refreshInspectorForActiveTab()
        }

        tabHostVC.onWorkspaceLayoutChanged = { [weak self] layout in
            self?.updateLayoutToolbarItem(for: layout)
        }

        tabHostVC.onWorkspaceInspectionChanged = { [weak self] _ in
            self?.refreshInspectorForActiveTab()
        }

        window?.contentViewController = rootSplitVC
        refreshInspectorForActiveTab()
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

    private func refreshInspectorForActiveTab() {
        if tabHostVC.isSpaceTabActive, let spaceTab = tabHostVC.spaceTabVC {
            workspaceInspector.update(for: spaceTab)
        } else {
            workspaceInspector.update(for: tabHostVC.activeFilePane)
        }
    }

    private func setFullScreenBackdrop(_ fullScreen: Bool) {
        window?.backgroundColor = fullScreen ? .windowBackgroundColor : .clear
        window?.isOpaque = fullScreen
        tabHostVC.setFullScreenBackdrop(fullScreen)
        workspaceInspector.setFullScreen(fullScreen)
    }

    private func syncToolbarTitleForActiveTab() {
        if tabHostVC.isSpaceTabActive, let spaceTab = tabHostVC.spaceTabVC {
            let dir = spaceTab.currentDirectory
            titleLabel.stringValue = tabHostVC.activeTabDisplayTitle
            titleLabel.toolTip = dir.path
            navSegmented.setEnabled(false, forSegment: 0)
            navSegmented.setEnabled(false, forSegment: 1)
        } else if tabHostVC.isDiffTabActive {
            titleLabel.stringValue = tabHostVC.activeTabDisplayTitle
            titleLabel.toolTip = L("目录对比与增量同步", "Folder Diff & Incremental Sync")
            navSegmented.setEnabled(false, forSegment: 0)
            navSegmented.setEnabled(false, forSegment: 1)
        } else {
            syncToolbarWithActivePane(tabHostVC.activeFilePane)
        }
    }

    private func syncToolbarWithActivePane(_ pane: FilePaneViewController) {
        guard !tabHostVC.isSpaceTabActive, !tabHostVC.isDiffTabActive else { return }
        if tabHostVC.activeFolderTabPane != nil, pane !== tabHostVC.activeFolderTabPane { return }
        titleLabel.stringValue = pane.paneMode.displayTitle
        titleLabel.toolTip = pane.currentDirectory.path
        navSegmented.setEnabled(pane.canGoBack, forSegment: 0)
        navSegmented.setEnabled(pane.canGoForward, forSegment: 1)
    }

    func windowDidResize(_ notification: Notification) {
        workspaceInspector.windowResized()
    }

    func windowWillClose(_ notification: Notification) {
        tabHostVC.persistSession()
        tabHostVC.stopBackgroundTasks()
        onWindowClosed?(self)
    }

    private func setupToolbar() {
        let toolbar = NSToolbar(identifier: "FinderXToolbarV7")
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

    private func updateLanguageToolbarItem() {
        let lang = AppSettings.shared.language
        languageToolbarItem?.label = L("语言", "Language")
        languageToolbarItem?.toolTip = lang == .zhHans
            ? "切换界面语言：当前中文（点击切换为 English）"
            : "Switch Language: English (Click for 中文)"
    }

    @objc private func updatePreferenceToolbarItems() {
        updateLanguageToolbarItem()
        updateAppearanceToolbarItem()
        updateGlobalHiddenToolbarIcon()
        fileShelfToolbarItem?.label = L("文件暂存架", "File Shelf")
        fileShelfBadgeButton.refreshState()
    }

    private func updateAppearanceToolbarItem() {
        guard let item = appearanceToolbarItem else { return }
        let appearance = AppSettings.shared.appearance
        let isSystemDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        item.label = L("外观", "Appearance")
        item.image = NSImage(systemSymbolName: appearance.symbol, accessibilityDescription: item.label)
        switch appearance {
        case .system:
            let effectiveText = isSystemDark ? L("深色", "Dark") : L("浅色", "Light")
            item.toolTip = L("外观：跟随系统（当前\(effectiveText)）· 点击切换为浅色", "Appearance: Follow System (\(effectiveText)) · Click for Light")
        case .light:
            item.toolTip = L("外观：浅色模式 · 点击切换为深色", "Appearance: Light · Click for Dark")
        case .dark:
            item.toolTip = L("外观：深色模式 · 点击切换为跟随系统", "Appearance: Dark · Click to Follow System")
        }
    }

    // MARK: - NSToolbarDelegate

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar) + [.flexibleSpace]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [
            ToolbarID.toggleSidebar,
            .sidebarTrackingSeparator,
            ToolbarID.navHistory,
            ToolbarID.activeTitle,
            .flexibleSpace,
            ToolbarID.fileShelf,
            .space,
            ToolbarID.newFolder,
            ToolbarID.copyPath,
            ToolbarID.trashSelected,
            .space,
            ToolbarID.openTerminal,
            ToolbarID.openEditor,
            .space,
            ToolbarID.toggleHiddenGlobal,
            ToolbarID.sortMenu,
            ToolbarID.equalSplit,
            .space,
            ToolbarID.languageToggle,
            ToolbarID.appearance,
            ToolbarID.settings,
            .space,
            ToolbarID.spotlightSearch,
            ToolbarID.inspector
        ]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let item = makeToolbarItem(itemIdentifier) else { return nil }
        if #available(macOS 26, *) {
            item.isBordered = itemIdentifier != ToolbarID.activeTitle
        }
        if itemIdentifier == ToolbarID.navHistory || itemIdentifier == ToolbarID.spotlightSearch || itemIdentifier == ToolbarID.fileShelf {
            item.visibilityPriority = .high
        }
        return item
    }

    private func makeToolbarItem(_ itemIdentifier: NSToolbarItem.Identifier) -> NSToolbarItem? {
        switch itemIdentifier {
        case ToolbarID.toggleSidebar:
            return WindowChromeHelper.makeButtonToolbarItem(
                id: itemIdentifier, label: L("侧边栏", "Sidebar"), toolTip: L("显示/隐藏侧边栏", "Show/Hide Sidebar"),
                symbol: "sidebar.left", target: self, action: #selector(toggleSidebarAction), isNavigational: true
            )

        case ToolbarID.navHistory:
            return WindowChromeHelper.makeNavHistoryItem(
                id: itemIdentifier, control: navSegmented, target: self, action: #selector(navHistoryAction(_:))
            )

        case ToolbarID.activeTitle:
            return WindowChromeHelper.makeTitleToolbarItem(id: itemIdentifier, label: titleLabel, maxWidth: 190)

        case ToolbarID.fileShelf:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = L("文件暂存架", "File Shelf")
            item.paletteLabel = item.label
            fileShelfBadgeButton.onToggle = { FileShelfController.shared.toggle() }
            fileShelfBadgeButton.refreshState()
            item.view = fileShelfBadgeButton
            fileShelfToolbarItem = item
            return item

        case ToolbarID.toggleHiddenGlobal:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = L("隐藏文件", "Hidden Files")
            item.target = self
            item.action = #selector(toggleHiddenGlobalAction)
            self.hiddenToolbarItem = item
            updateGlobalHiddenToolbarIcon()
            return item

        case ToolbarID.copyPath:
            let item = WindowChromeHelper.makeButtonToolbarItem(
                id: itemIdentifier, label: L("复制路径", "Copy Path"),
                toolTip: L("复制选中项或当前目录路径 (⌥⌘C)", "Copy Selected or Current Path (⌥⌘C)"),
                symbol: "link", target: self, action: #selector(copyPathAction)
            )
            copyPathToolbarItem = item
            return item

        case ToolbarID.openTerminal:
            return WindowChromeHelper.makeButtonToolbarItem(
                id: itemIdentifier, label: L("终端", "Terminal"),
                toolTip: L("在终端中打开当前分区目录 (⌃⌘T)", "Open in Terminal (⌃⌘T)"),
                symbol: "terminal", target: self, action: #selector(openTerminalAction)
            )

        case ToolbarID.openEditor:
            return WindowChromeHelper.makeButtonToolbarItem(
                id: itemIdentifier, label: L("在编辑器打开", "Open in Editor"),
                toolTip: L("在编辑器中打开选中项或当前目录 (⌥⌘E)", "Open in Editor (⌥⌘E)"),
                symbol: "square.and.pencil", target: self, action: #selector(openEditorAction)
            )

        case ToolbarID.newFolder:
            return WindowChromeHelper.makeButtonToolbarItem(
                id: itemIdentifier, label: L("新建", "New Folder"),
                toolTip: L("在当前分区新建文件夹 (⇧⌘N)", "New Folder (⇧⌘N)"),
                symbol: "folder.badge.plus", target: self, action: #selector(newFolderAction)
            )

        case ToolbarID.sortMenu:
            return WindowChromeHelper.makeSortMenuItem(
                id: itemIdentifier, target: self,
                sortColumnAction: #selector(sortColumnToolbarAction(_:)),
                toggleOrderAction: #selector(toggleSortOrderAction)
            )

        case ToolbarID.inspector:
            return WindowChromeHelper.makeInspectorItem(id: itemIdentifier, inspector: workspaceInspector)

        case ToolbarID.spotlightSearch:
            return WindowChromeHelper.makeButtonToolbarItem(
                id: itemIdentifier, label: L("聚焦搜索", "Spotlight Search"),
                toolTip: L("聚焦搜索（全局或按分区搜索文件名/内容，⇧⌘F）", "Spotlight Search (⇧⌘F)"),
                symbol: "magnifyingglass", target: self, action: #selector(openSpotlightSearchAction)
            )

        case ToolbarID.trashSelected:
            return WindowChromeHelper.makeButtonToolbarItem(
                id: itemIdentifier, label: L("废纸篓", "Trash"),
                toolTip: L("将选中项移到废纸篓 (⌘⌫)", "Move Selected to Trash (⌘⌫)"),
                symbol: "trash", target: self, action: #selector(trashSelectedAction)
            )

        case ToolbarID.equalSplit:
            let item = NSMenuToolbarItem(itemIdentifier: itemIdentifier)
            item.label = L("工作区布局", "Workspace Layout")
            item.menu = makeWorkspaceLayoutMenu()
            item.showsIndicator = true
            layoutToolbarItem = item
            updateLayoutToolbarItem(for: quadGridVC.layout)
            return item

        case ToolbarID.languageToggle:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.image = NSImage(systemSymbolName: "character.bubble", accessibilityDescription: L("语言切换", "Switch Language"))
            item.target = self
            item.action = #selector(toggleLanguageAction)
            self.languageToolbarItem = item
            updateLanguageToolbarItem()
            return item

        case ToolbarID.appearance:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.target = self
            item.action = #selector(toggleAppearanceAction)
            appearanceToolbarItem = item
            updateAppearanceToolbarItem()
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
            tabHostVC.activeFilePane.goBack()
        } else {
            tabHostVC.activeFilePane.goForward()
        }
    }

    @objc func toggleHiddenGlobalAction() {
        let next = !AppSettings.shared.showHiddenFilesGlobal
        AppSettings.shared.showHiddenFilesGlobal = next
        quadGridVC.setAllPanesShowHiddenFiles(next)
        tabHostVC.activeFolderTabPane?.setShowHiddenFiles(next)
        updateGlobalHiddenToolbarIcon()
    }

    @objc func copyPathAction() {
        let pane = tabHostVC.activeFilePane
        let selected = pane.selectedFileItems()
        let urls = selected.isEmpty ? [pane.currentDirectory] : selected.map { $0.url }
        pane.copyPaths(urls, namesOnly: false)
        flashCopyPathFeedback()
    }

    private func flashCopyPathFeedback() {
        guard let item = copyPathToolbarItem else { return }
        copyPathResetWorkItem?.cancel()
        item.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: L("已复制路径", "Path Copied"))
        let reset = DispatchWorkItem { [weak self] in
            self?.copyPathToolbarItem?.image = NSImage(systemSymbolName: "link", accessibilityDescription: L("复制路径", "Copy Path"))
        }
        copyPathResetWorkItem = reset
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: reset)
    }

    @objc func newFolderAction() {
        let pane = tabHostVC.activeFilePane
        pane.createNewItem(template: .folder, in: pane.currentDirectory)
    }

    @objc func openTerminalAction() {
        let pane = tabHostVC.activeFilePane
        let selected = pane.selectedFileItems()
        FileActions.openTerminal(for: selected.count == 1 ? selected.first : nil, fallback: pane.currentDirectory)
    }

    @objc func openEditorAction() {
        let pane = tabHostVC.activeFilePane
        let selected = pane.selectedFileItems()
        let urls = selected.isEmpty ? [pane.currentDirectory] : selected.map { $0.url }
        FileOperations.openInEditor(urls: urls)
    }

    @objc private func sortColumnToolbarAction(_ sender: NSMenuItem) {
        guard let col = sender.representedObject as? FileSortColumn else { return }
        let pane = tabHostVC.activeFilePane
        let defaultAsc = (col != .dateModified && col != .size)
        let asc = (pane.sortColumn == col) ? !pane.sortAscending : defaultAsc
        pane.setSort(column: col, ascending: asc)
    }

    @objc private func toggleSortOrderAction() {
        let pane = tabHostVC.activeFilePane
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
        menu.addItem(.separator())
        let diffItem = NSMenuItem(title: L("对比当前分区目录…", "Compare Workspace Folders…"), action: #selector(openFolderDiffAction), keyEquivalent: "")
        diffItem.target = self
        diffItem.image = NSImage(systemSymbolName: "arrow.left.arrow.right.square", accessibilityDescription: nil)
        menu.addItem(diffItem)
        return menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        for item in menu.items where WorkspaceLayout(rawValue: item.tag) != nil {
            item.state = item.tag == quadGridVC.layout.rawValue ? .on : .off
        }
    }

    @objc private func toggleAppearanceAction() {
        AppearanceTransitionAnimator.setNextOrigin(NSEvent.mouseLocation)
        switch AppSettings.shared.appearance {
        case .system:
            AppSettings.shared.appearance = .light
        case .light:
            AppSettings.shared.appearance = .dark
        case .dark:
            AppSettings.shared.appearance = .system
        }
    }

    @objc func toggleLanguageAction() {
        AppSettings.shared.language = AppSettings.shared.language == .zhHans ? .en : .zhHans
    }

    @objc func toggleInspectorAction() {
        workspaceInspector.toggle()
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
        let activeDir = tabHostVC.activeFilePane.currentDirectory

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
            let pane = self.tabHostVC.activeFilePane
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
        let pane = tabHostVC.activeFilePane
        let items = pane.selectedFileItems()
        guard !items.isEmpty else {
            NSSound.beep()
            return
        }
        pane.moveToTrashItems(items)
    }

    @objc func toggleHiddenAction() {
        tabHostVC.activeFilePane.toggleHiddenFiles()
    }

    @objc func equalSplitAction() {
        quadGridVC.resetEqualSplits()
    }

    @objc func openFolderDiffAction() {
        tabHostVC.openDiffTabFromWorkspacePanes()
    }

    @objc func refreshAllAction() {
        quadGridVC.refreshAllPanes()
    }



    @objc func openSettingsAction() {
        SettingsWindowController.shared.showSettings()
    }
}

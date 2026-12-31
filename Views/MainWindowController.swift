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
    private var layoutToolbarItem: NSToolbarItem?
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

    init(tabHost: WorkspaceTabHostViewController? = nil) {
        let tabHost = tabHost ?? WorkspaceTabHostViewController()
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
        WindowChromeHelper.configureFullSizeGlassTitlebar(window)
        window.keepActiveGlassAppearance()
        super.init(window: window)
        window.delegate = self
        setupSplitView()
        setupToolbar()
        syncToolbarTitleForActiveTab()
        FileWindowSizing.applyInitialFrame(initialRect, to: window, autosaveName: Self.frameAutosaveName)
        NotificationCenter.default.addObserver(
            self, selector: #selector(toolbarSettingsDidChange(_:)), name: .appSettingsDidChange, object: nil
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

        tabHostVC.onFocusModeChanged = { [weak self] focused in
            guard let self else { return }
            self.sidebarVC.setFocusReceded(focused)
            self.tabHostVC.setChromeReceded(focused)
        }

        window?.contentViewController = rootSplitVC
        tabHostVC.syncMaintenanceNavigationFocus()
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

    func windowDidMiniaturize(_ notification: Notification) {
        tabHostVC.setWindowPresentationActive(false)
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        tabHostVC.setWindowPresentationActive(window?.occlusionState.contains(.visible) == true)
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let window else { return }
        tabHostVC.setWindowPresentationActive(!window.isMiniaturized && window.occlusionState.contains(.visible))
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        tabHostVC.prepareForWindowClose()
    }

    func windowWillClose(_ notification: Notification) {
        tabHostVC.persistSession()
        tabHostVC.stopBackgroundTasks()
        onWindowClosed?(self)
    }

    private func setupToolbar() {
        let toolbar = NSToolbar(identifier: "FinderXToolbarV10")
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

    @objc private func toolbarSettingsDidChange(_ note: Notification) {
        guard note.affectsSettings(.appearance, .language, .showHiddenFilesGlobal, .fileShelfTTLSeconds) else { return }
        updatePreferenceToolbarItems()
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
        let isSystemDark = NSApp.isDarkAppearance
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
            .toggleSidebar,
            .sidebarTrackingSeparator,
            ToolbarID.navHistory,
            ToolbarID.activeTitle,
            .flexibleSpace,
            ToolbarID.fileShelf,
            .space,
            ToolbarID.newFolder,
            ToolbarID.copyPath,
            ToolbarID.trashSelected,
            ToolbarID.openTerminal,
            ToolbarID.openEditor,
            .space,
            ToolbarID.toggleHiddenGlobal,
            ToolbarID.sortMenu,
            .space,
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
            return WindowChromeHelper.makeSharedButtonItem(.toggleSidebar, id: itemIdentifier, target: self, action: #selector(toggleSidebarAction))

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
            let item = WindowChromeHelper.makeSharedButtonItem(.copyPath, id: itemIdentifier, target: self, action: #selector(copyPathAction))
            copyPathToolbarItem = item
            return item

        case ToolbarID.openTerminal:
            return WindowChromeHelper.makeSharedButtonItem(.openTerminal, id: itemIdentifier, target: self, action: #selector(openTerminalAction))

        case ToolbarID.openEditor:
            return WindowChromeHelper.makeSharedButtonItem(.openEditor, id: itemIdentifier, target: self, action: #selector(openEditorAction))

        case ToolbarID.newFolder:
            return WindowChromeHelper.makeSharedButtonItem(.newFolder, id: itemIdentifier, target: self, action: #selector(newFolderAction))

        case ToolbarID.sortMenu:
            return WindowChromeHelper.makeSortMenuItem(
                id: itemIdentifier, target: self,
                action: #selector(showSortMorphMenuAction(_:))
            )

        case ToolbarID.inspector:
            return WindowChromeHelper.makeInspectorItem(id: itemIdentifier, inspector: workspaceInspector)

        case ToolbarID.spotlightSearch:
            return WindowChromeHelper.makeSharedButtonItem(.spotlightSearch, id: itemIdentifier, target: self, action: #selector(openSpotlightSearchAction))

        case ToolbarID.trashSelected:
            return WindowChromeHelper.makeSharedButtonItem(.trashSelected, id: itemIdentifier, target: self, action: #selector(trashSelectedAction))

        case ToolbarID.equalSplit:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = L("工作区布局", "Workspace Layout")
            item.target = self
            item.action = #selector(showWorkspaceLayoutMorphMenuAction(_:))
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

    @objc private func showSortMorphMenuAction(_ sender: Any?) {
        WindowChromeHelper.presentSortMorphMenu(from: sender, in: window, activePane: tabHostVC.activeFilePane)
    }

    @objc private func showWorkspaceLayoutMorphMenuAction(_ sender: Any?) {
        let current = quadGridVC.layout
        var items: [GlassMorphMenuItem] = [
            .sectionHeader(L("工作区布局", "Workspace Layout"))
        ]
        for layout in WorkspaceLayout.allCases {
            let symbol: String?
            let title: String
            var trailingHint: String? = nil
            switch layout {
            case .one:
                symbol = "rectangle"
                title = L("一分区", "One Pane")
            case .two:
                symbol = "rectangle.split.2x1"
                title = L("二分区", "Two Panes")
                trailingHint = L("左右", "Side by Side")
            case .twoVertical:
                symbol = "rectangle.split.1x2"
                title = L("二分区", "Two Panes")
                trailingHint = L("上下", "Top & Bottom")
            case .three:
                symbol = nil
                title = L("三分区", "Three Panes")
            case .four:
                symbol = "square.grid.2x2"
                title = L("四分区", "Four Panes")
            }
            let image = layout == .three ? layout.image() : nil
            image?.isTemplate = true
            var item = GlassMorphMenuItem.action(
                title: title,
                symbol: symbol,
                image: image,
                isSelected: layout == current,
                trailingHint: trailingHint
            ) { [weak self] in
                self?.quadGridVC.setLayout(layout)
            }
            // Keep both orientation hints in the same column, before the checkmark.
            item.reservesCheckmarkSpace = trailingHint != nil
            items.append(item)
        }
        items.append(.separator())
        items.append(.action(
            title: L("均分当前布局", "Equalize Current Layout"),
            symbol: "equal.square"
        ) { [weak self] in
            self?.quadGridVC.resetEqualSplits(animated: true)
            FinderHaptics.alignment()
        })
        items.append(.action(
            title: L("对比当前分区目录…", "Compare Workspace Folders…"),
            symbol: "arrow.left.arrow.right.square"
        ) { [weak self] in
            self?.openFolderDiffAction()
        })

        let anchor = WindowChromeHelper.toolbarAnchorScreenRect(from: sender, in: window)
        let width: CGFloat = AppSettings.shared.language == .en ? 248 : 220
        GlassMorphMenu.present(items: items, anchorScreenRect: anchor, preferredWidth: width, alignment: .trailing)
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

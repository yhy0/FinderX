import AppKit
import Foundation

final class MainWindowController: NSWindowController, NSToolbarDelegate {
    private let rootSplitVC = NSSplitViewController()
    private let sidebarVC = SidebarViewController()
    let quadGridVC = QuadGridViewController()
    private lazy var spotlightPanel = SpotlightSearchPanel()

    private let navSegmented = NSSegmentedControl()
    private let titleLabel = NSTextField(labelWithString: "Finder X")
    private var hiddenToolbarItem: NSToolbarItem?
    private var languageToolbarItem: NSToolbarItem?

    private enum ToolbarID {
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
        static let languageToggle = NSToolbarItem.Identifier("languageToggle")
        static let settings = NSToolbarItem.Identifier("settings")
    }

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1360, height: 860),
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
        window.center()
        window.setFrameAutosaveName("FinderXMainWindow")

        super.init(window: window)
        setupSplitView()
        setupToolbar()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupSplitView() {
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebarVC)
        sidebarItem.minimumThickness = 175
        sidebarItem.maximumThickness = 260
        sidebarItem.canCollapse = true

        let gridItem = NSSplitViewItem(viewController: quadGridVC)
        gridItem.minimumThickness = 620
        gridItem.titlebarSeparatorStyle = .line

        rootSplitVC.addSplitViewItem(sidebarItem)
        rootSplitVC.addSplitViewItem(gridItem)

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
            AppDelegate.temporarilyAllowNativeFinder()
            let script = NSAppleScript(source: "tell application \"Finder\" to open trash\ntell application \"Finder\" to activate")
            var err: NSDictionary?
            script?.executeAndReturnError(&err)
            if err != nil {
                let trashURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
                let finderURL = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
                NSWorkspace.shared.open([trashURL], withApplicationAt: finderURL, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
            }
        }

        quadGridVC.onActivePaneChanged = { [weak self] pane in
            self?.syncToolbarWithActivePane(pane)
        }

        window?.contentViewController = rootSplitVC
    }

    private func syncToolbarWithActivePane(_ pane: FilePaneViewController) {
        titleLabel.stringValue = pane.paneMode.displayTitle
        titleLabel.toolTip = pane.currentDirectory.path
        navSegmented.setEnabled(pane.canGoBack, forSegment: 0)
        navSegmented.setEnabled(pane.canGoForward, forSegment: 1)
    }

    private func setupToolbar() {
        let toolbar = NSToolbar(identifier: "FinderXToolbarV3")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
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
        languageToolbarItem?.toolTip = lang == .zhHans
            ? "切换界面语言：当前中文（点击切换为 English）"
            : "Switch Language: English (Click for 中文)"
    }

    // MARK: - NSToolbarDelegate

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [
            ToolbarID.toggleSidebar,
            .sidebarTrackingSeparator,
            ToolbarID.navHistory,
            ToolbarID.activeTitle,
            .flexibleSpace,
            ToolbarID.toggleHiddenGlobal,
            ToolbarID.copyPath,
            ToolbarID.openTerminal,
            ToolbarID.openEditor,
            ToolbarID.newFolder,
            ToolbarID.sortMenu,
            ToolbarID.spotlightSearch,
            ToolbarID.trashSelected,
            ToolbarID.equalSplit,
            ToolbarID.languageToggle,
            ToolbarID.settings
        ]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [
            ToolbarID.toggleSidebar,
            .sidebarTrackingSeparator,
            ToolbarID.navHistory,
            ToolbarID.activeTitle,
            .flexibleSpace,
            ToolbarID.toggleHiddenGlobal,
            ToolbarID.copyPath,
            ToolbarID.openTerminal,
            ToolbarID.openEditor,
            ToolbarID.newFolder,
            ToolbarID.sortMenu,
            ToolbarID.spotlightSearch,
            ToolbarID.trashSelected,
            ToolbarID.equalSplit,
            ToolbarID.languageToggle,
            ToolbarID.settings
        ]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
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
            navSegmented.segmentStyle = .separated
            navSegmented.setImage(NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "后退"), forSegment: 0)
            navSegmented.setImage(NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "前进"), forSegment: 1)
            navSegmented.setWidth(28, forSegment: 0)
            navSegmented.setWidth(28, forSegment: 1)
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
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "均分四区"
            item.toolTip = "重置四分区为均等大小 (⌘0)"
            item.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "均分四区")
            item.target = self
            item.action = #selector(equalSplitAction)
            return item

        case ToolbarID.languageToggle:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = L("语言", "Language")
            item.image = NSImage(systemSymbolName: "globe", accessibilityDescription: "Language")
            item.target = self
            item.action = #selector(toggleLanguageAction)
            self.languageToolbarItem = item
            updateLanguageToolbarItem()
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
        let targetDir: URL
        if selected.count == 1 && selected[0].isNavigableFolder {
            targetDir = selected[0].url
        } else {
            targetDir = pane.currentDirectory
        }
        FileOperations.openInTerminal(directory: targetDir)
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
        let asc = (pane.sortColumn == col) ? !pane.sortAscending : true
        pane.setSort(column: col, ascending: asc)
    }

    @objc private func toggleSortOrderAction() {
        let pane = quadGridVC.activePane
        pane.setSort(column: pane.sortColumn, ascending: !pane.sortAscending)
    }

    @objc func openSpotlightSearchAction() {
        let paneNames = ["左上分区", "右上分区", "左下分区", "右下分区"]
        let activeDir = quadGridVC.activePane.currentDirectory

        var scopes: [SearchScopeOption] = [
            SearchScopeOption(title: "全局", subtitle: "所有允许访问的本地文件夹", scopeURL: nil),
            SearchScopeOption(title: "当前分区 (\(activeDir.lastPathComponent))", subtitle: activeDir.path, scopeURL: activeDir)
        ]

        for (idx, pane) in quadGridVC.panes.enumerated() {
            let dir = pane.currentDirectory
            scopes.append(SearchScopeOption(
                title: "\(paneNames[idx])：\(dir.lastPathComponent)",
                subtitle: dir.path,
                scopeURL: dir
            ))
        }

        let home = FileManager.default.homeDirectoryForCurrentUser
        scopes.append(SearchScopeOption(title: "用户目录 (\(home.lastPathComponent))", subtitle: home.path, scopeURL: home))

        spotlightPanel.onNavigateToURL = { [weak self] url, isDir in
            guard let self = self else { return }
            let pane = self.quadGridVC.activePane
            if isDir {
                pane.navigate(to: url)
            } else {
                pane.navigate(to: url.deletingLastPathComponent())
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

    @objc func toggleLanguageAction() {
        AppSettings.shared.language = (AppSettings.shared.language == .zhHans) ? .en : .zhHans
        updateLanguageToolbarItem()
        updateGlobalHiddenToolbarIcon()
        syncToolbarWithActivePane(quadGridVC.activePane)
    }

    @objc func openSettingsAction() {
        SettingsWindowController.shared.showSettings()
    }
}

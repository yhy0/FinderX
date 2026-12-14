import AppKit
import Foundation

private final class SinglePaneContentViewController: NSViewController {
    private let backdrop = GlassSurfaceView()
    let pane: FilePaneViewController

    init(directory: URL, selecting selection: [URL]) {
        self.pane = FilePaneViewController(paneIndex: 0, initialURL: directory, initialSelection: selection)
        self.pane.showsFocusBorder = false
        self.pane.isActivePane = true
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        self.view = backdrop
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        addChild(pane)
        pane.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(pane.view)
        NSLayoutConstraint.activate([
            pane.view.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            pane.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            pane.view.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            pane.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsDidChange), name: .appSettingsDidChange, object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func settingsDidChange() {
        backdrop.applyCurrentSettings()
    }

    func setFullScreenBackdrop(_ fullScreen: Bool) {
        backdrop.setFullScreen(fullScreen)
    }
}

/// Dedicated single-pane window used when external apps open or reveal a path/file in Finder X,
/// keeping the user's multi-pane workspace intact.
final class SinglePaneWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate {
    private let rootSplitVC = NSSplitViewController()
    private let sidebarVC = SidebarViewController()
    private let workspaceInspector = WorkspaceInspector(dockMinimumWidth: 920)
    private let contentVC: SinglePaneContentViewController
    private lazy var spotlightPanel = SpotlightSearchPanel()

    private let navSegmented = NSSegmentedControl()
    private let titleLabel = NSTextField(labelWithString: "Finder X")
    private var hiddenToolbarItem: NSToolbarItem?

    var pane: FilePaneViewController { contentVC.pane }
    var onClose: ((SinglePaneWindowController) -> Void)?
    var onOpenMainWorkspace: (() -> Void)?
    var onOpenSpaceTab: ((URL) -> Void)?
    var onUninstallApp: ((URL) -> Void)?

    private enum ToolbarID {
        static let inspector = NSToolbarItem.Identifier("singleInspector")
        static let toggleSidebar = NSToolbarItem.Identifier("singleToggleSidebar")
        static let navHistory = NSToolbarItem.Identifier("singleNavHistory")
        static let activeTitle = NSToolbarItem.Identifier("singleActiveTitle")
        static let newFolder = NSToolbarItem.Identifier("singleNewFolder")
        static let copyPath = NSToolbarItem.Identifier("singleCopyPath")
        static let trashSelected = NSToolbarItem.Identifier("singleTrashSelected")
        static let openTerminal = NSToolbarItem.Identifier("singleOpenTerminal")
        static let openEditor = NSToolbarItem.Identifier("singleOpenEditor")
        static let toggleHidden = NSToolbarItem.Identifier("singleToggleHidden")
        static let sortMenu = NSToolbarItem.Identifier("singleSortMenu")
        static let openMainWorkspace = NSToolbarItem.Identifier("singleOpenMainWorkspace")
        static let spotlightSearch = NSToolbarItem.Identifier("singleSpotlightSearch")
    }

    init(directory: URL, selecting selection: [URL] = [], cascadeIndex: Int = 0) {
        let stdDir = directory.standardizedFileURL
        self.contentVC = SinglePaneContentViewController(directory: stdDir, selecting: selection)

        let initialRect = FileWindowSizing.initialFrame(
            in: FileWindowSizing.launchScreenFrame, layout: .singlePane,
            rowHeight: AppSettings.shared.listRowHeight, cascadeIndex: cascadeIndex
        )
        let window = NSWindow(
            contentRect: initialRect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = stdDir.lastPathComponent
        window.titleVisibility = .hidden
        window.isOpaque = false
        window.backgroundColor = .clear
        window.minSize = NSSize(width: 640, height: 420)
        window.toolbarStyle = .unified

        super.init(window: window)
        window.delegate = self
        setupSplitView()
        setupToolbar()
        syncToolbarWithPane()
        FileWindowSizing.applyInitialFrame(initialRect, to: window)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func reveal(directory: URL, selecting selection: [URL]) {
        pane.navigate(to: directory, selecting: selection)
        syncToolbarWithPane()
        window?.makeKeyAndOrderFront(nil)
        pane.focusTable()
    }

    private func setupSplitView() {
        rootSplitVC.addSplitViewItem(WindowChromeHelper.makeSidebarSplitItem(sidebarVC: sidebarVC))
        rootSplitVC.addSplitViewItem(WindowChromeHelper.makeContentSplitItem(viewController: contentVC, minimumThickness: 440))
        workspaceInspector.attach(to: rootSplitVC)
        WindowChromeHelper.wireSidebar(
            sidebarVC,
            onShowSpace: { [weak self] url in
                if let onOpenSpaceTab = self?.onOpenSpaceTab {
                    onOpenSpaceTab(url)
                } else {
                    self?.pane.openSpaceDirectory(url)
                }
            },
            targetPane: { [weak self] in self?.pane },
            allVisiblePanes: { [weak self] in self.map { [$0.pane] } ?? [] }
        )

        pane.onOpenSpaceTab = { [weak self] url in
            self?.onOpenSpaceTab?(url)
        }
        pane.onUninstallApp = { [weak self] url in
            self?.onUninstallApp?(url)
        }

        pane.onDirectoryChanged = { [weak self] _, _ in
            self?.syncToolbarWithPane()
            if let self { self.workspaceInspector.update(for: self.pane) }
        }

        window?.contentViewController = rootSplitVC
        pane.onInspectionChanged = { [weak self] pane in
            self?.workspaceInspector.update(for: pane)
        }
        workspaceInspector.update(for: pane)
    }

    func windowDidResize(_ notification: Notification) {
        workspaceInspector.windowResized()
    }

    @objc func toggleInspectorAction() {
        workspaceInspector.toggle()
    }

    private func setupToolbar() {
        let toolbar = NSToolbar(identifier: "FinderXSinglePaneToolbarV1")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window?.toolbar = toolbar
    }

    private func syncToolbarWithPane() {
        let title = pane.paneMode.displayTitle
        window?.title = title
        titleLabel.stringValue = title
        titleLabel.toolTip = pane.currentDirectory.path
        navSegmented.setEnabled(pane.canGoBack, forSegment: 0)
        navSegmented.setEnabled(pane.canGoForward, forSegment: 1)
        updateHiddenToolbarIcon()
    }

    private func updateHiddenToolbarIcon() {
        let isOn = pane.showHiddenFiles
        let symbol = isOn ? "eye" : "eye.slash"
        hiddenToolbarItem?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: L("隐藏文件", "Hidden Files"))
        hiddenToolbarItem?.toolTip = isOn
            ? L("隐藏文件：已显示（点击隐藏，⌘⇧.）", "Hidden Files: Shown (Click to hide, ⌘⇧.)")
            : L("隐藏文件：已隐藏（点击显示，⌘⇧.）", "Hidden Files: Hidden (Click to show, ⌘⇧.)")
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        onClose?(self)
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
        contentVC.setFullScreenBackdrop(fullScreen)
        workspaceInspector.setFullScreen(fullScreen)
    }

    // MARK: - NSToolbarDelegate

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [
            ToolbarID.toggleSidebar,
            .sidebarTrackingSeparator,
            ToolbarID.navHistory,
            ToolbarID.activeTitle,
            .flexibleSpace,
            ToolbarID.newFolder,
            ToolbarID.copyPath,
            ToolbarID.trashSelected,
            .space,
            ToolbarID.openTerminal,
            ToolbarID.openEditor,
            .space,
            ToolbarID.toggleHidden,
            ToolbarID.sortMenu,
            .space,
            ToolbarID.openMainWorkspace,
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
            return WindowChromeHelper.makeButtonToolbarItem(
                id: itemIdentifier, label: L("侧边栏", "Sidebar"), toolTip: L("显示/隐藏侧边栏", "Show/Hide Sidebar"),
                symbol: "sidebar.left", target: self, action: #selector(toggleSidebarAction), isNavigational: true
            )

        case ToolbarID.navHistory:
            return WindowChromeHelper.makeNavHistoryItem(
                id: itemIdentifier, control: navSegmented, target: self, action: #selector(navHistoryAction(_:))
            )

        case ToolbarID.activeTitle:
            return WindowChromeHelper.makeTitleToolbarItem(id: itemIdentifier, label: titleLabel, maxWidth: 240)

        case ToolbarID.newFolder:
            return WindowChromeHelper.makeButtonToolbarItem(
                id: itemIdentifier, label: L("新建", "New Folder"), toolTip: L("新建文件夹 (⇧⌘N)", "New Folder (⇧⌘N)"),
                symbol: "folder.badge.plus", target: self, action: #selector(newFolderAction)
            )

        case ToolbarID.copyPath:
            return WindowChromeHelper.makeButtonToolbarItem(
                id: itemIdentifier, label: L("复制路径", "Copy Path"),
                toolTip: L("复制选中项或当前目录路径 (⌥⌘C)", "Copy Selected or Current Path (⌥⌘C)"),
                symbol: "link", target: self, action: #selector(copyPathAction)
            )

        case ToolbarID.trashSelected:
            return WindowChromeHelper.makeButtonToolbarItem(
                id: itemIdentifier, label: L("废纸篓", "Trash"),
                toolTip: L("将选中项移到废纸篓 (⌘⌫)", "Move Selected to Trash (⌘⌫)"),
                symbol: "trash", target: self, action: #selector(trashSelectedAction)
            )

        case ToolbarID.openTerminal:
            return WindowChromeHelper.makeButtonToolbarItem(
                id: itemIdentifier, label: L("终端", "Terminal"), toolTip: L("在终端中打开当前目录 (⌃⌘T)", "Open in Terminal (⌃⌘T)"),
                symbol: "terminal", target: self, action: #selector(openTerminalAction)
            )

        case ToolbarID.openEditor:
            return WindowChromeHelper.makeButtonToolbarItem(
                id: itemIdentifier, label: L("在编辑器打开", "Open in Editor"),
                toolTip: L("在编辑器中打开选中项或当前目录 (⌥⌘E)", "Open in Editor (⌥⌘E)"),
                symbol: "square.and.pencil", target: self, action: #selector(openEditorAction)
            )

        case ToolbarID.toggleHidden:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = L("隐藏文件", "Hidden Files")
            item.target = self
            item.action = #selector(toggleHiddenAction)
            self.hiddenToolbarItem = item
            updateHiddenToolbarIcon()
            return item

        case ToolbarID.sortMenu:
            return WindowChromeHelper.makeSortMenuItem(
                id: itemIdentifier, target: self,
                sortColumnAction: #selector(sortColumnToolbarAction(_:)),
                toggleOrderAction: #selector(toggleSortOrderAction)
            )

        case ToolbarID.openMainWorkspace:
            return WindowChromeHelper.makeButtonToolbarItem(
                id: itemIdentifier, label: L("多分区主窗口", "Main Workspace"),
                toolTip: L("切换到多分区主窗口", "Switch to Multi-Pane Workspace"),
                symbol: "square.grid.2x2", target: self, action: #selector(openMainWorkspaceAction)
            )

        case ToolbarID.inspector:
            return WindowChromeHelper.makeInspectorItem(id: itemIdentifier, inspector: workspaceInspector)

        case ToolbarID.spotlightSearch:
            return WindowChromeHelper.makeButtonToolbarItem(
                id: itemIdentifier, label: L("聚焦搜索", "Spotlight Search"), toolTip: L("聚焦搜索 (⇧⌘F)", "Spotlight Search (⇧⌘F)"),
                symbol: "magnifyingglass", target: self, action: #selector(openSpotlightSearchAction)
            )

        default:
            return nil
        }
    }

    // MARK: - Actions

    @objc func toggleSidebarAction() {
        rootSplitVC.toggleSidebar(nil)
    }

    @objc private func navHistoryAction(_ sender: NSSegmentedControl) {
        if sender.selectedSegment == 0 {
            pane.goBack()
        } else {
            pane.goForward()
        }
    }

    @objc func newFolderAction() {
        pane.createNewItem(template: .folder, in: pane.currentDirectory)
    }

    @objc func copyPathAction() {
        let selected = pane.selectedFileItems()
        let urls = selected.isEmpty ? [pane.currentDirectory] : selected.map(\.url)
        pane.copyPaths(urls, namesOnly: false)
    }

    @objc private func trashSelectedAction() {
        let items = pane.selectedFileItems()
        guard !items.isEmpty else {
            NSSound.beep()
            return
        }
        pane.moveToTrashItems(items)
    }

    @objc func openTerminalAction() {
        let selected = pane.selectedFileItems()
        FileActions.openTerminal(for: selected.count == 1 ? selected.first : nil, fallback: pane.currentDirectory)
    }

    @objc func openEditorAction() {
        let selected = pane.selectedFileItems()
        let urls = selected.isEmpty ? [pane.currentDirectory] : selected.map(\.url)
        FileOperations.openInEditor(urls: urls)
    }

    @objc func toggleHiddenAction() {
        pane.toggleHiddenFiles()
        updateHiddenToolbarIcon()
    }

    @objc private func sortColumnToolbarAction(_ sender: NSMenuItem) {
        guard let col = sender.representedObject as? FileSortColumn else { return }
        let defaultAsc = (col != .dateModified && col != .size)
        let asc = (pane.sortColumn == col) ? !pane.sortAscending : defaultAsc
        pane.setSort(column: col, ascending: asc)
    }

    @objc private func toggleSortOrderAction() {
        pane.setSort(column: pane.sortColumn, ascending: !pane.sortAscending)
    }

    @objc private func openMainWorkspaceAction() {
        onOpenMainWorkspace?()
    }

    @objc func openSpotlightSearchAction() {
        if spotlightPanel.isVisible {
            spotlightPanel.orderOut(nil)
            return
        }
        let curDir = pane.currentDirectory
        let home = FileManager.default.homeDirectoryForCurrentUser
        let scopes: [SearchScopeOption] = [
            SearchScopeOption(title: L("全局", "Global"), subtitle: L("Spotlight 已索引的本地位置", "Local locations indexed by Spotlight"), scopeURL: nil),
            SearchScopeOption(
                title: L("当前目录 (\(curDir.lastPathComponent))", "Current Folder (\(curDir.lastPathComponent))"),
                subtitle: curDir.path,
                scopeURL: curDir
            ),
            SearchScopeOption(
                title: L("用户目录 (\(home.lastPathComponent))", "Home (\(home.lastPathComponent))"),
                subtitle: home.path,
                scopeURL: home
            )
        ]

        spotlightPanel.onNavigateToURL = { [weak self] url, isDir in
            guard let self else { return }
            if isDir {
                self.pane.navigate(to: url)
            } else {
                self.pane.navigate(to: url.deletingLastPathComponent(), selecting: [url])
            }
            self.pane.focusTable()
        }

        spotlightPanel.present(relativeTo: window, scopes: scopes, defaultScopeIndex: 0)
    }
}

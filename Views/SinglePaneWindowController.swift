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
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebarVC)
        sidebarItem.minimumThickness = 188
        sidebarItem.maximumThickness = FileWindowSizing.maximumSidebarWidth
        sidebarItem.canCollapse = true

        let mainItem = NSSplitViewItem(viewController: contentVC)
        mainItem.minimumThickness = 440
        mainItem.titlebarSeparatorStyle = .automatic
        if #available(macOS 26, *),
           mainItem.responds(to: NSSelectorFromString("setAutomaticallyAdjustsSafeAreaInsets:")) {
            mainItem.setValue(true, forKey: "automaticallyAdjustsSafeAreaInsets")
        }

        rootSplitVC.addSplitViewItem(sidebarItem)
        rootSplitVC.addSplitViewItem(mainItem)
        workspaceInspector.attach(to: rootSplitVC)
        sidebarVC.onShowSpace = { [weak self] url in
            self?.pane.openSpaceDirectory(url)
        }

        sidebarVC.onSelectURL = { [weak self] url in
            self?.pane.navigate(to: url)
            self?.pane.focusTable()
        }

        sidebarVC.onSelectRecents = { [weak self] in
            self?.pane.showRecents()
            self?.pane.focusTable()
        }

        sidebarVC.onSelectTag = { [weak self] tag in
            self?.pane.showFinderTag(tag)
            self?.pane.focusTable()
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
            self?.pane.startTransfer(request)
        }

        sidebarVC.onWillEjectVolume = { [weak self] volumeURL in
            guard let self else { return }
            let volPath = volumeURL.standardizedFileURL.path
            let prefix = volPath.hasSuffix("/") ? volPath : volPath + "/"
            let cur = self.pane.currentDirectory.standardizedFileURL.path
            if cur == volPath || cur.hasPrefix(prefix) {
                self.pane.navigate(to: FileManager.default.homeDirectoryForCurrentUser)
            }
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
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = L("侧边栏", "Sidebar")
            item.toolTip = L("显示/隐藏侧边栏", "Show/Hide Sidebar")
            item.image = NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: item.label)
            item.target = self
            item.action = #selector(toggleSidebarAction)
            item.isNavigational = true
            return item

        case ToolbarID.navHistory:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = L("前进/后退", "Back/Forward")
            navSegmented.segmentCount = 2
            navSegmented.trackingMode = .momentary
            navSegmented.segmentStyle = .automatic
            navSegmented.setImage(NSImage(systemSymbolName: "chevron.left", accessibilityDescription: L("后退", "Back")), forSegment: 0)
            navSegmented.setImage(NSImage(systemSymbolName: "chevron.right", accessibilityDescription: L("前进", "Forward")), forSegment: 1)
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
            titleLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 240).isActive = true
            item.view = titleLabel
            return item

        case ToolbarID.newFolder:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = L("新建", "New Folder")
            item.toolTip = L("新建文件夹 (⌘N)", "New Folder (⌘N)")
            item.image = NSImage(systemSymbolName: "folder.badge.plus", accessibilityDescription: item.label)
            item.target = self
            item.action = #selector(newFolderAction)
            return item

        case ToolbarID.copyPath:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = L("复制路径", "Copy Path")
            item.toolTip = L("复制选中项或当前目录路径 (⌥⌘C)", "Copy Selected or Current Path (⌥⌘C)")
            item.image = NSImage(systemSymbolName: "link", accessibilityDescription: item.label)
            item.target = self
            item.action = #selector(copyPathAction)
            return item

        case ToolbarID.trashSelected:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = L("废纸篓", "Trash")
            item.toolTip = L("将选中项移到废纸篓 (⌘⌫)", "Move Selected to Trash (⌘⌫)")
            item.image = NSImage(systemSymbolName: "trash", accessibilityDescription: item.label)
            item.target = self
            item.action = #selector(trashSelectedAction)
            return item

        case ToolbarID.openTerminal:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = L("终端", "Terminal")
            item.toolTip = L("在终端中打开当前目录 (⌘T)", "Open in Terminal (⌘T)")
            item.image = NSImage(systemSymbolName: "terminal", accessibilityDescription: item.label)
            item.target = self
            item.action = #selector(openTerminalAction)
            return item

        case ToolbarID.openEditor:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = L("在编辑器打开", "Open in Editor")
            item.toolTip = L("在编辑器中打开选中项或当前目录 (⌘E)", "Open in Editor (⌘E)")
            item.image = NSImage(systemSymbolName: "square.and.pencil", accessibilityDescription: item.label)
            item.target = self
            item.action = #selector(openEditorAction)
            return item

        case ToolbarID.toggleHidden:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = L("隐藏文件", "Hidden Files")
            item.target = self
            item.action = #selector(toggleHiddenAction)
            self.hiddenToolbarItem = item
            updateHiddenToolbarIcon()
            return item

        case ToolbarID.sortMenu:
            let item = NSMenuToolbarItem(itemIdentifier: itemIdentifier)
            item.label = L("排序", "Sort")
            item.toolTip = L("排序方式", "Sort Order")
            item.image = NSImage(systemSymbolName: "arrow.up.arrow.down", accessibilityDescription: item.label)
            item.showsIndicator = false
            let menu = NSMenu()
            for col in FileSortColumn.allCases {
                let mi = NSMenuItem(title: L("按\(col.title)排序", "Sort by \(col.title)"), action: #selector(sortColumnToolbarAction(_:)), keyEquivalent: "")
                mi.target = self
                mi.representedObject = col
                menu.addItem(mi)
            }
            menu.addItem(.separator())
            let toggleDir = NSMenuItem(title: L("切换升序 / 降序", "Toggle Ascending / Descending"), action: #selector(toggleSortOrderAction), keyEquivalent: "")
            toggleDir.target = self
            menu.addItem(toggleDir)
            item.menu = menu
            return item

        case ToolbarID.openMainWorkspace:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = L("多分区主窗口", "Main Workspace")
            item.toolTip = L("切换到多分区主窗口", "Switch to Multi-Pane Workspace")
            item.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: item.label)
            item.target = self
            item.action = #selector(openMainWorkspaceAction)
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
            item.label = L("聚焦搜索", "Spotlight Search")
            item.toolTip = L("聚焦搜索 (⇧⌘F)", "Spotlight Search (⇧⌘F)")
            item.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: item.label)
            item.target = self
            item.action = #selector(openSpotlightSearchAction)
            return item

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

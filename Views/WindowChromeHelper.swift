import AppKit
import Foundation

/// Shared window chrome, sidebar wiring, and toolbar item factory used by both
/// `MainWindowController` and `SinglePaneWindowController` to keep behavior and localization consistent.
@MainActor
enum WindowChromeHelper {
    /// The full-size file window already owns the material behind the toolbar
    /// (workspace glass, sidebar and inspector). On macOS 26+, AppKit otherwise
    /// inserts its opaque titlebar background when an inspector is uncollapsed;
    /// that generated background can remain even after the inspector closes.
    /// Let the existing material continue beneath the native toolbar platters
    /// instead. This changes no toolbar hit targets or content safe areas.
    static func configureFullSizeGlassTitlebar(_ window: NSWindow) {
        if #available(macOS 26, *), window.styleMask.contains(.fullSizeContentView) {
            window.titlebarAppearsTransparent = true
        }
    }

    static func makeSidebarSplitItem(sidebarVC: SidebarViewController) -> NSSplitViewItem {
        let item = NSSplitViewItem(sidebarWithViewController: sidebarVC)
        item.minimumThickness = 188
        item.maximumThickness = FileWindowSizing.maximumSidebarWidth
        item.canCollapse = true
        return item
    }

    static func makeContentSplitItem(viewController: NSViewController, minimumThickness: CGFloat) -> NSSplitViewItem {
        let item = NSSplitViewItem(viewController: viewController)
        item.minimumThickness = minimumThickness
        item.titlebarSeparatorStyle = .none
        if #available(macOS 26, *),
           item.responds(to: NSSelectorFromString("setAutomaticallyAdjustsSafeAreaInsets:")) {
            item.setValue(true, forKey: "automaticallyAdjustsSafeAreaInsets")
        }
        return item
    }

    static func wireSidebar(
        _ sidebarVC: SidebarViewController,
        onShowSpace: @escaping (URL) -> Void,
        prepareForNavigation: (() -> Void)? = nil,
        targetPane: @escaping () -> FilePaneViewController?,
        allVisiblePanes: @escaping () -> [FilePaneViewController]
    ) {
        sidebarVC.onShowSpace = onShowSpace

        sidebarVC.onSelectURL = { url in
            prepareForNavigation?()
            guard let pane = targetPane() else { return }
            pane.navigate(to: url)
            pane.focusTable()
        }

        sidebarVC.onSelectRecents = {
            prepareForNavigation?()
            guard let pane = targetPane() else { return }
            pane.showRecents()
            pane.focusTable()
        }

        sidebarVC.onSelectTag = { tag in
            prepareForNavigation?()
            guard let pane = targetPane() else { return }
            pane.showFinderTag(tag)
            pane.focusTable()
        }

        sidebarVC.onOpenAirDropWindow = {
            openSystemAirDropWindow()
        }

        sidebarVC.onAirDropFiles = { [weak sidebarVC] urls in
            // Route through the URL entry point so missing/broken files surface
            // the coordinator's feedback instead of failing silently.
            let window = sidebarVC?.view.window ?? targetPane()?.view.window
            AirDropCoordinator.shared.send(urls, from: window)
        }

        sidebarVC.onOpenAirDrop = { [weak sidebarVC] in
            let selectedURLs = targetPane()?.selectedFileItems().map(\.url) ?? []
            if !selectedURLs.isEmpty {
                let window = sidebarVC?.view.window ?? targetPane()?.view.window
                AirDropCoordinator.shared.send(selectedURLs, from: window)
            } else {
                openSystemAirDropWindow()
            }
        }

        sidebarVC.onOpenTrash = {
            prepareForNavigation?()
            guard let pane = targetPane() else { return }
            let trashURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
            pane.navigate(to: trashURL)
            pane.focusTable()
        }

        sidebarVC.onTransfer = { request in
            targetPane()?.startTransfer(request)
        }

        sidebarVC.onWillEjectVolume = { volumeURL in
            let volPath = volumeURL.standardizedFileURL.path
            let prefix = volPath.hasSuffix("/") ? volPath : volPath + "/"
            let home = FileManager.default.homeDirectoryForCurrentUser
            for pane in allVisiblePanes() {
                let cur = pane.currentDirectory.standardizedFileURL.path
                if cur == volPath || cur.hasPrefix(prefix) {
                    pane.navigate(to: home)
                }
            }
        }
    }

    private static func openSystemAirDropWindow() {
        let airDropApp = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app/Contents/Applications/AirDrop.app")
        if FileManager.default.fileExists(atPath: airDropApp.path) {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: airDropApp, configuration: config)
        } else if let url = URL(string: "nwnode://domain-AirDrop") {
            NSWorkspace.shared.open(url)
        }
    }

    enum SharedToolbarAction {
        case toggleSidebar
        case newFolder
        case copyPath
        case trashSelected
        case openTerminal
        case openEditor
        case spotlightSearch
    }

    /// Single source of truth for toolbar button labels, tooltips, and SF Symbols
    /// shared across `MainWindowController` and `SinglePaneWindowController`.
    static func makeSharedButtonItem(
        _ kind: SharedToolbarAction,
        id: NSToolbarItem.Identifier,
        target: AnyObject,
        action: Selector
    ) -> NSToolbarItem {
        switch kind {
        case .toggleSidebar:
            return makeButtonToolbarItem(
                id: id, label: L("侧边栏", "Sidebar"), toolTip: L("显示/隐藏侧边栏", "Show/Hide Sidebar"),
                symbol: "sidebar.left", target: target, action: action, isNavigational: true
            )
        case .newFolder:
            return makeButtonToolbarItem(
                id: id, label: L("新建", "New Folder"), toolTip: L("新建文件夹 (⇧⌘N)", "New Folder (⇧⌘N)"),
                symbol: "folder.badge.plus", target: target, action: action
            )
        case .copyPath:
            return makeButtonToolbarItem(
                id: id, label: L("复制路径", "Copy Path"),
                toolTip: L("复制选中项或当前目录路径 (⌥⌘C)", "Copy Selected or Current Path (⌥⌘C)"),
                symbol: "link", target: target, action: action
            )
        case .trashSelected:
            return makeButtonToolbarItem(
                id: id, label: L("废纸篓", "Trash"),
                toolTip: L("将选中项移到废纸篓 (⌘⌫)", "Move Selected to Trash (⌘⌫)"),
                symbol: "trash", target: target, action: action
            )
        case .openTerminal:
            return makeButtonToolbarItem(
                id: id, label: L("终端", "Terminal"),
                toolTip: L("在终端中打开当前目录 (⌃⌘T)", "Open in Terminal (⌃⌘T)"),
                symbol: "terminal", target: target, action: action
            )
        case .openEditor:
            return makeButtonToolbarItem(
                id: id, label: L("在编辑器打开", "Open in Editor"),
                toolTip: L("在编辑器中打开选中项或当前目录 (⌥⌘E)", "Open in Editor (⌥⌘E)"),
                symbol: "square.and.pencil", target: target, action: action
            )
        case .spotlightSearch:
            return makeButtonToolbarItem(
                id: id, label: L("搜索", "Search"),
                toolTip: L("全局快速搜索 (⌘K)", "Quick Search (⌘K)"),
                symbol: "magnifyingglass", target: target, action: action
            )
        }
    }

    static func makeButtonToolbarItem(
        id: NSToolbarItem.Identifier,
        label: String,
        toolTip: String,
        symbol: String,
        target: AnyObject,
        action: Selector,
        isNavigational: Bool = false
    ) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = label
        item.toolTip = toolTip
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        item.target = target
        item.action = action
        item.isNavigational = isNavigational
        return item
    }

    static func makeNavHistoryItem(
        id: NSToolbarItem.Identifier,
        control: NSSegmentedControl,
        target: AnyObject,
        action: Selector
    ) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = L("前进/后退", "Back/Forward")
        control.segmentCount = 2
        control.trackingMode = .momentary
        control.segmentStyle = .automatic
        control.setImage(NSImage(systemSymbolName: "chevron.left", accessibilityDescription: L("后退", "Back")), forSegment: 0)
        control.setImage(NSImage(systemSymbolName: "chevron.right", accessibilityDescription: L("前进", "Forward")), forSegment: 1)
        control.setWidth(28, forSegment: 0)
        control.setWidth(28, forSegment: 1)
        control.setEnabled(false, forSegment: 0)
        control.setEnabled(false, forSegment: 1)
        control.target = target
        control.action = action
        item.view = control
        item.isNavigational = true
        return item
    }

    static func makeTitleToolbarItem(
        id: NSToolbarItem.Identifier,
        label: NSTextField,
        maxWidth: CGFloat
    ) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: id)
        label.font = .systemFont(ofSize: 14, weight: .semibold)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingMiddle
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        label.widthAnchor.constraint(lessThanOrEqualToConstant: maxWidth).isActive = true
        item.view = label
        return item
    }

    static func makeSortMenuItem(
        id: NSToolbarItem.Identifier,
        target: AnyObject,
        action: Selector
    ) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = L("排序", "Sort")
        item.toolTip = L("排序方式", "Sort Order")
        item.image = NSImage(systemSymbolName: "arrow.up.arrow.down", accessibilityDescription: item.label)
        item.target = target
        item.action = action
        return item
    }

    /// Computes a reliable screen anchor rect for toolbar buttons (falling back to cursor position under the titlebar).
    static func toolbarAnchorScreenRect(from sender: Any?, in window: NSWindow?) -> NSRect {
        if let view = sender as? NSView, let win = view.window {
            let rectInWin = view.convert(view.bounds, to: nil)
            return win.convertToScreen(rectInWin)
        }
        let mouse = NSEvent.mouseLocation
        let topY = window.map { min(mouse.y, $0.frame.maxY - 8) } ?? mouse.y
        return NSRect(x: mouse.x - 16, y: topY - 12, width: 32, height: 24)
    }

    /// Presents a Liquid Glass morph menu for sorting the active file pane.
    static func presentSortMorphMenu(from sender: Any?, in window: NSWindow?, activePane: FilePaneViewController) {
        let currentColumn = activePane.sortColumn
        let isAscending = activePane.sortAscending
        var items: [GlassMorphMenuItem] = [
            .sectionHeader(L("排序方式", "Sort By"))
        ]
        for col in FileSortColumn.allCases {
            let selected = (col == currentColumn)
            let symbol: String
            switch col {
            case .name: symbol = "textformat.abc"
            case .dateModified: symbol = "clock"
            case .size: symbol = "internaldrive"
            case .kind: symbol = "doc.on.doc"
            }
            let subtitle = selected ? (isAscending ? L("当前升序", "Now ascending") : L("当前降序", "Now descending")) : nil
            let resultAscending = selected ? !isAscending : (col != .dateModified && col != .size)
            items.append(.action(
                title: col.title,
                subtitle: subtitle,
                symbol: symbol,
                isSelected: selected,
                trailingHint: resultAscending ? L("→ 升序", "→ Asc") : L("→ 降序", "→ Desc")
            ) {
                let defaultAsc = (col != .dateModified && col != .size)
                let asc = (activePane.sortColumn == col) ? !activePane.sortAscending : defaultAsc
                activePane.setSort(column: col, ascending: asc)
                FinderHaptics.tap()
            })
        }
        items.append(.separator())
        items.append(.action(
            title: isAscending ? L("切换为降序", "Switch to Descending") : L("切换为升序", "Switch to Ascending"),
            symbol: isAscending ? "arrow.down" : "arrow.up"
        ) {
            activePane.setSort(column: activePane.sortColumn, ascending: !activePane.sortAscending)
            FinderHaptics.tap()
        })

        let anchor = toolbarAnchorScreenRect(from: sender, in: window)
        GlassMorphMenu.present(items: items, anchorScreenRect: anchor, preferredWidth: 228, alignment: .trailing)
    }

    static func makeInspectorItem(id: NSToolbarItem.Identifier, inspector: WorkspaceInspector) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = L("检查器", "Inspector")
        item.toolTip = inspector.button.toolTip
        item.view = inspector.button
        item.visibilityPriority = .high
        return item
    }
}

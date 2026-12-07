import AppKit
import Foundation

/// Shared window chrome, sidebar wiring, and toolbar item factory used by both
/// `MainWindowController` and `SinglePaneWindowController` to keep behavior and localization consistent.
@MainActor
enum WindowChromeHelper {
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
        item.titlebarSeparatorStyle = .automatic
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

        sidebarVC.onOpenAirDrop = {
            if let url = URL(string: "nwnode://domain-AirDrop") {
                NSWorkspace.shared.open(url)
            }
        }

        sidebarVC.onOpenTrash = {
            FileActions.openFinderTrash()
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
        sortColumnAction: Selector,
        toggleOrderAction: Selector
    ) -> NSMenuToolbarItem {
        let item = NSMenuToolbarItem(itemIdentifier: id)
        item.label = L("排序", "Sort")
        item.toolTip = L("排序方式", "Sort Order")
        item.image = NSImage(systemSymbolName: "arrow.up.arrow.down", accessibilityDescription: item.label)
        item.showsIndicator = false
        let menu = NSMenu()
        for col in FileSortColumn.allCases {
            let mi = NSMenuItem(title: L("按\(col.title)排序", "Sort by \(col.title)"), action: sortColumnAction, keyEquivalent: "")
            mi.target = target
            mi.representedObject = col
            menu.addItem(mi)
        }
        menu.addItem(.separator())
        let toggleDir = NSMenuItem(title: L("切换升序 / 降序", "Toggle Ascending / Descending"), action: toggleOrderAction, keyEquivalent: "")
        toggleDir.target = target
        menu.addItem(toggleDir)
        item.menu = menu
        return item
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

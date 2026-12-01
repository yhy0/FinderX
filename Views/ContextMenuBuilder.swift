import AppKit
import Foundation

protocol ContextMenuActionHandler: AnyObject {
    var currentDirectory: URL { get }
    var sortColumn: FileSortColumn { get }
    var sortAscending: Bool { get }
    var showHiddenFiles: Bool { get }

    func openItems(_ items: [FileItem])
    func openItem(_ item: FileItem, withApplication appURL: URL)
    func quickLookItems(_ items: [FileItem])
    func cutItems(_ items: [FileItem])
    func copyItems(_ items: [FileItem])
    func copyPaths(_ urls: [URL], namesOnly: Bool)
    func pasteIntoDirectory(_ directory: URL)
    func createNewItem(template: NewFileTemplate, in directory: URL)
    func renameItem(_ item: FileItem)
    func compressItems(_ items: [FileItem])
    func moveToTrashItems(_ items: [FileItem])
    func deletePermanentlyItems(_ items: [FileItem])
    func toggleFinderTag(_ tagName: String, on items: [FileItem])
    func showProperties(for url: URL)
    func refreshDirectory()
    func setSort(column: FileSortColumn, ascending: Bool)
    func toggleHiddenFiles()
}

final class ContextMenuBuilder {
    static func buildMenu(for items: [FileItem], handler: ContextMenuActionHandler) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let target = MenuActionProxy(handler: handler, items: items)
        menu.representedProxy = target

        if items.isEmpty {
            buildBackgroundMenu(menu: menu, target: target, handler: handler)
        } else {
            buildItemMenu(menu: menu, items: items, target: target, handler: handler)
        }
        return menu
    }

    private static func buildItemMenu(
        menu: NSMenu,
        items: [FileItem],
        target: MenuActionProxy,
        handler: ContextMenuActionHandler
    ) {
        let single = items.count == 1 ? items[0] : nil

        // Open
        menu.addItem(makeItem(
            title: single?.isNavigableFolder == true ? "打开文件夹" : "打开",
            symbol: "arrow.up.forward.app",
            action: #selector(MenuActionProxy.openAction),
            target: target
        ))

        // Open With submenu
        if let single = single, !single.isNavigableFolder {
            let openWithItem = makeItem(title: "打开方式", symbol: "app.badge", action: nil, target: nil)
            let subMenu = NSMenu()
            let appURLs = NSWorkspace.shared.urlsForApplications(toOpen: single.url)
            let uniqueApps = Array(NSOrderedSet(array: appURLs)) as? [URL] ?? appURLs
            if uniqueApps.isEmpty {
                let empty = NSMenuItem(title: "无可用应用", action: nil, keyEquivalent: "")
                empty.isEnabled = false
                subMenu.addItem(empty)
            } else {
                for appURL in uniqueApps.prefix(12) {
                    let appName = appURL.deletingPathExtension().lastPathComponent
                    let appMenuItem = NSMenuItem(title: appName, action: #selector(MenuActionProxy.openWithAppAction(_:)), keyEquivalent: "")
                    appMenuItem.target = target
                    appMenuItem.representedObject = appURL
                    let icon = NSWorkspace.shared.icon(forFile: appURL.path)
                    icon.size = NSSize(width: 16, height: 16)
                    appMenuItem.image = icon
                    subMenu.addItem(appMenuItem)
                }
            }
            openWithItem.submenu = subMenu
            menu.addItem(openWithItem)
        }

        // Quick Look
        menu.addItem(makeItem(
            title: "快速查看",
            symbol: "eye",
            action: #selector(MenuActionProxy.quickLookAction),
            target: target
        ))

        menu.addItem(.separator())

        // Clipboard + Copy Path
        menu.addItem(makeItem(
            title: "剪切",
            symbol: "scissors",
            action: #selector(MenuActionProxy.cutAction),
            target: target,
            keyEquivalent: "x"
        ))
        menu.addItem(makeItem(
            title: "复制",
            symbol: "doc.on.doc",
            action: #selector(MenuActionProxy.copyAction),
            target: target,
            keyEquivalent: "c"
        ))
        menu.addItem(makeItem(
            title: items.count > 1 ? "复制路径 (共 \(items.count) 项)" : "复制路径 (Copy Path)",
            symbol: "doc.on.clipboard.fill",
            action: #selector(MenuActionProxy.copyPathAction),
            target: target,
            keyEquivalent: "c",
            modifiers: [.command, .option]
        ))
        menu.addItem(makeItem(
            title: "复制文件名",
            symbol: "textformat",
            action: #selector(MenuActionProxy.copyNameAction),
            target: target
        ))

        let pastePayload = FileClipboard.shared.pasteboardPayload()
        let pasteDest = (single?.isNavigableFolder == true) ? single!.url : handler.currentDirectory
        let pasteTitle: String
        if let payload = pastePayload {
            let verb = payload.mode == .cut ? "移动" : "复制"
            if single?.isNavigableFolder == true {
                pasteTitle = "粘贴到此文件夹 (\(verb) \(payload.urls.count) 项)"
            } else {
                pasteTitle = "粘贴 (\(verb) \(payload.urls.count) 项)"
            }
        } else {
            pasteTitle = "粘贴"
        }
        let pasteItem = makeItem(
            title: pasteTitle,
            symbol: "doc.on.clipboard",
            action: #selector(MenuActionProxy.pasteAction(_:)),
            target: target,
            keyEquivalent: "v"
        )
        pasteItem.representedObject = pasteDest
        pasteItem.isEnabled = pastePayload != nil
        menu.addItem(pasteItem)

        menu.addItem(.separator())

        // Native Finder Tags submenu
        let tagParent = makeItem(title: "标签", symbol: "tag", action: nil, target: nil)
        let tagMenu = NSMenu()
        let allTags = FinderTagStore.allTags()
        for tag in allTags {
            let tagItem = NSMenuItem(title: tag.name, action: #selector(MenuActionProxy.toggleTagAction(_:)), keyEquivalent: "")
            tagItem.target = target
            tagItem.representedObject = tag.name
            tagItem.image = tag.dotImage(size: 12)
            let hasAll = items.allSatisfy { $0.tagNames.contains(tag.name) }
            let hasSome = items.contains { $0.tagNames.contains(tag.name) }
            tagItem.state = hasAll ? .on : (hasSome ? .mixed : .off)
            tagMenu.addItem(tagItem)
        }
        tagParent.submenu = tagMenu
        menu.addItem(tagParent)

        // New File / Folder submenu
        menu.addItem(buildNewSubmenuItem(target: target, destination: handler.currentDirectory))

        // Terminal, Editor & Finder
        let terminalDir = (single?.isNavigableFolder == true) ? single!.url : handler.currentDirectory
        let terminalItem = makeItem(
            title: single?.isNavigableFolder == true ? "在终端中打开此文件夹" : "在终端中打开所在目录",
            symbol: "terminal",
            action: #selector(MenuActionProxy.openTerminalAction(_:)),
            target: target
        )
        terminalItem.representedObject = terminalDir
        menu.addItem(terminalItem)

        menu.addItem(makeItem(
            title: "在编辑器打开",
            symbol: "square.and.pencil",
            action: #selector(MenuActionProxy.openEditorItemsAction),
            target: target,
            keyEquivalent: "e"
        ))

        menu.addItem(makeItem(
            title: "在访达中显示",
            symbol: "magnifyingglass.circle",
            action: #selector(MenuActionProxy.revealInFinderAction),
            target: target
        ))

        menu.addItem(.separator())

        // Rename / Compress / Delete
        if single != nil {
            menu.addItem(makeItem(
                title: "重命名 (F2)",
                symbol: "pencil",
                action: #selector(MenuActionProxy.renameAction),
                target: target
            ))
        }

        menu.addItem(makeItem(
            title: items.count > 1 ? "压缩 \(items.count) 项为 ZIP" : "压缩为 ZIP",
            symbol: "doc.zipper",
            action: #selector(MenuActionProxy.compressAction),
            target: target
        ))

        menu.addItem(makeItem(
            title: "移到废纸篓",
            symbol: "trash",
            action: #selector(MenuActionProxy.trashAction),
            target: target
        ))

        menu.addItem(makeItem(
            title: "彻底删除...",
            symbol: "trash.slash",
            action: #selector(MenuActionProxy.deletePermanentlyAction),
            target: target
        ))

        menu.addItem(.separator())

        // Properties
        let propURL = single?.url ?? handler.currentDirectory
        let propItem = makeItem(
            title: "属性",
            symbol: "info.circle",
            action: #selector(MenuActionProxy.propertiesAction(_:)),
            target: target
        )
        propItem.representedObject = propURL
        menu.addItem(propItem)
    }

    private static func buildBackgroundMenu(
        menu: NSMenu,
        target: MenuActionProxy,
        handler: ContextMenuActionHandler
    ) {
        menu.addItem(buildNewSubmenuItem(target: target, destination: handler.currentDirectory))

        let pastePayload = FileClipboard.shared.pasteboardPayload()
        let pasteTitle: String
        if let payload = pastePayload {
            let verb = payload.mode == .cut ? "移动" : "复制"
            pasteTitle = "粘贴 (\(verb) \(payload.urls.count) 项)"
        } else {
            pasteTitle = "粘贴"
        }
        let pasteItem = makeItem(
            title: pasteTitle,
            symbol: "doc.on.clipboard",
            action: #selector(MenuActionProxy.pasteAction(_:)),
            target: target,
            keyEquivalent: "v"
        )
        pasteItem.representedObject = handler.currentDirectory
        pasteItem.isEnabled = pastePayload != nil
        menu.addItem(pasteItem)

        menu.addItem(makeItem(
            title: "复制当前目录路径 (Copy Path)",
            symbol: "doc.on.clipboard.fill",
            action: #selector(MenuActionProxy.copyCurrentDirPathAction),
            target: target,
            keyEquivalent: "c",
            modifiers: [.command, .option]
        ))

        menu.addItem(makeItem(
            title: "刷新",
            symbol: "arrow.clockwise",
            action: #selector(MenuActionProxy.refreshAction),
            target: target,
            keyEquivalent: "r"
        ))

        menu.addItem(.separator())

        let sortParent = makeItem(title: "排序方式", symbol: "arrow.up.arrow.down", action: nil, target: nil)
        let sortMenu = NSMenu()
        for col in FileSortColumn.allCases {
            let colItem = NSMenuItem(title: col.title, action: #selector(MenuActionProxy.sortColumnAction(_:)), keyEquivalent: "")
            colItem.target = target
            colItem.representedObject = col
            colItem.state = (handler.sortColumn == col) ? .on : .off
            sortMenu.addItem(colItem)
        }
        sortMenu.addItem(.separator())
        let ascItem = NSMenuItem(title: "升序", action: #selector(MenuActionProxy.sortAscAction), keyEquivalent: "")
        ascItem.target = target
        ascItem.state = handler.sortAscending ? .on : .off
        sortMenu.addItem(ascItem)

        let descItem = NSMenuItem(title: "降序", action: #selector(MenuActionProxy.sortDescAction), keyEquivalent: "")
        descItem.target = target
        descItem.state = !handler.sortAscending ? .on : .off
        sortMenu.addItem(descItem)

        sortParent.submenu = sortMenu
        menu.addItem(sortParent)

        let hiddenItem = makeItem(
            title: "显示隐藏文件",
            symbol: handler.showHiddenFiles ? "eye" : "eye.slash",
            action: #selector(MenuActionProxy.toggleHiddenAction),
            target: target
        )
        hiddenItem.state = handler.showHiddenFiles ? .on : .off
        menu.addItem(hiddenItem)

        menu.addItem(.separator())

        let termItem = makeItem(
            title: "在终端中打开当前目录",
            symbol: "terminal",
            action: #selector(MenuActionProxy.openTerminalAction(_:)),
            target: target
        )
        termItem.representedObject = handler.currentDirectory
        menu.addItem(termItem)

        menu.addItem(makeItem(
            title: "在编辑器中打开当前目录",
            symbol: "square.and.pencil",
            action: #selector(MenuActionProxy.openEditorCurrentDirAction),
            target: target,
            keyEquivalent: "e"
        ))

        menu.addItem(makeItem(
            title: "在访达中打开",
            symbol: "magnifyingglass.circle",
            action: #selector(MenuActionProxy.revealCurrentDirInFinderAction),
            target: target
        ))

        menu.addItem(.separator())

        let propItem = makeItem(
            title: "属性",
            symbol: "info.circle",
            action: #selector(MenuActionProxy.propertiesAction(_:)),
            target: target
        )
        propItem.representedObject = handler.currentDirectory
        menu.addItem(propItem)
    }

    private static func buildNewSubmenuItem(target: MenuActionProxy, destination: URL) -> NSMenuItem {
        let parent = makeItem(title: "新建", symbol: "plus.square", action: nil, target: nil)
        let sub = NSMenu()
        for template in NewFileTemplate.allCases {
            let item = makeItem(
                title: template.menuTitle,
                symbol: template.iconName,
                action: #selector(MenuActionProxy.newTemplateAction(_:)),
                target: target
            )
            item.representedObject = (template, destination)
            sub.addItem(item)
        }
        parent.submenu = sub
        return parent
    }

    private static func makeItem(
        title: String,
        symbol: String,
        action: Selector?,
        target: AnyObject?,
        keyEquivalent: String = "",
        modifiers: NSEvent.ModifierFlags = [.command]
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        if !keyEquivalent.isEmpty {
            item.keyEquivalentModifierMask = modifiers
        }
        item.target = target
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
            item.image = img
        }
        return item
    }
}

private final class MenuActionProxy: NSObject {
    weak var handler: ContextMenuActionHandler?
    let items: [FileItem]

    init(handler: ContextMenuActionHandler, items: [FileItem]) {
        self.handler = handler
        self.items = items
    }

    @objc func openAction() { handler?.openItems(items) }
    @objc func openWithAppAction(_ sender: NSMenuItem) {
        guard let item = items.first, let appURL = sender.representedObject as? URL else { return }
        handler?.openItem(item, withApplication: appURL)
    }
    @objc func quickLookAction() { handler?.quickLookItems(items) }
    @objc func cutAction() { handler?.cutItems(items) }
    @objc func copyAction() { handler?.copyItems(items) }
    @objc func pasteAction(_ sender: NSMenuItem) {
        guard let dest = sender.representedObject as? URL else { return }
        handler?.pasteIntoDirectory(dest)
    }
    @objc func newTemplateAction(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? (NewFileTemplate, URL) else { return }
        handler?.createNewItem(template: pair.0, in: pair.1)
    }
    @objc func toggleTagAction(_ sender: NSMenuItem) {
        guard let tagName = sender.representedObject as? String else { return }
        handler?.toggleFinderTag(tagName, on: items)
    }
    @objc func copyPathAction() {
        handler?.copyPaths(items.map { $0.url }, namesOnly: false)
    }
    @objc func copyNameAction() {
        handler?.copyPaths(items.map { $0.url }, namesOnly: true)
    }
    @objc func copyCurrentDirPathAction() {
        guard let dir = handler?.currentDirectory else { return }
        handler?.copyPaths([dir], namesOnly: false)
    }
    @objc func openTerminalAction(_ sender: NSMenuItem) {
        guard let dir = sender.representedObject as? URL else { return }
        FileOperations.openInTerminal(directory: dir)
    }
    @objc func openEditorItemsAction() {
        FileOperations.openInEditor(urls: items.map { $0.url })
    }
    @objc func openEditorCurrentDirAction() {
        guard let dir = handler?.currentDirectory else { return }
        FileOperations.openInEditor(urls: [dir])
    }
    @objc func revealInFinderAction() {
        NSWorkspace.shared.activateFileViewerSelecting(items.map { $0.url })
    }
    @objc func revealCurrentDirInFinderAction() {
        guard let dir = handler?.currentDirectory else { return }
        NSWorkspace.shared.open(dir)
    }
    @objc func renameAction() {
        guard let item = items.first else { return }
        handler?.renameItem(item)
    }
    @objc func compressAction() { handler?.compressItems(items) }
    @objc func trashAction() { handler?.moveToTrashItems(items) }
    @objc func deletePermanentlyAction() { handler?.deletePermanentlyItems(items) }
    @objc func propertiesAction(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        handler?.showProperties(for: url)
    }
    @objc func refreshAction() { handler?.refreshDirectory() }
    @objc func sortColumnAction(_ sender: NSMenuItem) {
        guard let col = sender.representedObject as? FileSortColumn, let h = handler else { return }
        h.setSort(column: col, ascending: h.sortAscending)
    }
    @objc func sortAscAction() {
        guard let h = handler else { return }
        h.setSort(column: h.sortColumn, ascending: true)
    }
    @objc func sortDescAction() {
        guard let h = handler else { return }
        h.setSort(column: h.sortColumn, ascending: false)
    }
    @objc func toggleHiddenAction() { handler?.toggleHiddenFiles() }
}

private var proxyAssocKey: UInt8 = 0
private extension NSMenu {
    var representedProxy: MenuActionProxy? {
        get { objc_getAssociatedObject(self, &proxyAssocKey) as? MenuActionProxy }
        set { objc_setAssociatedObject(self, &proxyAssocKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }
}

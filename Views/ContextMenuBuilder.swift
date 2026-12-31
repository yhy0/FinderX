import AppKit
import Foundation

@MainActor
protocol ContextMenuActionHandler: AnyObject {
    var currentDirectory: URL { get }
    var sharingSourceWindow: NSWindow? { get }

    func openItems(_ items: [FileItem])
    func openItem(_ item: FileItem, withApplication appURL: URL)
    func quickLookItems(_ items: [FileItem])
    func cutItems(_ items: [FileItem])
    func copyItems(_ items: [FileItem])
    func copyPaths(_ urls: [URL], namesOnly: Bool)
    func pasteIntoDirectory(_ directory: URL)
    func createNewItem(template: NewFileTemplate, in directory: URL)
    func renameItem(_ item: FileItem)
    func batchRenameItems(_ items: [FileItem])
    func compressItems(_ items: [FileItem], immediately: Bool)
    func extractItems(_ items: [FileItem])
    func previewArchive(_ item: FileItem)
    func toggleFavoriteFolder(_ url: URL)
    func moveToTrashItems(_ items: [FileItem])
    func deletePermanentlyItems(_ items: [FileItem])
    func toggleFinderTag(_ tagName: String, on items: [FileItem])
    func showProperties(for urls: [URL])
    func editFinderTags(on items: [FileItem])
    func shareItems(_ items: [FileItem])
}

extension ContextMenuActionHandler {
    var sharingSourceWindow: NSWindow? { nil }
    func previewArchive(_ item: FileItem) {}
    func pasteMoveIntoDirectory(_ directory: URL) {}
    func duplicateItems(_ items: [FileItem]) {}
    func makeAliases(for items: [FileItem]) {}
    func makeSymbolicLinks(for items: [FileItem]) {}
    func uninstallApp(_ item: FileItem) {}
    func inspectFileLocks(for url: URL) {
        FileLockInspectorWindowController.present(for: .fileOrFolder(url), relativeTo: NSApp.keyWindow)
    }
    func toggleFavoriteFolder(_ url: URL) {
        SidebarViewController.toggleFavorite(url)
    }
    func addToFileShelf(_ items: [FileItem]) {
        FileShelfController.shared.addAndShow(urls: items.map(\.url))
    }
    func performMediaQuickAction(_ action: MediaQuickAction, on items: [FileItem]) {
        MediaQuickActionService.run(action: action, on: items.map(\.url)) { [weak self] _ in
            (self as? WorkspaceContextMenuActionHandler)?.refreshDirectory()
        }
    }
    func downloadCloudItems(_ items: [FileItem]) {
        let urls = items.map(\.url)
        guard !urls.isEmpty else { return }
        let window = sharingSourceWindow
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var firstError: Error?
            for url in urls {
                CloudSyncStatusCache.shared.invalidate(under: url)
                do {
                    try FileManager.default.startDownloadingUbiquitousItem(at: url)
                } catch {
                    if firstError == nil { firstError = error }
                }
            }
            DispatchQueue.main.async {
                (self as? WorkspaceContextMenuActionHandler)?.refreshDirectory()
                if let firstError {
                    AlertPresenter.showError(
                        title: L("下载云端项目失败", "Couldn’t Download Cloud Item"),
                        error: firstError,
                        in: window
                    )
                }
            }
        }
    }
    func evictCloudItems(_ items: [FileItem]) {
        let urls = items.map(\.url)
        guard !urls.isEmpty else { return }
        let window = sharingSourceWindow
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var firstError: Error?
            for url in urls {
                CloudSyncStatusCache.shared.invalidate(under: url)
                do {
                    try FileManager.default.evictUbiquitousItem(at: url)
                } catch {
                    if firstError == nil { firstError = error }
                }
            }
            DispatchQueue.main.async {
                (self as? WorkspaceContextMenuActionHandler)?.refreshDirectory()
                if let firstError {
                    AlertPresenter.showError(
                        title: L("移除本地下载失败", "Couldn’t Remove Download"),
                        error: firstError,
                        in: window
                    )
                }
            }
        }
    }
}

@MainActor
protocol WorkspaceContextMenuActionHandler: ContextMenuActionHandler {
    var sortColumn: FileSortColumn { get }
    var sortAscending: Bool { get }
    var showHiddenFiles: Bool { get }
    func refreshDirectory()
    func setSort(column: FileSortColumn, ascending: Bool)
    func toggleHiddenFiles()
}

@MainActor
final class ContextMenuBuilder {
    static func buildMenu(
        for items: [FileItem], handler: ContextMenuActionHandler,
        airDrop: AirDropCoordinator? = nil, openInFinderX: (() -> Void)? = nil
    ) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let target = MenuActionProxy(handler: handler, items: items, airDrop: airDrop ?? .shared, openInFinderX: openInFinderX)
        menu.representedProxy = target
        target.menu = menu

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
            title: single?.isNavigableFolder == true ? L("打开文件夹", "Open Folder") : L("打开", "Open"),
            symbol: "arrow.up.forward.app",
            action: #selector(MenuActionProxy.openAction),
            target: target
        ))

        // Open With submenu
        if let single {
            menu.addItem(buildOpenWithItem(for: single.url, target: target))
        }

        menu.addItem(.separator())

        // Clipboard + Copy Path
        menu.addItem(makeItem(
            title: L("剪切", "Cut"),
            symbol: "scissors",
            action: #selector(MenuActionProxy.cutAction),
            target: target,
            keyEquivalent: "x"
        ))
        menu.addItem(makeItem(
            title: L("复制", "Copy"),
            symbol: "doc.on.doc",
            action: #selector(MenuActionProxy.copyAction),
            target: target,
            keyEquivalent: "c"
        ))
        menu.addItem(makeItem(
            title: items.count > 1
                ? L("复制路径 (共 \(items.count) 项)", "Copy Paths (\(items.count) items)")
                : L("复制路径 (Copy Path)", "Copy Path"),
            symbol: "doc.on.clipboard.fill",
            action: #selector(MenuActionProxy.copyPathAction),
            target: target,
            keyEquivalent: "c",
            modifiers: [.command, .option]
        ))
        menu.addItem(makeItem(
            title: L("复制文件名", "Copy Name"),
            symbol: "textformat",
            action: #selector(MenuActionProxy.copyNameAction),
            target: target
        ))

        let pastePayload = FileClipboard.shared.pasteboardPayload()
        let hasPasteableImage = (pastePayload == nil) && FileClipboard.shared.hasPasteableImage()
        let pasteDest = (single?.isNavigableFolder == true) ? single!.url : handler.currentDirectory
        let pasteTitle: String
        if let payload = pastePayload {
            let verb = payload.mode == .cut ? L("移动", "Move") : L("复制", "Copy")
            if single?.isNavigableFolder == true {
                pasteTitle = L("粘贴到此文件夹 (\(verb) \(payload.urls.count) 项)", "Paste Into Folder (\(verb) \(payload.urls.count))")
            } else {
                pasteTitle = L("粘贴 (\(verb) \(payload.urls.count) 项)", "Paste (\(verb) \(payload.urls.count))")
            }
        } else if hasPasteableImage {
            pasteTitle = single?.isNavigableFolder == true
                ? L("粘贴图片到此文件夹", "Paste Image Into Folder")
                : L("粘贴图片", "Paste Image")
        } else {
            pasteTitle = L("粘贴", "Paste")
        }
        let pasteItem = makeItem(
            title: pasteTitle,
            symbol: "doc.on.clipboard",
            action: #selector(MenuActionProxy.pasteAction(_:)),
            target: target,
            keyEquivalent: "v"
        )
        pasteItem.representedObject = pasteDest
        pasteItem.isEnabled = pastePayload != nil || hasPasteableImage
        menu.addItem(pasteItem)

        if let payload = pastePayload {
            let moveTitle = single?.isNavigableFolder == true
                ? L("将项目移到此文件夹 (\(payload.urls.count) 项)", "Move Items Into Folder (\(payload.urls.count))")
                : L("将项目移到这里 (\(payload.urls.count) 项)", "Move Items Here (\(payload.urls.count))")
            let moveHereItem = makeItem(
                title: moveTitle,
                symbol: "arrow.right.doc.on.clipboard",
                action: #selector(MenuActionProxy.pasteMoveAction(_:)),
                target: target,
                keyEquivalent: "v",
                modifiers: [.command, .option]
            )
            moveHereItem.representedObject = pasteDest
            moveHereItem.isAlternate = true
            menu.addItem(moveHereItem)
        }

        menu.addItem(makeItem(
            title: L("制作副本", "Duplicate"),
            symbol: "plus.square.on.square",
            action: #selector(MenuActionProxy.duplicateAction),
            target: target,
            keyEquivalent: "d"
        ))
        menu.addItem(makeItem(
            title: L("制作替身", "Make Alias"),
            symbol: "arrowshape.turn.up.right",
            action: #selector(MenuActionProxy.makeAliasAction),
            target: target,
            keyEquivalent: "a",
            modifiers: [.command, .control]
        ))
        let symlinkItem = makeItem(
            title: L("创建软链接 (Symlink)", "Create Symlink"),
            symbol: "link",
            action: #selector(MenuActionProxy.makeSymlinkAction),
            target: target,
            keyEquivalent: "a",
            modifiers: [.command, .control, .option]
        )
        symlinkItem.isAlternate = true
        menu.addItem(symlinkItem)

        menu.addItem(makeItem(
            title: items.count > 1 ? L("压缩 \(items.count) 项…", "Compress \(items.count) Items…") : L("压缩…", "Compress…"),
            symbol: "doc.zipper",
            action: #selector(MenuActionProxy.compressAction),
            target: target
        ))
        let archiveSettings = ArchiveSettings.load(.compress)
        if archiveSettings.flags.includes(.showQuickCompress) {
            let quick = makeItem(
                title: L("快速压缩", "Quick Compress"),
                symbol: "bolt",
                action: #selector(MenuActionProxy.quickCompressAction),
                target: target
            )
            let format = "." + archiveSettings.format.rawValue
            let hint = items.count > 1 && archiveSettings.flags.includes(.separateItems)
                ? L("\(items.count) 个 \(format)", "\(items.count) × \(format)")
                : format
            setOutcomeHint(hint, on: quick)
            menu.addItem(quick)
        }
        let archives = items.filter { !$0.isDirectory && LibArchiveEngine.canRead($0.url) }
        if let singleArchive = archives.first, items.count == 1 {
            let previewItem = makeItem(
                title: L("预览压缩包内容", "Preview Archive Contents"),
                symbol: "doc.text.magnifyingglass",
                action: #selector(MenuActionProxy.previewArchiveAction(_:)),
                target: target
            )
            previewItem.representedObject = singleArchive
            menu.addItem(previewItem)
        }
        if !archives.isEmpty {
            let title = archives.count == 1 ? L("解压…", "Extract…") : L("解压 \(archives.count) 个归档…", "Extract \(archives.count) Archives…")
            let item = makeItem(
                title: title, symbol: "shippingbox",
                action: #selector(MenuActionProxy.extractAction(_:)), target: target
            )
            item.representedObject = archives
            menu.addItem(item)
        }

        menu.addItem(makeItem(
            title: items.count > 1
                ? L("加入文件暂存架 (\(items.count) 项)", "Add to File Shelf (\(items.count) items)")
                : L("加入文件暂存架", "Add to File Shelf"),
            symbol: "tray.and.arrow.down",
            action: #selector(MenuActionProxy.addToFileShelfAction),
            target: target
        ))

        if let single {
            if single.isNavigableFolder {
                menu.addItem(makeItem(
                    title: L("与其他文件夹对比…", "Compare With Another Folder…"),
                    symbol: "arrow.left.arrow.right.square",
                    action: #selector(MenuActionProxy.compareSingleFolderAction),
                    target: target
                ))
            } else if !single.isDirectory {
                menu.addItem(makeItem(
                    title: L("与其他文件对比…", "Compare With Another File…"),
                    symbol: "doc.text.magnifyingglass",
                    action: #selector(MenuActionProxy.compareSingleFileAction),
                    target: target
                ))
            }
        } else if items.count == 2 {
            let bothFolders = items.allSatisfy(\.isNavigableFolder)
            let bothFiles = items.allSatisfy { !$0.isDirectory }
            if bothFolders {
                menu.addItem(makeItem(
                    title: L("对比这两个文件夹…", "Compare These Two Folders…"),
                    symbol: "arrow.left.arrow.right.square",
                    action: #selector(MenuActionProxy.compareTwoFoldersAction),
                    target: target
                ))
            } else if bothFiles {
                menu.addItem(makeItem(
                    title: L("并排对比这两个文件…", "Compare These Two Files…"),
                    symbol: "doc.text.magnifyingglass",
                    action: #selector(MenuActionProxy.compareTwoFilesAction),
                    target: target
                ))
            }
        }

        let mediaGroups = MediaQuickActionService.availableActions(for: items.map(\.url))
        if !mediaGroups.isEmpty {
            let mediaParent = makeItem(
                title: L("媒体轻处理", "Quick Media"),
                symbol: "wand.and.stars",
                action: nil,
                target: nil
            )
            let mediaSubmenu = NSMenu()
            for (groupIdx, group) in mediaGroups.enumerated() {
                if groupIdx > 0 { mediaSubmenu.addItem(.separator()) }
                for action in group {
                    let actItem = makeItem(
                        title: action.menuTitle,
                        symbol: action.symbolName,
                        action: #selector(MenuActionProxy.mediaQuickAction(_:)),
                        target: target
                    )
                    actItem.representedObject = action
                    if let hint = mediaOutcomeHint(action, count: items.count) {
                        setOutcomeHint(hint, on: actItem)
                    }
                    mediaSubmenu.addItem(actItem)
                }
            }
            mediaParent.submenu = mediaSubmenu
            menu.addItem(mediaParent)
        }

        menu.addItem(.separator())

        let info = makeItem(
            title: L("显示简介", "Get Info"), symbol: "info.circle",
            action: #selector(MenuActionProxy.propertiesAction(_:)), target: target, keyEquivalent: "i"
        )
        info.representedObject = items.map(\.url)
        menu.addItem(info)
        let airDrop = makeItem(
            title: L("隔空投送…", "AirDrop…"), symbol: "airdrop",
            action: #selector(MenuActionProxy.airDropAction), target: target
        )
        if airDrop.image == nil {
            airDrop.image = NSImage(systemSymbolName: "airplay.audio", accessibilityDescription: airDrop.title)
        }
        // Capture item identities without a system capability lookup; probing
        // is performed only after the user actually chooses AirDrop.
        target.airDropSelection = AirDropSelection(items.map(\.url))
        airDrop.isEnabled = target.airDropSelection != nil
        if items.count > 1, let selection = target.airDropSelection {
            setOutcomeHint(L("\(selection.urls.count) 项", "\(selection.urls.count) items"), on: airDrop)
        }
        menu.addItem(airDrop)
        menu.addItem(makeItem(
            title: L("共享…", "Share…"), symbol: "square.and.arrow.up",
            action: #selector(MenuActionProxy.shareAction), target: target
        ))

        if items.contains(where: { $0.cloudSyncStatus == .cloudOnly }) {
            menu.addItem(makeItem(
                title: L("立即下载到本地", "Download Now"), symbol: "icloud.and.arrow.down",
                action: #selector(MenuActionProxy.downloadCloudAction), target: target
            ))
        }
        if items.contains(where: { $0.cloudSyncStatus == .synced }) {
            menu.addItem(makeItem(
                title: L("移除本地下载（释放空间）", "Remove Download"), symbol: "icloud.slash",
                action: #selector(MenuActionProxy.evictCloudAction), target: target
            ))
        }

        menu.addItem(.separator())
        let allTags = FinderTagStore.allTags()
        target.quickTags = FinderTagStore.standardTags.map { color in
            allTags.first { $0.colorIndex == color.colorIndex } ?? color
        }
        menu.addItem(makeTagPalette(target: target))
        menu.addItem(makeItem(
            title: L("标签…", "Tags…"), symbol: "tag",
            action: #selector(MenuActionProxy.editTagsAction), target: target
        ))

        let tagMenu = NSMenu()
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
        let tagParent = makeItem(title: L("已有标签", "Existing Tags"), symbol: "tag", action: nil, target: nil)
        tagParent.submenu = tagMenu
        menu.addItem(tagParent)
        menu.addItem(.separator())

        // New File / Folder submenu
        menu.addItem(buildNewSubmenuItem(target: target, destination: handler.currentDirectory))

        // Terminal, Editor & Finder
        let terminalDir = (single?.isNavigableFolder == true) ? single!.url : handler.currentDirectory
        let terminalItem = makeItem(
            title: single?.isNavigableFolder == true ? L("在终端中打开此文件夹", "Open Folder in Terminal") : L("在终端中打开所在目录", "Open Enclosing Folder in Terminal"),
            symbol: "terminal",
            action: #selector(MenuActionProxy.openTerminalAction(_:)),
            target: target
        )
        terminalItem.representedObject = terminalDir
        menu.addItem(terminalItem)

        menu.addItem(makeItem(
            title: L("在编辑器打开", "Open in Editor"),
            symbol: "square.and.pencil",
            action: #selector(MenuActionProxy.openEditorItemsAction),
            target: target,
            keyEquivalent: "e",
            modifiers: [.command, .option]
        ))

        menu.addItem(makeItem(
            title: target.openInFinderX == nil ? L("在访达中显示", "Reveal in Finder") : L("在 Finder X 中定位", "Reveal in Finder X"),
            symbol: "magnifyingglass.circle",
            action: #selector(MenuActionProxy.revealInFinderAction),
            target: target
        ))

        if let single, single.url.pathExtension.lowercased() == "app" {
            let uninstallItem = makeItem(
                title: L("彻底卸载（含关联文件）…", "Uninstall App & Leftovers…"),
                symbol: "trash.slash",
                action: #selector(MenuActionProxy.uninstallAppAction(_:)),
                target: target
            )
            uninstallItem.representedObject = single
            menu.addItem(uninstallItem)
        }

        if let single, single.isNavigableFolder {
            let isFav = SidebarViewController.isFavorite(single.url)
            let favItem = makeItem(
                title: isFav ? L("从个人收藏移除", "Remove from Favorites") : L("添加到个人收藏", "Add to Favorites"),
                symbol: isFav ? "star.slash" : "star",
                action: #selector(MenuActionProxy.toggleFavoriteAction(_:)),
                target: target
            )
            favItem.representedObject = single.url
            menu.addItem(favItem)
        }

        if let single {
            let lockItem = makeItem(
                title: L("查看占用进程…", "Inspect Locking Processes…"),
                symbol: "lock.open.trianglebadge.exclamationmark",
                action: #selector(MenuActionProxy.inspectLocksAction(_:)),
                target: target
            )
            lockItem.representedObject = single.url
            menu.addItem(lockItem)
        }

        menu.addItem(.separator())

        // Rename and deletion
        if single != nil {
            menu.addItem(makeItem(
                title: L("重命名 (F2)", "Rename (F2)"),
                symbol: "pencil",
                action: #selector(MenuActionProxy.renameAction),
                target: target
            ))
        }

        if items.count > 1 {
            menu.addItem(makeItem(
                title: L("批量重命名…", "Batch Rename…"),
                symbol: "pencil.line",
                action: #selector(MenuActionProxy.batchRenameAction),
                target: target
            ))
        }

        menu.addItem(makeItem(
            title: L("移到废纸篓", "Move to Trash"),
            symbol: "trash",
            action: #selector(MenuActionProxy.trashAction),
            target: target
        ))

        menu.addItem(makeItem(
            title: L("彻底删除...", "Delete Immediately…"),
            symbol: "trash.slash",
            action: #selector(MenuActionProxy.deletePermanentlyAction),
            target: target
        ))

    }

    private static func makeTagPalette(target: MenuActionProxy) -> NSMenuItem {
        let item = NSMenuItem()
        let palette = NSView(frame: NSRect(x: 0, y: 0, width: 236, height: 30))
        for (index, tag) in target.quickTags.enumerated() {
            let button = NSButton(image: tag.dotImage(size: 18), target: target, action: #selector(MenuActionProxy.quickTagAction(_:)))
            button.frame = NSRect(x: 12 + index * 30, y: 1, width: 28, height: 28)
            button.bezelStyle = .inline
            button.isBordered = false
            button.tag = index
            button.toolTip = tag.name
            button.setAccessibilityLabel(tag.name)
            palette.addSubview(button)
        }
        item.view = palette
        return item
    }

    private static func buildBackgroundMenu(
        menu: NSMenu,
        target: MenuActionProxy,
        handler: ContextMenuActionHandler
    ) {
        menu.addItem(buildNewSubmenuItem(target: target, destination: handler.currentDirectory))

        let pastePayload = FileClipboard.shared.pasteboardPayload()
        let hasPasteableImage = (pastePayload == nil) && FileClipboard.shared.hasPasteableImage()
        let pasteTitle: String
        if let payload = pastePayload {
            let verb = payload.mode == .cut ? L("移动", "Move") : L("复制", "Copy")
            pasteTitle = L("粘贴 (\(verb) \(payload.urls.count) 项)", "Paste (\(verb) \(payload.urls.count))")
        } else if hasPasteableImage {
            pasteTitle = L("粘贴图片", "Paste Image")
        } else {
            pasteTitle = L("粘贴", "Paste")
        }
        let pasteItem = makeItem(
            title: pasteTitle,
            symbol: "doc.on.clipboard",
            action: #selector(MenuActionProxy.pasteAction(_:)),
            target: target,
            keyEquivalent: "v"
        )
        pasteItem.representedObject = handler.currentDirectory
        pasteItem.isEnabled = pastePayload != nil || hasPasteableImage
        menu.addItem(pasteItem)

        if let payload = pastePayload {
            let moveHereItem = makeItem(
                title: L("将项目移到这里 (\(payload.urls.count) 项)", "Move Items Here (\(payload.urls.count))"),
                symbol: "arrow.right.doc.on.clipboard",
                action: #selector(MenuActionProxy.pasteMoveAction(_:)),
                target: target,
                keyEquivalent: "v",
                modifiers: [.command, .option]
            )
            moveHereItem.representedObject = handler.currentDirectory
            moveHereItem.isAlternate = true
            menu.addItem(moveHereItem)
        }

        menu.addItem(makeItem(
            title: L("复制当前目录路径 (Copy Path)", "Copy Folder Path"),
            symbol: "doc.on.clipboard.fill",
            action: #selector(MenuActionProxy.copyCurrentDirPathAction),
            target: target,
            keyEquivalent: "c",
            modifiers: [.command, .option]
        ))

        if let workspace = handler as? WorkspaceContextMenuActionHandler {
            addWorkspaceOptions(to: menu, target: target, handler: workspace)
        }

        let termItem = makeItem(
            title: L("在终端中打开当前目录", "Open Folder in Terminal"),
            symbol: "terminal",
            action: #selector(MenuActionProxy.openTerminalAction(_:)),
            target: target
        )
        termItem.representedObject = handler.currentDirectory
        menu.addItem(termItem)

        menu.addItem(makeItem(
            title: L("在编辑器中打开当前目录", "Open Folder in Editor"),
            symbol: "square.and.pencil",
            action: #selector(MenuActionProxy.openEditorCurrentDirAction),
            target: target,
            keyEquivalent: "e",
            modifiers: [.command, .option]
        ))

        menu.addItem(makeItem(
            title: target.openInFinderX == nil ? L("在访达中打开", "Open in Finder") : L("在 Finder X 中打开", "Open in Finder X"),
            symbol: "magnifyingglass.circle",
            action: #selector(MenuActionProxy.revealCurrentDirInFinderAction),
            target: target
        ))

        menu.addItem(makeItem(
            title: L("目录对比与同步…", "Folder Diff & Sync…"),
            symbol: "arrow.left.arrow.right.square",
            action: #selector(MenuActionProxy.compareCurrentDirAction),
            target: target
        ))

        let isCurrentFav = SidebarViewController.isFavorite(handler.currentDirectory)
        let favCurrentItem = makeItem(
            title: isCurrentFav ? L("从个人收藏移除当前目录", "Remove Current Folder from Favorites") : L("将当前目录添加到个人收藏", "Add Current Folder to Favorites"),
            symbol: isCurrentFav ? "star.slash" : "star",
            action: #selector(MenuActionProxy.toggleFavoriteAction(_:)),
            target: target
        )
        favCurrentItem.representedObject = handler.currentDirectory
        menu.addItem(favCurrentItem)

        menu.addItem(.separator())

        let propItem = makeItem(
            title: L("显示简介", "Get Info"),
            symbol: "info.circle",
            action: #selector(MenuActionProxy.propertiesAction(_:)),
            target: target
        )
        propItem.representedObject = [handler.currentDirectory]
        menu.addItem(propItem)
    }

    private static func addWorkspaceOptions(
        to menu: NSMenu, target: MenuActionProxy, handler: WorkspaceContextMenuActionHandler
    ) {
        menu.addItem(makeItem(
            title: L("刷新", "Refresh"),
            symbol: "arrow.clockwise",
            action: #selector(MenuActionProxy.refreshAction),
            target: target,
            keyEquivalent: "r"
        ))

        menu.addItem(.separator())

        let sortParent = makeItem(title: L("排序方式", "Sort By"), symbol: "arrow.up.arrow.down", action: nil, target: nil)
        let sortMenu = NSMenu()
        for col in FileSortColumn.allCases {
            let colItem = NSMenuItem(title: col.title, action: #selector(MenuActionProxy.sortColumnAction(_:)), keyEquivalent: "")
            colItem.target = target
            colItem.representedObject = col
            colItem.state = (handler.sortColumn == col) ? .on : .off
            sortMenu.addItem(colItem)
        }
        sortMenu.addItem(.separator())
        let ascItem = NSMenuItem(title: L("升序", "Ascending"), action: #selector(MenuActionProxy.sortAscAction), keyEquivalent: "")
        ascItem.target = target
        ascItem.state = handler.sortAscending ? .on : .off
        sortMenu.addItem(ascItem)

        let descItem = NSMenuItem(title: L("降序", "Descending"), action: #selector(MenuActionProxy.sortDescAction), keyEquivalent: "")
        descItem.target = target
        descItem.state = !handler.sortAscending ? .on : .off
        sortMenu.addItem(descItem)

        sortParent.submenu = sortMenu
        menu.addItem(sortParent)

        let hiddenItem = makeItem(
            title: L("显示隐藏文件", "Show Hidden Files"),
            symbol: handler.showHiddenFiles ? "eye" : "eye.slash",
            action: #selector(MenuActionProxy.toggleHiddenAction),
            target: target
        )
        hiddenItem.state = handler.showHiddenFiles ? .on : .off
        menu.addItem(hiddenItem)

        menu.addItem(.separator())
    }

    private static func buildOpenWithItem(for fileURL: URL, target: MenuActionProxy) -> NSMenuItem {
        let parent = makeItem(title: L("打开方式", "Open With"), symbol: "app.badge", action: nil, target: nil)
        let submenu = NSMenu()
        parent.submenu = submenu

        let workspace = NSWorkspace.shared
        let defaultApp = workspace.urlForApplication(toOpen: fileURL)
        var seenPaths = Set<String>()
        let candidates = [defaultApp].compactMap { $0 } + workspace.urlsForApplications(toOpen: fileURL)
        let applications = candidates.filter { seenPaths.insert($0.standardizedFileURL.path).inserted }
        if applications.isEmpty {
            let empty = NSMenuItem(title: L("无可用应用", "No Available Apps"), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            submenu.addItem(empty)
        }

        let visibilitySetter = NSSelectorFromString("setPreferredImageVisibility:")
        for appURL in applications {
            let isDefault = appURL == defaultApp
            let appName = FileManager.default.displayName(atPath: appURL.path)
            let title = isDefault ? appName + L("（默认）", " (Default)") : appName
            let item = NSMenuItem(title: title, action: #selector(MenuActionProxy.openWithAppAction(_:)), keyEquivalent: "")
            item.target = target
            item.representedObject = appURL
            let icon = workspace.icon(forFile: appURL.path)
            icon.size = NSSize(width: 16, height: 16)
            icon.isTemplate = false
            item.image = icon
            // Use the public macOS 27 setter at runtime so older SDKs can still build the menu.
            if item.responds(to: visibilitySetter) {
                item.setValue(NSNumber(value: 1), forKey: "preferredImageVisibility") // .visible
            }
            submenu.addItem(item)
            if isDefault, applications.count > 1 {
                submenu.addItem(.separator())
            }
        }
        return parent
    }

    private static func buildNewSubmenuItem(target: MenuActionProxy, destination: URL) -> NSMenuItem {
        let parent = makeItem(title: L("新建", "New"), symbol: "plus.square", action: nil, target: nil)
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

    private static func mediaOutcomeHint(_ action: MediaQuickAction, count: Int) -> String? {
        switch action {
        case .convertImage(let format):
            return "." + format.fileExtension
        case .imagesToPDF, .mergePDFs:
            return count > 1 ? L("\(count) 项 → 1 PDF", "\(count) → 1 PDF") : ".pdf"
        case .pdfToPNGs:
            return count == 1 ? L("PNG 文件夹", "PNG folder") : L("\(count) 个 PNG 文件夹", "\(count) PNG folders")
        case .compressPDF:
            return ".pdf"
        case .extractAudioM4A:
            return ".m4a"
        case .compressVideo720p:
            return ".mp4"
        case .compressImageStandard, .compressImageCompact, .stripImageMetadata:
            // 输出格式取决于图片内容，不预先猜测；多选时仅提示保留为独立副本。
            return count > 1 ? L("\(count) 个副本", "\(count) copies") : L("新副本", "New copy")
        }
    }

    private static func setOutcomeHint(_ hint: String, on item: NSMenuItem) {
        if #available(macOS 14.0, *) {
            item.badge = NSMenuItemBadge(string: hint)
        } else {
            item.title += "  ·  " + hint
        }
        item.toolTip = item.title + " — " + hint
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

@MainActor
private final class MenuActionProxy: NSObject {
    weak var handler: ContextMenuActionHandler?
    let items: [FileItem]
    let airDrop: AirDropCoordinator
    var airDropSelection: AirDropSelection?
    let openInFinderX: (() -> Void)?
    weak var menu: NSMenu?
    var quickTags: [FinderTag] = []

    init(handler: ContextMenuActionHandler, items: [FileItem], airDrop: AirDropCoordinator, openInFinderX: (() -> Void)?) {
        self.handler = handler
        self.items = items
        self.airDrop = airDrop
        self.openInFinderX = openInFinderX
    }

    @objc func openAction() { handler?.openItems(items) }
    @objc func openWithAppAction(_ sender: NSMenuItem) {
        guard let item = items.first, let appURL = sender.representedObject as? URL else { return }
        handler?.openItem(item, withApplication: appURL)
    }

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
    @objc func shareAction() { handler?.shareItems(items) }
    @objc func downloadCloudAction() { handler?.downloadCloudItems(items) }
    @objc func evictCloudAction() { handler?.evictCloudItems(items) }

    @objc func airDropAction() {
        guard let handler, let selection = airDropSelection else { return }
        let window = handler.sharingSourceWindow
        let coordinator = airDrop
        // Leave native menu tracking before showing the system AirDrop chooser.
        // The original menu selection remains frozen; no workspace is opened
        // or selected on behalf of the user.
        menu?.cancelTracking()
        DispatchQueue.main.async { coordinator.send(selection, from: window) }
    }

    @objc func editTagsAction() { handler?.editFinderTags(on: items) }

    @objc func quickTagAction(_ sender: NSButton) {
        guard quickTags.indices.contains(sender.tag), let handler else { return }
        let name = quickTags[sender.tag].name
        let selected = items
        menu?.cancelTracking()
        DispatchQueue.main.async { handler.toggleFinderTag(name, on: selected) }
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
        if let openInFinderX { openInFinderX() }
        else { FileActions.revealInFinder(items.map(\.url)) }
    }
    @objc func revealCurrentDirInFinderAction() {
        if let openInFinderX {
            openInFinderX()
            return
        }
        guard let dir = handler?.currentDirectory else { return }
        NSWorkspace.shared.open(dir)
    }
    @objc func batchRenameAction() { handler?.batchRenameItems(items) }

    @objc func renameAction() {
        guard let item = items.first else { return }
        handler?.renameItem(item)
    }
    @objc func compressAction() { handler?.compressItems(items, immediately: false) }
    @objc func quickCompressAction() { handler?.compressItems(items, immediately: true) }
    @objc func extractAction(_ sender: NSMenuItem) {
        guard let archives = sender.representedObject as? [FileItem] else { return }
        handler?.extractItems(archives)
    }
    @objc func previewArchiveAction(_ sender: NSMenuItem) {
        guard let archive = sender.representedObject as? FileItem else { return }
        handler?.previewArchive(archive)
    }
    @objc func toggleFavoriteAction(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        handler?.toggleFavoriteFolder(url)
    }
    @objc func uninstallAppAction(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? FileItem else { return }
        handler?.uninstallApp(item)
    }
    @objc func inspectLocksAction(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        handler?.inspectFileLocks(for: url)
    }
    @objc func addToFileShelfAction() {
        handler?.addToFileShelf(items)
    }
    @objc func mediaQuickAction(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? MediaQuickAction else { return }
        handler?.performMediaQuickAction(action, on: items)
    }
    @objc func compareSingleFolderAction() {
        guard let left = items.first?.url else { return }
        let panel = NSOpenPanel()
        panel.title = L("选择要与「\(left.lastPathComponent)」对比的目标文件夹", "Choose Folder to Compare With “\(left.lastPathComponent)”")
        panel.prompt = L("开始对比", "Compare")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = left.deletingLastPathComponent()
        if panel.runModal() == .OK, let right = panel.url {
            AppDelegate.shared?.openFolderDiff(left: left, right: right)
        }
    }
    @objc func compareSingleFileAction() {
        guard let left = items.first?.url else { return }
        let panel = NSOpenPanel()
        panel.title = L("选择要与「\(left.lastPathComponent)」对比的目标文件", "Choose File to Compare With “\(left.lastPathComponent)”")
        panel.prompt = L("开始对比", "Compare")
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = left.deletingLastPathComponent()
        if panel.runModal() == .OK, let right = panel.url {
            FileDiffWindowController.present(leftURL: left, rightURL: right)
        }
    }
    @objc func compareTwoFoldersAction() {
        guard items.count == 2 else { return }
        AppDelegate.shared?.openFolderDiff(left: items[0].url, right: items[1].url)
    }
    @objc func compareTwoFilesAction() {
        guard items.count == 2 else { return }
        FileDiffWindowController.present(leftURL: items[0].url, rightURL: items[1].url)
    }
    @objc func compareCurrentDirAction() {
        guard let dir = handler?.currentDirectory else { return }
        AppDelegate.shared?.openFolderDiff(left: dir, right: nil)
    }
    @objc func pasteMoveAction(_ sender: NSMenuItem) {
        let dir = (sender.representedObject as? URL) ?? handler?.currentDirectory
        if let dir { handler?.pasteMoveIntoDirectory(dir) }
    }
    @objc func duplicateAction() { handler?.duplicateItems(items) }
    @objc func makeAliasAction() { handler?.makeAliases(for: items) }
    @objc func makeSymlinkAction() { handler?.makeSymbolicLinks(for: items) }
    @objc func trashAction() { handler?.moveToTrashItems(items) }
    @objc func deletePermanentlyAction() { handler?.deletePermanentlyItems(items) }
    @objc func propertiesAction(_ sender: NSMenuItem) {
        guard let urls = sender.representedObject as? [URL] else { return }
        handler?.showProperties(for: urls)
    }
    private var workspace: WorkspaceContextMenuActionHandler? { handler as? WorkspaceContextMenuActionHandler }

    @objc func refreshAction() { workspace?.refreshDirectory() }
    @objc func sortColumnAction(_ sender: NSMenuItem) {
        guard let col = sender.representedObject as? FileSortColumn, let h = workspace else { return }
        h.setSort(column: col, ascending: h.sortAscending)
    }
    @objc func sortAscAction() {
        guard let h = workspace else { return }
        h.setSort(column: h.sortColumn, ascending: true)
    }
    @objc func sortDescAction() {
        guard let h = workspace else { return }
        h.setSort(column: h.sortColumn, ascending: false)
    }
    @objc func toggleHiddenAction() { workspace?.toggleHiddenFiles() }
}

private var proxyAssocKey: UInt8 = 0
private extension NSMenu {
    var representedProxy: MenuActionProxy? {
        get { objc_getAssociatedObject(self, &proxyAssocKey) as? MenuActionProxy }
        set { objc_setAssociatedObject(self, &proxyAssocKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }
}

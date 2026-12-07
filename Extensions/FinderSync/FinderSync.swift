import AppKit
import FinderSync

final class FinderSync: FIFinderSync {
    private var isChinese: Bool {
        Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") == true
    }

    private func L(_ zh: String, _ en: String) -> String {
        isChinese ? zh : en
    }

    override init() {
        super.init()
        updateMonitoredDirectories()
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(self, selector: #selector(volumesDidChange), name: NSWorkspace.didMountNotification, object: nil)
        nc.addObserver(self, selector: #selector(volumesDidChange), name: NSWorkspace.didUnmountNotification, object: nil)
    }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc private func volumesDidChange(_ note: Notification) {
        updateMonitoredDirectories()
    }

    private func updateMonitoredDirectories() {
        var dirs: Set<URL> = [URL(fileURLWithPath: "/")]
        if let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) {
            for vol in volumes {
                dirs.insert(vol)
            }
        }
        FIFinderSyncController.default().directoryURLs = dirs
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu {
        let menu = NSMenu(title: "Finder X")
        guard menuKind == .contextualMenuForItems
                || menuKind == .contextualMenuForContainer
                || menuKind == .contextualMenuForSidebar else {
            return menu
        }

        let controller = FIFinderSyncController.default()
        let selectedItems = controller.selectedItemURLs() ?? []
        let targeted = controller.targetedURL()
        let single = selectedItems.count == 1 ? selectedItems[0] : nil
        let singleIsApp = single?.pathExtension.lowercased() == "app"

        let targetDir: URL? = {
            if let single {
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: single.path, isDirectory: &isDir),
                   isDir.boolValue,
                   !NSWorkspace.shared.isFilePackage(atPath: single.path) {
                    return single
                }
                return single.deletingLastPathComponent()
            }
            return targeted
        }()

        // 1. Open / Reveal in Finder X
        menu.addItem(makeItem(
            title: selectedItems.isEmpty ? L("在 Finder X 中打开", "Open in Finder X") : L("在 Finder X 中定位", "Reveal in Finder X"),
            symbol: "square.grid.2x2",
            action: #selector(openInFinderXAction)
        ))

        // 2. Uninstall App & Leftovers (only when right-clicking a single .app)
        if singleIsApp {
            menu.addItem(makeItem(
                title: L("彻底卸载（含关联文件）…", "Uninstall App & Leftovers…"),
                symbol: "trash.slash",
                action: #selector(uninstallAppAction)
            ))
        }

        // 3. Open in Terminal
        if targetDir != nil {
            menu.addItem(makeItem(
                title: L("在终端中打开", "Open in Terminal"),
                symbol: "terminal",
                action: #selector(openInTerminalAction)
            ))
        }

        // 4. Open in Editor
        if !selectedItems.isEmpty || targetDir != nil {
            menu.addItem(makeItem(
                title: L("在编辑器中打开", "Open in Editor"),
                symbol: "square.and.pencil",
                action: #selector(openInEditorAction)
            ))
        }

        // 5. Copy Path (instant, no host app launch needed)
        if !selectedItems.isEmpty || targeted != nil {
            menu.addItem(makeItem(
                title: L("复制路径", "Copy Path"),
                symbol: "doc.on.clipboard",
                action: #selector(copyPathAction)
            ))
        }

        // 6. Analyze Space Usage (when right-clicking folder background or a folder)
        if let dir = targetDir, (selectedItems.isEmpty || (single != nil && dir == single)) {
            menu.addItem(makeItem(
                title: L("分析空间占用", "Analyze Space Usage"),
                symbol: "chart.bar.xaxis",
                action: #selector(analyzeSpaceAction)
            ))
        }

        // 7. New File submenu (folder background or single folder)
        if let dir = targetDir, (selectedItems.isEmpty || (single != nil && dir == single)) {
            let newItem = makeItem(title: L("新建文件", "New File"), symbol: "plus.square", action: nil)
            let sub = NSMenu()
            let templates: [(title: String, key: String, symbol: String)] = [
                (L("文本文档 (.txt)", "Plain Text (.txt)"), "txt", "doc.text"),
                (L("Markdown 文档 (.md)", "Markdown (.md)"), "md", "doc.richtext"),
                (L("JSON 文件 (.json)", "JSON (.json)"), "json", "curlybraces"),
                (L("Shell 脚本 (.sh)", "Shell Script (.sh)"), "sh", "terminal")
            ]
            for tpl in templates {
                let item = makeItem(title: tpl.title, symbol: tpl.symbol, action: #selector(newFileAction(_:)))
                item.representedObject = (dir.path, tpl.key)
                sub.addItem(item)
            }
            newItem.submenu = sub
            menu.addItem(newItem)
        }

        return menu
    }

    // MARK: - Actions

    @objc private func openInFinderXAction() {
        let urls = activeItemURLsOrTarget()
        guard !urls.isEmpty else { return }
        openHostURL(host: "open", queryItems: urls.map { URLQueryItem(name: "path", value: $0.path) })
    }

    @objc private func uninstallAppAction() {
        guard let appURL = FIFinderSyncController.default().selectedItemURLs()?.first else { return }
        openHostURL(host: "uninstall", queryItems: [URLQueryItem(name: "path", value: appURL.path)])
    }

    @objc private func openInTerminalAction() {
        guard let dir = resolvedTargetDirectory() else { return }
        openHostURL(host: "terminal", queryItems: [URLQueryItem(name: "path", value: dir.path)])
    }

    @objc private func openInEditorAction() {
        let urls = activeItemURLsOrTarget()
        guard !urls.isEmpty else { return }
        openHostURL(host: "editor", queryItems: urls.map { URLQueryItem(name: "path", value: $0.path) })
    }

    @objc private func copyPathAction() {
        let urls = activeItemURLsOrTarget()
        guard !urls.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(urls.map(\.path).joined(separator: "\n"), forType: .string)
    }

    @objc private func analyzeSpaceAction() {
        guard let dir = resolvedTargetDirectory() else { return }
        openHostURL(host: "space", queryItems: [URLQueryItem(name: "path", value: dir.path)])
    }

    @objc private func newFileAction(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? (String, String) else { return }
        openHostURL(host: "newfile", queryItems: [
            URLQueryItem(name: "dir", value: pair.0),
            URLQueryItem(name: "template", value: pair.1)
        ])
    }

    // MARK: - Helpers

    private func activeItemURLsOrTarget() -> [URL] {
        let controller = FIFinderSyncController.default()
        if let selected = controller.selectedItemURLs(), !selected.isEmpty {
            return selected
        }
        if let target = controller.targetedURL() {
            return [target]
        }
        return []
    }

    private func resolvedTargetDirectory() -> URL? {
        let controller = FIFinderSyncController.default()
        if let single = controller.selectedItemURLs()?.first {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: single.path, isDirectory: &isDir),
               isDir.boolValue,
               !NSWorkspace.shared.isFilePackage(atPath: single.path) {
                return single
            }
            return single.deletingLastPathComponent()
        }
        return controller.targetedURL()
    }

    private func openHostURL(host: String, queryItems: [URLQueryItem]) {
        var components = URLComponents()
        components.scheme = "finderx"
        components.host = host
        components.queryItems = queryItems
        guard let url = components.url else { return }
        NSWorkspace.shared.open(url)
    }

    private func makeItem(title: String, symbol: String, action: Selector?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = action == nil ? nil : self
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
            item.image = img
        }
        return item
    }
}

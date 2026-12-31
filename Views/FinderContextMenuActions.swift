import AppKit

@MainActor
final class FinderContextMenuActions: ContextMenuActionHandler {
    let currentDirectory: URL
    private let openPane: (URL, [URL]) -> FilePaneViewController?

    init(directory: URL, openPane: @escaping (URL, [URL]) -> FilePaneViewController?) {
        currentDirectory = directory
        self.openPane = openPane
    }

    func reveal(_ urls: [URL]) {
        withPane(selecting: urls) { _ in }
    }

    func openItems(_ items: [FileItem]) {
        FileActions.open(items) { FileActions.openInFinder([$0]) }
    }

    func openItem(_ item: FileItem, withApplication appURL: URL) {
        NSWorkspace.shared.open([item.url], withApplicationAt: appURL,
                                configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }

    func quickLookItems(_ items: [FileItem]) {
        withPane(selecting: items.map(\.url)) { $0.quickLookItems(items) }
    }

    func cutItems(_ items: [FileItem]) { FileClipboard.shared.cut(urls: items.map(\.url)) }
    func copyItems(_ items: [FileItem]) { FileClipboard.shared.copy(urls: items.map(\.url)) }

    func copyPaths(_ urls: [URL], namesOnly: Bool) {
        _ = FileActions.copyPaths(urls, namesOnly: namesOnly)
    }

    func pasteIntoDirectory(_ directory: URL) {
        withPane { $0.pasteIntoDirectory(directory) }
    }

    func createNewItem(template: NewFileTemplate, in directory: URL) {
        DispatchQueue.main.async {
            do {
                let created = try FileOperations.createItem(template: template, in: directory)
                NSWorkspace.shared.activateFileViewerSelecting([created])
            } catch {
                NSApp.activate(ignoringOtherApps: true)
                AlertPresenter.showError(title: L("新建失败", "Couldn’t Create Item"), error: error, in: nil)
            }
        }
    }

    func renameItem(_ item: FileItem) {
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = L("重命名“\(item.name)”", "Rename “\(item.name)”")
            alert.addButton(withTitle: L("重命名", "Rename"))
            alert.addButton(withTitle: L("取消", "Cancel"))
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
            field.stringValue = item.name
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
            while alert.runModal() == .alertFirstButtonReturn {
                do {
                    let renamed = try FileOperations.rename(url: item.url, to: field.stringValue)
                    if renamed.path != item.url.path, let identity = try? FileIdentity(renamed) {
                        FileUndoHistory.shared.record(.rename, changes: [
                            FileChange(original: item.url, current: renamed, identity: identity)
                        ])
                        HUDFileResultPresenter.showRename(to: [renamed])
                    }
                    return
                } catch {
                    alert.informativeText = error.localizedDescription
                }
            }
        }
    }

    func batchRenameItems(_ items: [FileItem]) {
        withPane(selecting: items.map(\.url)) { $0.batchRenameItems(items) }
    }

    func compressItems(_ items: [FileItem], immediately: Bool) {
        withPane(selecting: items.map(\.url)) { $0.compressItems(items, immediately: immediately) }
    }

    func extractItems(_ items: [FileItem]) {
        withPane(selecting: items.map(\.url)) { $0.extractItems(items) }
    }

    func previewArchive(_ item: FileItem) {
        withPane(selecting: [item.url]) { $0.previewArchive(item) }
    }

    func uninstallApp(_ item: FileItem) {
        withPane(selecting: [item.url]) { $0.uninstallApp(item) }
    }

    func toggleFavoriteFolder(_ url: URL) {
        SidebarViewController.toggleFavorite(url)
    }

    func moveToTrashItems(_ items: [FileItem]) {
        withPane(selecting: items.map(\.url)) { $0.moveToTrashItems(items) }
    }

    func deletePermanentlyItems(_ items: [FileItem]) {
        withPane(selecting: items.map(\.url)) { $0.deletePermanentlyItems(items) }
    }

    func toggleFinderTag(_ tagName: String, on items: [FileItem]) {
        withPane(selecting: items.map(\.url)) { $0.toggleFinderTag(tagName, on: items) }
    }

    func editFinderTags(on items: [FileItem]) {
        withPane(selecting: items.map(\.url)) { $0.editFinderTags(on: items) }
    }

    func showProperties(for urls: [URL]) {
        DispatchQueue.main.async {
            FileActions.showInfoInFinder(urls)
        }
    }

    func shareItems(_ items: [FileItem]) {
        withPane(selecting: items.map(\.url)) { $0.shareItems(items) }
    }

    private func withPane(selecting items: [URL] = [], _ action: @escaping (FilePaneViewController) -> Void) {
        DispatchQueue.main.async {
            if let pane = self.openPane(self.currentDirectory, items) { action(pane) }
        }
    }
}

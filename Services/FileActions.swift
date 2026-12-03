import AppKit

@MainActor
enum FileActions {
    static let finderURL = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app", isDirectory: true)

    static func open(_ items: [FileItem], navigate: (URL) -> Void) {
        for item in items {
            if item.isNavigableFolder { navigate(item.url) }
            else { NSWorkspace.shared.open(item.url) }
        }
    }

    static func copyPaths(_ urls: [URL], namesOnly: Bool = false) -> String? {
        guard let first = urls.first else { return nil }
        FileOperations.copyPathsToPasteboard(urls, namesOnly: namesOnly)
        if urls.count == 1 {
            let name = namesOnly ? first.lastPathComponent : first.path
            return L("已复制 \(name)", "Copied \(name)")
        }
        return namesOnly
            ? L("已复制 \(urls.count) 个文件名", "Copied \(urls.count) filenames")
            : L("已复制 \(urls.count) 个路径", "Copied \(urls.count) paths")
    }

    static func revealInFinder(_ urls: [URL]) {
        let files = urls.filter(\.isFileURL)
        guard !files.isEmpty else { return }
        let items = NSAppleEventDescriptor.list()
        for (index, url) in files.enumerated() {
            items.insert(NSAppleEventDescriptor(fileURL: url), at: index + 1)
        }
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kAEMiscStandards),
                                           eventID: AEEventID(kAEMakeObjectsVisible),
                                           targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: "com.apple.finder"),
                                           returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(items, forKeyword: AEKeyword(keyDirectObject))
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.appleEvent = event
        NSWorkspace.shared.openApplication(at: finderURL, configuration: configuration, completionHandler: nil)
    }

    static func openInFinder(_ urls: [URL]) {
        NSWorkspace.shared.open(urls, withApplicationAt: finderURL,
                                configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }

    static func openFinderTrash() {
        let script = NSAppleScript(source: "tell application \"Finder\" to open trash\ntell application \"Finder\" to activate")
        var error: NSDictionary?
        if script?.executeAndReturnError(&error) == nil || error != nil {
            let trashURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
            openInFinder([trashURL])
        }
    }

    static func openTerminal(for selectedFolder: FileItem?, fallback: URL) {
        let directory = selectedFolder.flatMap { $0.isNavigableFolder ? $0.url : nil } ?? fallback
        FileOperations.openInTerminal(directory: directory)
    }

    static func promptToCreateItem(template: NewFileTemplate, in directory: URL) -> URL? {
        let alert = NSAlert()
        alert.messageText = "新建\(template.menuTitle)"
        alert.informativeText = "请输入名称："
        alert.addButton(withTitle: "创建")
        alert.addButton(withTitle: "取消")

        let defaultURL = FileOperations.uniqueURL(in: directory, baseName: template.defaultBaseName, ext: template.fileExtension)
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        input.stringValue = defaultURL.lastPathComponent
        alert.accessoryView = input
        alert.window.initialFirstResponder = input

        while alert.runModal() == .alertFirstButtonReturn {
            do {
                return try FileOperations.createItem(template: template, in: directory, customName: input.stringValue)
            } catch {
                alert.informativeText = error.localizedDescription
            }
        }
        return nil
    }
}

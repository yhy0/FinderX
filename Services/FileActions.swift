import AppKit
import Carbon

@MainActor
enum FileActions {
    static let finderURL = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app", isDirectory: true)

    nonisolated private static let appleScriptQueue = DispatchQueue(
        label: "com.local.FinderX.fileActions.applescript",
        qos: .userInitiated
    )

    nonisolated private static let finderInfoScriptSource = """
    on showInfo(targets)
        with timeout of 5 seconds
            tell application id "com.apple.finder"
                repeat with target in targets
                    set {itemPath, linkName} to contents of target
                    set targetItem to POSIX file itemPath as alias
                    if linkName is not "" then
                        set targetItem to item linkName of folder targetItem
                    end if
                    open information window of targetItem
                end repeat
                activate
            end tell
        end timeout
    end showInfo
    """

    static func shouldPreviewArchiveOnOpen(
        _ item: FileItem,
        settings: ArchiveSettings = ArchiveSettings.load(.extract)
    ) -> Bool {
        guard settings.flags.includes(.previewOnOpen),
              !item.isNavigableFolder,
              !item.isDirectory else { return false }
        return LibArchiveEngine.canRead(item.url)
    }

    static func open(
        _ items: [FileItem],
        navigate: (URL) -> Void,
        previewArchive: ((FileItem) -> Void)? = nil
    ) {
        if items.count == 1, let single = items.first, let previewArchive, shouldPreviewArchiveOnOpen(single) {
            previewArchive(single)
            return
        }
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

    static func showInfoInFinder(_ urls: [URL], relativeTo window: NSWindow? = nil) {
        let files = urls.filter(\.isFileURL)
        guard !files.isEmpty else { return }

        let entries: [(path: String, linkName: String)] = files.map { url in
            let isLink = (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
            // 符号链接强转为 AppleScript alias 会自动解引用，改为向 Finder 请求父目录下的具名条目。
            let path = isLink ? url.deletingLastPathComponent().path : url.path
            let linkName = isLink ? url.lastPathComponent.replacingOccurrences(of: ":", with: "/") : ""
            return (path, linkName)
        }
        // AppleScript 跨进程调用移入后台串行队列，避免 Finder 繁忙或超时时冻结主线程长达 5 秒。
        appleScriptQueue.async { [weak window] in
            let targets = NSAppleEventDescriptor.list()
            for (index, entry) in entries.enumerated() {
                let target = NSAppleEventDescriptor.list()
                target.insert(NSAppleEventDescriptor(string: entry.path), at: 1)
                target.insert(NSAppleEventDescriptor(string: entry.linkName), at: 2)
                targets.insert(target, at: index + 1)
            }
            let arguments = NSAppleEventDescriptor.list()
            arguments.insert(targets, at: 1)
            let event = NSAppleEventDescriptor(eventClass: AEEventClass(kASAppleScriptSuite),
                                               eventID: AEEventID(kASSubroutineEvent),
                                               targetDescriptor: nil,
                                               returnID: AEReturnID(kAutoGenerateReturnID),
                                               transactionID: AETransactionID(kAnyTransactionID))
            event.setParam(NSAppleEventDescriptor(string: "showinfo"), forKeyword: AEKeyword(keyASSubroutineName))
            event.setParam(arguments, forKeyword: AEKeyword(keyDirectObject))

            var scriptError: NSDictionary?
            let script = NSAppleScript(source: finderInfoScriptSource)
            if script?.executeAppleEvent(event, error: &scriptError) != nil, scriptError == nil { return }

            let errorNumber = scriptError?[NSAppleScript.errorNumber] as? Int
            let errorMessage = scriptError?[NSAppleScript.errorMessage] as? String
            DispatchQueue.main.async {
                let alert = NSAlert()
                alert.messageText = L("无法打开访达简介", "Couldn’t Open Finder Get Info")
                if errorNumber == Int(errAEEventNotPermitted) {
                    alert.informativeText = L("请在系统设置的「隐私与安全性 → 自动化」中允许 Finder X 控制访达。",
                                              "Allow Finder X to control Finder under Privacy & Security → Automation in System Settings.")
                } else if let errorMessage {
                    alert.informativeText = errorMessage
                }
                alert.addButton(withTitle: L("好", "OK"))
                if window == nil { NSApp.activate(ignoringOtherApps: true) }
                AlertPresenter.present(alert, in: window)
            }
        }
    }

    static func openFinderTrash() {
        appleScriptQueue.async {
            let script = NSAppleScript(source: "tell application \"Finder\" to open trash\ntell application \"Finder\" to activate")
            var error: NSDictionary?
            if script?.executeAndReturnError(&error) == nil || error != nil {
                DispatchQueue.main.async {
                    let trashURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
                    openInFinder([trashURL])
                }
            }
        }
    }

    static func openTerminal(for selectedFolder: FileItem?, fallback: URL) {
        let directory = selectedFolder.flatMap { $0.isNavigableFolder ? $0.url : nil } ?? fallback
        FileOperations.openInTerminal(directory: directory)
    }

    static func promptToCreateItem(template: NewFileTemplate, in directory: URL) -> URL? {
        let alert = NSAlert()
        alert.messageText = L("新建\(template.menuTitle)", "New \(template.menuTitle)")
        alert.informativeText = L("请输入名称：", "Enter a name:")
        alert.addButton(withTitle: L("创建", "Create"))
        alert.addButton(withTitle: L("取消", "Cancel"))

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

import AppKit
import Foundation

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var mainWindowController: MainWindowController?
    private var singlePaneWindows: [SinglePaneWindowController] = []
    private static var allowNativeFinderUntil: Date = .distantPast

    static func temporarilyAllowNativeFinder(seconds: TimeInterval = 5.0) {
        allowNativeFinderUntil = Date().addingTimeInterval(seconds)
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        let appleEventManager = NSAppleEventManager.shared()
        let revealSelector = #selector(handleRevealAppleEvent(_:withReplyEvent:))
        // Primary macOS "Reveal / Show in Finder" event sent by NSWorkspace.activateFileViewerSelecting(_:),
        // NSWorkspace.selectFile(_:inFileViewerRootedAtPath:), and `open -R`: 'misc' / 'mvis' (kAEMakeObjectsVisible)
        appleEventManager.setEventHandler(
            self,
            andSelector: revealSelector,
            forEventClass: AEEventClass(0x6D697363), // 'misc'
            andEventID: AEEventID(0x6D766973)        // 'mvis'
        )
        // AppleScript / secondary selection event: 'misc' / 'slct' (kAESelect)
        appleEventManager.setEventHandler(
            self,
            andSelector: revealSelector,
            forEventClass: AEEventClass(0x6D697363), // 'misc'
            andEventID: AEEventID(0x736C6374)        // 'slct'
        )
        // Legacy Finder reveal event: 'fndr' / 'fvis'
        appleEventManager.setEventHandler(
            self,
            andSelector: revealSelector,
            forEventClass: AEEventClass(0x666E6472), // 'fndr'
            andEventID: AEEventID(0x66766973)        // 'fvis'
        )
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        applyAppearance()
        NotificationCenter.default.addObserver(
            self, selector: #selector(applyAppearance), name: .appSettingsDidChange, object: nil
        )
        let controller = MainWindowController()
        self.mainWindowController = controller
        setupMainMenu()
        controller.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        AppUpdater.shared.start()

        if !AppSettings.shared.hasCompletedOnboarding {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                OnboardingWindowController.shared.present()
            }
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(anotherAppDidActivate(_:)),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc private func applyAppearance() {
        let name = AppSettings.shared.appearance.appearanceName
        guard NSApp.appearance?.name != name else { return }
        NSApp.appearance = name.flatMap { NSAppearance(named: $0) }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        AppUpdater.shared.checkIfDue()
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppUpdater.shared.shutdown()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    /// Handles macOS "Show/Reveal in Finder" AppleEvents ('misc'/'mvis', 'misc'/'slct', 'fndr'/'fvis').
    @objc private func handleRevealAppleEvent(_ event: NSAppleEventDescriptor, withReplyEvent replyEvent: NSAppleEventDescriptor) {
        guard let direct = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)) else { return }
        let urls = Self.extractFileURLs(from: direct)
        guard !urls.isEmpty else { return }
        openExternalURLs(urls, revealSelection: true)
    }

    private static func extractFileURLs(from descriptor: NSAppleEventDescriptor) -> [URL] {
        if descriptor.descriptorType == typeAEList {
            var result: [URL] = []
            let count = descriptor.numberOfItems
            if count > 0 {
                for index in 1...count {
                    if let item = descriptor.atIndex(index) {
                        result.append(contentsOf: extractFileURLs(from: item))
                    }
                }
            }
            return result
        }
        if let url = extractSingleFileURL(from: descriptor) {
            return [url]
        }
        if descriptor.descriptorType == typeObjectSpecifier,
           let keyData = descriptor.paramDescriptor(forKeyword: AEKeyword(keyAEKeyData)) {
            return extractFileURLs(from: keyData)
        }
        return []
    }

    private static func extractSingleFileURL(from descriptor: NSAppleEventDescriptor) -> URL? {
        if let coerced = descriptor.coerce(toDescriptorType: typeFileURL),
           let url = URL(dataRepresentation: coerced.data, relativeTo: nil) {
            return url.standardizedFileURL
        }
        if let str = descriptor.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !str.isEmpty {
            if str.hasPrefix("file://"), let url = URL(string: str) {
                return url.standardizedFileURL
            }
            if str.hasPrefix("/") {
                return URL(fileURLWithPath: str).standardizedFileURL
            }
        }
        return nil
    }

    /// Handles folders/files opened via macOS NSFileViewer (e.g., Chrome "Show in Finder", `open .`).
    /// Never hijacks macOS Trash: forwards Trash directly to native Finder.
    func application(_ application: NSApplication, open urls: [URL]) {
        openExternalURLs(urls, revealSelection: false)
    }

    private func openExternalURLs(_ urls: [URL], revealSelection: Bool) {
        guard !urls.isEmpty else { return }
        let trashPath = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash").standardizedFileURL.path
        if let first = urls.first,
           first.standardizedFileURL.path == trashPath || first.path.contains("/.Trashes") {
            Self.temporarilyAllowNativeFinder()
            let finderURL = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
            NSWorkspace.shared.open(urls, withApplicationAt: finderURL, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
            return
        }

        // Group incoming URLs by target directory so revealing multiple files in the same folder
        // opens a single dedicated window with all of them selected.
        var groupedDirectories: [URL] = []
        var selectionsByDir: [URL: [URL]] = [:]

        for rawURL in urls {
            let url = rawURL.standardizedFileURL
            var isDir: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
            let isPackage = NSWorkspace.shared.isFilePackage(atPath: url.path)

            let targetDir: URL
            let itemToSelect: URL?
            if !revealSelection && exists && isDir.boolValue && !isPackage {
                targetDir = url
                itemToSelect = nil
            } else {
                let parent = url.deletingLastPathComponent().standardizedFileURL
                if parent == url {
                    targetDir = url
                    itemToSelect = nil
                } else {
                    targetDir = parent
                    itemToSelect = url
                }
            }

            if selectionsByDir[targetDir] == nil {
                groupedDirectories.append(targetDir)
                selectionsByDir[targetDir] = []
            }
            if let itemToSelect {
                selectionsByDir[targetDir]?.append(itemToSelect)
            }
        }

        if AppSettings.shared.openExternalPathsInSinglePane {
            for dir in groupedDirectories {
                openSinglePaneWindow(directory: dir, selecting: selectionsByDir[dir] ?? [])
            }
        } else if let firstDir = groupedDirectories.first {
            openInMainWorkspace(directory: firstDir, selecting: selectionsByDir[firstDir] ?? [])
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    private func openInMainWorkspace(directory: URL, selecting selection: [URL]) {
        showMainWorkspace()
        mainWindowController?.quadGridVC.activePane.navigate(to: directory, selecting: selection)
        mainWindowController?.quadGridVC.activePane.focusTable()
    }

    private func openSinglePaneWindow(directory: URL, selecting selection: [URL]) {
        let stdDir = directory.standardizedFileURL
        if let existing = singlePaneWindows.first(where: { $0.pane.currentDirectory.standardizedFileURL == stdDir }) {
            existing.reveal(directory: stdDir, selecting: selection)
            return
        }

        let controller = SinglePaneWindowController(
            directory: stdDir,
            selecting: selection,
            cascadeIndex: singlePaneWindows.count
        )
        controller.onClose = { [weak self] closed in
            self?.singlePaneWindows.removeAll { $0 === closed }
        }
        controller.onOpenMainWorkspace = { [weak self] in
            self?.showMainWorkspace()
        }
        singlePaneWindows.append(controller)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        controller.pane.focusTable()
    }

    private func showMainWorkspace() {
        if mainWindowController == nil {
            let controller = MainWindowController()
            self.mainWindowController = controller
            controller.showWindow(nil)
        }
        mainWindowController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private enum FinderHandoffResult {
        case none
        case trash
        case location(directory: URL, selection: [URL])
    }

    /// Captures and closes Finder's frontmost folder window (if any) so apps that still reveal
    /// paths in native Finder seamlessly hand off the exact directory and selected item(s) to Finder X.
    private static func captureAndCloseFrontFinderWindow() -> FinderHandoffResult {
        let source = """
        tell application "Finder"
            if (count of Finder windows) = 0 then return ""
            set w to front Finder window
            set t to target of w
            try
                if class of t is trash-object then return "TRASH"
            end try
            set dirPath to ""
            try
                set dirPath to POSIX path of (t as alias)
            end try
            if dirPath is "" then return ""
            if dirPath contains "/.Trash" or dirPath contains "/.Trashes" then return "TRASH"
            set selPaths to ""
            try
                set selItems to selection
                repeat with s in selItems
                    try
                        set p to POSIX path of (s as alias)
                        if selPaths is "" then
                            set selPaths to p
                        else
                            set selPaths to selPaths & linefeed & p
                        end if
                    end try
                end repeat
            end try
            try
                close w
            end try
            return "DIR:" & dirPath & linefeed & selPaths
        end tell
        """
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source),
              let raw = script.executeAndReturnError(&error).stringValue,
              error == nil,
              !raw.isEmpty else {
            return .none
        }
        if raw == "TRASH" {
            return .trash
        }
        let lines = raw.components(separatedBy: .newlines).filter { !$0.isEmpty }
        guard let firstLine = lines.first, firstLine.hasPrefix("DIR:") else {
            return .none
        }
        let dirPath = String(firstLine.dropFirst(4))
        guard !dirPath.isEmpty else { return .none }
        let directory = URL(fileURLWithPath: dirPath).standardizedFileURL
        let selection = lines.dropFirst().map { URL(fileURLWithPath: $0).standardizedFileURL }
        return .location(directory: directory, selection: selection)
    }

    @objc private func anotherAppDidActivate(_ note: Notification) {
        guard AppSettings.shared.autoSwitchFromFinder,
              Date() > Self.allowNativeFinderUntil,
              let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.bundleIdentifier == "com.apple.finder" else {
            return
        }
        handleFinderActivation(finderApp: app, attempt: 0)
    }

    private func handleFinderActivation(finderApp: NSRunningApplication, attempt: Int) {
        let delay: TimeInterval = (attempt == 0) ? 0.03 : 0.09
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self,
                  AppSettings.shared.autoSwitchFromFinder,
                  Date() > Self.allowNativeFinderUntil else { return }

            switch Self.captureAndCloseFrontFinderWindow() {
            case .trash:
                // Never hijack Trash — let native Finder stay in front.
                return
            case .location(let directory, let selection):
                finderApp.hide()
                if AppSettings.shared.openExternalPathsInSinglePane {
                    self.openSinglePaneWindow(directory: directory, selecting: selection)
                } else {
                    self.openInMainWorkspace(directory: directory, selecting: selection)
                }
                NSApp.activate(ignoringOtherApps: true)
            case .none:
                if attempt == 0 {
                    self.handleFinderActivation(finderApp: finderApp, attempt: 1)
                    return
                }
                let targetWindow = NSApp.keyWindow ?? self.mainWindowController?.window ?? self.singlePaneWindows.last?.window
                targetWindow?.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App Menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: L("关于 Finder X", "About Finder X"), action: #selector(menuAbout), keyEquivalent: "")
        appMenu.addItem(withTitle: L("检查更新…", "Check for Updates…"), action: #selector(menuCheckUpdates), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "设置...", action: #selector(menuOpenSettings), keyEquivalent: ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏 Finder X", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "隐藏其他", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "全部显示", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出 Finder X", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // File Menu
        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: "文件")
        fileMenu.addItem(withTitle: "新建文件夹", action: #selector(menuNewFolder), keyEquivalent: "n")
        fileMenu.addItem(withTitle: "新建文本文档 (.txt)", action: #selector(menuNewTextFile), keyEquivalent: "")
        fileMenu.addItem(.separator())
        let spotlightItem = fileMenu.addItem(withTitle: "聚焦搜索...", action: #selector(menuSpotlightSearch), keyEquivalent: "f")
        spotlightItem.keyEquivalentModifierMask = [.command, .shift]
        fileMenu.addItem(withTitle: L("显示简介", "Get Info"), action: #selector(FileOutlineView.showInformation(_:)), keyEquivalent: "i")
        fileMenu.addItem(withTitle: "刷新当前分区", action: #selector(menuRefresh), keyEquivalent: "r")
        fileMenu.addItem(withTitle: "在终端中打开", action: #selector(menuOpenTerminal), keyEquivalent: "t")
        fileMenu.addItem(withTitle: "在编辑器打开", action: #selector(menuOpenEditor), keyEquivalent: "e")
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        // Edit Menu
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        let copyPathItem = editMenu.addItem(withTitle: "复制路径 (Copy Path)", action: #selector(menuCopyPath), keyEquivalent: "c")
        copyPathItem.keyEquivalentModifierMask = [.command, .option]
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // View Menu
        let viewMenuItem = NSMenuItem()
        let viewMenu = NSMenu(title: "显示")
        viewMenu.addItem(withTitle: "显示/隐藏侧边栏", action: #selector(menuToggleSidebar), keyEquivalent: "s")
        if let mainWindowController {
            let layoutItem = NSMenuItem(title: L("工作区布局", "Workspace Layout"), action: nil, keyEquivalent: "")
            layoutItem.submenu = mainWindowController.makeWorkspaceLayoutMenu()
            viewMenu.addItem(layoutItem)
        }
        viewMenu.addItem(withTitle: L("均分当前布局", "Equalize Current Layout"), action: #selector(menuEqualSplit), keyEquivalent: "0")
        let hiddenItem = viewMenu.addItem(withTitle: "显示/隐藏隐藏文件", action: #selector(menuToggleHidden), keyEquivalent: ".")
        hiddenItem.keyEquivalentModifierMask = [.command, .shift]
        viewMenuItem.submenu = viewMenu
        mainMenu.addItem(viewMenuItem)

        // Go Menu
        let goMenuItem = NSMenuItem()
        let goMenu = NSMenu(title: "前往")
        goMenu.addItem(withTitle: "后退", action: #selector(menuGoBack), keyEquivalent: "[")
        goMenu.addItem(withTitle: "前进", action: #selector(menuGoForward), keyEquivalent: "]")
        goMenu.addItem(withTitle: "上级目录", action: #selector(menuGoUp), keyEquivalent: String(UnicodeScalar(NSUpArrowFunctionKey)!))
        goMenu.addItem(withTitle: "编辑路径栏", action: #selector(menuEditPath), keyEquivalent: "l")
        goMenuItem.submenu = goMenu
        mainMenu.addItem(goMenuItem)

        NSApp.mainMenu = mainMenu
    }

    private var activeSinglePaneWindow: SinglePaneWindowController? {
        NSApp.keyWindow?.windowController as? SinglePaneWindowController
    }

    private var activePane: FilePaneViewController? {
        if let single = activeSinglePaneWindow {
            return single.pane
        }
        if let main = NSApp.keyWindow?.windowController as? MainWindowController {
            return main.quadGridVC.activePane
        }
        return mainWindowController?.quadGridVC.activePane ?? singlePaneWindows.last?.pane
    }

    @objc private func menuOpenSettings() {
        SettingsWindowController.shared.showSettings()
    }

    @objc private func menuNewFolder() {
        guard let pane = activePane else { return }
        pane.createNewItem(template: .folder, in: pane.currentDirectory)
    }

    @objc private func menuNewTextFile() {
        guard let pane = activePane else { return }
        pane.createNewItem(template: .plainText, in: pane.currentDirectory)
    }

    @objc private func menuSpotlightSearch() {
        if let single = activeSinglePaneWindow {
            single.openSpotlightSearchAction()
        } else {
            mainWindowController?.openSpotlightSearchAction()
        }
    }

    @objc private func menuRefresh() { activePane?.refreshDirectory() }

    @objc private func menuOpenTerminal() {
        if let single = activeSinglePaneWindow {
            single.openTerminalAction()
        } else {
            mainWindowController?.openTerminalAction()
        }
    }

    @objc private func menuOpenEditor() {
        if let single = activeSinglePaneWindow {
            single.openEditorAction()
        } else {
            mainWindowController?.openEditorAction()
        }
    }

    @objc private func menuCopyPath() {
        if let single = activeSinglePaneWindow {
            single.copyPathAction()
        } else {
            mainWindowController?.copyPathAction()
        }
    }

    @objc private func menuToggleSidebar() {
        if let single = activeSinglePaneWindow {
            single.toggleSidebarAction()
        } else {
            mainWindowController?.toggleSidebarAction()
        }
    }

    @objc private func menuAbout() { SettingsWindowController.shared.showAbout() }
    @objc private func menuCheckUpdates() { SettingsWindowController.shared.showAbout(checkForUpdates: true) }

    @objc private func menuEqualSplit() { mainWindowController?.equalSplitAction() }

    @objc private func menuToggleHidden() {
        if let single = activeSinglePaneWindow {
            single.toggleHiddenAction()
        } else {
            activePane?.toggleHiddenFiles()
        }
    }

    @objc private func menuGoBack() { activePane?.goBack() }
    @objc private func menuGoForward() { activePane?.goForward() }
    @objc private func menuGoUp() { activePane?.goUp() }
    @objc private func menuEditPath() { activePane?.beginEditingPathBar() }
}

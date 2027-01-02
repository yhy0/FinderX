import AppKit
import Foundation

extension Notification.Name {
    static let finderXReclaimTransientMemory = Notification.Name("FinderXReclaimTransientMemory")
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation, NSMenuDelegate {
    static weak var shared: AppDelegate?
    private var mainWindowController: MainWindowController?
    private var singlePaneWindows: [SinglePaneWindowController] = []
    private weak var lastFocusedBrowserWindow: NSWindow?
    private var statusItem: NSStatusItem?
    private let controlCenter = FinderXControlCenter()
    private var appliedMenuLanguage: AppLanguage = AppSettings.shared.language
    private var memoryPressureSource: DispatchSourceMemoryPressure?
    private var effectiveAppearanceObservation: NSKeyValueObservation?
    private var backgroundReclaimWork: DispatchWorkItem?
    private var registeredClipboardHotKey: ClipboardShortcut?
    private var registeredSpotlightHotKey: ClipboardShortcut?
    private var hasFinishedLaunching = false
    private var isSessionOrScreenInactive = false
    private var workspaceSessionTokens: [NSObjectProtocol] = []
    private var lastAppliedEffectiveDark: Bool?
    private var textNavigationKeyMonitor: Any?

    func applicationWillFinishLaunching(_ notification: Notification) {
        Self.shared = self
        NotificationCenter.default.addObserver(self, selector: #selector(browserWindowDidBecomeKey(_:)),
                                               name: NSWindow.didBecomeKeyNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(browserWindowWillClose(_:)),
                                               name: NSWindow.willCloseNotification, object: nil)
        applyAppearance()
        let appleEventManager = NSAppleEventManager.shared()
        let revealSelector = #selector(handleRevealAppleEvent(_:withReplyEvent:))
        // Explicit Reveal Apple Events carry the selection intent. NSFileViewer can also use Open Documents.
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
        DynamicIslandHUD.shared.recoverOrphanedNativeActivities()
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "unknown"
        DebugLog.info("Lifecycle", "Finder X launched (v\(ver) build=\(build), macOS \(ProcessInfo.processInfo.operatingSystemVersionString))")
        DebugLog.syncRuntimeMonitoring()
        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsDidChange(_:)), name: .appSettingsDidChange, object: nil
        )
        for name in [DynamicIslandHUD.didBecomeIdle, TransferWindowController.didBecomeIdle] {
            NotificationCenter.default.addObserver(self, selector: #selector(indexReminderOpportunity(_:)), name: name, object: nil)
        }
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(systemThemeDidChange),
            name: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil
        )
        effectiveAppearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.new]) { _, _ in
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .appEffectiveAppearanceDidChange, object: nil)
            }
        }
        if mainWindowController == nil { setupMainMenu() }
        NSApp.servicesProvider = self

        // 第 1 档（同步立即）：核心菜单、热键、状态栏与系统级监听，确保首帧主窗口零阻塞快速点亮。
        let shelfHotKey = ClipboardShortcut(
            modifiersRawValue: NSEvent.ModifierFlags([.option, .shift]).rawValue,
            keyCode: 1,
            displayKey: "S"
        )
        _ = GlobalHotKeyService.shared.register(key: "file_shelf", shortcut: shelfHotKey) {
            FileShelfController.shared.toggle()
        }
        syncSpotlightAndWindowRuntime()
        updateStatusItemVisibility()
        installMemoryPressureResponder()
        installSessionStateObservers()
        installTextNavigationKeyMonitor()
        hasFinishedLaunching = true

        // 第 2 档（~0.15s 错峰）：拉起高频交互浮层与窗口/桌面增强服务，避开首帧布局争抢主线程。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self else { return }
            FinderRightClickMenu.shared.openPane = { [weak self] directory, selection in
                self?.openFinderMenuPane(directory: directory, selecting: selection)
            }
            FinderRightClickMenu.shared.refresh()
            Task { await DefaultFileViewer.shared.startCompatibilityRouting() }
            FileDialogCompanionService.shared.syncRunningState()
            ActiveFoldersService.shared.syncRunningState()
            DockClickMinimizeService.shared.syncRunningState()
            SpatialNativeDockVisibility.shared.recoverAtStartup()
            SpatialDockController.shared.syncRunningState()
            AppInputSourceService.shared.syncRunningState()
            DesktopWidgetsController.shared.onOpenSpaceCleanup = { [weak self] url in
                guard let self else { return }
                self.showMainWorkspace()
                self.mainWorkspace().tabHostVC.showSpaceTab(for: url)
            }
            DesktopWidgetsController.shared.onOpenDirectory = { [weak self] dir, sel in
                _ = self?.openFinderMenuPane(directory: dir, selecting: sel)
            }
            DesktopWidgetsController.shared.refresh()
            ClipboardDrawerController.shared.onRevealFileInFinderX = { [weak self] dir, sel in
                _ = self?.openFinderMenuPane(directory: dir, selecting: sel)
            }
            FileShelfController.shared.onRevealInFinderX = { [weak self] dir, sel in
                _ = self?.openFinderMenuPane(directory: dir, selecting: sel)
            }
            FileShelfController.shared.startGlobalTriggers()
            ShelfAutoCaptureService.shared.start()
            SystemHUDMonitorService.shared.start()
            self.syncClipboardRuntime()
            SpatialDockController.shared.runOwnedExternalPinQAIfRequested()
        }

        // 第 3 档（~1.0s 错峰）：拉起低优先级后台常驻监控与更新服务，平滑分散冷启动 CPU 峰值。
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            MenuBarExtrasHideController.shared.startRemovalWatcher()
            if AppSettings.shared.menuBarExtrasHideOriginalIcons {
                MenuBarExtrasDiscovery.scan { descriptors in
                    DispatchQueue.main.async {
                        guard AppSettings.shared.menuBarExtrasHideOriginalIcons else { return }
                        _ = MenuBarExtrasHideController.shared.syncHidden(bundleIDs: descriptors.map(\.bundleID))
                    }
                }
            } else {
                _ = MenuBarExtrasHideController.shared.recoverLedgerOnLaunchIfNeeded(hideSwitchEnabled: false)
            }
            DeveloperIndexGuardService.shared.syncRunningState()
            GlobalInputStatsService.shared.syncRunningState()
            LLMQuotaService.shared.syncRunningState()
            SystemMonitorService.shared.activateSavedFanControlIfNeeded()
            BatteryGuardService.shared.start()
            BluetoothPresenceService.shared.syncRunningState()
            AppUpdater.shared.start()
            PermissionManager.checkAndPromptIfStaleAfterUpgrade()
        }
    }

    private func installMemoryPressureResponder() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            self.reclaimTransientMemory()
            DebugLog.info("Memory", "Flushed caches in response to macOS memory pressure")
        }
        source.resume()
        memoryPressureSource = source
    }

    private func installSessionStateObservers() {
        let ws = NSWorkspace.shared.notificationCenter
        let sleepNames: [NSNotification.Name] = [
            NSWorkspace.willSleepNotification,
            NSWorkspace.screensDidSleepNotification,
            NSWorkspace.sessionDidResignActiveNotification
        ]
        let wakeNames: [NSNotification.Name] = [
            NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidWakeNotification,
            NSWorkspace.sessionDidBecomeActiveNotification
        ]
        for name in sleepNames {
            let token = ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isSessionOrScreenInactive = true
                    DeveloperIndexGuardService.shared.setReminderSessionActive(false)
                }
            }
            workspaceSessionTokens.append(token)
        }
        for name in wakeNames {
            let token = ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isSessionOrScreenInactive = false
                    DeveloperIndexGuardService.shared.setReminderSessionActive(true)
                }
            }
            workspaceSessionTokens.append(token)
        }
    }

    /// Maps Home / End (and Shift/Cmd/Ctrl combinations) to caret navigation in all editable text
    /// fields across the app (rename, path bar, filter, search, dialog companion bar, sheets, etc.).
    /// AppKit defaults Home/End to scrollToBeginningOfDocument:/scrollToEndOfDocument:, which does
    /// not move the cursor in single-line fields and scrolls parent lists during inline rename.
    private func installTextNavigationKeyMonitor() {
        guard textNavigationKeyMonitor == nil else { return }
        textNavigationKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // 115 = Home (NSHomeFunctionKey), 119 = End (NSEndFunctionKey)
            guard event.keyCode == 115 || event.keyCode == 119 else { return event }
            guard let window = event.window ?? NSApp.keyWindow,
                  let textView = window.firstResponder as? NSTextView,
                  textView.isEditable,
                  !textView.hasMarkedText() else {
                return event
            }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            let isHome = (event.keyCode == 115)
            switch flags {
            case []:
                if isHome {
                    textView.moveToBeginningOfLine(nil)
                } else {
                    textView.moveToEndOfLine(nil)
                }
                return nil
            case .shift:
                if isHome {
                    textView.moveToBeginningOfLineAndModifySelection(nil)
                } else {
                    textView.moveToEndOfLineAndModifySelection(nil)
                }
                return nil
            case .command, .control:
                if isHome {
                    textView.moveToBeginningOfDocument(nil)
                } else {
                    textView.moveToEndOfDocument(nil)
                }
                return nil
            case [.command, .shift], [.control, .shift]:
                if isHome {
                    textView.moveToBeginningOfDocumentAndModifySelection(nil)
                } else {
                    textView.moveToEndOfDocumentAndModifySelection(nil)
                }
                return nil
            default:
                return event
            }
        }
    }

    private func reclaimTransientMemory() {
        FileThumbnailLoader.clearCache()
        FileItem.clearIconCache()
        ClipboardImageThumbnailCache.clear()
        FileShelfController.clearIconCache()
        StorybookPetRenderer.clearThumbnailCache()
        PixelPetSpriteComposer.clearThumbnailCache()
        PixelPetPanel.releaseOffscreenRenderCache()
        AgentHubService.clearPromptCache()
        CodeHighlighter.shared.releaseIdleContext()
        FolderSizeCalculator.shared.pruneExpired()
        ClipboardDatabase.shared.releaseMemory()
        URLCache.shared.removeAllCachedResponses()
        NotificationCenter.default.post(name: .finderXReclaimTransientMemory, object: nil)
    }

    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
        // 若本次是由系统登录项（Launch at Login）在开机时自动拉起，且已开启任意后台常驻能力，则静默后台就绪不主动弹窗打扰
        if isLaunchedAsLoginItemEvent() && hasActiveBackgroundCapability {
            return true
        }
        showMainWorkspace()
        if !AppSettings.shared.hasCompletedOnboarding {
            DispatchQueue.main.async {
                OnboardingWindowController.shared.present()
            }
        }
        return true
    }

    private var hasActiveBackgroundCapability: Bool {
        let s = AppSettings.shared
        return s.clipboardEnabled || s.desktopWidgetsEnabled || s.showPixelPet || s.showMenuBarIcon || s.replacesFinderContextMenu || s.fileDialogCompanionEnabled || s.dockClickMinimizeEnabled || s.dockHoverWindowListEnabled || s.spatialDockEnabled || s.appInputSourceAutoSwitchEnabled || s.presenceEnabled
    }

    private func isLaunchedAsLoginItemEvent() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventClass == AEEventClass(kCoreEventClass),
              event.eventID == AEEventID(kAEOpenApplication),
              let prop = event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))
        else {
            return false
        }
        return prop.typeCodeValue == DescType(0x6C676974) // keyAELaunchedAsLogInItem ('lgit')
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if flag { return true }
        _ = applicationOpenUntitledFile(sender)
        return false
    }

    deinit {
        effectiveAppearanceObservation?.invalidate()
        DistributedNotificationCenter.default().removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func settingsDidChange(_ note: Notification) {
        if note.affectsSettings(.appearance) { applyAppearance() }
        if note.affectsSettings(.showMenuBarIcon, .language) { updateStatusItemVisibility() }
        if note.affectsSettings(.clipboardEnabled, .clipboardHotKey) { syncClipboardRuntime() }
        if note.affectsSettingsDomain(.spotlight) { syncSpotlightAndWindowRuntime() }
        if note.affectsSettings(.developerIndexGuardEnabled, .developerIndexGuardRoots) { DeveloperIndexGuardService.shared.syncRunningState() }
        if note.affectsSettings(.dynamicIslandHUDEnabled, .notchControlCenterHoverEnabled) { controlCenter.sync() }
        if note.affectsSettings(.externalDisplayDeepDimmingEnabled) { controlCenter.syncDeepDimming() }
        if note.affectsSettings(.dynamicIslandHUDEnabled), !AppSettings.shared.dynamicIslandHUDEnabled {
            DynamicIslandHUD.shared.dismissImmediately()
        }
        if note.affectsSettings(.developerIndexGuardNotificationsEnabled, .dynamicIslandHUDEnabled) {
            DeveloperIndexGuardService.shared.refreshDiscoveryReminder()
        }
        if note.affectsSettings(.inputStatsEnabled, .showPixelPet) { GlobalInputStatsService.shared.syncRunningState() }
        if note.affectsSettingsDomain(.quota) { LLMQuotaService.shared.syncRunningState() }
        if note.affectsSettingsDomain(.fileDialog) {
            FileDialogCompanionService.shared.syncRunningState()
            ActiveFoldersService.shared.syncRunningState()
        }
        if note.affectsSettingsDomain(.dock) {
            DockClickMinimizeService.shared.syncRunningState()
            SpatialDockController.shared.syncRunningState()
        }
        if note.affectsSettingsDomain(.inputSource) { AppInputSourceService.shared.syncRunningState() }
        if note.affectsSettingsDomain(.presence) { BluetoothPresenceService.shared.syncRunningState() }
        if note.affectsSettingsDomain(.debug) { DebugLog.syncRuntimeMonitoring() }
        if note.affectsSettingsDomain(.language), AppSettings.shared.language != appliedMenuLanguage {
            appliedMenuLanguage = AppSettings.shared.language
            setupMainMenu()
        }
    }

    @objc private func indexReminderOpportunity(_ notification: Notification) {
        DeveloperIndexGuardService.shared.flushDiscoveryReminder()
    }

    private func syncClipboardRuntime() {
        ClipboardMonitorService.shared.startIfEnabled()
        if AppSettings.shared.clipboardEnabled {
            let desiredHotKey = AppSettings.shared.clipboardHotKey
            if registeredClipboardHotKey != desiredHotKey {
                if GlobalHotKeyService.shared.register(key: "clipboard_drawer", shortcut: desiredHotKey, handler: {
                    ClipboardDrawerController.shared.toggle()
                }) {
                    registeredClipboardHotKey = desiredHotKey
                }
            }
        } else {
            if registeredClipboardHotKey != nil {
                GlobalHotKeyService.shared.unregister(key: "clipboard_drawer")
                registeredClipboardHotKey = nil
            }
        }
    }

    private func syncSpotlightAndWindowRuntime() {
        SpotlightSearchPanel.shared.onNavigateToURL = { [weak self] url, isDir in
            guard let self else { return }
            let dir = isDir ? url : url.deletingLastPathComponent()
            let sel = isDir ? [] : [url]
            _ = self.openInMainWorkspace(directory:dir,selecting:sel,countExplicitDirectoryOpen:isDir)
        }
        WindowManagementService.shared.onBringFinderXWindow = { [weak self] in
            guard let self else { return nil }
            self.showMainWorkspace()
            return self.mainWindowController?.window
        }
        if AppSettings.shared.spotlightGlobalHotKeyEnabled {
            let desired = AppSettings.shared.spotlightHotKey
            if registeredSpotlightHotKey != desired {
                if GlobalHotKeyService.shared.register(key: "spotlight_command_palette", shortcut: desired, handler: {
                    SpotlightSearchPanel.shared.toggleGlobal()
                }) {
                    registeredSpotlightHotKey = desired
                }
            }
        } else if registeredSpotlightHotKey != nil {
            GlobalHotKeyService.shared.unregister(key: "spotlight_command_palette")
            registeredSpotlightHotKey = nil
        }
        WindowManagementService.shared.syncRunningState()
    }

    private func resolvedEffectiveDark(for appearance: AppAppearance) -> Bool {
        switch appearance {
        case .dark: return true
        case .light: return false
        case .system: return UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        }
    }

    @objc private func applyAppearance() {
        let mode = AppSettings.shared.appearance
        let name = mode.appearanceName
        let desired = name.flatMap { NSAppearance(named: $0) }
        let wasDark = lastAppliedEffectiveDark ?? (NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
        let willBeDark = resolvedEffectiveDark(for: mode)

        let performApply = {
            if NSApp.appearance?.name != name {
                NSApp.appearance = desired
            }
            self.lastAppliedEffectiveDark = willBeDark
            self.refreshAllWindowsAppearance()
            NotificationCenter.default.post(name: .appEffectiveAppearanceDidChange, object: nil)
        }

        if hasFinishedLaunching && wasDark != willBeDark {
            AppearanceTransitionAnimator.transition(toDark: willBeDark, applyChanges: performApply)
        } else {
            AppearanceTransitionAnimator.clearPendingOrigin()
            performApply()
        }
    }

    @objc private func systemThemeDidChange() {
        guard AppSettings.shared.appearance == .system else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, AppSettings.shared.appearance == .system else { return }
            let wasDark = self.lastAppliedEffectiveDark ?? (NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
            let willBeDark = self.resolvedEffectiveDark(for: .system)
            let performApply = {
                if NSApp.appearance != nil {
                    NSApp.appearance = nil
                }
                self.lastAppliedEffectiveDark = willBeDark
                self.refreshAllWindowsAppearance()
                NotificationCenter.default.post(name: .appEffectiveAppearanceDidChange, object: nil)
            }
            // Skip expensive Retina snapshot crossfade when app is backgrounded or screen is locked/asleep
            // (e.g. macOS sunrise/sunset automatic Dark/Light switch).
            if self.hasFinishedLaunching && wasDark != willBeDark && NSApp.isActive && !self.isSessionOrScreenInactive {
                AppearanceTransitionAnimator.transition(toDark: willBeDark, applyChanges: performApply)
            } else {
                AppearanceTransitionAnimator.clearPendingOrigin()
                performApply()
            }
        }
    }

    private func refreshAllWindowsAppearance() {
        controlCenter.updateIcon(force: true)
        for window in NSApp.windows {
            if window.appearance != nil {
                window.appearance = nil
            }
            guard window.isVisible else { continue }
            window.invalidateShadow()
            window.viewsNeedDisplay = true
            window.contentView?.needsDisplay = true
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        DeveloperIndexGuardService.shared.flushDiscoveryReminder()
        backgroundReclaimWork?.cancel()
        backgroundReclaimWork = nil
        PermissionManager.recordGrantedPermissionsSnapshot()
        FinderRightClickMenu.shared.refresh()
        FileDialogCompanionService.shared.syncRunningState()
        DockClickMinimizeService.shared.syncRunningState()
        SpatialDockController.shared.syncRunningState()
        AppInputSourceService.shared.syncRunningState()
        BluetoothPresenceService.shared.syncRunningState()
        AppUpdater.shared.checkIfDue()
    }

    func applicationDidResignActive(_ notification: Notification) {
        backgroundReclaimWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !NSApp.isActive else { return }
            if self.mainWindowController?.window?.isVisible != true && self.singlePaneWindows.isEmpty {
                self.reclaimTransientMemory()
            } else {
                FileThumbnailLoader.clearCache()
                ClipboardImageThumbnailCache.clear()
                FileShelfController.clearIconCache()
                ClipboardDatabase.shared.releaseMemory()
                FolderSizeCalculator.shared.pruneExpired()
                URLCache.shared.removeAllCachedResponses()
            }
        }
        backgroundReclaimWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: work)
    }

    func applicationWillTerminate(_ notification: Notification) {
        _ = MenuBarExtrasHideController.shared.restoreAll()
        DebugLog.info("Lifecycle", "Finder X terminating")
        DirectoryUsageStore.shared.flush()
        DebugLog.stopRuntimeMonitoring()
        controlCenter.stop()
        mainWindowController?.tabHostVC.persistSession()
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
        DesktopWidgetsController.shared.hideAll(restoreDesktopIconsSync: true)
        ClipboardMonitorService.shared.stopListening()
        GlobalInputStatsService.shared.shutdownForTermination()
        LLMQuotaService.shared.stop()
        FileShelfController.shared.stopGlobalTriggers()
        ShelfAutoCaptureService.shared.stop()
        SystemHUDMonitorService.shared.stop()
        WindowManagementService.shared.stop()
        GlobalHotKeyService.shared.shutdown()
        FinderRightClickMenu.shared.stop()
        DefaultFileViewer.shared.stopCompatibilityRouting()
        FileDialogCompanionService.shared.stop()
        ActiveFoldersService.shared.stop(cleanupManagedSymlinks: false)
        DockClickMinimizeService.shared.stop()
        SpatialDockController.shared.stop()
        AppInputSourceService.shared.stop()
        BluetoothPresenceService.shared.stop()
        DeveloperIndexGuardService.shared.stop()
        BatteryGuardService.shared.stop()
        AppUpdater.shared.shutdown()
        let ws = NSWorkspace.shared.notificationCenter
        for token in workspaceSessionTokens { ws.removeObserver(token) }
        workspaceSessionTokens.removeAll()
        memoryPressureSource?.cancel()
        memoryPressureSource = nil
        if let monitor = textNavigationKeyMonitor {
            NSEvent.removeMonitor(monitor)
            textNavigationKeyMonitor = nil
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !AppSettings.shared.replacesFinderContextMenu
            && !AppSettings.shared.fileDialogCompanionEnabled
            && !AppSettings.shared.dockClickMinimizeEnabled
            && !AppSettings.shared.dockHoverWindowListEnabled
            && !AppSettings.shared.spatialDockEnabled
            && !AppSettings.shared.appInputSourceAutoSwitchEnabled
            && !AppSettings.shared.presenceEnabled
            && !AppSettings.shared.showMenuBarIcon
            && !AppSettings.shared.desktopWidgetsEnabled
            && !AppSettings.shared.showPixelPet
            && !AppSettings.shared.clipboardEnabled
    }

    /// Returns all currently open directory URLs in Finder X (active pane first, then workspace/folder tabs and single-pane windows).
    func openWorkspaceDirectoryURLs() -> [URL] {
        var result: [URL] = []
        var seen = Set<String>()
        func append(_ url: URL) {
            let std = url.standardizedFileURL
            if seen.insert(std.path).inserted {
                result.append(std)
            }
        }
        if let tabHost = mainWindowController?.tabHostVC {
            for url in tabHost.allOpenDirectoryURLs() {
                append(url)
            }
        }
        for single in singlePaneWindows {
            append(single.pane.currentDirectory)
        }
        return result
    }

    private func browserDirectory(for window: NSWindow) -> URL? {
        if let main = mainWindowController, main.window === window {
            return main.tabHostVC.activeFilePane.currentDirectory
        }
        return singlePaneWindows.first(where: { $0.window === window })?.pane.currentDirectory
    }

    @objc private func browserWindowDidBecomeKey(_ notification: Notification) {
        guard var window = notification.object as? NSWindow else { return }
        while let parent = window.sheetParent {
            window = parent
        }
        if browserDirectory(for: window) != nil {
            lastFocusedBrowserWindow = window
        }
    }

    @objc private func browserWindowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if lastFocusedBrowserWindow === window {
            lastFocusedBrowserWindow = nil
        }
    }

    /// External Open/Save panels take focus away from Finder X, so retain the last focused browser window.
    func currentFocusedDirectoryURL() -> URL? {
        if let key = NSApp.keyWindow {
            var window = key
            while let parent = window.sheetParent {
                window = parent
            }
            if let directory = browserDirectory(for: window) {
                return directory.standardizedFileURL
            }
        }
        if let window = lastFocusedBrowserWindow, let directory = browserDirectory(for: window) {
            return directory.standardizedFileURL
        }
        if let tabHost = mainWindowController?.tabHostVC {
            return tabHost.activeFilePane.currentDirectory.standardizedFileURL
        }
        return singlePaneWindows.first?.pane.currentDirectory.standardizedFileURL
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard FileOperations.hasActiveOperations else {
            if let host = mainWindowController?.tabHostVC, !host.prepareForWindowClose() {
                return .terminateCancel
            }
            if DynamicIslandHUD.shared.nativeCleanupPending {
                Task { @MainActor in
                    await DynamicIslandHUD.shared.finishNativeForTermination()
                    sender.reply(toApplicationShouldTerminate: true)
                }
                return .terminateLater
            }
            return .terminateNow
        }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.icon = NSApp.applicationIconImage
        alert.messageText = L("文件操作正在进行", "File Operation in Progress")
        alert.informativeText = L(
            "当前有文件传输或归档任务正在运行。请等待操作完成，或在进度窗口中取消后再退出，以便安全清理临时文件。",
            "A file transfer or archive operation is currently running. Wait for it to finish or cancel it before quitting so temporary files can be cleaned up."
        )
        alert.addButton(withTitle: L("好的", "OK"))
        alert.runModal()
        return .terminateCancel
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        buildQuickAccessMenu(includeQuit: false)
    }

    private func updateStatusItemVisibility() {
        let shouldShow = AppSettings.shared.showMenuBarIcon
        if shouldShow, statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            if let button = item.button {
                button.identifier = NSUserInterfaceItemIdentifier("FinderXMainStatusItem")
                button.setAccessibilityIdentifier("FinderXMainStatusItem")
                button.target = self
                button.action = #selector(statusItemClicked)
                button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            }
            statusItem = item
        } else if !shouldShow, let existing = statusItem {
            NSStatusBar.system.removeStatusItem(existing)
            statusItem = nil
        }
        controlCenter.configure(button: statusItem?.button, actions: .init(
            main: { [weak self] in self?.menuShowMainWorkspace() },
            search: { [weak self] in self?.menuGlobalSpotlightSearch() },
            clipboard: { [weak self] in self?.menuToggleClipboardDrawer() },
            settings: { [weak self] in self?.menuOpenSettings() },
            menu: { [weak self] in self?.buildQuickAccessMenu(includeQuit: true) ?? NSMenu() }))
    }

    @objc private func statusItemClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp { controlCenter.showLegacyMenu() }
        else { controlCenter.toggleFromStatus() }
    }

    private func buildQuickAccessMenu(includeQuit: Bool) -> NSMenu {
        let menu = NSMenu()
        let openMain = NSMenuItem(title: L("打开主窗口", "Open Main Window"), action: #selector(menuShowMainWorkspace), keyEquivalent: "")
        openMain.target = self
        menu.addItem(openMain)

        let spotShortcut = AppSettings.shared.spotlightHotKey.displayString
        let spotlight = NSMenuItem(title: L("聚焦命令面板 (\(spotShortcut))", "Command Palette (\(spotShortcut))"), action: #selector(menuGlobalSpotlightSearch), keyEquivalent: "")
        spotlight.target = self
        menu.addItem(spotlight)

        let clipShortcut = AppSettings.shared.clipboardHotKey.displayString
        let clipItem = NSMenuItem(title: L("剪贴板历史 (\(clipShortcut))", "Clipboard History (\(clipShortcut))"), action: #selector(menuToggleClipboardDrawer), keyEquivalent: "")
        clipItem.target = self
        menu.addItem(clipItem)

        let shelfCount = FileShelfService.shared.count
        let shelfTitle = shelfCount > 0
            ? L("文件暂存架 (\(shelfCount) 项 · ⌥⇧S)", "File Shelf (\(shelfCount) · ⌥⇧S)")
            : L("文件暂存架 (⌥⇧S)", "File Shelf (⌥⇧S)")
        let shelfItem = NSMenuItem(title: shelfTitle, action: #selector(menuToggleFileShelf), keyEquivalent: "")
        shelfItem.target = self
        shelfItem.state = FileShelfController.shared.isVisible ? .on : .off
        menu.addItem(shelfItem)

        let diffMenuItem = NSMenuItem(title: L("目录对比与同步…", "Folder Diff & Sync…"), action: #selector(menuOpenFolderDiff), keyEquivalent: "")
        diffMenuItem.target = self
        menu.addItem(diffMenuItem)

        let extrasItem = NSMenuItem(title: L("菜单栏应用…", "Menu Bar Apps…"), action: #selector(menuOpenMenuBarExtras), keyEquivalent: "")
        extrasItem.target = self
        menu.addItem(extrasItem)

        let pauseTitle = ClipboardMonitorService.shared.isPaused
            ? L("恢复剪贴板监听", "Resume Clipboard Monitoring")
            : L("暂停剪贴板监听", "Pause Clipboard Monitoring")
        let pauseClip = NSMenuItem(title: pauseTitle, action: #selector(menuToggleClipboardPause), keyEquivalent: "")
        pauseClip.target = self
        menu.addItem(pauseClip)

        let passwordBook = NSMenuItem(title: L("管理归档密码本…", "Manage Archive Password Book…"), action: #selector(menuManageArchivePasswordBook), keyEquivalent: "")
        passwordBook.target = self
        menu.addItem(passwordBook)

        let widgetsToggle = NSMenuItem(title: L("显示桌面小组件", "Show Desktop Widgets"), action: #selector(menuToggleDesktopWidgets), keyEquivalent: "")
        widgetsToggle.target = self
        widgetsToggle.state = AppSettings.shared.desktopWidgetsEnabled ? .on : .off
        menu.addItem(widgetsToggle)

        let petToggle = NSMenuItem(title: L("显示像素桌宠", "Show Pixel Pet"), action: #selector(menuTogglePixelPet), keyEquivalent: "")
        petToggle.target = self
        petToggle.state = AppSettings.shared.showPixelPet ? .on : .off
        menu.addItem(petToggle)

        menu.addItem(.separator())

        let settings = NSMenuItem(title: L("设置…", "Settings…"), action: #selector(menuOpenSettings), keyEquivalent: "")
        settings.target = self
        menu.addItem(settings)

        if includeQuit {
            menu.addItem(.separator())
            let quit = NSMenuItem(title: L("退出 Finder X", "Quit Finder X"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
            menu.addItem(quit)
        }
        return menu
    }

    @objc private func menuShowMainWorkspace() {
        showMainWorkspace()
    }

    @objc private func menuManageArchivePasswordBook() {
        ArchivePasswordBookWindowController.shared.showWindow(tab: .decryption)
    }

    @objc private func menuOpenMenuBarExtras() {
        controlCenter.toggleFromStatus()
    }

    @objc private func menuToggleDesktopWidgets() {
        AppSettings.shared.desktopWidgetsEnabled.toggle()
    }

    @objc private func menuTogglePixelPet() {
        AppSettings.shared.showPixelPet.toggle()
    }

    @objc private func menuToggleClipboardDrawer() {
        ClipboardDrawerController.shared.toggle()
    }

    @objc private func menuToggleFileShelf() {
        FileShelfController.shared.toggle()
    }

    @objc private func menuOpenFolderDiff() {
        openFolderDiff()
    }

    func openFolderDiff(left: URL? = nil, right: URL? = nil) {
        showMainWorkspace()
        let tabHost = mainWorkspace().tabHostVC
        if let left, let right {
            tabHost.openDiffTab(leftURL: left, rightURL: right)
        } else {
            tabHost.openDiffTabFromWorkspacePanes(preferredLeft: left)
        }
    }

    @objc private func menuToggleClipboardPause() {
        if ClipboardMonitorService.shared.isPaused {
            ClipboardMonitorService.shared.resume()
        } else {
            ClipboardMonitorService.shared.pause(for: nil)
        }
    }

    /// Handles macOS "Show/Reveal in Finder" AppleEvents ('misc'/'mvis', 'misc'/'slct', 'fndr'/'fvis').
    @objc private func handleRevealAppleEvent(_ event: NSAppleEventDescriptor, withReplyEvent replyEvent: NSAppleEventDescriptor) {
        guard let direct = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)) else { return }
        let urls = Self.extractFileURLs(from: direct)
        guard !urls.isEmpty else { return }
        openExternalURLs(urls, as: .reveal)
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
        if let url = descriptor.coerce(toDescriptorType: typeFileURL)?.fileURLValue, url.isFileURL {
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

    func application(_ application: NSApplication, open urls: [URL]) {
        let schemeURLs = urls.filter { $0.scheme?.lowercased() == "finderx" }
        let fileURLs = urls.filter { $0.scheme?.lowercased() != "finderx" }
        for url in schemeURLs {
            handleCustomSchemeURL(url)
        }
        if !fileURLs.isEmpty {
            // Launch Services and NSFileViewer both deliver Open Documents. Browse directories and reveal files.
            openExternalURLs(fileURLs, as: .open)
        }
    }

    private func handleCustomSchemeURL(_ url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let action = components.host?.lowercased() else { return }
        let queryItems = components.queryItems ?? []
        let paths = queryItems.filter { $0.name == "path" }.compactMap(\.value)
        // Public Launch Services URLs are not authenticated FinderSync messages.
        // Do not resolve relative paths against Finder X's working directory.
        let fileURLs = paths.filter { $0.hasPrefix("/") && !$0.utf8.contains(0) }
            .map { URL(fileURLWithPath: $0).standardizedFileURL }

        switch action {
        case "island-progress":
            guard let token = queryItems.first(where: { $0.name == "token" })?.value,
                  UUID(uuidString: token) != nil else { return }
            let cancel = queryItems.first(where: { $0.name == "action" })?.value == "cancel"
            DynamicIslandHUD.shared.handleNativeAction(token: token, cancel: cancel)
        case "open":
            if !fileURLs.isEmpty {
                openExternalURLs(fileURLs, as: .open)
            }
        case "uninstall":
            guard let appURL = fileURLs.first else { return }
            showMainWorkspace()
            mainWorkspace().tabHostVC.showAppUninstaller(for: appURL)
        case "space":
            guard let dirURL = fileURLs.first else { return }
            showMainWorkspace()
            mainWorkspace().tabHostVC.showSpaceTab(for: dirURL)
        case "terminal":
            guard let dirURL = FileOperations.terminalDirectory(fromExternalURL: url) else { return }
            FileOperations.openInTerminal(directory: dirURL)
        case "editor":
            if !fileURLs.isEmpty {
                FileOperations.openInEditor(urls: fileURLs)
            }
        case "newfile":
            guard let dirPath = queryItems.first(where: { $0.name == "dir" })?.value,
                  let dirURL = FileOperations.validatedDirectory(fromExternalPath: dirPath) else { return }
            let key = queryItems.first(where: { $0.name == "template" })?.value?.lowercased() ?? "txt"
            let template: NewFileTemplate
            switch key {
            case "md": template = .markdown
            case "json": template = .json
            case "sh": template = .shellScript
            default: template = .plainText
            }
            DispatchQueue.main.async {
                NSApp.activate(ignoringOtherApps: true)
                _ = FileActions.promptToCreateItem(template: template, in: dirURL)
            }
        default:
            break
        }
    }

    @objc(openItemsInFinderX:userData:error:)
    func openItemsInFinderX(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        guard !urls.isEmpty else {
            error.pointee = L("没有可打开的文件或文件夹。", "There are no files or folders to open.") as NSString
            return
        }
        openExternalURLs(urls, as: .open)
    }

    private enum ExternalOpenIntent {
        case open, reveal
    }

    private func openExternalURLs(_ urls: [URL], as intent: ExternalOpenIntent) {
        var groupedDirectories: [URL] = []
        var selectionsByDir: [URL: [URL]] = [:]
        var trashURLs: [URL] = []
        let homeTrash = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash").standardizedFileURL.path

        for rawURL in urls where rawURL.isFileURL {
            let url = rawURL.standardizedFileURL
            if url.path == homeTrash || url.path.hasPrefix(homeTrash + "/") || url.pathComponents.contains(".Trashes") {
                trashURLs.append(url)
                continue
            }
            var isDir: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)

            let targetDir: URL
            let itemToSelect: URL?
            if intent == .open && exists && isDir.boolValue && !NSWorkspace.shared.isFilePackage(atPath: url.path) {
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

        if !trashURLs.isEmpty {
            if intent == .reveal {
                FileActions.revealInFinder(trashURLs)
            } else {
                FileActions.openInFinder(trashURLs)
            }
        }
        guard !groupedDirectories.isEmpty else { return }
        if AppSettings.shared.openExternalPathsInSinglePane {
            for dir in groupedDirectories {
                openSinglePaneWindow(directory: dir, selecting: selectionsByDir[dir] ?? [])
            }
        } else if let firstDir = groupedDirectories.first {
            openInMainWorkspace(directory: firstDir, selecting: selectionsByDir[firstDir] ?? [])
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// The Spatial Dock's folder shortcuts belong to Finder X, rather than
    /// reopening the duplicate system Finder. Respect the existing window mode.
    func openSpatialDockDirectory(_ directory: URL) {
        _ = openFinderMenuPane(directory: directory, selecting: [])
    }

    private func openFinderMenuPane(directory: URL, selecting selection: [URL]) -> FilePaneViewController {
        let pane = AppSettings.shared.openExternalPathsInSinglePane
            ? openSinglePaneWindow(directory: directory, selecting: selection)
            : openInMainWorkspace(directory: directory, selecting: selection)
        NSApp.activate(ignoringOtherApps: true)
        return pane
    }

    @discardableResult
    private func openInMainWorkspace(directory:URL,selecting selection:[URL],
                                     countExplicitDirectoryOpen:Bool=false)->FilePaneViewController {
        let controller=mainWorkspace()
        controller.tabHostVC.switchToWorkspace()
        let pane=controller.quadGridVC.activePane
        let sameDirectory=pane.currentDirectory.standardizedFileURL==directory.standardizedFileURL
        pane.navigate(to:directory,selecting:selection)
        showMainWorkspace()
        pane.focusTable()
        if countExplicitDirectoryOpen && sameDirectory {pane.noteExplicitDirectoryOpen()}
        return pane
    }

    @discardableResult
    private func openSinglePaneWindow(directory: URL, selecting selection: [URL],
                                      newDockWindowScreen: NSScreen? = nil) -> FilePaneViewController {
        let stdDir = directory.standardizedFileURL
        if newDockWindowScreen == nil,
           let existing = singlePaneWindows.first(where: { $0.pane.currentDirectory.standardizedFileURL == stdDir }) {
            existing.reveal(directory: stdDir, selecting: selection)
            existing.pane.noteExplicitDirectoryOpen()
            return existing.pane
        }

        let controller = SinglePaneWindowController(
            directory: stdDir,
            selecting: selection,
            cascadeIndex: singlePaneWindows.count,
            launchVisibleFrame: newDockWindowScreen?.visibleFrame
        )
        controller.onClose = { [weak self] closed in
            self?.singlePaneWindows.removeAll { $0 === closed }
        }
        controller.onOpenMainWorkspace = { [weak self] in
            self?.showMainWorkspace()
        }
        controller.onOpenSpaceTab = { [weak self] url in
            guard let self else { return }
            self.showMainWorkspace()
            self.mainWorkspace().tabHostVC.showSpaceTab(for: url)
        }
        controller.onUninstallApp = { [weak self] url in
            guard let self else { return }
            self.showMainWorkspace()
            self.mainWorkspace().tabHostVC.showAppUninstaller(for: url)
        }
        singlePaneWindows.append(controller)
        if newDockWindowScreen != nil, let window = controller.window {
            // A new dock window must be ordered into the current Space before
            // the app becomes active; activating first can select a sibling
            // window from another desktop. Keep the behavior temporary so
            // future normal activation cannot pull this window across Spaces.
            let previousBehavior = window.collectionBehavior
            window.collectionBehavior.insert(.moveToActiveSpace)
            window.orderFrontRegardless()
            controller.showWindow(nil)
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            window.collectionBehavior = previousBehavior
        } else {
            controller.showWindow(nil)
            controller.window?.makeKeyAndOrderFront(nil)
        }
        controller.pane.focusTable()
        controller.pane.noteExplicitDirectoryOpen()
        return controller.pane
    }

    private func mainWorkspace() -> MainWindowController {
        if let mainWindowController { return mainWindowController }
        let controller = MainWindowController()
        controller.onWindowClosed = { [weak self] closed in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.mainWindowController === closed else { return }
                // 主窗口关闭后彻底释放整棵窗口/标签页/文件树与毛玻璃 IOSurface 显存，下次打开从持久化会话秒级恢复
                self.mainWindowController = nil
                self.setupMainMenu()
                self.reclaimTransientMemory()
            }
        }
        mainWindowController = controller
        setupMainMenu()
        return controller
    }

    /// Opens 垃圾清理 or 应用卸载 from a Spotlight prefix result. Navigation only.
    func openSpotlightMaintenance(uninstaller: Bool, filter: String, selectingApp appURL: URL? = nil) {
        showMainWorkspace()
        mainWorkspace().tabHostVC.showSpotlightMaintenance(uninstaller: uninstaller, filter: filter, selectingApp: appURL)
    }

    func openSettingsMaintenance(_ destination: SettingsMaintenanceDestination) {
        showMainWorkspace()
        mainWorkspace().tabHostVC.showSettingsMaintenance(destination)
    }

    /// 供控制中心外置磁盘行点击后直接在 Finder X 工作区打开目标目录。
    func openDirectoryInWorkspace(_ url: URL) {
        showMainWorkspace()
        _ = openInMainWorkspace(directory: url, selecting: [], countExplicitDirectoryOpen: true)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func showMainWorkspace() {
        let controller = mainWorkspace()
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func setupMainMenu() {
        appliedMenuLanguage = AppSettings.shared.language
        let mainMenu = NSMenu()

        // App Menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: L("关于 Finder X", "About Finder X"), action: #selector(menuAbout), keyEquivalent: "")
        appMenu.addItem(withTitle: L("检查更新…", "Check for Updates…"), action: #selector(menuCheckUpdates), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("设置…", "Settings…"), action: #selector(menuOpenSettings), keyEquivalent: ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("隐藏 Finder X", "Hide Finder X"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: L("隐藏其他", "Hide Others"), action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: L("全部显示", "Show All"), action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("退出 Finder X", "Quit Finder X"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // File Menu (aligned with native macOS Finder shortcuts)
        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: L("文件", "File"))
        fileMenu.addItem(withTitle: L("新建窗口", "New Window"), action: #selector(menuNewWindow), keyEquivalent: "n")
        fileMenu.addItem(withTitle: L("新建标签页", "New Tab"), action: #selector(menuNewTab), keyEquivalent: "t")
        let newFolderItem = fileMenu.addItem(withTitle: L("新建文件夹", "New Folder"), action: #selector(menuNewFolder), keyEquivalent: "n")
        newFolderItem.keyEquivalentModifierMask = [.command, .shift]
        let newTextItem = fileMenu.addItem(withTitle: L("新建文本文档 (.txt)", "New Plain Text (.txt)"), action: #selector(menuNewTextFile), keyEquivalent: "n")
        newTextItem.keyEquivalentModifierMask = [.command, .option]
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: L("打开", "Open"), action: #selector(menuOpenSelected), keyEquivalent: "o")
        let spotlightItem = fileMenu.addItem(withTitle: L("聚焦搜索…", "Spotlight Search…"), action: #selector(menuSpotlightSearch), keyEquivalent: "f")
        spotlightItem.keyEquivalentModifierMask = [.command, .shift]
        fileMenu.addItem(withTitle: L("制作副本", "Duplicate"), action: #selector(menuDuplicateSelected), keyEquivalent: "d")
        let makeAliasItem = fileMenu.addItem(withTitle: L("制作替身", "Make Alias"), action: #selector(menuMakeAliasSelected), keyEquivalent: "a")
        makeAliasItem.keyEquivalentModifierMask = [.command, .control]
        fileMenu.addItem(withTitle: L("显示简介", "Get Info"), action: #selector(FileOutlineView.showInformation(_:)), keyEquivalent: "i")
        fileMenu.addItem(withTitle: L("刷新当前分区", "Refresh Current Pane"), action: #selector(menuRefresh), keyEquivalent: "r")
        let openTerminalItem = fileMenu.addItem(withTitle: L("在终端中打开", "Open in Terminal"), action: #selector(menuOpenTerminal), keyEquivalent: "t")
        openTerminalItem.keyEquivalentModifierMask = [.command, .control]
        let openEditorItem = fileMenu.addItem(withTitle: L("在编辑器打开", "Open in Editor"), action: #selector(menuOpenEditor), keyEquivalent: "e")
        openEditorItem.keyEquivalentModifierMask = [.command, .option]
        fileMenu.addItem(.separator())
        let transfers = fileMenu.addItem(withTitle: L("文件传输…", "File Transfers…"), action: #selector(menuFileTransfers), keyEquivalent: "")
        transfers.target = self
        let closeTabOrWindowItem = fileMenu.addItem(withTitle: L("关闭标签页", "Close Tab"), action: #selector(menuCloseTabOrWindow), keyEquivalent: "w")
        closeTabOrWindowItem.target = self
        let closeWindowItem = fileMenu.addItem(withTitle: L("关闭窗口", "Close Window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        closeWindowItem.keyEquivalentModifierMask = [.command, .shift]
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        // Edit Menu
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: L("编辑", "Edit"))
        let undo = editMenu.addItem(withTitle: L("撤销", "Undo"), action: #selector(menuUndo), keyEquivalent: "z")
        undo.target = self
        let redo = editMenu.addItem(withTitle: L("重做", "Redo"), action: #selector(menuRedo), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        redo.target = self
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: L("剪切", "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: L("复制", "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        let copyPathItem = editMenu.addItem(withTitle: L("复制路径", "Copy Path"), action: #selector(menuCopyPath), keyEquivalent: "c")
        copyPathItem.keyEquivalentModifierMask = [.command, .option]
        editMenu.addItem(withTitle: L("粘贴", "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        let moveHereItem = editMenu.addItem(withTitle: L("将项目移到这里", "Move Item Here"), action: #selector(menuPasteMoveHere), keyEquivalent: "v")
        moveHereItem.keyEquivalentModifierMask = [.command, .option]
        moveHereItem.isAlternate = true
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: L("全选", "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // View Menu
        let viewMenuItem = NSMenuItem()
        let viewMenu = NSMenu(title: L("显示", "View"))
        let sidebarItem = viewMenu.addItem(withTitle: L("显示/隐藏侧边栏", "Show/Hide Sidebar"), action: #selector(menuToggleSidebar), keyEquivalent: "s")
        sidebarItem.keyEquivalentModifierMask = [.command, .option]
        let inspectorItem = viewMenu.addItem(withTitle: L("显示/隐藏检查器", "Show/Hide Inspector"), action: #selector(menuToggleInspector), keyEquivalent: "i")
        inspectorItem.keyEquivalentModifierMask = [.command, .option]
        let shelfMenuItem = viewMenu.addItem(withTitle: L("显示/隐藏文件暂存架", "Show/Hide File Shelf"), action: #selector(menuToggleFileShelf), keyEquivalent: "s")
        shelfMenuItem.keyEquivalentModifierMask = [.option, .shift]
        viewMenu.addItem(withTitle: L("目录对比与同步…", "Folder Diff & Sync…"), action: #selector(menuOpenFolderDiff), keyEquivalent: "")
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: L("列表视图", "List View"), action: #selector(menuListView), keyEquivalent: "1")
        viewMenu.addItem(withTitle: L("缩略图视图", "Thumbnails View"), action: #selector(menuThumbnailsView), keyEquivalent: "2")
        viewMenu.addItem(withTitle: L("空间用量视图", "Space Usage View"), action: #selector(menuSpaceView), keyEquivalent: "3")
        viewMenu.addItem(.separator())
        if let mainWindowController {
            let layoutItem = NSMenuItem(title: L("工作区布局", "Workspace Layout"), action: nil, keyEquivalent: "")
            layoutItem.submenu = mainWindowController.makeWorkspaceLayoutMenu()
            viewMenu.addItem(layoutItem)
        }
        viewMenu.addItem(withTitle: L("均分当前布局", "Equalize Current Layout"), action: #selector(menuEqualSplit), keyEquivalent: "0")
        let hiddenItem = viewMenu.addItem(withTitle: L("显示/隐藏隐藏文件", "Show/Hide Hidden Files"), action: #selector(menuToggleHidden), keyEquivalent: ".")
        hiddenItem.keyEquivalentModifierMask = [.command, .shift]
        viewMenu.addItem(.separator())
        let motionLabItem = viewMenu.addItem(withTitle: L("动效实验室…", "Motion Lab…"), action: #selector(menuOpenMotionLab), keyEquivalent: "")
        motionLabItem.target = self
        viewMenuItem.submenu = viewMenu
        mainMenu.addItem(viewMenuItem)

        // Go Menu
        let goMenuItem = NSMenuItem()
        let goMenu = NSMenu(title: L("前往", "Go"))
        goMenu.addItem(withTitle: L("后退", "Back"), action: #selector(menuGoBack), keyEquivalent: "[")
        goMenu.addItem(withTitle: L("前进", "Forward"), action: #selector(menuGoForward), keyEquivalent: "]")
        goMenu.addItem(withTitle: L("上级目录", "Enclosing Folder"), action: #selector(menuGoUp), keyEquivalent: String(UnicodeScalar(NSUpArrowFunctionKey)!))
        let goToFolderItem = goMenu.addItem(withTitle: L("前往文件夹…", "Go to Folder…"), action: #selector(menuEditPath), keyEquivalent: "g")
        goToFolderItem.keyEquivalentModifierMask = [.command, .shift]
        goMenu.addItem(.separator())
        let goDesktop = goMenu.addItem(withTitle: L("桌面", "Desktop"), action: #selector(menuGoDesktop), keyEquivalent: "d")
        goDesktop.keyEquivalentModifierMask = [.command, .shift]
        let goDocuments = goMenu.addItem(withTitle: L("文稿", "Documents"), action: #selector(menuGoDocuments), keyEquivalent: "o")
        goDocuments.keyEquivalentModifierMask = [.command, .shift]
        let goDownloads = goMenu.addItem(withTitle: L("下载", "Downloads"), action: #selector(menuGoDownloads), keyEquivalent: "l")
        goDownloads.keyEquivalentModifierMask = [.command, .option]
        let goApplications = goMenu.addItem(withTitle: L("应用程序", "Applications"), action: #selector(menuGoApplications), keyEquivalent: "a")
        goApplications.keyEquivalentModifierMask = [.command, .shift]
        let goHome = goMenu.addItem(withTitle: L("个人", "Home"), action: #selector(menuGoHome), keyEquivalent: "h")
        goHome.keyEquivalentModifierMask = [.command, .shift]
        let goUtilities = goMenu.addItem(withTitle: L("实用工具", "Utilities"), action: #selector(menuGoUtilities), keyEquivalent: "u")
        goUtilities.keyEquivalentModifierMask = [.command, .shift]
        goMenu.addItem(.separator())
        let connectServer = goMenu.addItem(withTitle: L("连接服务器…", "Connect to Server…"), action: #selector(menuConnectToServer), keyEquivalent: "k")
        connectServer.target = self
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
            return main.tabHostVC.activeFilePane
        }
        return mainWindowController?.tabHostVC.activeFilePane ?? singlePaneWindows.last?.pane
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(menuUndo) {
            if let editor = NSApp.keyWindow?.firstResponder as? NSTextView {
                menuItem.title = L("撤销", "Undo")
                return editor.undoManager?.canUndo == true
            }
            let title = FileUndoHistory.shared.actionTitle
            menuItem.title = title ?? L("撤销", "Undo")
            return title != nil
        }
        if menuItem.action == #selector(menuRedo) {
            if let editor = NSApp.keyWindow?.firstResponder as? NSTextView {
                menuItem.title = L("重做", "Redo")
                return editor.undoManager?.canRedo == true
            }
            let title = FileUndoHistory.shared.redoActionTitle
            menuItem.title = title ?? L("重做", "Redo")
            return title != nil
        }
        if menuItem.action == #selector(menuCloseTabOrWindow) {
            if NSApp.keyWindow?.windowController is MainWindowController {
                menuItem.title = L("关闭标签页", "Close Tab")
                return true
            }
            menuItem.title = L("关闭窗口", "Close Window")
            return NSApp.keyWindow != nil
        }
        return true
    }

    @objc private func menuOpenMotionLab() {
        MotionLabWindowController.shared.present(nil)
    }

    @objc private func menuUndo() {
        let window = NSApp.keyWindow
        if let editor = window?.firstResponder as? NSTextView {
            editor.undoManager?.undo()
        } else {
            FileUndoHistory.shared.undo(in: window)
        }
    }

    @objc private func menuRedo() {
        let window = NSApp.keyWindow
        if let editor = window?.firstResponder as? NSTextView {
            editor.undoManager?.redo()
        } else {
            FileUndoHistory.shared.redo(in: window)
        }
    }

    @objc private func menuPasteMoveHere() {
        guard let pane = activePane else { return }
        pane.pasteMoveIntoDirectory(pane.currentDirectory)
    }

    @objc private func menuDuplicateSelected() {
        guard let pane = activePane else { return }
        let items = pane.selectedFileItems()
        if !items.isEmpty { pane.duplicateItems(items) }
    }

    @objc private func menuMakeAliasSelected() {
        guard let pane = activePane else { return }
        let items = pane.selectedFileItems()
        if !items.isEmpty { pane.makeAliases(for: items) }
    }

    @objc private func menuGoDesktop() {
        activePane?.navigate(to: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop"))
    }

    @objc private func menuGoDocuments() {
        activePane?.navigate(to: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents"))
    }

    @objc private func menuGoDownloads() {
        activePane?.navigate(to: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads"))
    }

    @objc private func menuGoApplications() {
        activePane?.navigate(to: URL(fileURLWithPath: "/Applications"))
    }

    @objc private func menuGoHome() {
        activePane?.navigate(to: FileManager.default.homeDirectoryForCurrentUser)
    }

    @objc private func menuGoUtilities() {
        activePane?.navigate(to: URL(fileURLWithPath: "/Applications/Utilities"))
    }

    @objc func menuConnectToServer() {
        ConnectServerWindowController.shared.present { [weak self] mountedURL in
            guard let self else { return }
            if let pane = self.activePane {
                pane.navigate(to: mountedURL)
                pane.focusTable()
            } else {
                self.openInMainWorkspace(directory: mountedURL, selecting: [])
            }
        }
    }

    @objc private func menuFileTransfers() {
        TransferWindowController.shared.showWindow(nil)
    }

    @objc private func menuOpenSettings() {
        SettingsWindowController.shared.showSettings()
    }

    @objc private func menuNewWindow() {
        let directory = activePane?.currentDirectory ?? FileManager.default.homeDirectoryForCurrentUser
        _ = openSinglePaneWindow(directory: directory, selecting: [])
    }

    @objc private func menuNewTab() {
        showMainWorkspace()
        mainWorkspace().tabHostVC.createNewWorkspaceTab()
    }

    func openNewWindowFromDock() {
        menuNewWindow()
    }

    /// Explicit ordinary-desktop Dock request; never reveal a matching
    /// directory window from another Space or overwrite window preferences.
    func openNewWindowOnCurrentDockDesktop(screen: NSScreen) {
        let directory = activePane?.currentDirectory ?? FileManager.default.homeDirectoryForCurrentUser
        _ = openSinglePaneWindow(directory: directory, selecting: [], newDockWindowScreen: screen)
    }

    func openNewTabFromDock() {
        menuNewTab()
    }

    @objc private func menuCloseTabOrWindow() {
        guard let keyWindow = NSApp.keyWindow else { return }
        if let main = keyWindow.windowController as? MainWindowController {
            _ = main.tabHostVC.closeActiveTabIfPossible()
            return
        }
        keyWindow.performClose(nil)
    }

    @objc private func menuOpenSelected() {
        guard let pane = activePane else { return }
        let items = pane.selectedFileItems()
        if !items.isEmpty {
            pane.openItems(items)
        }
    }

    @objc private func menuNewFolder() {
        guard let pane = activePane else { return }
        pane.createNewItem(template: .folder, in: pane.currentDirectory)
    }

    @objc private func menuNewTextFile() {
        guard let pane = activePane else { return }
        pane.createNewItem(template: .plainText, in: pane.currentDirectory)
    }

    @objc private func menuGlobalSpotlightSearch() {
        SpotlightSearchPanel.shared.toggleGlobal()
    }

    @objc private func menuSpotlightSearch() {
        if let single = activeSinglePaneWindow {
            single.openSpotlightSearchAction()
        } else if let main = mainWindowController {
            main.openSpotlightSearchAction()
        } else {
            SpotlightSearchPanel.shared.toggleGlobal()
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

    @objc private func menuToggleInspector() {
        if let single = activeSinglePaneWindow {
            single.toggleInspectorAction()
        } else {
            mainWindowController?.toggleInspectorAction()
        }
    }

    @objc private func menuListView() { activePane?.setBrowsingMode(.list) }
    @objc private func menuThumbnailsView() { activePane?.setBrowsingMode(.thumbnails) }
    @objc private func menuSpaceView() { activePane?.showSpaceUsage() }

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
    @objc private func menuGoUp() {
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.isEditable {
            editor.moveToBeginningOfDocument(nil)
            return
        }
        activePane?.goUp()
    }
    @objc private func menuEditPath() { activePane?.beginEditingPathBar() }
}

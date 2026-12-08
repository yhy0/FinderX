//
//  MenuBarController.swift
//  Orbit
//
//  The central coordinator for menu bar management. Owns the three
//  MenuBarSection instances, starts/stops event monitoring, and provides
//  the high-level API (toggleSection, enable, disable). Adapted from
//  Ice's AppState + MenuBarManager, collapsed into a single controller
//  that fits Orbit's architecture (no god-object; this is a focused
//  @Observable service).
//

import AppKit
import ApplicationServices

extension Notification.Name {
    static let menuBarStateDidChange = Notification.Name("FinderX.menuBarStateDidChange")
}

@MainActor
final class MenuBarController {
    static let shared = MenuBarController()

    // MARK: - Sections

    private(set) var sections: [MenuBarSection] = []

    /// Canonical, divider-based menu bar layout shared by settings and the
    /// floating Orbit Bar.
    let layoutModel = MenuBarLayoutModel()

    var visibleSection: MenuBarSection? { section(.visible) }
    var hiddenSection: MenuBarSection? { section(.hidden) }
    var alwaysHiddenSection: MenuBarSection? { section(.alwaysHidden) }

    /// `true` when the menu bar feature is active (enabled and set up).
    private(set) var isActive = false

    /// Prevents show-on-hover from firing (e.g. after user clicks an item).
    private var isShowOnHoverPrevented = false

    /// The Ice Bar panel for displaying hidden items below the menu bar.
    private(set) var iceBarPanel: IceBarPanel?

    /// `true` if the application menus are currently hidden.
    private var isHidingApplicationMenus = false

    // MARK: - Private

    private var eventManager: MenuBarEventManager?
    private var workspaceTokens: [NSObjectProtocol] = []
    private var appTokens: [NSObjectProtocol] = []
    private var layoutHeartbeatTimer: Timer?
    private var appChangeDebounceWork: DispatchWorkItem?
    private var controlOrderRepairTask: Task<Void, Never>?
    private var lastControlRepairDate = Date.distantPast

    private init() {}

    // MARK: - Setup / Teardown

    /// Enables menu bar management: creates sections, installs event
    /// monitors, and adds control items to the menu bar.
    func enable() {
        guard !isActive else { return }
        DebugLog.info("MenuBar.Controller", "Enabling menu bar management")

        // 不在后台启动时主动弹出系统辅助功能授权框，避免每次启动反复打扰；
        // 未授权时由菜单栏管理界面的状态横幅引导用户手动点击授权。

        sections = [
            MenuBarSection(name: .visible),
            MenuBarSection(name: .hidden),
            MenuBarSection(name: .alwaysHidden),
        ]

        // Add control items to the menu bar.
        for section in sections {
            if section.name == .visible, !MenuBarSettings.showIceIcon {
                continue
            }
            if section.name == .alwaysHidden, !MenuBarSettings.enableAlwaysHidden {
                continue
            }
            section.controlItem.addToMenuBar()
        }

        // Create the floating bar before sections can receive click events.
        iceBarPanel = IceBarPanel()

        // Mark active before publishing the first layout snapshot so mounted
        // settings views can render it immediately.
        isActive = true
        refreshMenuBarItems()
        NotificationCenter.default.post(name: .menuBarStateDidChange, object: nil)

        // Start event monitoring.
        eventManager = MenuBarEventManager()
        eventManager?.start()

        // Observe frontmost app changes for focusedApp rehide strategy.
        configureObservers()

        Task { @MainActor in
            // Status items are attached to Control Center asynchronously on
            // macOS 26. Retry the initial snapshot briefly so the settings UI
            // does not remain empty until its periodic refresh fires.
            for attempt in 0..<4 {
                await refreshMenuBarAssets()
                if layoutModel.refreshIssue == nil { break }
                try? await Task.sleep(
                    for: .milliseconds(100 * (attempt + 1))
                )
            }
            scheduleControlItemOrderRepair()
        }
    }

    /// Disables menu bar management: removes control items and stops
    /// event monitoring.
    func disable() {
        guard isActive else { return }
        DebugLog.info("MenuBar.Controller", "Disabling menu bar management")

        for section in sections {
            section.controlItem.removeFromMenuBar()
        }
        sections = []

        eventManager?.stop()
        eventManager = nil
        iceBarPanel?.close()
        iceBarPanel = nil
        teardownObservers()
        controlOrderRepairTask?.cancel()
        controlOrderRepairTask = nil
        layoutModel.reset()

        isActive = false
        MenuBarItemImageCache.shared.clear()
        NotificationCenter.default.post(name: .menuBarStateDidChange, object: nil)
    }

    /// Toggles the enabled state.
    func toggle() {
        if isActive { disable() } else { enable() }
    }

    // MARK: - Show On Hover Prevention

    /// Prevents show-on-hover from firing. Called when the user clicks
    /// on a menu bar item or inside the menu bar while a section is
    /// visible - without this, the hover monitor would immediately
    /// re-show items after the user clicks one.
    func preventShowOnHover() {
        isShowOnHoverPrevented = true
    }

    /// Re-enables show-on-hover.
    func allowShowOnHover() {
        isShowOnHoverPrevented = false
    }

    var showOnHoverIsPrevented: Bool {
        isShowOnHoverPrevented
    }

    // MARK: - Section Access

    func section(_ name: MenuBarSection.Name) -> MenuBarSection? {
        sections.first { $0.name == name }
    }

    func section(for identifier: ControlItem.Identifier) -> MenuBarSection? {
        switch identifier {
        case .iceIcon: section(.visible)
        case .hidden: section(.hidden)
        case .alwaysHidden: section(.alwaysHidden)
        }
    }

    // MARK: - Toggle

    func toggleSection(_ name: MenuBarSection.Name) {
        guard let section = section(name) else { return }
        section.toggle()
        if !section.isHidden {
            preventShowOnHover()
        }
        NotificationCenter.default.post(name: .menuBarStateDidChange, object: nil)
    }

    func toggleSection(for identifier: ControlItem.Identifier) {
        guard let section = section(for: identifier) else { return }
        section.toggle()
        if !section.isHidden {
            preventShowOnHover()
        }
        NotificationCenter.default.post(name: .menuBarStateDidChange, object: nil)
    }

    /// Show all sections (reveal all items).
    func showAllSections() {
        for section in sections {
            section.controlItem.state = .showItems
        }
    }

    /// Hide all hidden sections (re-hide everything).
    func hideAllSections() {
        for section in sections where section.name != .visible {
            section.hide()
        }
        // Also hide visible.
        section(.visible)?.controlItem.state = .hideItems
    }

    // MARK: - Item Listing

    /// Returns all currently visible menu bar items on the main screen.
    func listVisibleItems() -> [MenuBarItem] {
        refreshMenuBarItems()
        return layoutModel.items(in: .visible)
    }

    /// Returns all menu bar items (including hidden ones) on the main screen.
    func listAllItems() -> [MenuBarItem] {
        refreshMenuBarItems()
        return layoutModel.allItems
    }

    /// Refreshes section membership without doing screen capture. Safe to use
    /// for the periodic layout heartbeat.
    func refreshMenuBarItems() {
        guard isActive else {
            layoutModel.reset()
            return
        }
        runLayoutRefresh()

        // Self-heal: status items are attached asynchronously and, on macOS 26,
        // hosted by Control Center / MenuBarAgent - a missed first attach left
        // the layout permanently stuck on "divider not ready" because nothing
        // ever re-added the item. Retry on a cooldown so the 3s heartbeat does
        // not thrash the status bar.
        guard layoutModel.refreshIssue != nil,
              Date().timeIntervalSince(lastControlRepairDate) > 3
        else { return }

        lastControlRepairDate = Date()
        var repaired = false
        for section in sections {
            if section.name == .alwaysHidden, !MenuBarSettings.enableAlwaysHidden {
                continue
            }
            repaired = section.controlItem.repairAttachmentIfNeeded() || repaired
        }
        guard repaired else { return }
        runLayoutRefresh()
    }

    private func runLayoutRefresh() {
        // 不要按「鼠标所在屏」过滤分隔项：HItem 往往只挂在其中一块屏上，
        // 按鼠标屏过滤就会永远「分隔项尚未就绪」，副屏图标也进不了布局。
        layoutModel.refresh(sections: sections, on: nil)
    }

    /// Refreshes both section membership and item imagery for UI surfaces.
    func refreshMenuBarAssets(on screen: NSScreen? = nil, force: Bool = false) async {
        MenuBarItem.invalidateExtrasCache()
        refreshMenuBarItems()
        let targetScreen = screen ?? screenForMenuBarPresentation
        await MenuBarItemImageCache.shared.updateCache(
            items: layoutModel.allItems,
            on: targetScreen,
            force: force
        )
    }

    // MARK: - Mouse Position (delegated to event manager)

    /// `true` if the mouse is currently inside the menu bar area.
    var isMouseInsideMenuBar: Bool {
        eventManager?.isMouseInsideMenuBar ?? false
    }

    /// `true` if the mouse is inside an empty menu bar space (not over
    /// an item, the notch, or the application menu).
    var isMouseInsideEmptyMenuBarSpace: Bool {
        eventManager?.isMouseInsideEmptyMenuBarSpace ?? false
    }

    // MARK: - Ice Bar

    /// Shows the Ice Bar for the given section.
    func showIceBar(section: MenuBarSection.Name = .hidden) {
        guard let screen = screenForMenuBarPresentation else { return }
        Task { @MainActor in
            await iceBarPanel?.show(section: section, on: screen)
        }
    }

    /// Hides the Ice Bar.
    func hideIceBar() {
        iceBarPanel?.close()
    }

    /// Toggles the Ice Bar.
    func toggleIceBar() {
        if iceBarPanel?.isVisible == true {
            hideIceBar()
        } else {
            showIceBar()
        }
    }

    /// Re-applies interaction and appearance settings that affect existing
    /// status items. UserDefaults changes alone do not invalidate NSStatusItem.
    func refreshControlItems() {
        sections.forEach { $0.controlItem.refreshConfiguration() }
        refreshMenuBarItems()
        scheduleControlItemOrderRepair()
    }

    /// Ensures the always-hidden delimiter stays to the left of the hidden
    /// delimiter. macOS chooses an arbitrary initial position for a newly
    /// enabled NSStatusItem, so the three-section model is invalid until this
    /// relationship is repaired once.
    private func scheduleControlItemOrderRepair() {
        controlOrderRepairTask?.cancel()
        guard MenuBarSettings.enableAlwaysHidden else { return }

        controlOrderRepairTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            self?.refreshMenuBarItems()
            guard
                !Task.isCancelled,
                let self,
                let hiddenItem = layoutModel.controlItem(for: .hidden),
                let alwaysItem = layoutModel.controlItem(for: .alwaysHidden),
                hiddenItem.frame.maxX <= alwaysItem.frame.minX,
                !MenuBarItemManager.shared.isMovingItem
            else { return }

            do {
                try await MenuBarItemManager.shared.move(
                    item: alwaysItem,
                    to: .leftOfItem(hiddenItem)
                )
                try? await Task.sleep(for: .milliseconds(100))
                await self.refreshMenuBarAssets()
            } catch {
                DebugLog.error("MenuBar.Controller", "Failed to repair divider order: \(error.localizedDescription)")
            }
        }
    }

    private var screenForMenuBarPresentation: NSScreen? {
        if MenuBarBridging.isActiveSpaceFullscreen {
            return NSScreen.screenWithMouse ?? NSScreen.main
        }
        return NSScreen.screenWithMouse ?? NSScreen.main
    }

    // MARK: - Application Menu Hiding

    /// Hides the application menus by activating the app with .regular
    /// policy. This makes Orbit the frontmost app, causing its menu bar
    /// (which has no visible items) to cover the left side of the menu
    /// bar where application menus normally appear.
    ///
    /// WARNING: setActivationPolicy(.regular) resets NSApp.mainMenu and
    /// can bury floating panels. We save/restore the main menu and
    /// re-show panels after the policy change (same pattern as
    /// AppDelegate.applyDockIconPolicy + setupMainMenu).
    func hideApplicationMenus() {
        guard MenuBarSettings.hideApplicationMenus, !isHidingApplicationMenus else { return }
        // Deliberately NOT `activateOrbit()`: this call wants "activate only if
        // no other app is currently active" (`ignoringOtherApps: false`), which
        // `NSApp.activate()` has no equivalent for. Leaving it as is keeps the
        // existing behavior; if this ever stops covering the app menus, the
        // replacement is `NSApp.activate()` + re-checking `isActive`.
        NSApp.activate(ignoringOtherApps: false)
        NSApp.setActivationPolicy(.regular)
        // Re-install main menu (setActivationPolicy resets it).
        if let appDelegate = AppDelegate.shared {
            appDelegate.setupMainMenu()
        }
        isHidingApplicationMenus = true
    }

    /// Shows the application menus by deactivating the app back to
    /// .accessory policy.
    func showApplicationMenus() {
        guard isHidingApplicationMenus else { return }
        NSApp.setActivationPolicy(.accessory)
        // Re-install main menu after policy change.
        if let appDelegate = AppDelegate.shared {
            appDelegate.setupMainMenu()
        }
        isHidingApplicationMenus = false
    }

    /// Toggles application menu visibility.
    func toggleApplicationMenus() {
        if isHidingApplicationMenus {
            showApplicationMenus()
        } else {
            hideApplicationMenus()
        }
    }

    /// Returns the application menu frame for the given display using
    /// the Accessibility API (no AXSwift dependency needed).
    func getApplicationMenuFrame(for displayID: CGDirectDisplayID) -> CGRect? {
        let displayBounds = CGDisplayBounds(displayID)
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, 0.05)

        var menuBar: AXUIElement?
        let error = AXUIElementCopyElementAtPosition(
            systemWide,
            Float(displayBounds.origin.x + 12),
            Float(displayBounds.origin.y + 8),
            &menuBar
        )
        guard error == .success, let menuBar else { return nil }

        var roleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(menuBar, kAXRoleAttribute as CFString, &roleRef)
        guard roleRef as? String == kAXMenuBarRole else { return nil }

        var childrenRef: CFTypeRef?
        AXUIElementCopyAttributeValue(menuBar, kAXChildrenAttribute as CFString, &childrenRef)
        guard let children = childrenRef as? [AXUIElement] else { return nil }

        var frame = CGRect.null
        for child in children {
            var enabledRef: CFTypeRef?
            AXUIElementCopyAttributeValue(child, kAXEnabledAttribute as CFString, &enabledRef)
            guard enabledRef as? Bool == true else { continue }

            var positionRef: CFTypeRef?
            var sizeRef: CFTypeRef?
            AXUIElementCopyAttributeValue(child, kAXPositionAttribute as CFString, &positionRef)
            AXUIElementCopyAttributeValue(child, kAXSizeAttribute as CFString, &sizeRef)

            if let position = positionRef,
               let size = sizeRef
            {
                var pos = CGPoint.zero
                var sz = CGSize.zero
                guard CFGetTypeID(position) == AXValueGetTypeID(),
                      CFGetTypeID(size) == AXValueGetTypeID()
                else { continue }
                let posAX = position as! AXValue
                let sizeAX = size as! AXValue
                AXValueGetValue(posAX, .cgPoint, &pos)
                AXValueGetValue(sizeAX, .cgSize, &sz)
                // Guard against oversized AX elements on external displays swallowing the full bar
                guard sz.width > 0, sz.width < 320, sz.height > 0, sz.height <= 64 else { continue }
                let itemFrame = CGRect(origin: pos, size: sz)
                frame = frame.union(itemFrame)
            }
        }

        return frame.width > 0 ? frame : nil
    }

    // MARK: - Private

    private func teardownObservers() {
        layoutHeartbeatTimer?.invalidate()
        layoutHeartbeatTimer = nil
        appChangeDebounceWork?.cancel()
        appChangeDebounceWork = nil
        for token in workspaceTokens {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
        workspaceTokens.removeAll()
        for token in appTokens {
            NotificationCenter.default.removeObserver(token)
        }
        appTokens.removeAll()
    }

    private func configureObservers() {
        teardownObservers()
        let wsCenter = NSWorkspace.shared.notificationCenter

        // Focused-app rehide: hide all sections when frontmost app changes.
        workspaceTokens.append(wsCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard MenuBarSettings.rehideStrategy == .focusedApp else { return }
                guard !self.isMouseInsideMenuBar else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    guard !self.isMouseInsideMenuBar else { return }
                    self.hideAllSections()
                }
            }
        })

        // Keep one canonical snapshot warm.
        let heartbeat = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshMenuBarItems()
            }
        }
        heartbeat.tolerance = 0.5
        layoutHeartbeatTimer = heartbeat

        let scheduleAppRefresh: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.appChangeDebounceWork?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    self?.refreshMenuBarItems()
                }
                self.appChangeDebounceWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
            }
        }
        workspaceTokens.append(wsCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main, using: scheduleAppRefresh))
        workspaceTokens.append(wsCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main, using: scheduleAppRefresh))

        // Close Ice Bar on space change or screen parameter change.
        let handleDisplayChange: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.iceBarPanel?.close()
                self?.refreshControlItems()
            }
        }
        workspaceTokens.append(wsCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main, using: handleDisplayChange))
        appTokens.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main, using: handleDisplayChange))
    }
}

//
//  MenuBarController.swift
//  FinderX
//
//  菜单栏管理中央协调器：管理三个分区实例、事件监控器、悬浮栏面板及多屏观察者。
//

import AppKit
import ApplicationServices

extension Notification.Name {
    static let menuBarStateDidChange = Notification.Name("FinderX.menuBarStateDidChange")
}

@MainActor
final class MenuBarController {
    static let shared = MenuBarController()

    // MARK: - 分区与模型

    private(set) var sections: [MenuBarSection] = []

    let layoutModel = MenuBarLayoutModel()

    var visibleSection: MenuBarSection? { section(.visible) }
    var hiddenSection: MenuBarSection? { section(.hidden) }
    var alwaysHiddenSection: MenuBarSection? { section(.alwaysHidden) }

    private(set) var isActive = false

    private var isShowOnHoverPrevented = false

    private(set) var iceBarPanel: IceBarPanel?

    private var isHidingApplicationMenus = false

    // MARK: - 私有状态

    private var eventManager: MenuBarEventManager?
    private var workspaceTokens: [NSObjectProtocol] = []
    private var appTokens: [NSObjectProtocol] = []
    private var layoutHeartbeatTimer: Timer?
    private var appChangeDebounceWork: DispatchWorkItem?
    private var controlOrderRepairTask: Task<Void, Never>?

    private init() {}

    // MARK: - 启用与停用

    func enable() {
        guard !isActive else { return }
        DebugLog.info("MenuBar.Controller", "Enabling menu bar management")

        sections = [
            MenuBarSection(name: .visible, initiallyVisible: MenuBarSettings.showIceIcon),
            MenuBarSection(name: .hidden, initiallyVisible: true),
            MenuBarSection(name: .alwaysHidden, initiallyVisible: MenuBarSettings.enableAlwaysHidden),
        ]

        // 明确同步挂载状态，防止未启用的控制项残留在系统菜单栏
        for section in sections {
            switch section.name {
            case .visible:
                if MenuBarSettings.showIceIcon { section.controlItem.addToMenuBar() }
                else { section.controlItem.removeFromMenuBar() }
            case .hidden:
                section.controlItem.addToMenuBar()
            case .alwaysHidden:
                if MenuBarSettings.enableAlwaysHidden { section.controlItem.addToMenuBar() }
                else { section.controlItem.removeFromMenuBar() }
            }
        }

        iceBarPanel = IceBarPanel()
        isActive = true

        refreshMenuBarItems()
        NotificationCenter.default.post(name: .menuBarStateDidChange, object: nil)

        eventManager = MenuBarEventManager()
        eventManager?.start()

        configureObservers()

        Task { @MainActor in
            for attempt in 0..<4 {
                await refreshMenuBarAssets()
                if layoutModel.refreshIssue == nil { break }
                try? await Task.sleep(
                    for: .milliseconds(120 * (attempt + 1))
                )
            }
            scheduleControlItemOrderRepair()
        }
    }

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

    func toggle() {
        if isActive { disable() } else { enable() }
    }

    // MARK: - 悬停防误触控制

    func preventShowOnHover() {
        isShowOnHoverPrevented = true
    }

    func allowShowOnHover() {
        isShowOnHoverPrevented = false
    }

    var showOnHoverIsPrevented: Bool {
        isShowOnHoverPrevented
    }

    // MARK: - 分区访问与切换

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

    func showAllSections() {
        for section in sections where section.controlItem.isAddedToMenuBar {
            section.controlItem.state = .showItems
        }
    }

    func hideAllSections() {
        for section in sections where section.name != .visible && section.controlItem.isAddedToMenuBar {
            section.hide()
        }
        section(.visible)?.controlItem.state = .hideItems
    }

    // MARK: - 菜单栏项枚举与刷新

    func listVisibleItems() -> [MenuBarItem] {
        refreshMenuBarItems()
        return layoutModel.items(in: .visible)
    }

    func listAllItems() -> [MenuBarItem] {
        refreshMenuBarItems()
        return layoutModel.allItems
    }

    /// 轻量刷新分区归属，不做任何会引起 NSStatusItem 增删闪烁的操作。
    func refreshMenuBarItems() {
        guard isActive else {
            layoutModel.reset()
            return
        }
        guard !MenuBarItemManager.shared.isMovingItem else { return }
        layoutModel.refresh(sections: sections, on: nil)
    }

    /// 刷新布局并抓取菜单栏图标缓存。
    func refreshMenuBarAssets(on screen: NSScreen? = nil, force: Bool = false) async {
        guard !MenuBarItemManager.shared.isMovingItem else { return }
        MenuBarItem.invalidateExtrasCache()
        refreshMenuBarItems()
        let targetScreen = screen ?? screenForMenuBarPresentation
        await MenuBarItemImageCache.shared.updateCache(
            items: layoutModel.allItems,
            on: targetScreen,
            force: force
        )
    }

    // MARK: - 鼠标位置代理

    var isMouseInsideMenuBar: Bool {
        eventManager?.isMouseInsideMenuBar ?? false
    }

    var isMouseInsideEmptyMenuBarSpace: Bool {
        eventManager?.isMouseInsideEmptyMenuBarSpace ?? false
    }

    // MARK: - 玻璃悬浮栏控制

    func showIceBar(section: MenuBarSection.Name = .hidden) {
        guard let screen = screenForMenuBarPresentation else { return }
        Task { @MainActor in
            await iceBarPanel?.show(section: section, on: screen)
        }
    }

    func hideIceBar() {
        iceBarPanel?.close()
    }

    func toggleIceBar() {
        if iceBarPanel?.isVisible == true {
            hideIceBar()
        } else {
            showIceBar()
        }
    }

    func refreshControlItems() {
        for section in sections where section.controlItem.isAddedToMenuBar {
            section.controlItem.refreshConfiguration()
        }
        refreshMenuBarItems()
        scheduleControlItemOrderRepair()
    }

    /// 校验并自动修复控制项之间的左右顺序：
    /// 1. 确保主控图标 `SItem`（若启用）位于 `HItem` 右侧，避免主控图标被隐藏区自身吞掉；
    /// 2. 确保 `AHItem`（若启用）位于 `HItem` 左侧。
    private func scheduleControlItemOrderRepair() {
        controlOrderRepairTask?.cancel()
        guard PermissionManager.isGranted(.accessibility) else { return }

        let needCheckVisible = MenuBarSettings.showIceIcon
        let needCheckAlways = MenuBarSettings.enableAlwaysHidden
        guard needCheckVisible || needCheckAlways else { return }

        controlOrderRepairTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self, self.isActive, !MenuBarItemManager.shared.isMovingItem else {
                return
            }

            self.refreshMenuBarItems()

            // 1. 若主控图标 SItem 自己掉进了隐藏区（在隐藏态下不可见，或在收起态下位于 HItem 左侧），将其移到 HItem 右侧
            if needCheckVisible,
               let visibleItem = self.layoutModel.controlItem(for: .visible),
               let hiddenItem = self.layoutModel.controlItem(for: .hidden),
               let hiddenSec = self.hiddenSection
            {
                let isExpandedHide = hiddenSec.controlItem.state == .hideItems && !hiddenSec.controlItem.isTemporaryMoveAnchor
                let misordered: Bool
                if isExpandedHide {
                    // 注意：隐藏态下 HItem 宽度为 10000，其 midX 会向右溢出数千像素，只能通过 SItem 是否被隐藏遮挡判定！
                    misordered = visibleItem.isOccluded || !visibleItem.isOnScreen
                } else {
                    misordered = !hiddenItem.isOccluded && visibleItem.frame.midX < hiddenItem.frame.midX
                }

                if misordered {
                    try? await MenuBarItemManager.shared.move(
                        item: visibleItem,
                        to: .rightOfItem(hiddenItem)
                    )
                    try? await Task.sleep(for: .milliseconds(120))
                    self.refreshMenuBarItems()
                }
            }

            // 2. 若启用了始终隐藏区，仅在收起态确认 AHItem 位于 HItem 右侧时修复到左侧
            if needCheckAlways,
               !Task.isCancelled,
               let hiddenSec = self.hiddenSection,
               hiddenSec.controlItem.state == .showItems,
               let hiddenItem = self.layoutModel.controlItem(for: .hidden),
               let alwaysItem = self.layoutModel.controlItem(for: .alwaysHidden),
               !alwaysItem.isOccluded,
               !hiddenItem.isOccluded,
               hiddenItem.frame.midX <= alwaysItem.frame.midX,
               !MenuBarItemManager.shared.isMovingItem
            {
                try? await MenuBarItemManager.shared.move(
                    item: alwaysItem,
                    to: .leftOfItem(hiddenItem)
                )
                try? await Task.sleep(for: .milliseconds(120))
                await self.refreshMenuBarAssets()
            }
        }
    }

    private var screenForMenuBarPresentation: NSScreen? {
        NSScreen.menuBarScreenContainingMouse() ?? NSScreen.screenWithMouse ?? NSScreen.main
    }

    // MARK: - 应用菜单区检测（兼容多屏与叶子节点查询）

    func hideApplicationMenus() {
        guard MenuBarSettings.hideApplicationMenus, !isHidingApplicationMenus else { return }
        NSApp.activate(ignoringOtherApps: false)
        NSApp.setActivationPolicy(.regular)
        if let appDelegate = AppDelegate.shared {
            appDelegate.setupMainMenu()
        }
        isHidingApplicationMenus = true
    }

    func showApplicationMenus() {
        guard isHidingApplicationMenus else { return }
        NSApp.setActivationPolicy(.accessory)
        if let appDelegate = AppDelegate.shared {
            appDelegate.setupMainMenu()
        }
        isHidingApplicationMenus = false
    }

    func toggleApplicationMenus() {
        if isHidingApplicationMenus {
            showApplicationMenus()
        } else {
            hideApplicationMenus()
        }
    }

    /// 获取指定显示器左上角应用菜单区域（、应用名、文件、编辑等）的 CG 坐标框。
    func getApplicationMenuFrame(for displayID: CGDirectDisplayID) -> CGRect? {
        let displayBounds = CGDisplayBounds(displayID)
        guard PermissionManager.isGranted(.accessibility) else {
            return CGRect(x: displayBounds.minX, y: displayBounds.minY, width: 380, height: 40)
        }

        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, 0.05)

        var hitElement: AXUIElement?
        let error = AXUIElementCopyElementAtPosition(
            systemWide,
            Float(displayBounds.origin.x + 14),
            Float(displayBounds.origin.y + 10),
            &hitElement
        )

        var resolvedMenuBar: AXUIElement?
        if error == .success, let hitElement {
            var roleRef: CFTypeRef?
            AXUIElementCopyAttributeValue(hitElement, kAXRoleAttribute as CFString, &roleRef)
            let role = roleRef as? String
            if role == (kAXMenuBarRole as String) {
                resolvedMenuBar = hitElement
            } else if role == (kAXMenuBarItemRole as String) {
                // 命中苹果菜单等叶子项时，沿 kAXParentAttribute 向上取出整条 AXMenuBar
                var parentRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(hitElement, kAXParentAttribute as CFString, &parentRef) == .success,
                   let parentRef,
                   CFGetTypeID(parentRef) == AXUIElementGetTypeID()
                {
                    resolvedMenuBar = (parentRef as! AXUIElement)
                }
            }
        }

        // 多屏副屏兜底：若副屏坐标直接命中失败，从当前前台应用读取 AXMenuBar 宽度并映射到目标屏幕左边缘
        if resolvedMenuBar == nil, let frontApp = NSWorkspace.shared.frontmostApplication {
            let axApp = AXUIElementCreateApplication(frontApp.processIdentifier)
            AXUIElementSetMessagingTimeout(axApp, 0.05)
            var mbRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(axApp, kAXMenuBarAttribute as CFString, &mbRef) == .success,
               let mbRef,
               CFGetTypeID(mbRef) == AXUIElementGetTypeID()
            {
                resolvedMenuBar = (mbRef as! AXUIElement)
            }
        }

        guard let menuBar = resolvedMenuBar else { return nil }

        var childrenRef: CFTypeRef?
        AXUIElementCopyAttributeValue(menuBar, kAXChildrenAttribute as CFString, &childrenRef)
        guard let children = childrenRef as? [AXUIElement] else { return nil }

        var unionFrame = CGRect.null
        for child in children {
            var positionRef: CFTypeRef?
            var sizeRef: CFTypeRef?
            AXUIElementCopyAttributeValue(child, kAXPositionAttribute as CFString, &positionRef)
            AXUIElementCopyAttributeValue(child, kAXSizeAttribute as CFString, &sizeRef)

            if let position = positionRef,
               let size = sizeRef,
               CFGetTypeID(position) == AXValueGetTypeID(),
               CFGetTypeID(size) == AXValueGetTypeID()
            {
                var pos = CGPoint.zero
                var sz = CGSize.zero
                AXValueGetValue(position as! AXValue, .cgPoint, &pos)
                AXValueGetValue(size as! AXValue, .cgSize, &sz)
                guard sz.width > 0, sz.width < 360, sz.height > 0, sz.height <= 64 else { continue }
                unionFrame = unionFrame.union(CGRect(origin: pos, size: sz))
            }
        }

        guard unionFrame.width > 0 else { return nil }

        // 若读取到的是另一块屏幕上的 AXMenuBar 坐标，将其宽度精确映射到当前目标屏幕左边缘
        if !displayBounds.intersects(unionFrame) {
            return CGRect(
                x: displayBounds.minX,
                y: displayBounds.minY,
                width: min(unionFrame.width + 16, displayBounds.width * 0.55),
                height: max(unionFrame.height, 36)
            )
        }

        return unionFrame
    }

    // MARK: - 系统事件观察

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

        // 切换焦点应用自动收起（仅在配置为 focusedApp 策略时生效）
        workspaceTokens.append(wsCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !MenuBarItemManager.shared.isMovingItem else { return }
                guard MenuBarSettings.autoRehide, MenuBarSettings.rehideStrategy == .focusedApp else { return }
                guard !self.isMouseInsideMenuBar else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    guard !self.isMouseInsideMenuBar, !MenuBarItemManager.shared.isMovingItem else { return }
                    self.hideAllSections()
                }
            }
        })

        // 温和心跳：仅只读同步布局快照，绝不增删或重置 NSStatusItem
        let heartbeat = Timer.scheduledTimer(withTimeInterval: 4.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshMenuBarItems()
            }
        }
        heartbeat.tolerance = 0.8
        layoutHeartbeatTimer = heartbeat

        let scheduleAppRefresh: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.appChangeDebounceWork?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    self?.refreshMenuBarItems()
                }
                self.appChangeDebounceWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
            }
        }
        workspaceTokens.append(wsCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main, using: scheduleAppRefresh))
        workspaceTokens.append(wsCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main, using: scheduleAppRefresh))

        // 切换桌面空间（含双屏点击切换活跃屏）时仅收起悬浮栏并轻量刷新，绝不重设 NSStatusItem 引发闪烁
        workspaceTokens.append(wsCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.iceBarPanel?.close()
                self?.refreshMenuBarItems()
            }
        })

        // 显示器插拔或分辨率变化时收起悬浮栏并刷新布局
        appTokens.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.iceBarPanel?.close()
                self?.refreshMenuBarItems()
            }
        })
    }
}

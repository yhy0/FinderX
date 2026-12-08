//
//  MenuBarEventManager.swift
//  FinderX
//
//  监听鼠标悬停、点击、滚轮与手动 Cmd+拖拽，准确识别多屏菜单栏空白区、
//  右上角状态栏图标区、刘海区及左上角应用菜单区，杜绝误触发导致菜单栏乱跳。
//

import AppKit

@MainActor
final class MenuBarEventManager {
    // MARK: - 事件监听器

    private var mouseDownMonitor: UniversalEventMonitor?
    private var mouseUpMonitor: UniversalEventMonitor?
    private var mouseDraggedMonitor: UniversalEventMonitor?
    private var mouseMovedMonitor: UniversalEventMonitor?
    private var scrollWheelMonitor: UniversalEventMonitor?

    private var hoverTask: Task<Void, Never>?

    private var lastScrollTriggerDate = Date.distantPast
    private static let scrollCooldown: TimeInterval = 0.32

    private var mouseMovedDebounceTimer: Timer?
    private static let mouseMovedDebounce: TimeInterval = 0.05

    /// 记录用户是否正在顶部菜单栏手动按住 ⌘ 拖拽图标，松手后自动刷新分区布局。
    private var isUserCommandDraggingInMenuBar = false

    // MARK: - 启停管理

    func start() {
        guard mouseDownMonitor == nil else { return }
        DebugLog.info("MenuBar.EventManager", "Starting event monitors")

        mouseDownMonitor = UniversalEventMonitor(mask: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            self?.handleMouseDown(event)
            return event
        }

        mouseUpMonitor = UniversalEventMonitor(mask: .leftMouseUp) { [weak self] event in
            self?.handleMouseUp(event)
            return event
        }

        mouseDraggedMonitor = UniversalEventMonitor(mask: .leftMouseDragged) { [weak self] event in
            self?.handleMouseDragged(event)
            return event
        }

        mouseMovedMonitor = UniversalEventMonitor(mask: .mouseMoved) { [weak self] _ in
            self?.handleMouseMoved()
            return nil
        }

        scrollWheelMonitor = UniversalEventMonitor(mask: .scrollWheel) { [weak self] event in
            self?.handleScroll(event)
            return event
        }

        // 注意：localMonitor 若返回 nil 会吞掉本应用内事件，mouseMoved 必须原样返回 event！
        mouseMovedMonitor?.stop()
        mouseMovedMonitor = UniversalEventMonitor(mask: .mouseMoved) { [weak self] event in
            self?.handleMouseMoved()
            return event
        }

        mouseDownMonitor?.start()
        mouseUpMonitor?.start()
        mouseDraggedMonitor?.start()
        mouseMovedMonitor?.start()
        scrollWheelMonitor?.start()
    }

    func stop() {
        DebugLog.info("MenuBar.EventManager", "Stopping event monitors")
        mouseDownMonitor?.stop()
        mouseUpMonitor?.stop()
        mouseDraggedMonitor?.stop()
        mouseMovedMonitor?.stop()
        scrollWheelMonitor?.stop()
        mouseDownMonitor = nil
        mouseUpMonitor = nil
        mouseDraggedMonitor = nil
        mouseMovedMonitor = nil
        scrollWheelMonitor = nil
        hoverTask?.cancel()
        hoverTask = nil
        mouseMovedDebounceTimer?.invalidate()
        mouseMovedDebounceTimer = nil
        isUserCommandDraggingInMenuBar = false
    }

    // MARK: - 事件分发处理

    private func handleMouseDown(_ event: NSEvent) {
        guard MenuBarController.shared.isActive else { return }
        guard !MenuBarItemManager.shared.isMovingItem else { return }

        // 按住 ⌘ 点击准备手动拖拽菜单栏图标时，不触发点击展开/收起切换
        if event.modifierFlags.contains(.command) {
            return
        }

        let inMenuBar = isMouseInMenuBarArea

        if MenuBarSettings.showOnClick, inMenuBar, isMouseInsideEmptyMenuBarSpace {
            // 若玻璃悬浮栏刚由外部点击监控收起，避免同一点击再次将它弹开
            if MenuBarSettings.useIceBar,
               let panel = MenuBarController.shared.iceBarPanel,
               panel.didDismissFromOutsideClickRecently
            {
                MenuBarController.shared.preventShowOnHover()
                return
            }

            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(35))
                guard !MenuBarItemManager.shared.isMovingItem else { return }
                let controller = MenuBarController.shared
                if NSEvent.modifierFlags.contains(.option),
                   MenuBarSettings.canToggleAlwaysHidden,
                   MenuBarSettings.enableAlwaysHidden
                {
                    controller.toggleSection(.alwaysHidden)
                } else {
                    controller.toggleSection(.hidden)
                }
                controller.preventShowOnHover()
            }
        }

        if MenuBarSettings.showOnHover, inMenuBar {
            if isMouseInsideMenuBarItem {
                if MenuBarController.shared.sections.contains(where: { !$0.isHidden }) {
                    MenuBarController.shared.preventShowOnHover()
                }
            } else {
                MenuBarController.shared.preventShowOnHover()
            }
        }

        if MenuBarSettings.autoRehide,
           MenuBarSettings.rehideStrategy == .smart,
           event.type == .leftMouseDown,
           !inMenuBar,
           !isMouseInsideIceBar(includeBridge: false)
        {
            handleSmartRehide(with: event)
        }
    }

    private func handleMouseUp(_ event: NSEvent) {
        guard isUserCommandDraggingInMenuBar else { return }
        isUserCommandDraggingInMenuBar = false
        guard !MenuBarItemManager.shared.isMovingItem else { return }

        // 用户在顶部菜单栏手动完成 ⌘+拖拽后，刷新布局快照以同步最新分区结果
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(160))
            guard !MenuBarItemManager.shared.isMovingItem else { return }
            MenuBarItem.invalidateExtrasCache()
            MenuBarController.shared.refreshMenuBarItems()
        }
    }

    private var isMouseInMenuBarArea: Bool {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.contains { $0.containsMenuBarMouse(mouseLocation) }
    }

    func isMouseInsideIceBar(includeBridge: Bool) -> Bool {
        guard let panel = MenuBarController.shared.iceBarPanel, panel.isVisible else {
            return false
        }
        var frame = panel.frame
        if includeBridge {
            frame.size.height += 14
        }
        return frame.contains(NSEvent.mouseLocation)
    }

    private func handleMouseMoved() {
        guard MenuBarController.shared.isActive else { return }
        guard !MenuBarItemManager.shared.isMovingItem else { return }

        if MenuBarController.shared.showOnHoverIsPrevented {
            if !isMouseInMenuBarArea && !isMouseInsideIceBar(includeBridge: true) {
                MenuBarController.shared.allowShowOnHover()
            }
            return
        }

        guard MenuBarSettings.showOnHover else { return }

        mouseMovedDebounceTimer?.invalidate()
        mouseMovedDebounceTimer = Timer.scheduledTimer(
            withTimeInterval: Self.mouseMovedDebounce,
            repeats: false
        ) { [weak self] _ in
            Task { @MainActor in
                self?.processHover()
            }
        }
    }

    private func processHover() {
        let controller = MenuBarController.shared
        guard let hiddenSection = controller.hiddenSection else { return }
        guard !MenuBarItemManager.shared.isMovingItem else { return }

        let delay = max(0.08, MenuBarSettings.showOnHoverDelay)

        hoverTask?.cancel()
        hoverTask = Task { @MainActor in
            if hiddenSection.isHidden {
                guard isMouseInMenuBarArea else { return }
                guard isMouseInsideEmptyMenuBarSpace else { return }
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                guard !MenuBarItemManager.shared.isMovingItem else { return }
                guard isMouseInsideEmptyMenuBarSpace else { return }
                guard !controller.showOnHoverIsPrevented else { return }
                hiddenSection.show()
            } else {
                // 若未开启自动重隐，悬停离开菜单栏时不强行收起用户已展开的分区
                guard MenuBarSettings.autoRehide else { return }
                guard !isMouseInMenuBarArea && !isMouseInsideIceBar(includeBridge: true) else { return }
                let hideDelay = max(delay, 0.35)
                try? await Task.sleep(for: .seconds(hideDelay))
                guard !Task.isCancelled else { return }
                guard !MenuBarItemManager.shared.isMovingItem else { return }
                guard !isMouseInMenuBarArea && !isMouseInsideIceBar(includeBridge: true) else { return }
                hiddenSection.hide()
            }
        }
    }

    private func handleSmartRehide(with event: NSEvent) {
        let controller = MenuBarController.shared

        guard event.window !== controller.iceBarPanel else { return }
        guard controller.sections.contains(where: { !$0.isHidden }) else { return }
        guard !isMouseInMenuBarArea else { return }

        Task { @MainActor in
            let initialSpaceID = MenuBarBridging.activeSpaceID

            try? await Task.sleep(for: .seconds(0.25))
            guard !MenuBarItemManager.shared.isMovingItem else { return }

            if MenuBarBridging.activeSpaceID != initialSpaceID {
                controller.hideAllSections()
                return
            }

            guard let mouseLocation = CGEvent(source: nil)?.location else { return }

            let windowUnderMouse = WindowInfo.getOnScreenWindows(excludeDesktopWindows: false)
                .filter { $0.layer < CGWindowLevelForKey(.cursorWindow) }
                .first { $0.frame.contains(mouseLocation) && $0.title?.isEmpty == false }

            guard let window = windowUnderMouse,
                  let owningApp = window.owningApplication
            else {
                return
            }

            if owningApp.bundleIdentifier != "com.apple.dock" {
                guard owningApp.isActive, owningApp.activationPolicy == .regular else {
                    return
                }
            }

            controller.hideAllSections()
        }
    }

    private func handleMouseDragged(_ event: NSEvent) {
        guard !MenuBarItemManager.shared.isMovingItem else { return }
        guard event.modifierFlags.contains(.command),
              isMouseInMenuBarArea
        else {
            return
        }
        isUserCommandDraggingInMenuBar = true
        MenuBarController.shared.showAllSections()
    }

    private func handleScroll(_ event: NSEvent) {
        guard !MenuBarItemManager.shared.isMovingItem else { return }
        guard MenuBarSettings.showOnScroll else { return }
        guard isMouseInMenuBarArea else { return }
        guard event.momentumPhase == [] else { return }
        guard Date().timeIntervalSince(lastScrollTriggerDate) >= Self.scrollCooldown else { return }
        guard let hiddenSection = MenuBarController.shared.hiddenSection else { return }

        let dominantDelta = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX)
            ? event.scrollingDeltaY
            : event.scrollingDeltaX

        if dominantDelta > 4 {
            lastScrollTriggerDate = Date()
            hiddenSection.show()
        } else if dominantDelta < -4 {
            lastScrollTriggerDate = Date()
            hiddenSection.hide()
        }
    }

    // MARK: - 多屏鼠标区域精确判定

    var bestScreen: NSScreen? {
        NSScreen.menuBarScreenContainingMouse() ?? NSScreen.screenWithMouse ?? NSScreen.main
    }

    var mouseLocationCG: CGPoint? {
        CGEvent(source: nil)?.location
    }

    var mouseLocationAppKit: CGPoint? {
        CGEvent(source: nil)?.unflippedLocation
    }

    var isMouseInsideMenuBar: Bool {
        guard let screen = bestScreen else { return false }
        if MenuBarBridging.isActiveSpaceFullscreen {
            guard let mouseLocation = mouseLocationCG,
                  let menuBarWindow = WindowInfo.getMenuBarWindow(
                    from: WindowInfo.getOnScreenWindows(excludeDesktopWindows: false),
                    for: screen.displayID
                  )
            else {
                return false
            }
            return menuBarWindow.frame.contains(mouseLocation)
        }
        guard let mouseLocation = mouseLocationAppKit else { return false }
        return screen.containsMenuBarMouse(mouseLocation)
    }

    var isMouseInsideMenuBarItem: Bool {
        guard isMouseInMenuBarArea else { return false }
        guard let screen = bestScreen,
              let mouseLocation = mouseLocationCG
        else {
            return false
        }

        let targetBounds = CGDisplayBounds(screen.displayID)

        // 未授权辅助功能时保护屏幕右上角系统状态栏区，防止鼠标经过时钟/Wi-Fi 时乱弹
        if !PermissionManager.isGranted(.accessibility) {
            return (targetBounds.maxX - mouseLocation.x) <= 360
        }

        let dividerTitles: Set<String> = [
            ControlItem.Identifier.hidden.rawValue,
            ControlItem.Identifier.alwaysHidden.rawValue,
        ]

        let directItems = MenuBarItem.getMenuBarItems(
            on: screen.displayID,
            onScreenOnly: true,
            activeSpaceOnly: false
        ).filter { $0.isCompactStatusItem && !dividerTitles.contains($0.title ?? "") }

        if !directItems.isEmpty {
            return directItems.contains { $0.frame.insetBy(dx: -2, dy: -4).contains(mouseLocation) }
        }

        // 多屏适配：AXExtrasMenuBar 仅返回活跃菜单栏屏幕上的图标坐标；
        // 当鼠标位于另一块副屏时，按距离屏幕右边缘的相同可见图标总跨度进行映射判定。
        let allVisibleItems = MenuBarItem.getMenuBarItems(
            on: nil,
            onScreenOnly: true,
            activeSpaceOnly: false
        ).filter { !$0.isOccluded && $0.isCompactStatusItem && !dividerTitles.contains($0.title ?? "") }

        if let sample = allVisibleItems.first,
           let sourceScreen = MenuBarGeometry.screen(containing: sample.frame)
        {
            let sourceBounds = CGDisplayBounds(sourceScreen.displayID)
            let sameSourceItems = allVisibleItems.filter { sourceBounds.intersects($0.frame) }
            if let leftmostX = sameSourceItems.map(\.frame.minX).min() {
                let trailingOccupiedWidth = max(0, sourceBounds.maxX - leftmostX)
                let distFromTargetRight = targetBounds.maxX - mouseLocation.x
                if distFromTargetRight <= trailingOccupiedWidth + 8 {
                    return true
                }
            }
        }

        return false
    }

    var isMouseInsideNotch: Bool {
        guard let screen = bestScreen,
              let mouseLocation = mouseLocationAppKit,
              let notchFrame = screen.frameOfNotch
        else {
            return false
        }
        return notchFrame.insetBy(dx: -6, dy: -2).contains(mouseLocation)
    }

    private var cachedAppMenuFrame: CGRect?
    private var cachedAppMenuDisplay: CGDirectDisplayID?
    private var appMenuFrameCacheTimer: Date?

    var isMouseInsideApplicationMenu: Bool {
        guard let screen = bestScreen,
              let mouseLocation = mouseLocationCG
        else {
            return false
        }
        guard isMouseInMenuBarArea else { return false }

        let now = Date()
        let displayChanged = cachedAppMenuDisplay != screen.displayID
        if cachedAppMenuFrame == nil || displayChanged
            || appMenuFrameCacheTimer.map({ now.timeIntervalSince($0) > 2.0 }) ?? true
        {
            cachedAppMenuFrame = MenuBarController.shared.getApplicationMenuFrame(for: screen.displayID)
            cachedAppMenuDisplay = screen.displayID
            appMenuFrameCacheTimer = now
        }

        guard let appMenuFrame = cachedAppMenuFrame else {
            let bounds = CGDisplayBounds(screen.displayID)
            return (mouseLocation.x - bounds.minX) <= 340
        }
        return appMenuFrame.insetBy(dx: -4, dy: -4).contains(mouseLocation)
    }

    var isMouseInsideEmptyMenuBarSpace: Bool {
        isMouseInMenuBarArea
            && !isMouseInsideMenuBarItem
            && !isMouseInsideNotch
            && !isMouseInsideApplicationMenu
    }
}

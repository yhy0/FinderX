//
//  MenuBarEventManager.swift
//  FinderX
//
//  Monitors mouse events (hover, click, scroll) to trigger show/hide
//  of menu bar sections smoothly without false triggers on app menus
//  or premature closing while moving into the floating Ice Bar.
//

import AppKit

@MainActor
final class MenuBarEventManager {
    // MARK: - Monitors

    private var mouseDownMonitor: UniversalEventMonitor?
    private var mouseDraggedMonitor: UniversalEventMonitor?
    private var mouseMovedMonitor: UniversalEventMonitor?
    private var scrollWheelMonitor: UniversalEventMonitor?

    /// Hover detection state.
    private var hoverTask: Task<Void, Never>?

    /// Scroll cooldown to prevent inertial momentum from toggling repeatedly.
    private var lastScrollTriggerDate = Date.distantPast
    private static let scrollCooldown: TimeInterval = 0.32

    /// Debounce: only process mouseMoved after the mouse has been still
    /// for this many seconds.
    private var mouseMovedDebounceTimer: Timer?
    private static let mouseMovedDebounce: TimeInterval = 0.04

    // MARK: - Start / Stop

    func start() {
        guard mouseDownMonitor == nil else { return }
        DebugLog.info("MenuBar.EventManager", "Starting event monitors")

        mouseDownMonitor = UniversalEventMonitor(mask: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            self?.handleMouseDown(event)
            return event
        }

        mouseDraggedMonitor = UniversalEventMonitor(mask: .leftMouseDragged) { [weak self] event in
            self?.handleMouseDragged(event)
            return event
        }

        mouseMovedMonitor = UniversalEventMonitor(mask: .mouseMoved) { [weak self] event in
            self?.handleMouseMoved()
            return event
        }

        scrollWheelMonitor = UniversalEventMonitor(mask: .scrollWheel) { [weak self] event in
            self?.handleScroll(event)
            return event
        }

        mouseDownMonitor?.start()
        mouseDraggedMonitor?.start()
        mouseMovedMonitor?.start()
        scrollWheelMonitor?.start()
    }

    func stop() {
        DebugLog.info("MenuBar.EventManager", "Stopping event monitors")
        mouseDownMonitor?.stop()
        mouseDraggedMonitor?.stop()
        mouseMovedMonitor?.stop()
        scrollWheelMonitor?.stop()
        mouseDownMonitor = nil
        mouseDraggedMonitor = nil
        mouseMovedMonitor = nil
        scrollWheelMonitor = nil
        hoverTask?.cancel()
        hoverTask = nil
        mouseMovedDebounceTimer?.invalidate()
        mouseMovedDebounceTimer = nil
    }

    // MARK: - Handlers

    private func handleMouseDown(_ event: NSEvent) {
        guard MenuBarController.shared.isActive else { return }
        guard !MenuBarItemManager.shared.isMovingItem else { return }

        let inMenuBar = isMouseInMenuBarArea
        DebugLog.info("MenuBar.EventManager", "mouseDown type=\(event.type.rawValue) inMenuBar=\(inMenuBar)")

        // Handle show/hide on click in empty menu bar space.
        if MenuBarSettings.showOnClick, inMenuBar, isMouseInsideEmptyMenuBarSpace {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(35))
                let controller = MenuBarController.shared
                if NSEvent.modifierFlags == .option,
                   MenuBarSettings.canToggleAlwaysHidden,
                   MenuBarSettings.enableAlwaysHidden
                {
                    controller.toggleSection(.alwaysHidden)
                } else {
                    controller.toggleSection(.hidden)
                }
                // Keep hover suppressed until the pointer leaves the menu bar so
                // clicking to collapse doesn't immediately hover-reopen.
                controller.preventShowOnHover()
            }
        }

        // Prevent show-on-hover if clicking inside the menu bar.
        if MenuBarSettings.showOnHover, inMenuBar {
            if isMouseInsideMenuBarItem {
                if MenuBarController.shared.sections.contains(where: { !$0.isHidden }) {
                    MenuBarController.shared.preventShowOnHover()
                }
            } else {
                MenuBarController.shared.preventShowOnHover()
            }
        }

        // Smart rehide: only if a section is currently shown and the
        // mouse is outside both the menu bar and the Ice Bar.
        if MenuBarSettings.autoRehide,
           MenuBarSettings.rehideStrategy == .smart,
           event.type == .leftMouseDown,
           !inMenuBar,
           !isMouseInsideIceBar(includeBridge: false)
        {
            handleSmartRehide(with: event)
        }
    }

    /// Lightweight check: is the mouse in ANY screen's menu bar Y range?
    private var isMouseInMenuBarArea: Bool {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.contains { $0.containsMenuBarMouse(mouseLocation) }
    }

    /// `true` if the mouse is inside the visible Ice Bar panel (optionally including
    /// a small vertical bridge up to the menu bar so moving down from the menu bar
    /// into the Ice Bar never accidentally triggers hover-hide).
    func isMouseInsideIceBar(includeBridge: Bool) -> Bool {
        guard let panel = MenuBarController.shared.iceBarPanel, panel.isVisible else {
            return false
        }
        var frame = panel.frame
        if includeBridge {
            frame.size.height += 12
        }
        return frame.contains(NSEvent.mouseLocation)
    }

    private func handleMouseMoved() {
        guard MenuBarController.shared.isActive else { return }
        guard !MenuBarItemManager.shared.isMovingItem else { return }

        // If hover was temporarily suppressed after a click, re-enable it as soon
        // as the pointer leaves the menu bar and Ice Bar.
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

        let delay = MenuBarSettings.showOnHoverDelay

        hoverTask?.cancel()
        hoverTask = Task { @MainActor in
            if hiddenSection.isHidden {
                guard isMouseInMenuBarArea else { return }
                guard isMouseInsideEmptyMenuBarSpace else { return }
                if delay > 0 {
                    try? await Task.sleep(for: .seconds(delay))
                }
                guard !Task.isCancelled else { return }
                guard isMouseInsideEmptyMenuBarSpace else { return }
                guard !controller.showOnHoverIsPrevented else { return }
                hiddenSection.show()
            } else {
                // Keep open while mouse is in the menu bar OR over the Ice Bar (with bridge).
                guard !isMouseInMenuBarArea && !isMouseInsideIceBar(includeBridge: true) else { return }
                let hideDelay = max(delay, 0.25)
                try? await Task.sleep(for: .seconds(hideDelay))
                guard !Task.isCancelled else { return }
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
        guard event.modifierFlags.contains(.command),
              isMouseInMenuBarArea
        else {
            return
        }
        MenuBarController.shared.showAllSections()
    }

    private func handleScroll(_ event: NSEvent) {
        guard MenuBarSettings.showOnScroll else { return }
        guard isMouseInMenuBarArea else { return }
        // Ignore inertial momentum tail so a single swipe doesn't flap open & closed.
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

    // MARK: - Mouse Position Helpers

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
        let dividerTitles: Set<String> = [
            ControlItem.Identifier.hidden.rawValue,
            ControlItem.Identifier.alwaysHidden.rawValue,
        ]
        // 排除展开后占满整条菜单栏的隐形分隔项（HItem / AHItem），
        // 否则外接扩展屏上的空白菜单栏会被误判为“在图标上”，导致悬停和点击完全失效！
        let items = MenuBarItem.getMenuBarItems(on: screen.displayID, onScreenOnly: true, activeSpaceOnly: false)
            .filter { $0.isCompactStatusItem && !dividerTitles.contains($0.title ?? "") }
        return items.contains { $0.frame.contains(mouseLocation) }
    }

    var isMouseInsideNotch: Bool {
        guard let screen = bestScreen,
              let mouseLocation = mouseLocationAppKit,
              let notchFrame = screen.frameOfNotch
        else {
            return false
        }
        return notchFrame.contains(mouseLocation)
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
            || appMenuFrameCacheTimer.map({ now.timeIntervalSince($0) > 2.5 }) ?? true
        {
            cachedAppMenuFrame = MenuBarController.shared.getApplicationMenuFrame(for: screen.displayID)
            cachedAppMenuDisplay = screen.displayID
            appMenuFrameCacheTimer = now
        }

        guard let appMenuFrame = cachedAppMenuFrame else { return false }
        return appMenuFrame.contains(mouseLocation)
    }

    /// `true` if the mouse is in the menu bar but NOT over a menu bar item,
    /// NOT over the notch, and NOT over the left-side application menu.
    var isMouseInsideEmptyMenuBarSpace: Bool {
        isMouseInMenuBarArea
            && !isMouseInsideMenuBarItem
            && !isMouseInsideNotch
            && !isMouseInsideApplicationMenu
    }
}

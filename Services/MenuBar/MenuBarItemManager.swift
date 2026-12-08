//
//  MenuBarItemManager.swift
//  FinderX
//
//  Manages menu bar item operations: moving items between sections (temporarily
//  revealing hidden sections so items have real on-screen frames, then posting
//  interpolated Cmd+drag CGEvents), clicking items, and temporarily showing
//  hidden items on the correct display.
//

import Cocoa
import OSLog

// MARK: - MoveDestination

/// A destination to move a menu bar item to.
enum MoveDestination: Equatable {
    case leftOfItem(MenuBarItem)
    case rightOfItem(MenuBarItem)

    var logString: String {
        switch self {
        case .leftOfItem(let item): "left of \(item.displayName)"
        case .rightOfItem(let item): "right of \(item.displayName)"
        }
    }

    var targetItem: MenuBarItem {
        switch self {
        case .leftOfItem(let item), .rightOfItem(let item): item
        }
    }
}

// MARK: - CGEventField Extension

private extension CGEventField {
    /// Key to access a field that contains the event's window identifier.
    static let windowID = CGEventField(rawValue: 0x33)!
}

@MainActor
final class MenuBarItemManager {
    static let shared = MenuBarItemManager()

    // MARK: - Temp Show State

    private struct TempShownItemContext {
        let info: String
        let returnDestination: MoveDestination
        let shownInterfaceWindowID: CGWindowID?
    }

    private var tempShownItemContexts: [TempShownItemContext] = []
    private var tempShownItemsTimer: Timer?

    /// Counter to track if items are being moved.
    private var itemMoveCount = 0

    /// `true` if items are currently being moved.
    var isMovingItem: Bool { itemMoveCount > 0 }

    private init() {}

    // MARK: - Live Frame Resolution (CGS + AX Extras Fallback)

    /// Resolves the live, up-to-date frame of `item` from the Window Server or
    /// fresh AX extras (essential on macOS 15/26 where Control Center hosts
    /// status items with synthetic IDs, and after temporarily expanding dividers).
    private func resolveLiveItem(
        for item: MenuBarItem,
        preferredDisplay: CGDirectDisplayID? = nil
    ) -> MenuBarItem? {
        if let frame = MenuBarBridging.getWindowFrame(for: item.windowID),
           frame.width > 1, frame.height > 1
        {
            if let live = MenuBarItem(windowID: item.windowID) {
                return live
            }
            return MenuBarItem.synthetic(
                windowID: item.windowID,
                frame: frame,
                title: item.title,
                ownerPID: item.window.ownerPID
            )
        }

        // Fallback: query fresh items (including AX extras) and match by windowID or identityKey.
        let fresh = MenuBarItem.getMenuBarItems(
            on: preferredDisplay,
            onScreenOnly: false,
            activeSpaceOnly: false
        )
        if let byID = fresh.first(where: { $0.windowID == item.windowID }) {
            return byID
        }
        if let byKey = fresh.first(where: { $0.identityKey == item.identityKey }) {
            return byKey
        }
        if preferredDisplay != nil {
            let allFresh = MenuBarItem.getMenuBarItems(onScreenOnly: false, activeSpaceOnly: false)
            if let byKey = allFresh.first(where: { $0.identityKey == item.identityKey }) {
                return byKey
            }
        }
        return nil
    }

    private func getCurrentFrame(
        for item: MenuBarItem,
        preferredDisplay: CGDirectDisplayID? = nil
    ) -> CGRect? {
        resolveLiveItem(for: item, preferredDisplay: preferredDisplay)?.frame
            ?? MenuBarBridging.getWindowFrame(for: item.windowID)
    }

    // MARK: - CGEvent Factory

    private func createMenuBarMouseEvent(
        type: CGEventType,
        location: CGPoint,
        item: MenuBarItem,
        pid: pid_t,
        source: CGEventSource,
        isMove: Bool
    ) -> CGEvent? {
        let mouseButton: CGMouseButton = (type == .rightMouseDown || type == .rightMouseUp) ? .right : .left

        guard let event = CGEvent(
            mouseEventSource: source,
            mouseType: type,
            mouseCursorPosition: location,
            mouseButton: mouseButton
        ) else {
            return nil
        }

        if isMove && (type == .leftMouseDown || type == .leftMouseDragged || type == .leftMouseUp) {
            event.flags = .maskCommand
        }

        let targetPID = Int64(pid)
        let userData = Int64.random(in: 0...Int64.max)
        let windowID = Int64(
            MenuBarBridging.getWindowFrame(for: item.windowID) == nil ? 0 : item.windowID
        )

        event.setIntegerValueField(.eventTargetUnixProcessID, value: targetPID)
        event.setIntegerValueField(.eventSourceUserData, value: userData)
        event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: windowID)
        event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: windowID)
        event.setIntegerValueField(.windowID, value: windowID)

        if !isMove {
            event.setIntegerValueField(.mouseEventClickState, value: 1)
        }

        return event
    }

    // MARK: - Move Item (temporarily reveals hidden sections + interpolated Cmd+drag)

    func move(item: MenuBarItem, to destination: MoveDestination) async throws {
        guard item.isMovable else { return }
        guard item.windowID != destination.targetItem.windowID else { return }
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }

        let controller = MenuBarController.shared
        let savedStates: [(MenuBarSection, ControlItem.HidingState)] = controller.sections.map {
            ($0, $0.controlItem.state)
        }
        let hadHiddenSections = savedStates.contains { $0.1 == .hideItems }

        let savedCursorLocation = CGEvent(source: nil)?.location

        itemMoveCount += 1
        defer { itemMoveCount -= 1 }

        // Temporarily collapse dividers so both source & target items are
        // actually visible on-screen before we post Cmd+drag CGEvents.
        if hadHiddenSections {
            controller.iceBarPanel?.close()
            for section in controller.sections {
                section.controlItem.state = .showItems
            }
            try? await Task.sleep(for: .milliseconds(140))
            MenuBarItem.invalidateExtrasCache()
        }

        defer {
            if hadHiddenSections {
                for (section, oldState) in savedStates {
                    section.controlItem.state = oldState
                }
            }
            if let savedCursorLocation {
                CGWarpMouseCursorPosition(savedCursorLocation)
            }
            CGDisplayShowCursor(CGMainDisplayID())
        }

        CGDisplayHideCursor(CGMainDisplayID())

        // Resolve target display from the destination item once on-screen.
        let initialTargetFrame = getCurrentFrame(for: destination.targetItem) ?? destination.targetItem.frame
        let preferredDisplay = MenuBarGeometry.displayID(containing: initialTargetFrame)

        if itemIsAtDestination(item, destination: destination, preferredDisplay: preferredDisplay) {
            return
        }

        let pid = item.window.ownerPID

        for attempt in 1...4 {
            MenuBarItem.invalidateExtrasCache()
            guard let liveSource = resolveLiveItem(for: item, preferredDisplay: preferredDisplay),
                  let liveTarget = resolveLiveItem(for: destination.targetItem, preferredDisplay: preferredDisplay)
            else {
                try? await Task.sleep(for: .milliseconds(100))
                continue
            }

            let itemFrame = liveSource.frame
            let targetFrame = liveTarget.frame
            let startPoint = CGPoint(x: itemFrame.midX, y: itemFrame.midY)

            let endPoint: CGPoint
            switch destination {
            case .leftOfItem:
                endPoint = CGPoint(x: targetFrame.minX + 2, y: targetFrame.midY)
            case .rightOfItem:
                endPoint = CGPoint(x: targetFrame.maxX - 2, y: targetFrame.midY)
            }

            guard let mouseDown = createMenuBarMouseEvent(
                type: .leftMouseDown,
                location: startPoint,
                item: liveSource,
                pid: pid,
                source: source,
                isMove: true
            ),
            let mouseUp = createMenuBarMouseEvent(
                type: .leftMouseUp,
                location: endPoint,
                item: liveTarget,
                pid: pid,
                source: source,
                isMove: true
            ) else {
                continue
            }

            // 1. Cmd + MouseDown at source item center
            mouseDown.post(tap: .cgSessionEventTap)
            try? await Task.sleep(for: .milliseconds(20))

            // 2. Smooth interpolated Cmd + MouseDragged steps
            let dragSteps = 5
            for step in 1...dragSteps {
                let t = CGFloat(step) / CGFloat(dragSteps)
                let pt = CGPoint(
                    x: startPoint.x + (endPoint.x - startPoint.x) * t,
                    y: startPoint.y + (endPoint.y - startPoint.y) * t
                )
                if let dragEvent = createMenuBarMouseEvent(
                    type: .leftMouseDragged,
                    location: pt,
                    item: step == dragSteps ? liveTarget : liveSource,
                    pid: pid,
                    source: source,
                    isMove: true
                ) {
                    dragEvent.post(tap: .cgSessionEventTap)
                }
                try? await Task.sleep(for: .milliseconds(10))
            }

            // 3. Cmd + MouseUp at destination edge
            mouseUp.post(tap: .cgSessionEventTap)

            // Wait for WindowServer / Control Center to settle the new position
            try? await Task.sleep(for: .milliseconds(110))
            MenuBarItem.invalidateExtrasCache()

            if itemIsAtDestination(item, destination: destination, preferredDisplay: preferredDisplay) {
                return
            }

            if attempt < 4 {
                try? await wakeUpItem(liveSource, source: source, pid: pid)
                try? await Task.sleep(for: .milliseconds(120))
            }
        }

        MenuBarLogger.itemManager.warning(
            "Move did not reach destination item=\(item.displayName, privacy: .public) destination=\(destination.logString, privacy: .public)"
        )
        throw NSError(
            domain: "FinderX.MenuBarItemMove",
            code: 1,
            userInfo: [
                NSLocalizedDescriptionKey: L(
                    "无法移动“\(item.displayName)”到目标位置（也可按住 ⌘ 直接在顶部菜单栏拖动）",
                    "Could not move “\(item.displayName)” (you can also ⌘-drag directly in the menu bar)"
                ),
            ]
        )
    }

    private func itemIsAtDestination(
        _ item: MenuBarItem,
        destination: MoveDestination,
        preferredDisplay: CGDirectDisplayID? = nil
    ) -> Bool {
        guard
            let itemFrame = getCurrentFrame(for: item, preferredDisplay: preferredDisplay),
            let targetFrame = getCurrentFrame(for: destination.targetItem, preferredDisplay: preferredDisplay)
        else { return false }

        let tolerance: CGFloat = 10
        switch destination {
        case .leftOfItem:
            return abs(itemFrame.maxX - targetFrame.minX) <= tolerance
                || (itemFrame.midX < targetFrame.midX && targetFrame.minX - itemFrame.maxX <= 16 && targetFrame.minX - itemFrame.maxX >= -4)
        case .rightOfItem:
            return abs(itemFrame.minX - targetFrame.maxX) <= tolerance
                || (itemFrame.midX > targetFrame.midX && itemFrame.minX - targetFrame.maxX <= 16 && itemFrame.minX - targetFrame.maxX >= -4)
        }
    }

    private func wakeUpItem(_ item: MenuBarItem, source: CGEventSource, pid: pid_t) async throws {
        let frame = getCurrentFrame(for: item) ?? item.frame
        let point = CGPoint(x: frame.midX, y: frame.midY)

        guard let mouseDown = createMenuBarMouseEvent(
            type: .leftMouseDown,
            location: point,
            item: item,
            pid: pid,
            source: source,
            isMove: true
        ),
        let mouseUp = createMenuBarMouseEvent(
            type: .leftMouseUp,
            location: point,
            item: item,
            pid: pid,
            source: source,
            isMove: true
        ) else {
            return
        }

        mouseDown.post(tap: .cgSessionEventTap)
        try? await Task.sleep(for: .milliseconds(25))
        mouseUp.post(tap: .cgSessionEventTap)
        try? await Task.sleep(for: .milliseconds(40))
    }

    // MARK: - Click Item

    func click(item: MenuBarItem, with mouseButton: CGMouseButton = .left) async throws {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        guard let frame = getCurrentFrame(for: item) else { return }

        let clickPoint = CGPoint(x: frame.midX, y: frame.midY)
        let pid = item.window.ownerPID

        let downType: CGEventType = mouseButton == .left ? .leftMouseDown : .rightMouseDown
        let upType: CGEventType = mouseButton == .left ? .leftMouseUp : .rightMouseUp

        guard let mouseDown = createMenuBarMouseEvent(
            type: downType,
            location: clickPoint,
            item: item,
            pid: pid,
            source: source,
            isMove: false
        ),
        let mouseUp = createMenuBarMouseEvent(
            type: upType,
            location: clickPoint,
            item: item,
            pid: pid,
            source: source,
            isMove: false
        ) else {
            return
        }

        mouseDown.post(tap: .cgSessionEventTap)
        try? await Task.sleep(for: .milliseconds(40))
        mouseUp.post(tap: .cgSessionEventTap)
    }

    // MARK: - Temp Show Item

    func tempShowItem(_ item: MenuBarItem, clickWhenFinished: Bool, mouseButton: CGMouseButton = .left) {
        if let latest = MenuBarItem(windowID: item.windowID), latest.isOnScreen {
            if clickWhenFinished {
                Task {
                    try? await click(item: latest, with: mouseButton)
                }
            }
            return
        }

        let controller = MenuBarController.shared
        controller.refreshMenuBarItems()
        let allItems = controller.layoutModel.allItems

        let preferredDisplayBounds: CGRect? = {
            if let disp = MenuBarGeometry.displayID(containing: item.frame) {
                return CGDisplayBounds(disp)
            }
            if let mouseScreen = NSScreen.menuBarScreenContainingMouse() {
                return CGDisplayBounds(mouseScreen.displayID)
            }
            return nil
        }()

        let targetItem = allItems.first(where: {
            $0.isOnScreen && $0.canBeHidden && (preferredDisplayBounds?.intersects($0.frame) ?? true)
        }) ?? allItems.first(where: { $0.isOnScreen && $0.canBeHidden })

        guard let targetItem else { return }

        let returnDestination: MoveDestination
        if let index = allItems.firstIndex(where: { $0.windowID == item.windowID }) {
            if index + 1 < allItems.count {
                returnDestination = .leftOfItem(allItems[index + 1])
            } else if index > 0 {
                returnDestination = .rightOfItem(allItems[index - 1])
            } else {
                returnDestination = .leftOfItem(targetItem)
            }
        } else {
            returnDestination = .leftOfItem(targetItem)
        }

        let initialWindows = WindowInfo.getOnScreenWindows()

        Task {
            if clickWhenFinished {
                try? await move(item: item, to: .leftOfItem(targetItem))
                try? await click(item: item, with: mouseButton)
            } else {
                try? await move(item: item, to: .leftOfItem(targetItem))
            }

            try? await Task.sleep(for: .milliseconds(100))

            let currentWindows = WindowInfo.getOnScreenWindows()
            let itemPID = item.window.ownerPID
            let shownInterfaceWindow = currentWindows.first { currentWindow in
                guard currentWindow.ownerPID == itemPID else { return false }
                return !initialWindows.contains { $0.windowID == currentWindow.windowID }
            }

            let context = TempShownItemContext(
                info: item.title ?? "\(item.windowID)",
                returnDestination: returnDestination,
                shownInterfaceWindowID: shownInterfaceWindow?.windowID
            )
            tempShownItemContexts.append(context)
            runTempShownItemTimer(for: 15)
        }
    }

    func rehideTempShownItems() async {
        guard !tempShownItemContexts.isEmpty else { return }

        let isShowingInterface = tempShownItemContexts.contains { context in
            guard let windowID = context.shownInterfaceWindowID,
                  let window = WindowInfo(windowID: windowID)
            else { return false }
            return window.isOnScreen
        }

        if isShowingInterface {
            runTempShownItemTimer(for: 3)
            return
        }

        let items = MenuBarItem.getMenuBarItems(onScreenOnly: false, activeSpaceOnly: true)

        while let context = tempShownItemContexts.popLast() {
            guard let item = items.first(where: { $0.title == context.info || "\($0.windowID)" == context.info }) else {
                continue
            }
            try? await move(item: item, to: context.returnDestination)
        }

        tempShownItemsTimer?.invalidate()
        tempShownItemsTimer = nil
    }

    private func runTempShownItemTimer(for interval: TimeInterval) {
        tempShownItemsTimer?.invalidate()
        tempShownItemsTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in
                await self?.rehideTempShownItems()
            }
        }
    }
}

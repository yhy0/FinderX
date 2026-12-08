//
//  MenuBarItemManager.swift
//  FinderX
//
//  Manages menu bar item operations: moving items between sections (via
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

    // MARK: - Get Current Frame

    private func getCurrentFrame(for item: MenuBarItem) -> CGRect? {
        MenuBarBridging.getWindowFrame(for: item.windowID) ?? item.frame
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

        // Move events (down + drag + up) carry .maskCommand so macOS
        // recognizes the sequence as a status-item drag rearrange.
        if isMove && (type == .leftMouseDown || type == .leftMouseDragged) {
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

    // MARK: - Move Item (smooth interpolated Cmd+drag with retry)

    func move(item: MenuBarItem, to destination: MoveDestination) async throws {
        guard item.isMovable else { return }
        guard item.windowID != destination.targetItem.windowID else { return }
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        guard let initialFrame = getCurrentFrame(for: item) else { return }

        if itemIsAtDestination(item, destination: destination) { return }

        let savedCursorLocation = CGEvent(source: nil)?.location
        let targetDisplay = MenuBarGeometry.displayID(containing: initialFrame) ?? CGMainDisplayID()

        itemMoveCount += 1
        defer { itemMoveCount -= 1 }

        CGDisplayHideCursor(targetDisplay)
        defer {
            if let savedCursorLocation {
                CGWarpMouseCursorPosition(savedCursorLocation)
            }
            CGDisplayShowCursor(targetDisplay)
        }

        let pid = item.window.ownerPID

        for attempt in 1...4 {
            guard let itemFrame = getCurrentFrame(for: item) else { return }
            let startPoint = CGPoint(x: itemFrame.midX, y: itemFrame.midY)

            let endPoint: CGPoint
            switch destination {
            case .leftOfItem(let target):
                guard let targetFrame = getCurrentFrame(for: target) else { return }
                endPoint = CGPoint(x: targetFrame.minX, y: targetFrame.midY)
            case .rightOfItem(let target):
                guard let targetFrame = getCurrentFrame(for: target) else { return }
                endPoint = CGPoint(x: targetFrame.maxX, y: targetFrame.midY)
            }

            guard let mouseDown = createMenuBarMouseEvent(
                type: .leftMouseDown,
                location: startPoint,
                item: item,
                pid: pid,
                source: source,
                isMove: true
            ),
            let mouseUp = createMenuBarMouseEvent(
                type: .leftMouseUp,
                location: endPoint,
                item: destination.targetItem,
                pid: pid,
                source: source,
                isMove: true
            ) else {
                continue
            }

            // 1. Cmd + MouseDown at source item center
            mouseDown.post(tap: .cgSessionEventTap)
            try? await Task.sleep(for: .milliseconds(16))

            // 2. Interpolated Cmd + MouseDragged steps so macOS 14–26 reliably enters drag mode
            let dragSteps = 4
            for step in 1...dragSteps {
                let t = CGFloat(step) / CGFloat(dragSteps)
                let pt = CGPoint(
                    x: startPoint.x + (endPoint.x - startPoint.x) * t,
                    y: startPoint.y + (endPoint.y - startPoint.y) * t
                )
                if let dragEvent = createMenuBarMouseEvent(
                    type: .leftMouseDragged,
                    location: pt,
                    item: step == dragSteps ? destination.targetItem : item,
                    pid: pid,
                    source: source,
                    isMove: true
                ) {
                    dragEvent.post(tap: .cgSessionEventTap)
                }
                try? await Task.sleep(for: .milliseconds(8))
            }

            // 3. MouseUp at destination edge
            mouseUp.post(tap: .cgSessionEventTap)

            // Wait briefly for WindowServer to settle the new frame
            try? await Task.sleep(for: .milliseconds(90))

            if itemIsAtDestination(item, destination: destination) {
                MenuBarItem.invalidateExtrasCache()
                return
            }

            if attempt < 4 {
                try? await wakeUpItem(item, source: source, pid: pid)
                try? await Task.sleep(for: .milliseconds(140))
            }
        }

        MenuBarLogger.itemManager.warning(
            "Move did not reach destination item=\(item.displayName, privacy: .public) destination=\(destination.logString, privacy: .public) initialX=\(initialFrame.minX)"
        )
        throw NSError(
            domain: "FinderX.MenuBarItemMove",
            code: 1,
            userInfo: [
                NSLocalizedDescriptionKey: L(
                    "无法移动“\(item.displayName)”到目标位置，请确认辅助功能权限后重试。",
                    "Could not move “\(item.displayName)” to the target position. Please retry."
                ),
            ]
        )
    }

    private func itemIsAtDestination(
        _ item: MenuBarItem,
        destination: MoveDestination
    ) -> Bool {
        guard
            let itemFrame = getCurrentFrame(for: item),
            let targetFrame = getCurrentFrame(for: destination.targetItem)
        else { return false }

        let tolerance: CGFloat = 4
        switch destination {
        case .leftOfItem:
            return abs(itemFrame.maxX - targetFrame.minX) <= tolerance
        case .rightOfItem:
            return abs(itemFrame.minX - targetFrame.maxX) <= tolerance
        }
    }

    private func wakeUpItem(_ item: MenuBarItem, source: CGEventSource, pid: pid_t) async throws {
        guard let frame = getCurrentFrame(for: item) else { return }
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

        // Prefer an on-screen anchor item on the same display as the hidden item (or mouse display).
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

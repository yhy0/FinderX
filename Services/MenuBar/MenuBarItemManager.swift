//
//  MenuBarItemManager.swift
//  FinderX
//
//  负责菜单栏图标的交互操作：
//  1. 跨分区/同分区拖拽移动（临时展开分隔锚点 + 同步光标位置的全局 HID Cmd+Drag 事件流，兼容 macOS 26+ MenuBarAgent）；
//  2. 点击图标弹出原生菜单；
//  3. 在玻璃悬浮栏中无损临时展开并点击隐藏图标，交互结束后自动重新折叠。
//

import AppKit
import ApplicationServices

// MARK: - 移动目标定义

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

@MainActor
final class MenuBarItemManager {
    static let shared = MenuBarItemManager()

    // MARK: - 临时展开点击状态

    private var tempRevealRestoreSections: [(MenuBarSection, ControlItem.HidingState)] = []
    private var tempRevealShownWindowPID: pid_t?
    private var tempRevealBaselineWindows: Set<CGWindowID> = []
    private var tempShownItemsTimer: Timer?

    private var itemMoveCount = 0

    /// 当前是否正在执行程序化图标移动（供事件监听器回避干扰）。
    var isMovingItem: Bool { itemMoveCount > 0 }

    private init() {}

    // MARK: - 实时在屏坐标解析

    private func resolveLiveItem(
        for item: MenuBarItem,
        in freshItems: [MenuBarItem],
        preferredBounds: CGRect? = nil
    ) -> MenuBarItem? {
        let nonOccluded = freshItems.filter { !$0.isOccluded }

        func pickBest(_ matches: [MenuBarItem]) -> MenuBarItem? {
            guard !matches.isEmpty else { return nil }
            if let preferredBounds,
               let onPreferred = matches.first(where: { preferredBounds.intersects($0.frame) })
            {
                return onPreferred
            }
            return matches.first
        }

        let byID = nonOccluded.filter { $0.windowID == item.windowID }
        if let hit = pickBest(byID) { return hit }

        let byKey = nonOccluded.filter { $0.identityKey == item.identityKey }
        if let hit = pickBest(byKey) { return hit }

        if let title = item.title, !title.isEmpty {
            let controlTitles: Set<String> = [
                ControlItem.Identifier.iceIcon.rawValue,
                ControlItem.Identifier.hidden.rawValue,
                ControlItem.Identifier.alwaysHidden.rawValue,
            ]
            if controlTitles.contains(title) {
                let byControlTitle = nonOccluded.filter { $0.title == title }
                if let hit = pickBest(byControlTitle) { return hit }
            }
        }

        // 旧版 macOS 独立状态栏窗口兜底（严格排除宽度 > 480 的全屏宿主窗口）
        if let frame = MenuBarBridging.getWindowFrame(for: item.windowID),
           frame.width > 1, frame.width <= 480, frame.height > 1, frame.height <= 80
        {
            return MenuBarItem.synthetic(
                windowID: item.windowID,
                frame: frame,
                title: item.title,
                ownerPID: item.window.ownerPID,
                isOnScreen: true,
                isOccluded: false
            )
        }

        return nil
    }

    /// 同时解析源图标与目标图标，并确保二者位于同一块显示器的菜单栏上。
    private func resolveLivePair(
        source: MenuBarItem,
        target: MenuBarItem
    ) -> (liveSource: MenuBarItem, liveTarget: MenuBarItem, displayBounds: CGRect)? {
        MenuBarItem.invalidateExtrasCache()
        let fresh = MenuBarItem.getMenuBarItems(
            on: nil,
            onScreenOnly: false,
            activeSpaceOnly: false
        )

        // 遍历各屏幕，优先找源与目标同时可见的那块屏幕
        for screen in NSScreen.screens {
            let bounds = CGDisplayBounds(screen.displayID)
            if let s = resolveLiveItem(for: source, in: fresh, preferredBounds: bounds),
               let t = resolveLiveItem(for: target, in: fresh, preferredBounds: bounds),
               bounds.intersects(s.frame),
               bounds.intersects(t.frame)
            {
                return (s, t, bounds)
            }
        }

        if let t = resolveLiveItem(for: target, in: fresh),
           let dispID = MenuBarGeometry.displayID(containing: t.frame)
        {
            let bounds = CGDisplayBounds(dispID)
            if let s = resolveLiveItem(for: source, in: fresh, preferredBounds: bounds) {
                return (s, t, bounds)
            }
        }

        return nil
    }

    // MARK: - 拖拽移动图标（兼容 macOS 26+ MenuBarAgent）

    func move(item: MenuBarItem, to destination: MoveDestination) async throws {
        guard PermissionManager.isGranted(.accessibility) else {
            throw NSError(
                domain: "FinderX.MenuBarItemMove",
                code: 2,
                userInfo: [
                    NSLocalizedDescriptionKey: L(
                        "请先在系统设置中开启 Finder X 的「辅助功能」权限后再拖拽图标",
                        "Please grant Accessibility permission to Finder X before moving icons"
                    ),
                ]
            )
        }
        guard item.isMovable else { return }
        guard item.identityKey != destination.targetItem.identityKey else { return }
        guard let eventSource = CGEventSource(stateID: .hidSystemState) else { return }

        let controller = MenuBarController.shared
        let mountedSections = controller.sections.filter { $0.controlItem.isAddedToMenuBar }
        let savedMouseLocation = CGEvent(source: nil)?.location

        itemMoveCount += 1
        controller.iceBarPanel?.close()

        // 临时将所有已挂载的分隔项切换为 20pt 可见窄锚点，展开所有被折叠的隐藏图标
        for section in mountedSections {
            section.controlItem.setTemporaryMoveAnchor(true)
        }

        defer {
            for section in mountedSections {
                section.controlItem.setTemporaryMoveAnchor(false)
            }
            if let savedMouseLocation {
                CGWarpMouseCursorPosition(savedMouseLocation)
            }
            CGDisplayShowCursor(CGMainDisplayID())
            itemMoveCount -= 1
        }

        // 等待 MenuBarAgent 展开弹簧动画停稳，使所有图标获得稳定的真实屏幕坐标
        try? await Task.sleep(for: .milliseconds(190))
        MenuBarItem.invalidateExtrasCache()

        // 展开态下顺便刷新一次布局与图标截图缓存（把隐藏区图标的真实外观与顺序一并记住）
        controller.layoutModel.refresh(sections: controller.sections, on: nil)
        await MenuBarItemImageCache.shared.captureVisibleStripIfPermitted(
            items: controller.layoutModel.allItems
        )

        CGDisplayHideCursor(CGMainDisplayID())

        // 若目标邻居被笔记本刘海遮挡，自动回退以可见的 HItem 分隔锚点作为跨区落点
        var effectiveDestination = destination
        var resolvedInitialPair = resolveLivePair(source: item, target: effectiveDestination.targetItem)
        if resolvedInitialPair == nil,
           let hiddenAnchor = controller.layoutModel.controlItem(for: .hidden),
           effectiveDestination.targetItem.windowID != hiddenAnchor.windowID
        {
            let fallbackDest: MoveDestination = switch destination {
            case .leftOfItem: .leftOfItem(hiddenAnchor)
            case .rightOfItem: .rightOfItem(hiddenAnchor)
            }
            if let fallbackPair = resolveLivePair(source: item, target: fallbackDest.targetItem) {
                effectiveDestination = fallbackDest
                resolvedInitialPair = fallbackPair
            }
        }

        guard let initialPair = resolvedInitialPair else {
            throw NSError(
                domain: "FinderX.MenuBarItemMove",
                code: 3,
                userInfo: [
                    NSLocalizedDescriptionKey: L(
                        "“\(item.displayName)”当前被屏幕刘海遮挡或不可见，请将窗口移至外接屏幕或先隐藏部分右侧图标后重试",
                        "“\(item.displayName)” is currently occluded by the notch; try on the external display"
                    ),
                ]
            )
        }

        let initialSourceMidX = initialPair.liveSource.frame.midX
        let initialTargetMidX = initialPair.liveTarget.frame.midX

        if itemIsAtDestination(
            liveSource: initialPair.liveSource,
            liveTarget: initialPair.liveTarget,
            destination: effectiveDestination,
            initialSourceMidX: nil,
            initialTargetMidX: nil
        ) {
            return
        }

        for attempt in 1...3 {
            guard let pair = (attempt == 1 ? initialPair : resolveLivePair(source: item, target: effectiveDestination.targetItem)) else {
                try? await Task.sleep(for: .milliseconds(100))
                continue
            }

            let sFrame = pair.liveSource.frame
            let tFrame = pair.liveTarget.frame
            let bounds = pair.displayBounds

            let startPoint = CGPoint(x: sFrame.midX, y: sFrame.midY)
            // 随重试次数适度加大越界余量，确保稳定跨过目标项交换阈值
            let overshoot: CGFloat = CGFloat(5 + (attempt - 1) * 4)
            let rawEndX: CGFloat
            switch effectiveDestination {
            case .leftOfItem:
                rawEndX = tFrame.minX - overshoot
            case .rightOfItem:
                rawEndX = tFrame.maxX + overshoot
            }
            let clampedEndX = min(max(rawEndX, bounds.minX + 4), bounds.maxX - 4)
            let endPoint = CGPoint(x: clampedEndX, y: tFrame.midY)

            await postCommandDragSequence(
                from: startPoint,
                to: endPoint,
                source: eventSource
            )

            // 等待 MenuBarOrderPersistenceComponent 提交新位置
            try? await Task.sleep(for: .milliseconds(150))
            MenuBarItem.invalidateExtrasCache()

            if let updated = resolveLivePair(source: item, target: effectiveDestination.targetItem),
               itemIsAtDestination(
                   liveSource: updated.liveSource,
                   liveTarget: updated.liveTarget,
                   destination: effectiveDestination,
                   initialSourceMidX: initialSourceMidX,
                   initialTargetMidX: initialTargetMidX
               )
            {
                // 移动成功：立即记录展开态最新顺序
                controller.layoutModel.refresh(sections: controller.sections, on: nil)
                return
            }
        }

        DebugLog.warn("MenuBar.ItemManager", "Move did not reach destination item=\(item.displayName) destination=\(destination.logString)")
        throw NSError(
            domain: "FinderX.MenuBarItemMove",
            code: 1,
            userInfo: [
                NSLocalizedDescriptionKey: L(
                    "无法移动“\(item.displayName)”到目标位置（也可按住 ⌘ 直接在顶部菜单栏拖动图标或 `<` 分隔符）",
                    "Could not move “\(item.displayName)” (you can also ⌘-drag directly in the menu bar)"
                ),
            ]
        )
    }

    /// 发送标准全局 HID `⌘ + 左键拖拽` 事件序列，同步系统鼠标位置以兼容 MenuBarAgent.MouseLocationProvider。
    private func postCommandDragSequence(
        from startPoint: CGPoint,
        to endPoint: CGPoint,
        source: CGEventSource
    ) async {
        // 1. 先将光标就位到源图标中心
        CGWarpMouseCursorPosition(startPoint)
        if let moveEvent = CGEvent(
            mouseEventSource: source,
            mouseType: .mouseMoved,
            mouseCursorPosition: startPoint,
            mouseButton: .left
        ) {
            moveEvent.flags = []
            moveEvent.post(tap: .cghidEventTap)
        }
        try? await Task.sleep(for: .milliseconds(20))

        // 2. 按下 Command 键
        if let cmdDown = CGEvent(keyboardEventSource: source, virtualKey: 0x37, keyDown: true) {
            cmdDown.flags = .maskCommand
            cmdDown.post(tap: .cghidEventTap)
        }
        try? await Task.sleep(for: .milliseconds(15))

        // 3. Cmd + 左键按下
        if let mouseDown = CGEvent(
            mouseEventSource: source,
            mouseType: .leftMouseDown,
            mouseCursorPosition: startPoint,
            mouseButton: .left
        ) {
            mouseDown.flags = .maskCommand
            mouseDown.setIntegerValueField(.mouseEventClickState, value: 1)
            mouseDown.post(tap: .cghidEventTap)
        }
        try? await Task.sleep(for: .milliseconds(40))

        // 4. 分步平滑插值拖拽至目标边缘
        var prev = startPoint
        let steps = 12
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            let eased = 1 - (1 - t) * (1 - t)
            let pt = CGPoint(
                x: startPoint.x + (endPoint.x - startPoint.x) * eased,
                y: startPoint.y + (endPoint.y - startPoint.y) * eased
            )
            CGWarpMouseCursorPosition(pt)
            if let drag = CGEvent(
                mouseEventSource: source,
                mouseType: .leftMouseDragged,
                mouseCursorPosition: pt,
                mouseButton: .left
            ) {
                drag.flags = .maskCommand
                drag.setIntegerValueField(.mouseEventDeltaX, value: Int64((pt.x - prev.x).rounded()))
                drag.setIntegerValueField(.mouseEventDeltaY, value: Int64((pt.y - prev.y).rounded()))
                drag.post(tap: .cghidEventTap)
            }
            prev = pt
            try? await Task.sleep(for: .milliseconds(14))
        }

        // 5. 在终点保持短暂悬停，等待 MenuBarAgent 占位让位动画完成
        try? await Task.sleep(for: .milliseconds(75))

        // 6. 松开左键并释放 Command 键
        if let mouseUp = CGEvent(
            mouseEventSource: source,
            mouseType: .leftMouseUp,
            mouseCursorPosition: endPoint,
            mouseButton: .left
        ) {
            mouseUp.flags = .maskCommand
            mouseUp.setIntegerValueField(.mouseEventClickState, value: 1)
            mouseUp.post(tap: .cghidEventTap)
        }
        try? await Task.sleep(for: .milliseconds(20))

        if let cmdUp = CGEvent(keyboardEventSource: source, virtualKey: 0x37, keyDown: false) {
            cmdUp.flags = []
            cmdUp.post(tap: .cghidEventTap)
        }
    }

    private func itemIsAtDestination(
        liveSource: MenuBarItem,
        liveTarget: MenuBarItem,
        destination: MoveDestination,
        initialSourceMidX: CGFloat?,
        initialTargetMidX: CGFloat?
    ) -> Bool {
        let itemFrame = liveSource.frame
        let targetFrame = liveTarget.frame

        switch destination {
        case .leftOfItem:
            guard itemFrame.midX < targetFrame.midX else { return false }
            let gap = targetFrame.minX - itemFrame.maxX
            if gap >= -8 && gap <= 34 { return true }
            // 若起始时在目标右侧，现已成功跨过目标来到目标左侧，判定成功
            if let s0 = initialSourceMidX, let t0 = initialTargetMidX, s0 > t0 {
                return true
            }
            return false

        case .rightOfItem:
            guard itemFrame.midX > targetFrame.midX else { return false }
            let gap = itemFrame.minX - targetFrame.maxX
            if gap >= -8 && gap <= 34 { return true }
            // 若起始时在目标左侧，现已成功跨过目标来到目标右侧，判定成功
            if let s0 = initialSourceMidX, let t0 = initialTargetMidX, s0 < t0 {
                return true
            }
            return false
        }
    }

    // MARK: - 点击菜单栏项（兼容 macOS 26+ MenuBarAgent）

    func click(item: MenuBarItem, with mouseButton: CGMouseButton = .left) async throws {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }

        MenuBarItem.invalidateExtrasCache()
        let fresh = MenuBarItem.getMenuBarItems(on: nil, onScreenOnly: false, activeSpaceOnly: false)
        let preferredBounds = NSScreen.menuBarScreenContainingMouse().map { CGDisplayBounds($0.displayID) }
        guard let live = resolveLiveItem(for: item, in: fresh, preferredBounds: preferredBounds)
            ?? (item.isOccluded ? nil : item)
        else { return }

        let clickPoint = CGPoint(x: live.frame.midX, y: live.frame.midY)
        let savedMouse = CGEvent(source: nil)?.location

        let downType: CGEventType = mouseButton == .left ? .leftMouseDown : .rightMouseDown
        let upType: CGEventType = mouseButton == .left ? .leftMouseUp : .rightMouseUp

        itemMoveCount += 1
        defer {
            if let savedMouse {
                CGWarpMouseCursorPosition(savedMouse)
            }
            itemMoveCount -= 1
        }

        CGWarpMouseCursorPosition(clickPoint)
        try? await Task.sleep(for: .milliseconds(15))

        guard let mouseDown = CGEvent(
            mouseEventSource: source,
            mouseType: downType,
            mouseCursorPosition: clickPoint,
            mouseButton: mouseButton
        ),
        let mouseUp = CGEvent(
            mouseEventSource: source,
            mouseType: upType,
            mouseCursorPosition: clickPoint,
            mouseButton: mouseButton
        ) else {
            return
        }

        mouseDown.setIntegerValueField(.mouseEventClickState, value: 1)
        mouseUp.setIntegerValueField(.mouseEventClickState, value: 1)

        mouseDown.post(tap: .cghidEventTap)
        try? await Task.sleep(for: .milliseconds(45))
        mouseUp.post(tap: .cghidEventTap)
    }

    // MARK: - 玻璃悬浮栏点击隐藏图标（无损临时展开并自动回折）

    func tempShowItem(_ item: MenuBarItem, clickWhenFinished: Bool, mouseButton: CGMouseButton = .left) {
        Task { @MainActor in
            MenuBarItem.invalidateExtrasCache()
            let freshBefore = MenuBarItem.getMenuBarItems(on: nil, onScreenOnly: false, activeSpaceOnly: false)
            if let visibleNow = resolveLiveItem(for: item, in: freshBefore) {
                if clickWhenFinished {
                    try? await click(item: visibleNow, with: mouseButton)
                }
                return
            }

            let controller = MenuBarController.shared
            // 若尚未处于临时展开态，先记录各隐藏分区的原始状态并展开分隔项（不改动任何图标排序！）
            if tempRevealRestoreSections.isEmpty {
                let hiddenSections = controller.sections.filter {
                    $0.name != .visible && $0.controlItem.isAddedToMenuBar && $0.controlItem.state == .hideItems
                }
                tempRevealRestoreSections = hiddenSections.map { ($0, $0.controlItem.state) }
                tempRevealBaselineWindows = Set(WindowInfo.getOnScreenWindows().map(\.windowID))
                for (sec, _) in tempRevealRestoreSections {
                    sec.controlItem.state = .showItems
                }
            }

            try? await Task.sleep(for: .milliseconds(170))
            MenuBarItem.invalidateExtrasCache()

            let freshAfter = MenuBarItem.getMenuBarItems(on: nil, onScreenOnly: false, activeSpaceOnly: false)
            if let revealed = resolveLiveItem(for: item, in: freshAfter) {
                if clickWhenFinished {
                    try? await click(item: revealed, with: mouseButton)
                }
                tempRevealShownWindowPID = item.window.ownerPID
                runTempShownItemTimer(for: 4.0)
            } else {
                // 若展开后仍因刘海遮挡不可见，恢复原隐藏状态
                await rehideTempShownItems()
            }
        }
    }

    func rehideTempShownItems() async {
        guard !tempRevealRestoreSections.isEmpty else { return }

        // 若被点击图标所属应用当前正打开着新弹出的菜单/面板窗口，继续保持展开避免弹窗中断
        if let pid = tempRevealShownWindowPID {
            let currentWindows = WindowInfo.getOnScreenWindows()
            let hasNewPopup = currentWindows.contains { win in
                win.ownerPID == pid && !tempRevealBaselineWindows.contains(win.windowID)
            }
            if hasNewPopup {
                runTempShownItemTimer(for: 2.0)
                return
            }
        }

        // 若鼠标当前仍在顶部菜单栏上，稍后再收起
        if MenuBarController.shared.isMouseInsideMenuBar {
            runTempShownItemTimer(for: 2.0)
            return
        }

        let toRestore = tempRevealRestoreSections
        tempRevealRestoreSections.removeAll()
        tempRevealShownWindowPID = nil
        tempRevealBaselineWindows.removeAll()
        tempShownItemsTimer?.invalidate()
        tempShownItemsTimer = nil

        for (section, oldState) in toRestore {
            section.controlItem.state = oldState
        }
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

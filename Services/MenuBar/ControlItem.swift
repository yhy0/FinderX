//
//  ControlItem.swift
//  FinderX
//
//  作为菜单栏分区边界的 NSStatusItem 控制器。
//  隐藏分区时将分隔项宽度设为超宽（推走其左侧所有图标进入溢出隐藏区）；
//  展开分区时恢复为标准宽度（或极窄锚点宽度），并保证多显示器 Replicant 同步更新。
//

import AppKit

@MainActor
final class ControlItem {
    // MARK: - 类型定义

    enum Identifier: String, CaseIterable {
        case iceIcon = "SItem"
        case hidden = "HItem"
        case alwaysHidden = "AHItem"

        /// 控制中心 / MenuBarAgent 托管时稳定不变的虚拟窗口号，保证布局锚点恒定。
        var stableWindowID: CGWindowID {
            switch self {
            case .iceIcon: 0x4F524201
            case .hidden: 0x4F524202
            case .alwaysHidden: 0x4F524203
            }
        }
    }

    enum HidingState {
        case hideItems
        case showItems
    }

    enum Lengths {
        static let standard: CGFloat = NSStatusItem.variableLength
        /// 使用足够覆盖多屏及超宽外接显示器的展开长度，确保所有屏幕同步推走左侧隐藏项。
        static let expanded: CGFloat = 10_000
        /// 收起态但关闭「显示分区竖线分隔符」时的最小安全锚点宽度（避免 0 宽破坏多屏 Replicant 与 AX 定位）。
        static let compactHiddenDivider: CGFloat = 2
        /// 拖拽移动图标期间临时赋予分隔项的物理宽度，确保 Cmd+Drag 能稳定跨过边界。
        static let moveAnchor: CGFloat = 20
    }

    // MARK: - 状态属性

    var state: HidingState = .hideItems {
        didSet {
            guard state != oldValue else { return }
            updateStatusItem(with: state)
            applyStatusItemLength()
        }
    }

    var isVisible: Bool = true {
        didSet {
            guard isVisible != oldValue else { return }
            updateStatusItem(with: state)
            applyStatusItemLength()
        }
    }

    /// 拖拽移动图标期间临时强制显示窄分隔锚点，移动完成后恢复。
    private(set) var isTemporaryMoveAnchor: Bool = false

    private(set) var windowFrame: CGRect?

    // MARK: - 基础属性

    let identifier: Identifier

    nonisolated(unsafe) let statusItem: NSStatusItem

    var window: NSWindow? { statusItem.button?.window }

    /// 仅在窗口为真实独立状态栏小窗口（非 macOS 26+ 全屏宽离屏宿主窗口）时返回有效窗口号。
    var windowID: CGWindowID? {
        guard let window, window.windowNumber > 0 else { return nil }
        let wid = CGWindowID(truncatingIfNeeded: window.windowNumber)
        if let info = WindowInfo(windowID: wid) {
            // macOS 26+ MenuBarAgent 模式下宿主窗口 layer == 0 且宽度等于整块屏幕，不能当作单图标窗口
            if info.layer != Int(kCGStatusWindowLevel) || info.frame.width > 480 {
                return nil
            }
        }
        return wid
    }

    /// 仅在 backing window 是真实紧凑小窗口时才返回 CG 坐标框。
    var cgBackingFrame: CGRect? {
        guard let window else { return nil }
        let frame = window.frame
        guard frame.width > 0, frame.width <= 480, frame.height > 0, frame.height <= 80 else {
            return nil
        }
        return MenuBarGeometry.cgRect(fromAppKit: frame)
    }

    var isSectionDivider: Bool { identifier != .iceIcon }

    var isAddedToMenuBar: Bool { statusItem.isVisible }

    /// 从当前枚举到的菜单栏项中定位本控制项对应的真实屏幕条目。
    func resolvedMenuBarItem(
        from items: [MenuBarItem],
        on displayBounds: CGRect?
    ) -> MenuBarItem? {
        guard isAddedToMenuBar else { return nil }

        let autosave = identifier.rawValue
        let stableID = identifier.stableWindowID

        func onTargetDisplay(_ item: MenuBarItem) -> Bool {
            if item.isOccluded { return true }
            guard let displayBounds else { return true }
            return item.frame.intersects(displayBounds)
        }

        // 1. 优先匹配 AXExtrasMenuBar 中通过 AXIdentifier 精确标记的本控制项（优先选未遮挡的真实坐标项）
        let exactMatches = items.filter {
            ($0.windowID == stableID || $0.title == autosave) && onTargetDisplay($0)
        }
        if let visibleExact = exactMatches.first(where: { !$0.isOccluded }) {
            return visibleExact
        }
        if let occludedExact = exactMatches.first {
            return occludedExact
        }

        // 2. 兼容旧版 macOS (13-15)：通过独立状态栏窗口号匹配
        if let backingID = windowID,
           let match = items.first(where: { $0.windowID == backingID })
        {
            return match
        }

        // 3. 紧凑 backingFrame 兜底
        if let backingFrame = windowID.flatMap(MenuBarBridging.getWindowFrame(for:)) ?? cgBackingFrame,
           backingFrame.width <= 480
        {
            let sameRow = items.filter {
                !$0.isOccluded && abs($0.frame.minY - backingFrame.minY) <= 4 && onTargetDisplay($0)
            }
            if let overlap = sameRow.first(where: {
                $0.frame.intersects(backingFrame.insetBy(dx: -4, dy: -4))
                    && abs($0.frame.width - backingFrame.width) < 48
            }) {
                return overlap
            }
            return MenuBarItem.synthetic(
                windowID: stableID,
                frame: backingFrame,
                title: autosave,
                ownerPID: ProcessInfo.processInfo.processIdentifier
            )
        }

        return nil
    }

    // MARK: - 初始化与释放

    private let autosaveName: String

    init(identifier: Identifier, initiallyVisible: Bool = true) {
        let autosaveName = identifier.rawValue

        if StatusItemDefaults[.preferredPosition, autosaveName] == nil {
            switch identifier {
            case .iceIcon:
                StatusItemDefaults[.preferredPosition, autosaveName] = 0
            case .hidden:
                StatusItemDefaults[.preferredPosition, autosaveName] = 1
            case .alwaysHidden:
                break
            }
        }

        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.statusItem.autosaveName = autosaveName
        self.identifier = identifier
        self.autosaveName = autosaveName

        if !initiallyVisible {
            self.statusItem.isVisible = false
        }

        configureStatusItem()
    }

    deinit {
        let cached = StatusItemDefaults[.preferredPosition, autosaveName]
        NSStatusBar.system.removeStatusItem(statusItem)
        StatusItemDefaults[.preferredPosition, autosaveName] = cached
    }

    // MARK: - 配置与长度同步

    private func configureStatusItem() {
        if let button = statusItem.button {
            button.identifier = NSUserInterfaceItemIdentifier(identifier.rawValue)
            button.setAccessibilityIdentifier(identifier.rawValue)
            button.setAccessibilityTitle(identifier.rawValue)
            button.imageScaling = .scaleProportionallyDown
            button.target = self
            button.action = #selector(performAction)
        }
        configureWindowFrameObserver()
        refreshConfiguration()
    }

    /// 刷新交互与外观配置。
    func refreshConfiguration() {
        updateStatusItem(with: state)
        applyStatusItemLength()
    }

    /// 在拖拽排序期间临时将分隔项切换为清晰可见的固定窄锚点，结束后恢复。
    func setTemporaryMoveAnchor(_ active: Bool) {
        guard isTemporaryMoveAnchor != active else { return }
        isTemporaryMoveAnchor = active
        updateStatusItem(with: active ? .showItems : state)
        applyStatusItemLength()
    }

    private func applyStatusItemLength() {
        // 未挂载到菜单栏时保持标准长度，绝不占用展开宽度
        guard statusItem.isVisible else {
            if statusItem.length != Lengths.standard {
                statusItem.length = Lengths.standard
            }
            return
        }

        let targetLength: CGFloat
        if isTemporaryMoveAnchor {
            targetLength = (identifier == .iceIcon) ? Lengths.standard : Lengths.moveAnchor
        } else {
            switch identifier {
            case .iceIcon:
                targetLength = Lengths.standard
            case .hidden, .alwaysHidden:
                switch state {
                case .hideItems:
                    targetLength = Lengths.expanded
                case .showItems:
                    targetLength = isVisible ? Lengths.standard : Lengths.compactHiddenDivider
                }
            }
        }

        // 幂等赋值，避免相同长度反复触发 MenuBarAgent 布局动画抖动
        if statusItem.length != targetLength {
            statusItem.length = targetLength
        }
    }

    private func configureWindowFrameObserver() {
        windowFrameObservation = window?.observe(\.frame, options: [.initial, .new]) { [weak self] window, _ in
            let frame = window.frame
            let screen = window.screen
            Task { @MainActor [weak self] in
                guard let self, let screen, screen.frame.intersects(frame) else { return }
                self.windowFrame = frame
            }
        }
    }

    // MARK: - 外观与无障碍标识

    private func updateStatusItem(with effectiveState: HidingState) {
        guard let button = statusItem.button else { return }

        // 始终固定无障碍标识符与标题，使 AXExtrasMenuBar 在展开/收起任何状态下都能 100% 识别本项
        button.window?.title = identifier.rawValue
        button.identifier = NSUserInterfaceItemIdentifier(identifier.rawValue)
        button.setAccessibilityIdentifier(identifier.rawValue)
        button.setAccessibilityTitle(identifier.rawValue)
        // 始终保持 enabled = true，确保 AppKit 在所有显示器上同步生成并更新 Replicant
        button.isEnabled = true
        button.cell?.isEnabled = true

        switch identifier {
        case .iceIcon:
            if !isVisible { isVisible = true }
            button.target = self
            button.action = #selector(performAction)
            (button.cell as? NSButtonCell)?.highlightsBy = [.pushInCellMask, .changeBackgroundCellMask]
            if MenuBarSettings.useIceBar {
                button.sendAction(on: [.leftMouseDown, .rightMouseUp])
            } else {
                button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            }
            let img = NSImage(
                systemSymbolName: "menubar.rectangle",
                accessibilityDescription: identifier.rawValue
            )
            img?.isTemplate = true
            button.image = img

        case .hidden, .alwaysHidden:
            if isTemporaryMoveAnchor {
                button.target = self
                button.action = #selector(performAction)
                button.sendAction(on: [.leftMouseUp, .rightMouseUp])
                (button.cell as? NSButtonCell)?.highlightsBy = [.pushInCellMask, .changeBackgroundCellMask]
                let symbolName = identifier == .hidden ? "line.3.horizontal.decrease" : "chevron.left.2"
                let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: identifier.rawValue)
                img?.isTemplate = true
                button.image = img
                return
            }

            switch effectiveState {
            case .hideItems:
                if !isVisible { isVisible = true }
                // 展开隐藏态：关闭按钮点击高亮和动作，空白处点击统一由 MenuBarEventManager 处理，杜绝整条菜单栏闪烁
                button.isHighlighted = false
                (button.cell as? NSButtonCell)?.highlightsBy = []
                button.action = nil
                button.sendAction(on: [])
                button.image = Self.placeholderImage(for: identifier)

            case .showItems:
                let wantDividerIcon = MenuBarSettings.showSectionDividers
                if isVisible != wantDividerIcon {
                    isVisible = wantDividerIcon
                }
                button.target = self
                if wantDividerIcon {
                    button.action = #selector(performAction)
                    button.sendAction(on: [.leftMouseUp, .rightMouseUp])
                    (button.cell as? NSButtonCell)?.highlightsBy = [.pushInCellMask, .changeBackgroundCellMask]
                    let symbolName = identifier == .hidden ? "chevron.left" : "chevron.left.2"
                    let img = NSImage(
                        systemSymbolName: symbolName,
                        accessibilityDescription: identifier.rawValue
                    )
                    img?.isTemplate = true
                    button.image = img
                } else {
                    button.isHighlighted = false
                    (button.cell as? NSButtonCell)?.highlightsBy = []
                    button.action = nil
                    button.sendAction(on: [])
                    button.image = Self.placeholderImage(for: identifier)
                }
            }
        }
    }

    private static var cachedPlaceholders: [Identifier: NSImage] = [:]

    private static func placeholderImage(for identifier: Identifier) -> NSImage {
        if let existing = cachedPlaceholders[identifier] {
            return existing
        }
        let image = NSImage(size: NSSize(width: 1, height: 1), flipped: false) { _ in
            NSColor.clear.setFill()
            NSBezierPath.fill(NSRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        image.accessibilityDescription = identifier.rawValue
        cachedPlaceholders[identifier] = image
        return image
    }

    // MARK: - 菜单与点击交互

    @objc private func performAction() {
        guard let event = NSApp.currentEvent else { return }
        DebugLog.info("MenuBar.ControlItem", "performAction id=\(self.identifier.rawValue) type=\(event.type.rawValue)")
        switch event.type {
        case .leftMouseDown, .leftMouseUp:
            if NSEvent.modifierFlags.contains(.control) {
                showContextMenu()
            } else if NSEvent.modifierFlags.contains(.option),
                      MenuBarSettings.canToggleAlwaysHidden,
                      MenuBarSettings.enableAlwaysHidden
            {
                MenuBarController.shared.toggleSection(.alwaysHidden)
            } else {
                // 若玻璃悬浮栏刚刚因为外部点击监控器自动关闭，避免同一事件把悬浮栏立即重开
                if MenuBarSettings.useIceBar,
                   let panel = MenuBarController.shared.iceBarPanel,
                   panel.didDismissFromOutsideClickRecently
                {
                    return
                }
                MenuBarController.shared.toggleSection(for: identifier)
            }
        case .rightMouseUp:
            showContextMenu()
        default:
            break
        }
    }

    private func showContextMenu() {
        let menu = NSMenu(title: "Finder X")

        let toggleHidden = NSMenuItem(
            title: L("展开/收起隐藏图标", "Toggle Hidden Items"),
            action: #selector(toggleHiddenFromMenu),
            keyEquivalent: ""
        )
        toggleHidden.target = self
        menu.addItem(toggleHidden)

        if MenuBarSettings.enableAlwaysHidden {
            let toggleAlways = NSMenuItem(
                title: L("展开/收起始终隐藏图标", "Toggle Always-Hidden Items"),
                action: #selector(toggleAlwaysHiddenFromMenu),
                keyEquivalent: ""
            )
            toggleAlways.target = self
            menu.addItem(toggleAlways)
        }

        menu.addItem(.separator())
        let settingsItem = NSMenuItem(
            title: L("菜单栏设置…", "Menu Bar Settings…"),
            action: #selector(openMenuBarSettingsFromMenu),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        menu.addItem(.init(
            title: L("退出 Finder X", "Quit Finder X"),
            action: #selector(NSApp.terminate),
            keyEquivalent: "q"
        ))

        if let button = statusItem.button, let window = button.window {
            let location = NSPoint(x: 0, y: button.bounds.maxY + 4)
            menu.popUp(positioning: nil, at: location, in: button)
            _ = window
        }
    }

    @objc private func openMenuBarSettingsFromMenu() {
        SettingsWindowController.shared.showMenuBarSettings()
    }

    @objc private func toggleHiddenFromMenu() {
        MenuBarController.shared.toggleSection(.hidden)
    }

    @objc private func toggleAlwaysHiddenFromMenu() {
        MenuBarController.shared.toggleSection(.alwaysHidden)
    }

    // MARK: - 挂载与移除

    /// 绝不在心跳中反复将 `statusItem.isVisible` 置为 false 再置为 true！
    /// macOS 26+ 下 MenuBarAgent 托管的状态项 `windowNumber` 常为 0，反复切换可见性会导致
    /// 整条菜单栏每 3 秒剧烈闪烁跳动并把分隔项重置到最左侧。
    @discardableResult
    func repairAttachmentIfNeeded() -> Bool {
        guard isAddedToMenuBar else { return false }
        guard statusItem.button == nil else { return false }
        refreshConfiguration()
        return true
    }

    var diagnosticSummary: String {
        let identifierText = windowID.map { String($0) } ?? "托管"
        let frame = windowID.flatMap(MenuBarBridging.getWindowFrame(for:)) ?? cgBackingFrame
        let frameText = frame.map {
            String(
                format: "(%.0f,%.0f %.0f×%.0f)",
                $0.minX, $0.minY, $0.width, $0.height
            )
        } ?? "AX托管"
        return "\(identifier.rawValue) 已挂载=\(isAddedToMenuBar) 窗口=\(identifierText) 位置=\(frameText)"
    }

    func addToMenuBar() {
        if !statusItem.isVisible {
            statusItem.isVisible = true
        }
        refreshConfiguration()
    }

    func removeFromMenuBar() {
        guard statusItem.isVisible else { return }
        let autosaveName = statusItem.autosaveName as String
        let cached = StatusItemDefaults[.preferredPosition, autosaveName]
        statusItem.length = Lengths.standard
        statusItem.isVisible = false
        StatusItemDefaults[.preferredPosition, autosaveName] = cached
    }

    // MARK: - 私有观察者

    private var windowFrameObservation: NSKeyValueObservation?
}

// MARK: - StatusItemDefaults

nonisolated enum StatusItemDefaults {
    struct Key<Value> {
        let rawValue: String
        func stringKey(for autosaveName: String) -> String {
            "NSStatusItem \(rawValue) \(autosaveName)"
        }
    }

    static subscript<Value>(key: Key<Value>, autosaveName: String) -> Value? {
        get {
            let stringKey = key.stringKey(for: autosaveName)
            return UserDefaults.standard.object(forKey: stringKey) as? Value
        }
        set {
            let stringKey = key.stringKey(for: autosaveName)
            UserDefaults.standard.set(newValue, forKey: stringKey)
        }
    }
}

nonisolated extension StatusItemDefaults.Key<CGFloat> {
    static let preferredPosition = Self(rawValue: "Preferred Position")
}

nonisolated extension StatusItemDefaults.Key<Bool> {
    static let visible = Self(rawValue: "Visible")
}

//
//  MenuBarSection.swift
//  FinderX
//
//  菜单栏逻辑分区（始终显示 / 隐藏 / 始终隐藏）。
//  负责分区的展开、折叠级联，以及定时自动重隐监控。
//

import AppKit

@MainActor
final class MenuBarSection {
    // MARK: - 分区名称

    enum Name: CaseIterable {
        case visible
        case hidden
        case alwaysHidden

        var displayString: String {
            switch self {
            case .visible: return L("始终显示", "Visible")
            case .hidden: return L("隐藏", "Hidden")
            case .alwaysHidden: return L("始终隐藏", "Always Hidden")
            }
        }
    }

    // MARK: - 属性

    let name: Name
    let controlItem: ControlItem

    private var rehideTimer: Timer?
    private var rehideMonitor: UniversalEventMonitor?

    // MARK: - 计算属性

    var isHidden: Bool {
        if MenuBarSettings.useIceBar {
            if controlItem.state == .showItems { return false }
            return iceBarPanel?.isVisible != true || iceBarPanel?.currentSection != iceBarSectionName
        }
        return controlItem.state == .hideItems
    }

    private var iceBarSectionName: Name {
        switch name {
        case .visible, .hidden: .hidden
        case .alwaysHidden: .alwaysHidden
        }
    }

    private var useIceBar: Bool {
        MenuBarSettings.useIceBar
    }

    private var iceBarPanel: IceBarPanel? {
        MenuBarController.shared.iceBarPanel
    }

    private var screenForIceBar: NSScreen? {
        NSScreen.menuBarScreenContainingMouse() ?? NSScreen.screenWithMouse ?? NSScreen.main
    }

    var isEnabled: Bool {
        if case .visible = name { return true }
        return controlItem.isAddedToMenuBar
    }

    // MARK: - 初始化

    init(name: Name, initiallyVisible: Bool = true) {
        self.name = name
        let identifier: ControlItem.Identifier = switch name {
        case .visible: .iceIcon
        case .hidden: .hidden
        case .alwaysHidden: .alwaysHidden
        }
        self.controlItem = ControlItem(identifier: identifier, initiallyVisible: initiallyVisible)
    }

    // MARK: - 展开 / 隐藏 / 切换

    func show() {
        guard isHidden else { return }
        if name != .visible {
            guard controlItem.isAddedToMenuBar else { return }
        }
        DebugLog.info("MenuBar.Section", "show section=\(self.name.displayString) useIceBar=\(self.useIceBar)")

        let controller = MenuBarController.shared

        if useIceBar {
            Task { @MainActor in
                if let screenForIceBar {
                    await iceBarPanel?.show(section: iceBarSectionName, on: screenForIceBar)
                }
                for section in controller.sections where section.controlItem.isAddedToMenuBar {
                    section.controlItem.state = .hideItems
                }
            }
            startRehideChecks()
            return
        }

        switch name {
        case .visible:
            controlItem.state = .showItems
            controller.section(.hidden)?.controlItem.state = .showItems

        case .hidden:
            iceBarPanel?.close()
            controlItem.state = .showItems
            controller.section(.visible)?.controlItem.state = .showItems

        case .alwaysHidden:
            iceBarPanel?.close()
            controlItem.state = .showItems
            controller.section(.hidden)?.controlItem.state = .showItems
            controller.section(.visible)?.controlItem.state = .showItems
        }

        // 展开后延迟抓取一次真实顺序与高清图标缓存
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(180))
            guard !self.isHidden, !MenuBarItemManager.shared.isMovingItem else { return }
            MenuBarItem.invalidateExtrasCache()
            controller.refreshMenuBarItems()
            await MenuBarItemImageCache.shared.captureVisibleStripIfPermitted(
                items: controller.layoutModel.allItems
            )
        }

        startRehideChecks()
    }

    func hide() {
        guard !isHidden else { return }
        DebugLog.info("MenuBar.Section", "hide section=\(self.name.displayString)")

        let controller = MenuBarController.shared

        if useIceBar {
            iceBarPanel?.close()
            for section in controller.sections where section.controlItem.isAddedToMenuBar {
                section.controlItem.state = .hideItems
            }
            controller.allowShowOnHover()
            stopRehideChecks()
            return
        }

        iceBarPanel?.close()

        switch name {
        case .visible:
            controlItem.state = .hideItems
            controller.section(.hidden)?.controlItem.state = .hideItems
            if MenuBarSettings.enableAlwaysHidden {
                controller.section(.alwaysHidden)?.controlItem.state = .hideItems
            }

        case .hidden:
            controlItem.state = .hideItems
            controller.section(.visible)?.controlItem.state = .hideItems
            if MenuBarSettings.enableAlwaysHidden {
                controller.section(.alwaysHidden)?.controlItem.state = .hideItems
            }

        case .alwaysHidden:
            controlItem.state = .hideItems
        }

        controller.allowShowOnHover()
        stopRehideChecks()
    }

    func toggle() {
        if isHidden { show() } else { hide() }
    }

    // MARK: - 自动重隐监控

    private func startRehideChecks() {
        rehideTimer?.invalidate()
        rehideMonitor?.stop()
        rehideMonitor = nil

        guard MenuBarSettings.autoRehide else { return }

        switch MenuBarSettings.rehideStrategy {
        case .timed:
            rehideMonitor = UniversalEventMonitor(mask: .mouseMoved) { [weak self] event in
                self?.handleTimedRehideCheck()
                return event
            }
            rehideMonitor?.start()

        case .smart, .focusedApp:
            break
        }
    }

    private func stopRehideChecks() {
        rehideTimer?.invalidate()
        rehideTimer = nil
        rehideMonitor?.stop()
        rehideMonitor = nil
    }

    private func handleTimedRehideCheck() {
        guard !MenuBarItemManager.shared.isMovingItem else { return }
        let mouse = NSEvent.mouseLocation
        let inMenuBar = NSScreen.screens.contains(where: { $0.containsMenuBarMouse(mouse) })
        let inIceBar: Bool = {
            guard let panel = iceBarPanel, panel.isVisible else { return false }
            var frame = panel.frame
            frame.size.height += 14
            return frame.contains(mouse)
        }()

        if inMenuBar || inIceBar {
            rehideTimer?.invalidate()
            rehideTimer = nil
            return
        }

        guard rehideTimer == nil else { return }
        rehideTimer = Timer.scheduledTimer(
            withTimeInterval: MenuBarSettings.rehideDelay,
            repeats: false
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, !MenuBarItemManager.shared.isMovingItem else { return }
                let nowMouse = NSEvent.mouseLocation
                let stillInBar = NSScreen.screens.contains(where: { $0.containsMenuBarMouse(nowMouse) })
                let stillInIceBar: Bool = {
                    guard let panel = self.iceBarPanel, panel.isVisible else { return false }
                    var frame = panel.frame
                    frame.size.height += 14
                    return frame.contains(nowMouse)
                }()
                if stillInBar || stillInIceBar {
                    self.rehideTimer = nil
                    self.handleTimedRehideCheck()
                } else {
                    self.hide()
                }
            }
        }
    }
}

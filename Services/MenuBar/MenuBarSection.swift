//
//  MenuBarSection.swift
//  Orbit
//
//  A named section of the menu bar. Each section has a ControlItem that
//  acts as its left boundary. Items between two control items belong to
//  the section on their left. The visible section is always shown; the
//  hidden and always-hidden sections expand their control items to push
//  items off-screen when hidden, and collapse them to reveal items when
//  shown.
//
//  IMPORTANT: show()/hide() cascade across sections. Showing the hidden
//  section also collapses the visible section's control item (otherwise
//  items stay pushed off-screen). Hiding the visible section hides all
//  sections. This mirrors Ice's MenuBarSection.show()/hide() exactly.
//

import Cocoa
import Combine
import OSLog

@MainActor
final class MenuBarSection {
    // MARK: - Section Name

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

    // MARK: - Properties

    let name: Name
    let controlItem: ControlItem

    /// Timer for timed rehide.
    private var rehideTimer: Timer?

    /// Event monitor that starts the rehide timer when the mouse leaves
    /// the menu bar.
    private var rehideMonitor: UniversalEventMonitor?

    // MARK: - Computed

    /// `true` if the section is currently hidden.
    var isHidden: Bool {
        if MenuBarSettings.useIceBar {
            if controlItem.state == .showItems { return false }
            return iceBarPanel?.currentSection != iceBarSectionName
        }
        return controlItem.state == .hideItems
    }

    /// The visible control icon and the hidden divider both reveal the normal
    /// hidden section in floating-bar mode. Treating `.visible` as panel
    /// content showed the already-visible icons instead of the hidden ones.
    private var iceBarSectionName: Name {
        switch name {
        case .visible, .hidden: .hidden
        case .alwaysHidden: .alwaysHidden
        }
    }

    /// `true` if the Ice Bar is enabled.
    private var useIceBar: Bool {
        MenuBarSettings.useIceBar
    }

    /// Weak reference to the Ice Bar panel.
    private var iceBarPanel: IceBarPanel? {
        MenuBarController.shared.iceBarPanel
    }

    /// The best screen to show the Ice Bar on.
    private var screenForIceBar: NSScreen? {
        NSScreen.menuBarScreenContainingMouse() ?? NSScreen.screenWithMouse ?? NSScreen.main
    }

    /// `true` if the section is enabled (visible section is always enabled).
    var isEnabled: Bool {
        if case .visible = name { return true }
        return controlItem.isAddedToMenuBar
    }

    // MARK: - Init

    init(name: Name) {
        self.name = name
        let identifier: ControlItem.Identifier = switch name {
        case .visible: .iceIcon
        case .hidden: .hidden
        case .alwaysHidden: .alwaysHidden
        }
        self.controlItem = ControlItem(identifier: identifier)
    }

    // MARK: - Show / Hide / Toggle

    /// Shows this section. Cascades: showing hidden also shows visible;
    /// showing always-hidden also shows hidden + visible. This is
    /// essential because a control item at `.hideItems` is expanded to
    /// display-width expansion, pushing everything to its right off-screen. To
    /// reveal items in a section, ALL control items to its left must
    /// also collapse to `.showItems`.
    ///
    /// In Ice Bar mode, instead of expanding sections, the Ice Bar
    /// panel is shown below the menu bar with the hidden items.
    func show() {
        guard isHidden, controlItem.isAddedToMenuBar else { return }
        MenuBarLogger.section.info("show section=\(self.name.displayString) useIceBar=\(self.useIceBar)")

        let controller = MenuBarController.shared

        if useIceBar {
            // Ice Bar mode: show the floating panel instead of expanding.
            Task { @MainActor in
                if let screenForIceBar {
                    await iceBarPanel?.show(section: iceBarSectionName, on: screenForIceBar)
                }
                // Collapse all sections (items stay hidden, shown via Ice Bar).
                for section in controller.sections {
                    section.controlItem.state = .hideItems
                }
            }
            startRehideChecks()
            return
        }

        // Normal mode: expand sections to reveal items.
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

        startRehideChecks()
    }

    /// Hides this section. Cascades: hiding visible hides ALL sections;
    /// hiding hidden also hides always-hidden; hiding always-hidden only
    /// hides itself.
    func hide() {
        guard !isHidden else { return }
        MenuBarLogger.section.info("hide section=\(self.name.displayString)")

        let controller = MenuBarController.shared

        if useIceBar {
            iceBarPanel?.close()
            for section in controller.sections {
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
            controller.section(.alwaysHidden)?.controlItem.state = .hideItems

        case .hidden:
            controlItem.state = .hideItems
            controller.section(.visible)?.controlItem.state = .hideItems
            controller.section(.alwaysHidden)?.controlItem.state = .hideItems

        case .alwaysHidden:
            controlItem.state = .hideItems
        }

        controller.allowShowOnHover()
        stopRehideChecks()
    }

    func toggle() {
        if isHidden { show() } else { hide() }
    }

    // MARK: - Rehide

    private func startRehideChecks() {
        rehideTimer?.invalidate()
        rehideMonitor?.stop()
        rehideMonitor = nil

        guard MenuBarSettings.autoRehide else { return }

        switch MenuBarSettings.rehideStrategy {
        case .timed:
            // Timed rehide: monitor mouse movement. When the mouse leaves
            // the menu bar, start a timer. When it fires, hide if the
            // mouse is still outside. If the mouse re-enters, cancel and
            // restart. This matches Ice's timed rehide behavior.
            rehideMonitor = UniversalEventMonitor(mask: .mouseMoved) { [weak self] event in
                self?.handleTimedRehideCheck()
                return event
            }
            rehideMonitor?.start()

        case .smart:
            // Smart rehide is handled by MenuBarEventManager on mouse down
            // (checks window focus, activation policy, space change).
            // No local monitor needed here.
            break

        case .focusedApp:
            // Focused-app rehide is handled by MenuBarController observing
            // frontmostApplication changes; no local monitor needed here.
            break
        }
    }

    private func stopRehideChecks() {
        rehideTimer?.invalidate()
        rehideTimer = nil
        rehideMonitor?.stop()
        rehideMonitor = nil
    }

    /// Timed rehide: start timer when mouse leaves menu bar AND Ice Bar,
    /// cancel when it re-enters.
    private func handleTimedRehideCheck() {
        let mouse = NSEvent.mouseLocation
        let inMenuBar = NSScreen.screens.contains(where: { $0.containsMenuBarMouse(mouse) })
        let inIceBar: Bool = {
            guard let panel = iceBarPanel, panel.isVisible else { return false }
            var frame = panel.frame
            frame.size.height += 12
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
                guard let self else { return }
                let nowMouse = NSEvent.mouseLocation
                let stillInBar = NSScreen.screens.contains(where: { $0.containsMenuBarMouse(nowMouse) })
                let stillInIceBar = self.iceBarPanel?.isVisible == true
                    && (self.iceBarPanel?.frame.contains(nowMouse) ?? false)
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

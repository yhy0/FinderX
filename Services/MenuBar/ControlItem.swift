//
//  ControlItem.swift
//  Orbit
//
//  An NSStatusItem that acts as a section divider in the menu bar.
//  This is the core hiding mechanism from Ice: when a section is hidden,
//  its control item's length is set just beyond the widest current display,
//  pushing all items to its right off the visible menu bar area. When
//  shown, the length returns to standard (variableLength).
//
//  Three control items divide the menu bar into sections:
//    • visible (iceIcon)    - leftmost, always visible, shows the Ice icon
//    • hidden               - divider between visible and hidden
//    • alwaysHidden         - divider between hidden and always-hidden
//

import Cocoa
import Combine
import OSLog

@MainActor
final class ControlItem {
    // MARK: - Types

    enum Identifier: String, CaseIterable {
        case iceIcon = "SItem"
        case hidden = "HItem"
        case alwaysHidden = "AHItem"

        /// 控制中心托管时 `NSWindow.windowNumber` 经常是 0。用固定哨兵当
        /// 布局锚点，避免每次刷新换 ID 把分区打乱。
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
        /// One screen width is sufficient to push preceding items fully out of
        /// view. A fixed 10,000pt item made WindowServer allocate several
        /// 10,000×menu-bar-height drawables, even on a laptop display.
        static var expanded: CGFloat {
            let widestDisplay = NSScreen.screens.map(\.frame.width).max()
                ?? NSScreen.main?.frame.width
                ?? 2_048
            return ceil(widestDisplay + 64)
        }
    }

    // MARK: - Published State

    @Published var state: HidingState = .hideItems
    @Published var isVisible: Bool = true
    @Published private(set) var windowFrame: CGRect?

    // MARK: - Properties

    /// The control item's identifier.
    let identifier: Identifier

    /// The underlying status item. `nonisolated(unsafe)` because it's a `let`
    /// (never mutated after init) but `NSStatusItem` is not `Sendable`.
    nonisolated(unsafe) let statusItem: NSStatusItem

    /// The horizontal constraint that we disable to allow zero-length.
    private let constraint: NSLayoutConstraint?

    /// The control item's window (the button's window).
    var window: NSWindow? { statusItem.button?.window }

    /// The window ID. `windowNumber == 0` 在 macOS 26 上很常见（控制中心托管），
    /// 不能当成有效 Window Server 窗口号。
    var windowID: CGWindowID? {
        guard let window, window.windowNumber > 0 else { return nil }
        return CGWindowID(truncatingIfNeeded: window.windowNumber)
    }

    /// AppKit 窗口转成 CG/AX 同坐标系的框。窗口号为 0 时 CGS 查不到，布局仍能用它当锚点。
    var cgBackingFrame: CGRect? {
        guard let window else { return nil }
        let frame = window.frame
        guard frame.width > 0, frame.height > 0 else { return nil }
        return MenuBarGeometry.cgRect(fromAppKit: frame)
    }

    /// `true` if this control item is a divider (not the Ice icon).
    var isSectionDivider: Bool { identifier != .iceIcon }

    /// `true` if the control item is currently displayed.
    var isAddedToMenuBar: Bool { statusItem.isVisible }

    /// 把 NSStatusItem 对到 Window Server 里真正显示的那一条。
    /// macOS 26 控制中心会托管 status item：窗口 ID 变了，展开且没图标时
    /// 标题还会从 `HItem` 变成 `Item-0`。只按标题或 backing ID 找会失败，
    /// 布局就会停在「分隔项尚未就绪」，拖到隐藏区也没有锚点。
    func resolvedMenuBarItem(
        from items: [MenuBarItem],
        on displayBounds: CGRect?
    ) -> MenuBarItem? {
        let autosave = identifier.rawValue
        let backingID = windowID
        // 窗口号为 0 时 CGS 查不到，退回 AppKit 框（已转成 CG 坐标）。
        let backingFrame = backingID.flatMap(MenuBarBridging.getWindowFrame(for:))
            ?? cgBackingFrame

        func onTargetDisplay(_ item: MenuBarItem) -> Bool {
            guard let displayBounds else { return true }
            return item.frame.intersects(displayBounds)
                || (backingFrame?.intersects(displayBounds) ?? false)
        }

        let titled = items.filter { $0.title == autosave && onTargetDisplay($0) }
        if let match = titled.first { return match }

        if let backingID, let match = items.first(where: { $0.windowID == backingID }) {
            return match
        }

        if let backingFrame {
            let sameRow = items.filter {
                abs($0.frame.minY - backingFrame.minY) <= 2 && onTargetDisplay($0)
            }

            // 展开后的隐藏分隔项宽度接近一屏，这是它在控制中心里最稳的特征。
            // 必须先于「相交」匹配：展开后的 backing frame 会盖住整条菜单栏，
            // 相交会误命中任意一个图标。
            if identifier == .hidden || identifier == .alwaysHidden,
               state == .hideItems
            {
                let expanded = Lengths.expanded
                if let huge = sameRow.first(where: { $0.frame.width >= expanded - 80 }) {
                    return huge
                }
            }

            if let overlap = sameRow.first(where: {
                $0.frame.intersects(backingFrame.insetBy(dx: -4, dy: -4))
                    && abs($0.frame.width - backingFrame.width) < 48
            }) {
                return overlap
            }

            if let closest = sameRow.min(by: {
                abs($0.frame.midX - backingFrame.midX) < abs($1.frame.midX - backingFrame.midX)
            }), abs(closest.frame.midX - backingFrame.midX) < max(backingFrame.width, 32),
               backingFrame.width < 80
            {
                return closest
            }
        }

        if let divider = synthesizedDivider(from: backingFrame) {
            return divider
        }
        return nil
    }

    /// 控制中心托管时窗口号是 0、AppKit 框也只有几像素。按 Ice 的展开规则
    /// 从按钮右缘向左铺一屏宽，隐藏区才有落点。
    private func synthesizedDivider(from backingFrame: CGRect?) -> MenuBarItem? {
        guard let backingFrame else { return nil }
        var frame = backingFrame
        if (identifier == .hidden || identifier == .alwaysHidden),
           state == .hideItems,
           frame.width < 40
        {
            let expanded = Lengths.expanded
            frame = CGRect(
                x: frame.maxX - expanded,
                y: frame.minY,
                width: expanded,
                height: max(frame.height, 22)
            )
        }
        return MenuBarItem.synthetic(
            windowID: windowID ?? identifier.stableWindowID,
            frame: frame,
            title: identifier.rawValue,
            ownerPID: ProcessInfo.processInfo.processIdentifier
        )
    }

    // MARK: - Init

    /// Store autosave name for safe cleanup in deinit.
    private let autosaveName: String

    init(identifier: Identifier) {
        let autosaveName = identifier.rawValue

        // Set preferred position if none is stored.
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

        // length 0 在 macOS 26 上经常拿不到 Window Server 窗口号（一直是 0），
        // 布局就会停在「分隔项尚未就绪」。先按可变宽度创建，让系统真正挂上。
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.statusItem.autosaveName = autosaveName
        self.identifier = identifier
        self.autosaveName = autosaveName

        // Find and store the constraint that prevents zero-length, so we
        // can deactivate it when hiding the control item visually.
        if let button = statusItem.button,
           let constraints = button.window?.contentView?
               .constraintsAffectingLayout(for: .horizontal)
        {
            // AppKit's status-item width constraint is attached to the
            // button's superview, not to the button itself. Keeping this exact
            // constraint lets a divider become visually zero-width without
            // removing its status item from the menu bar. The divider must
            // remain registered because its position defines section
            // membership.
            self.constraint = constraints.first { constraint in
                constraint.secondItem === button.superview
            }
        } else {
            self.constraint = nil
        }

        configureStatusItem()
    }

    deinit {
        // Cache and restore preferredPosition across removal.
        let cached = StatusItemDefaults[.preferredPosition, autosaveName]
        NSStatusBar.system.removeStatusItem(statusItem)
        StatusItemDefaults[.preferredPosition, autosaveName] = cached
    }

    // MARK: - Setup

    private func configureStatusItem() {
        defer {
            configureCancellables()
            refreshConfiguration()
        }
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(performAction)
    }

    /// Applies settings that affect an already-created status item. The
    /// floating bar uses mouse-down for an immediate response; the normal
    /// expanding layout uses mouse-up so a Command-drag is not intercepted.
    func refreshConfiguration() {
        guard let button = statusItem.button else { return }
        if MenuBarSettings.useIceBar {
            button.sendAction(on: [.leftMouseDown, .rightMouseUp])
        } else {
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        updateStatusItem(with: state)
        applyStatusItemLength(isVisible: isVisible, state: state)
    }

    private func applyStatusItemLength(isVisible: Bool, state: HidingState) {
        if isVisible {
            constraint?.isActive = true
            statusItem.length = switch self.identifier {
            case .iceIcon: Lengths.standard
            case .hidden, .alwaysHidden:
                switch state {
                case .hideItems: Lengths.expanded
                case .showItems: Lengths.standard
                }
            }
        } else {
            constraint?.isActive = false
            statusItem.length = 0
            if let window {
                var size = window.frame.size
                size.width = 1
                window.setContentSize(size)
            }
        }
    }

    private func configureCancellables() {
        $state
            .sink { [weak self] state in
                self?.updateStatusItem(with: state)
            }
            .store(in: &cancellables)

        Publishers.CombineLatest($isVisible, $state)
            .sink { [weak self] isVisible, state in
                self?.applyStatusItemLength(isVisible: isVisible, state: state)
            }
            .store(in: &cancellables)

        // Track window frame for event-manager position checks.
        window?.publisher(for: \.frame)
            .sink { [weak self] frame in
                guard let self,
                      let screen = window?.screen,
                      screen.frame.intersects(frame)
                else { return }
                windowFrame = frame
            }
            .store(in: &cancellables)
    }

    // MARK: - Appearance

    private func updateStatusItem(with state: HidingState) {
        guard let button = statusItem.button else { return }
        // 控制中心靠窗口标题识别托管项。展开态如果清掉 image，标题会变成
        // Item-0，布局就再也对不上 HItem。
        button.window?.title = identifier.rawValue

        switch identifier {
        case .iceIcon:
            isVisible = true
            button.cell?.isEnabled = true
            button.image = switch state {
            case .hideItems:
                NSImage(systemSymbolName: "menubar.rectangle", accessibilityDescription: "Finder X - Hidden")
            case .showItems:
                NSImage(systemSymbolName: "menubar.rectangle", accessibilityDescription: "Finder X - Shown")
            }
            button.image?.isTemplate = true

        case .hidden, .alwaysHidden:
            switch state {
            case .hideItems:
                // Expanded: the control item is "active" as a divider but
                // visually invisible (no image, button disabled to prevent
                // highlight flashing). Keep a 1px placeholder so Control
                // Center still publishes the autosave name as the window title.
                isVisible = true
                button.cell?.isEnabled = false
                button.isHighlighted = false
                button.image = Self.hiddenPlaceholderImage
            case .showItems:
                // Collapsed: show the chevron divider unless the setting
                // to show section dividers is off.
                isVisible = MenuBarSettings.showSectionDividers
                button.cell?.isEnabled = true
                let symbolName = identifier == .hidden ? "chevron.left" : "chevron.left.2"
                button.image = NSImage(
                    systemSymbolName: symbolName,
                    accessibilityDescription: "Show hidden items"
                )
                button.image?.isTemplate = true
            }
        }
    }

    private static let hiddenPlaceholderImage: NSImage = {
        let image = NSImage(size: NSSize(width: 1, height: 1))
        image.isTemplate = true
        return image
    }()

    // MARK: - Actions

    @objc private func performAction() {
        guard let event = NSApp.currentEvent else { return }
        MenuBarLogger.controlItem.debug("performAction id=\(self.identifier.rawValue) type=\(event.type.rawValue)")
        switch event.type {
        case .leftMouseDown, .leftMouseUp:
            if NSEvent.modifierFlags == .control {
                showContextMenu()
            } else if NSEvent.modifierFlags == .option,
                      MenuBarSettings.canToggleAlwaysHidden,
                      MenuBarSettings.enableAlwaysHidden
            {
                MenuBarController.shared.toggleSection(.alwaysHidden)
            } else {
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
            _ = window // keep reference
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

    // MARK: - Add / Remove

    /// macOS attaches status items asynchronously, and since macOS 26 they are
    /// hosted by Control Center / MenuBarAgent: the first attach can come back
    /// without a button window at all. Nothing used to retry, so the layout
    /// stayed stuck on "分隔项尚未就绪" until the module was toggled off and on.
    /// Re-asserting visibility is what makes AppKit publish the window again.
    /// - Returns: `true` when a repair was attempted.
    @discardableResult
    func repairAttachmentIfNeeded() -> Bool {
        guard isAddedToMenuBar else { return false }
        // No window at all, or a window the Window Server never numbered
        // (created but never placed in the menu bar) - either way the divider
        // cannot be located, so re-assert visibility.
        if let window, window.windowNumber > 0 { return false }
        MenuBarLogger.controlItem.info(
            "Re-attaching status item \(self.identifier.rawValue, privacy: .public)"
        )
        statusItem.isVisible = false
        statusItem.isVisible = true
        refreshConfiguration()
        return true
    }

    /// Compact description of the bridge between this `NSStatusItem` and the
    /// Window Server window the layout model needs. Surfaced in the layout
    /// editor so an unresolved divider is diagnosable from the UI.
    var diagnosticSummary: String {
        let identifierText = windowID.map { String($0) } ?? "无"
        let frame = windowID.flatMap(MenuBarBridging.getWindowFrame(for:)) ?? cgBackingFrame
        let frameText = frame.map {
            String(
                format: "(%.0f,%.0f %.0f×%.0f)",
                $0.minX, $0.minY, $0.width, $0.height
            )
        } ?? "无"
        return "\(identifier.rawValue) 已挂载=\(isAddedToMenuBar) 窗口=\(identifierText) 位置=\(frameText)"
    }

    func addToMenuBar() {
        guard !isAddedToMenuBar else { return }
        statusItem.isVisible = true
    }

    func removeFromMenuBar() {
        guard isAddedToMenuBar else { return }
        let autosaveName = statusItem.autosaveName as String
        let cached = StatusItemDefaults[.preferredPosition, autosaveName]
        statusItem.isVisible = false
        StatusItemDefaults[.preferredPosition, autosaveName] = cached
    }

    // MARK: - Private

    private var cancellables = Set<AnyCancellable>()
}

// MARK: - StatusItemDefaults

/// Proxy getters/setters for NSStatusItem user defaults (preferred position, visibility).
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

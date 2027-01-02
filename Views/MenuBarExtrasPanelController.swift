import AppKit
import Foundation

/// Liquid Glass panel that gathers third-party menu bar extras.
/// Hiding the original icons is opt-in (default off) via an undocumented macOS switch list.
@MainActor
final class MenuBarExtrasPanelController: NSObject, NSWindowDelegate {
    static let shared = MenuBarExtrasPanelController()

    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }

    private final class ExtraIconButton: NSButton {
        var descriptor: MenuBarExtraDescriptor?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    private var panel: Panel?
    private var glass: GlassSurfaceView?
    private var contentRoot: NSView?
    private var gridStack: NSStackView?
    private var statusLabel: NSTextField?
    private var subtitleLabel: NSTextField?
    private var refreshButton: NSButton?
    private var grantButton: NSButton?
    private var gridTopToGrantConstraint: NSLayoutConstraint?
    private var gridTopToStatusConstraint: NSLayoutConstraint?
    private var hideSwitch: NSSwitch?
    private var hideWarningLabel: NSTextField?
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var keyMonitor: Any?
    private var scanGeneration = 0
    private var items: [MenuBarExtraDescriptor] = []
    private var iconCache: [String: NSImage] = [:]
    private weak var anchorView: NSView?
    private var anchorScreenRect: CGRect = .zero
    private var pourLink: AnyObject?
    private var pourTimer: Timer?
    private var pourClock: CFTimeInterval = 0
    private var lastPourTimestamp: CFTimeInterval = 0
    private var isPouring = false
    private var isClosing = false
    private var pourBead = CGRect.zero
    private var pourFull = CGRect.zero
    private var pourSheet = CGRect.zero
    private var pourVelocity = (x: CGFloat(0), y: CGFloat(0), w: CGFloat(0), h: CGFloat(0))
    private var contentAlpha: CGFloat = 0
    private var lending = false

    private static let panelWidth: CGFloat = 360
    private static let iconSize: CGFloat = 44
    private static let columns = 5
    private static let outerRadius: CGFloat = LiquidGlassTokens.Radius.largePanel
    private static let beadSize: CGFloat = 22

    var isVisible: Bool { panel?.isVisible == true }

    func toggle(anchorView: NSView?) {
        if isVisible {
            dismiss(animated: true)
        } else {
            present(anchorView: anchorView)
        }
    }

    func present(anchorView: NSView?) {
        dismiss(animated: false)
        self.anchorView = anchorView
        anchorScreenRect = resolveAnchorRect(from: anchorView)

        let p = Panel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isReleasedWhenClosed = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.level = FinderOverlayLevel.controlCenter
        p.becomesKeyOnlyIfNeeded = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.animationBehavior = .none
        p.delegate = self

        let glassView = GlassSurfaceView(
            role: .floatingPanel,
            cornerRadius: Self.outerRadius,
            enablesRimGlint: true,
            allowsNonKeyGlint: true
        )
        glassView.prefersReadableRegularStyle = true
        glassView.translatesAutoresizingMaskIntoConstraints = false

        let root = NSView(frame: .zero)
        root.wantsLayer = true
        root.layer?.masksToBounds = true
        root.addSubview(glassView)
        NSLayoutConstraint.activate([
            glassView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            glassView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            glassView.topAnchor.constraint(equalTo: root.topAnchor),
            glassView.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])
        p.contentView = root
        contentRoot = root

        let content = glassView.contentContainer
        content.wantsLayer = true
        content.layer?.masksToBounds = true

        let title = NSTextField(labelWithString: L("菜单栏应用", "Menu Bar Apps"))
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.textColor = .labelColor
        title.translatesAutoresizingMaskIntoConstraints = false

        let subtitle = NSTextField(wrappingLabelWithString: defaultSubtitle())
        subtitle.font = .systemFont(ofSize: 11, weight: .regular)
        subtitle.textColor = .secondaryLabelColor
        subtitle.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel = subtitle

        let status = NSTextField(labelWithString: L("正在扫描…", "Scanning…"))
        status.font = .systemFont(ofSize: 11, weight: .medium)
        status.textColor = .secondaryLabelColor
        status.translatesAutoresizingMaskIntoConstraints = false
        statusLabel = status

        let refresh = NSButton(title: L("刷新", "Refresh"), target: self, action: #selector(refreshClicked))
        refresh.bezelStyle = .inline
        refresh.isBordered = false
        refresh.font = .systemFont(ofSize: 11, weight: .semibold)
        refresh.contentTintColor = .labelColor
        refresh.translatesAutoresizingMaskIntoConstraints = false
        refreshButton = refresh

        let grant = NSButton(
            title: L("打开辅助功能设置", "Open Accessibility Settings"),
            target: self,
            action: #selector(openAccessibilitySettings)
        )
        grant.bezelStyle = .rounded
        grant.font = .systemFont(ofSize: 12, weight: .semibold)
        grant.translatesAutoresizingMaskIntoConstraints = false
        grant.isHidden = true
        grantButton = grant

        let hideLabel = NSTextField(labelWithString: L("收起原菜单栏图标", "Hide original menu bar icons"))
        hideLabel.font = .systemFont(ofSize: 12, weight: .medium)
        hideLabel.textColor = .labelColor
        hideLabel.translatesAutoresizingMaskIntoConstraints = false

        let hideControl = NSSwitch()
        hideControl.target = self
        hideControl.action = #selector(hideSwitchChanged(_:))
        hideControl.translatesAutoresizingMaskIntoConstraints = false
        hideControl.state = AppSettings.shared.menuBarExtrasHideOriginalIcons ? .on : .off
        hideSwitch = hideControl

        let hideRow = NSStackView(views: [hideLabel, hideControl])
        hideRow.orientation = .horizontal
        hideRow.alignment = .centerY
        hideRow.spacing = 8
        hideRow.translatesAutoresizingMaskIntoConstraints = false
        let hideSpacer = NSView()
        hideSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        hideRow.insertArrangedSubview(hideSpacer, at: 1)

        let hideWarning = NSTextField(wrappingLabelWithString: hideWarningText())
        hideWarning.font = .systemFont(ofSize: 10, weight: .regular)
        hideWarning.textColor = .secondaryLabelColor
        hideWarning.translatesAutoresizingMaskIntoConstraints = false
        hideWarningLabel = hideWarning

        let header = NSStackView(views: [title, refresh])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 8
        header.translatesAutoresizingMaskIntoConstraints = false
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        header.insertArrangedSubview(spacer, at: 1)

        let grid = NSStackView()
        grid.orientation = .vertical
        grid.alignment = .leading
        grid.spacing = 10
        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.wantsLayer = true
        grid.layer?.masksToBounds = true
        gridStack = grid

        content.addSubview(header)
        content.addSubview(subtitle)
        content.addSubview(hideRow)
        content.addSubview(hideWarning)
        content.addSubview(status)
        content.addSubview(grant)
        content.addSubview(grid)

        let inset = LiquidGlassTokens.Spacing.related + 4
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: inset),
            header.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -inset),
            header.topAnchor.constraint(equalTo: content.topAnchor, constant: inset),

            subtitle.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            subtitle.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            subtitle.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 4),

            hideRow.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            hideRow.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            hideRow.topAnchor.constraint(equalTo: subtitle.bottomAnchor, constant: 10),

            hideWarning.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            hideWarning.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            hideWarning.topAnchor.constraint(equalTo: hideRow.bottomAnchor, constant: 4),

            status.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            status.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            status.topAnchor.constraint(equalTo: hideWarning.bottomAnchor, constant: 10),

            grant.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            grant.topAnchor.constraint(equalTo: status.bottomAnchor, constant: 10),

            grid.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            grid.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -inset)
        ])
        let toGrant = grid.topAnchor.constraint(equalTo: grant.bottomAnchor, constant: 12)
        let toStatus = grid.topAnchor.constraint(equalTo: status.bottomAnchor, constant: 10)
        gridTopToGrantConstraint = toGrant
        gridTopToStatusConstraint = toStatus
        let trustedNow = MenuBarExtrasDiscovery.isAccessibilityTrusted()
        grant.isHidden = trustedNow
        toGrant.isActive = !trustedNow
        toStatus.isActive = trustedNow

        panel = p
        glass = glassView
        installDismissalMonitors()
        setContentVisible(false)
        reloadContent()
        showWithPourAnimation()
    }

    func dismiss(animated: Bool) {
        removeDismissalMonitors()
        GlassMorphMenu.dismissActive()
        guard let panel else { return }
        let finish = { [weak self] in
            MainActor.assumeIsolated {
                self?.stopPourLink()
                panel.orderOut(nil)
                panel.close()
                self?.panel = nil
                self?.glass = nil
                self?.contentRoot = nil
                self?.gridStack = nil
                self?.statusLabel = nil
                self?.subtitleLabel = nil
                self?.refreshButton = nil
                self?.grantButton = nil
                self?.gridTopToGrantConstraint = nil
                self?.gridTopToStatusConstraint = nil
                self?.hideSwitch = nil
                self?.hideWarningLabel = nil
                self?.isPouring = false
                self?.isClosing = false
            }
        }
        if !animated || FinderMotion.shouldReduceMotion {
            finish()
            return
        }
        isClosing = true
        isPouring = true
        pourClock = 0
        pourVelocity = (0, 0, 0, 0)
        pourFull = panel.frame
        pourBead = beadFrame()
        pourSheet = panel.frame
        contentAlpha = 1
        startPourLink()
        // Safety timeout in case the spring never settles.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
            guard let self, self.isClosing else { return }
            finish()
        }
        self.closeFinish = finish
    }

    private var closeFinish: (() -> Void)?

    // MARK: - Hide switch

    private func defaultSubtitle() -> String {
        if AppSettings.shared.menuBarExtrasHideOriginalIcons {
            return L(
                "已开启收起：第三方图标会集中到这里；关闭开关或退出 Finder X 时会按账本恢复。",
                "Hiding is on: third-party icons gather here. Turning the switch off or quitting restores them from the ledger."
            )
        }
        return L(
            "集中打开第三方菜单栏图标，默认不会隐藏原位置上的图标。",
            "Open third-party menu bar icons here. Original icons stay visible by default."
        )
    }

    private func hideWarningText() -> String {
        L(
            "高级选项：使用未公开的 macOS「允许出现在菜单栏」开关。系统更新后可能失效；不会隐藏 Wi‑Fi / 电池 / 时钟等系统图标，也不会关闭辅助功能提示。",
            "Advanced: uses the undocumented macOS “Allow in the Menu Bar” switch. A system update may break hiding. Never hides Wi‑Fi / Battery / Clock, and never suppresses Accessibility alerts."
        )
    }

    @objc private func hideSwitchChanged(_ sender: NSSwitch) {
        let wantsOn = sender.state == .on
        if !wantsOn {
            _ = MenuBarExtrasHideController.shared.restoreAll()
            AppSettings.shared.menuBarExtrasHideOriginalIcons = false
            subtitleLabel?.stringValue = defaultSubtitle()
            statusLabel?.stringValue = L("已恢复原菜单栏图标。", "Original menu bar icons restored.")
            return
        }

        let turnOn = { [weak self] in
            guard let self else { return }
            let ids = self.items.map(\.bundleID)
            let ok = MenuBarExtrasHideController.shared.enableHiding(bundleIDs: ids)
            if ok {
                AppSettings.shared.menuBarExtrasHideOriginalIcons = true
                self.subtitleLabel?.stringValue = self.defaultSubtitle()
                self.statusLabel?.stringValue = L(
                    "已收起可写入的第三方菜单栏图标。",
                    "Hid third-party menu bar icons that macOS allowed."
                )
            } else {
                sender.state = .off
                AppSettings.shared.menuBarExtrasHideOriginalIcons = false
                self.subtitleLabel?.stringValue = self.defaultSubtitle()
                self.statusLabel?.stringValue = MenuBarExtrasHideController.shared.lastErrorMessage
                    ?? L("未能开启收起，已保持关闭。", "Couldn’t enable hiding. Switch left off.")
            }
        }

        if MenuBarExtrasHideController.shared.hasFolderAccess {
            turnOn()
        } else {
            MenuBarExtrasHideController.shared.requestFolderAccess { [weak self] allowed in
                guard let self else { return }
                if allowed {
                    turnOn()
                } else {
                    sender.state = .off
                    AppSettings.shared.menuBarExtrasHideOriginalIcons = false
                    self.statusLabel?.stringValue = MenuBarExtrasHideController.shared.lastErrorMessage
                        ?? L("未获得文件夹权限，已保持开关关闭。", "Folder access denied. Switch left off.")
                }
            }
        }
    }

    // MARK: - Content

    @objc private func refreshClicked() {
        reloadContent()
    }

    @objc private func openAccessibilitySettings() {
        _ = PermissionManager.requestAccessibilityPrompt()
        PermissionManager.openSettings(for: .accessibility)
    }

    private func reloadContent() {
        scanGeneration += 1
        let generation = scanGeneration
        let trusted = MenuBarExtrasDiscovery.isAccessibilityTrusted()
        grantButton?.isHidden = trusted
        gridTopToGrantConstraint?.isActive = !trusted
        gridTopToStatusConstraint?.isActive = trusted
        if !trusted {
            statusLabel?.stringValue = L(
                "需要辅助功能权限才能读取其他应用的菜单栏图标。",
                "Accessibility permission is required to read other apps’ menu bar icons."
            )
            rebuildGrid(items: [])
            resizeToFit(rowCount: 0, showingGrant: true)
            return
        }

        statusLabel?.stringValue = L("正在扫描…", "Scanning…")
        refreshButton?.isEnabled = false
        MenuBarExtrasDiscovery.scan { [weak self] found in
            let weakPanel = self
            DispatchQueue.main.async {
                guard let self = weakPanel, self.scanGeneration == generation else { return }
                self.refreshButton?.isEnabled = true
                let filtered = found.filter {
                    !MenuBarExtrasHideController.shared.isUserHidden($0.bundleID, in: MenuBarExtrasHideController.shared.readDocument())
                }
                self.items = filtered
                if AppSettings.shared.menuBarExtrasHideOriginalIcons {
                    _ = MenuBarExtrasHideController.shared.syncHidden(bundleIDs: filtered.map(\.bundleID))
                }
                self.rebuildGrid(items: filtered)
                let rows = Int(ceil(Double(max(filtered.count, 1)) / Double(Self.columns)))
                self.resizeToFit(rowCount: filtered.isEmpty ? 0 : rows, showingGrant: false)
                if filtered.isEmpty {
                    self.statusLabel?.stringValue = L("当前没有发现第三方菜单栏图标。", "No third-party menu bar icons found.")
                } else {
                    self.statusLabel?.stringValue = L(
                        "已找到 \(filtered.count) 个第三方菜单栏图标",
                        "Found \(filtered.count) third-party menu bar icons"
                    )
                }
                self.scheduleContentReveal()
            }
        }
    }

    private func rebuildGrid(items: [MenuBarExtraDescriptor]) {
        guard let gridStack else { return }
        gridStack.arrangedSubviews.forEach {
            gridStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        guard !items.isEmpty else { return }

        var row: NSStackView?
        for (index, item) in items.enumerated() {
            if index % Self.columns == 0 {
                let stack = NSStackView()
                stack.orientation = .horizontal
                stack.alignment = .top
                stack.spacing = 8
                stack.translatesAutoresizingMaskIntoConstraints = false
                gridStack.addArrangedSubview(stack)
                row = stack
            }
            let button = makeIconButton(for: item)
            button.alphaValue = 0
            row?.addArrangedSubview(button)
        }
        if let row, items.count % Self.columns != 0 {
            let pad = Self.columns - (items.count % Self.columns)
            for _ in 0..<pad {
                let spacer = NSView()
                spacer.translatesAutoresizingMaskIntoConstraints = false
                spacer.widthAnchor.constraint(equalToConstant: Self.iconSize + 16).isActive = true
                row.addArrangedSubview(spacer)
            }
        }
    }

    private func makeIconButton(for item: MenuBarExtraDescriptor) -> ExtraIconButton {
        let button = ExtraIconButton(frame: .zero)
        button.descriptor = item
        button.title = ""
        button.image = icon(for: item)
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyUpOrDown
        button.isBordered = false
        button.bezelStyle = .inline
        button.focusRingType = .none
        button.wantsLayer = true
        button.layer?.cornerRadius = 10
        button.layer?.masksToBounds = true
        button.toolTip = [item.appName, item.displaySubtitle].compactMap { $0 }.joined(separator: " · ")
        button.target = self
        button.action = #selector(extraClicked(_:))
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: Self.iconSize + 16).isActive = true
        button.heightAnchor.constraint(equalToConstant: Self.iconSize + 28).isActive = true

        let caption = NSTextField(labelWithString: item.appName)
        caption.font = .systemFont(ofSize: 9, weight: .medium)
        caption.textColor = .secondaryLabelColor
        caption.alignment = .center
        caption.lineBreakMode = .byTruncatingTail
        caption.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(caption)
        NSLayoutConstraint.activate([
            caption.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 2),
            caption.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -2),
            caption.bottomAnchor.constraint(equalTo: button.bottomAnchor),
            caption.heightAnchor.constraint(equalToConstant: 12)
        ])
        return button
    }

    private func icon(for item: MenuBarExtraDescriptor) -> NSImage {
        if let cached = iconCache[item.bundleID] { return cached }
        let app = NSRunningApplication(processIdentifier: item.pid)
        let image = app?.icon ?? NSWorkspace.shared.icon(forFile: app?.bundleURL?.path ?? "")
        image.size = NSSize(width: Self.iconSize, height: Self.iconSize)
        iconCache[item.bundleID] = image
        return image
    }

    @objc private func extraClicked(_ sender: ExtraIconButton) {
        guard let descriptor = sender.descriptor else { return }
        activate(descriptor: descriptor, relativeTo: sender)
    }

    private func activate(descriptor: MenuBarExtraDescriptor, relativeTo view: NSView) {
        MenuBarExtrasDiscovery.loadMenu(for: descriptor) { [weak self] lines in
            let weakPanel = self
            DispatchQueue.main.async {
                guard let panel = weakPanel else { return }
                let kind = MenuBarExtrasActivationPolicy.decide(menuLines: lines ?? [])
                switch kind {
                case .presentMenu:
                    guard let lines, !lines.isEmpty else {
                        panel.performExtraPress(descriptor)
                        return
                    }
                    let menuItems = panel.glassItems(from: lines, descriptor: descriptor)
                    GlassMorphMenu.present(items: menuItems, from: view)
                case .pressIcon:
                    panel.performExtraPress(descriptor)
                }
            }
        }
    }

    private func performExtraPress(_ descriptor: MenuBarExtraDescriptor) {
        let hide = MenuBarExtrasHideController.shared
        let owner = hide.readDocument()?.owner(of: descriptor.bundleID) ?? descriptor.bundleID
        let needsLend = hide.isEnabled && hide.ledger.contains(owner)
        if needsLend {
            guard !lending else { return }
            lending = true
            _ = hide.lend(descriptor.bundleID, visible: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                MenuBarExtrasDiscovery.pressIcon(for: descriptor) { ok in
                    DispatchQueue.main.async {
                        _ = hide.lend(descriptor.bundleID, visible: false)
                        guard let self else { return }
                        self.lending = false
                        if ok {
                            self.dismiss(animated: true)
                        } else {
                            self.statusLabel?.stringValue = L(
                                "未能打开该图标，可稍后重试。",
                                "Couldn’t open that icon. Try again shortly."
                            )
                        }
                    }
                }
            }
            return
        }
        MenuBarExtrasDiscovery.pressIcon(for: descriptor) { [weak self] ok in
            DispatchQueue.main.async {
                guard let self else { return }
                if ok {
                    self.dismiss(animated: true)
                } else {
                    self.statusLabel?.stringValue = L(
                        "未能打开该图标，可直接点击菜单栏原图标。",
                        "Couldn’t open that icon. Use the original menu bar icon."
                    )
                }
            }
        }
    }

    static func glassMenuItems(
        from lines: [MenuBarExtrasMenuLine],
        descriptor: MenuBarExtraDescriptor,
        onSuccess: @escaping @MainActor () -> Void,
        onFailure: @escaping @MainActor () -> Void
    ) -> [GlassMorphMenuItem] {
        var items: [GlassMorphMenuItem] = []
        for line in lines {
            if line.isSeparator {
                items.append(.separator())
                continue
            }
            if !line.children.filter({ !$0.isSeparator }).isEmpty {
                items.append(.sectionHeader(line.title))
                items.append(contentsOf: glassMenuItems(
                    from: line.children,
                    descriptor: descriptor,
                    onSuccess: onSuccess,
                    onFailure: onFailure
                ))
                continue
            }
            let path = line.pressPath
            items.append(
                .action(
                    title: line.title,
                    isSelected: line.isChecked,
                    isEnabled: line.isEnabled,
                    handler: {
                        MenuBarExtrasDiscovery.pressMenuPath(for: descriptor, path: path) { ok in
                            DispatchQueue.main.async {
                                if ok {
                                    onSuccess()
                                } else {
                                    onFailure()
                                }
                            }
                        }
                    }
                )
            )
        }
        return items
    }

    private func glassItems(
        from lines: [MenuBarExtrasMenuLine],
        descriptor: MenuBarExtraDescriptor
    ) -> [GlassMorphMenuItem] {
        Self.glassMenuItems(
            from: lines,
            descriptor: descriptor,
            onSuccess: { [weak self] in
                self?.dismiss(animated: true)
            },
            onFailure: { [weak self] in
                self?.statusLabel?.stringValue = L(
                    "未能执行该菜单项，可直接点击菜单栏原图标。",
                    "Couldn’t perform that item. Use the original menu bar icon."
                )
            }
        )
    }

    // MARK: - Placement & animation

    private func resolveAnchorRect(from anchorView: NSView?) -> CGRect {
        if let anchorView, let window = anchorView.window {
            let rect = window.convertToScreen(anchorView.convert(anchorView.bounds, to: nil))
            return rect
        }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main
        let top = screen?.frame.maxY ?? mouse.y
        return CGRect(x: mouse.x - 10, y: top - 24, width: 20, height: 22)
    }

    private func beadFrame() -> CGRect {
        let size = Self.beadSize
        return CGRect(
            x: anchorScreenRect.midX - size / 2,
            y: anchorScreenRect.minY - size - 2,
            width: size,
            height: size
        )
    }

    private func clampFrame(_ size: CGSize) -> CGRect {
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(anchorScreenRect) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visible = screen?.visibleFrame.insetBy(dx: 8, dy: 8)
            ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let width = min(size.width, visible.width)
        let height = min(size.height, visible.height)
        var x = anchorScreenRect.midX - width / 2
        x = max(visible.minX, min(visible.maxX - width, x))
        var y = anchorScreenRect.minY - height - 8
        if y < visible.minY {
            y = min(visible.maxY - height, anchorScreenRect.maxY + 8)
        }
        return CGRect(x: round(x), y: round(y), width: round(width), height: round(height))
    }

    private func resizeToFit(rowCount: Int, showingGrant: Bool) {
        guard let panel, let glass else { return }
        let inset = LiquidGlassTokens.Spacing.related + 4
        let header: CGFloat = 22
        let subtitle: CGFloat = 34
        let hideBlock: CGFloat = 54
        let status: CGFloat = 18
        let grant: CGFloat = showingGrant ? 36 : 0
        let grid: CGFloat = rowCount == 0 ? 8 : CGFloat(rowCount) * (Self.iconSize + 28) + CGFloat(max(0, rowCount - 1)) * 10
        let height = inset + header + 4 + subtitle + 10 + hideBlock + 10 + status + (showingGrant ? 10 + grant : 0) + 12 + grid + inset
        let frame = clampFrame(CGSize(width: Self.panelWidth, height: height))
        pourFull = frame
        if !isPouring {
            panel.setFrame(frame, display: true)
            glass.setCornerRadius(Self.outerRadius)
        }
    }

    private func showWithPourAnimation() {
        guard let panel, let glass else { return }
        resizeToFit(rowCount: 0, showingGrant: !MenuBarExtrasDiscovery.isAccessibilityTrusted())
        pourFull = panel.frame.width > 10 ? panel.frame : clampFrame(CGSize(width: Self.panelWidth, height: 220))
        pourBead = beadFrame()
        pourSheet = pourBead
        pourVelocity = (0, 0, 0, 0)
        pourClock = 0
        contentAlpha = 0
        isClosing = false
        isPouring = true

        if FinderMotion.shouldReduceMotion {
            panel.setFrame(pourFull, display: true)
            panel.alphaValue = 1
            glass.setCornerRadius(Self.outerRadius)
            setContentVisible(true)
            panel.orderFront(nil)
            isPouring = false
            return
        }

        panel.alphaValue = 1
        panel.setFrame(pourBead, display: false)
        glass.setCornerRadius(pourBead.height / 2)
        setContentVisible(false)
        panel.orderFront(nil)
        startPourLink()
    }

    private func startPourLink() {
        stopPourLink()
        lastPourTimestamp = CACurrentMediaTime()
        if #available(macOS 14.0, *), let root = contentRoot ?? panel?.contentView {
            let link = root.displayLink(target: self, selector: #selector(handlePourDisplayLink(_:)))
            link.add(to: .main, forMode: .common)
            pourLink = link
            return
        }
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.advancePour()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pourTimer = timer
    }

    private func stopPourLink() {
        if #available(macOS 14.0, *), let link = pourLink as? CADisplayLink {
            link.invalidate()
        }
        pourLink = nil
        pourTimer?.invalidate()
        pourTimer = nil
    }

    @available(macOS 14.0, *)
    @objc private func handlePourDisplayLink(_ link: CADisplayLink) {
        advancePour()
    }

    private func advancePour() {
        let now = CACurrentMediaTime()
        let dt = min(1.0 / 30.0, max(1.0 / 120.0, now - lastPourTimestamp))
        lastPourTimestamp = now
        pourClock += dt
        let open = !isClosing
        let goal: CGRect
        if open {
            // Two-phase pour: grow downward first, then spread sideways.
            if pourClock < 0.07 {
                let bead = pourBead
                let stretch = min(pourFull.height * 0.35, max(48, bead.height + 36))
                goal = CGRect(
                    x: bead.midX - (bead.width + 40) / 2,
                    y: bead.maxY - stretch,
                    width: bead.width + 40,
                    height: stretch
                )
            } else {
                goal = pourFull
            }
        } else {
            goal = pourBead
        }

        var sheet = pourSheet
        var vel = pourVelocity
        var remaining = dt
        let stiffness: CGFloat = open ? 270 : 400
        let damping: CGFloat = open ? 25 : 38
        while remaining > 0 {
            let h = min(remaining, 1 / 240)
            remaining -= h
            vel.x += ((goal.minX - sheet.minX) * stiffness - vel.x * damping) * h
            vel.y += ((goal.minY - sheet.minY) * stiffness - vel.y * damping) * h
            vel.w += ((goal.width - sheet.width) * stiffness - vel.w * damping) * h
            vel.h += ((goal.height - sheet.height) * stiffness - vel.h * damping) * h
            sheet = CGRect(
                x: sheet.minX + vel.x * h,
                y: sheet.minY + vel.y * h,
                width: max(8, sheet.width + vel.w * h),
                height: max(8, sheet.height + vel.h * h)
            )
        }
        pourVelocity = vel
        pourSheet = sheet
        panel?.setFrame(sheet, display: true)

        let progress = min(1, max(0, (min(sheet.width, sheet.height) - Self.beadSize) / max(1, min(pourFull.width, pourFull.height) - Self.beadSize)))
        let radius = Self.beadSize / 2 + (Self.outerRadius - Self.beadSize / 2) * progress
        glass?.setCornerRadius(radius)

        // Content fades in after the glass has begun to open; fades out immediately on close.
        let wantContent: CGFloat = open && pourClock > 0.1 ? 1 : 0
        let contentRate: CGFloat = wantContent == 1 ? 13 : 34
        contentAlpha += (wantContent - contentAlpha) * (1 - exp(-dt * contentRate))
        if abs(contentAlpha - wantContent) < 0.004 { contentAlpha = wantContent }
        applyContentAlpha(contentAlpha)

        let settled = abs(sheet.minX - goal.minX) + abs(sheet.minY - goal.minY)
            + abs(sheet.width - goal.width) + abs(sheet.height - goal.height) < 0.8
            && abs(vel.x) + abs(vel.y) + abs(vel.w) + abs(vel.h) < 0.6
        if settled {
            if open {
                panel?.setFrame(pourFull, display: true)
                glass?.setCornerRadius(Self.outerRadius)
                contentAlpha = 1
                applyContentAlpha(1)
                isPouring = false
                stopPourLink()
                scheduleContentReveal()
            } else {
                stopPourLink()
                let finish = closeFinish
                closeFinish = nil
                isClosing = false
                isPouring = false
                finish?()
            }
        }
    }

    private func setContentVisible(_ visible: Bool) {
        contentAlpha = visible ? 1 : 0
        applyContentAlpha(contentAlpha)
    }

    private func applyContentAlpha(_ alpha: CGFloat) {
        // Keep chrome readable while icon captions avoid overlapping during morph.
        subtitleLabel?.alphaValue = alpha
        hideWarningLabel?.alphaValue = alpha
        statusLabel?.alphaValue = alpha
        grantButton?.alphaValue = alpha
        gridStack?.alphaValue = alpha
        hideSwitch?.alphaValue = alpha
    }

    private func scheduleContentReveal() {
        guard let gridStack else { return }
        let buttons = gridStack.arrangedSubviews
            .compactMap { $0 as? NSStackView }
            .flatMap(\.arrangedSubviews)
            .compactMap { $0 as? ExtraIconButton }
        guard !buttons.isEmpty else { return }
        if FinderMotion.shouldReduceMotion {
            buttons.forEach { $0.alphaValue = 1 }
            return
        }
        for (index, button) in buttons.enumerated() {
            button.alphaValue = 0
            button.layer?.transform = CATransform3DMakeTranslation(0, 8, 0)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05 * Double(index)) {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.28
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    button.animator().alphaValue = 1
                    button.layer?.transform = CATransform3DIdentity
                }
            }
        }
    }

    // MARK: - Dismissal monitors

    private func installDismissalMonitors() {
        removeDismissalMonitors()
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            self?.handleClick(event)
            return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            self?.handleClick(event)
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                self?.dismiss(animated: true)
                return nil
            }
            return event
        }
    }

    private func removeDismissalMonitors() {
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private func handleClick(_ event: NSEvent) {
        guard let panel, panel.isVisible else { return }
        if GlassMorphMenu.isActive { return }
        if MenuBarExtrasModalGuard.isPresenting { return }
        let point = event.window.map { window in
            window.convertToScreen(NSRect(origin: event.locationInWindow, size: .zero)).origin
        } ?? NSEvent.mouseLocation
        if panel.frame.contains(point) { return }
        dismiss(animated: true)
    }
}

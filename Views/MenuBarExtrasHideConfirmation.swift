import AppKit

/// Tracks whether a menu-bar-extras confirmation or folder-access panel is on screen.
/// Control Center consults this so an outside click or hover-leave aimed at that
/// dialog does not dismiss the Control Center underneath it.
@MainActor
enum MenuBarExtrasModalGuard {
    private(set) static var depth = 0
    static var isPresenting: Bool { depth > 0 }
    static func begin() { depth += 1 }
    static func end() { depth = max(0, depth - 1) }
}

/// Non-modal confirmation for “收起原菜单栏图标（高级）”.
///
/// Never calls `NSAlert.runModal()`: that runs an app-modal loop and freezes
/// Spatial Dock and every other Finder X window in this process.
/// A normal Settings window gets a window-scoped sheet (`beginSheetModal(for:)`),
/// which is modal only to that window. The borderless, nonactivating Control
/// Center panel cannot reliably host a sheet, so it gets a small floating
/// confirmation panel that does not block any other window.
@MainActor
enum MenuBarExtrasHideConfirmation {
    private static var floating: ConfirmationPanelController?

    static func confirmEnable(
        host: NSWindow?,
        completion: @escaping @MainActor (Bool) -> Void
    ) {
        let alert = makeAlert()
        MenuBarExtrasModalGuard.begin()
        let finish: @MainActor (Bool) -> Void = { accepted in
            MenuBarExtrasModalGuard.end()
            completion(accepted)
        }
        if let host, host.isVisible, !(host is NSPanel), host.attachedSheet == nil {
            alert.beginSheetModal(for: host) { response in
                MainActor.assumeIsolated {
                    finish(response == .alertFirstButtonReturn)
                }
            }
            return
        }
        floating?.cancel()
        let controller = ConfirmationPanelController(alert: alert) { accepted in
            floating = nil
            finish(accepted)
        }
        floating = controller
        controller.show(near: host)
    }

    static func makeAlert() -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L("开启「收起原菜单栏图标」？", "Enable “Hide Original Menu Bar Icons”?")
        alert.informativeText = L(
            "高级选项：使用未公开的 macOS「允许出现在菜单栏」开关收起第三方图标。系统更新后可能失效；不会隐藏 Wi‑Fi / 电池 / 时钟等系统图标，也不会关闭辅助功能提示。关闭开关或退出 Finder X 时会按账本自动恢复。",
            "Advanced: uses the undocumented macOS “Allow in the Menu Bar” switch to hide third-party icons. A system update may break hiding. Never hides Wi‑Fi / Battery / Clock, and never suppresses Accessibility alerts. Turning this off or quitting Finder X restores them automatically."
        )
        alert.addButton(withTitle: L("开启收起", "Enable Hiding"))
        alert.addButton(withTitle: L("取消", "Cancel"))
        alert.buttons.last?.keyEquivalent = "\u{1b}"
        return alert
    }

    @MainActor
    private final class ConfirmationPanelController: NSObject {
        private final class Panel: NSPanel {
            override var canBecomeKey: Bool { true }
            override var canBecomeMain: Bool { false }
            override func cancelOperation(_ sender: Any?) { onCancel?() }
            var onCancel: (() -> Void)?
        }

        private var panel: Panel?
        private var completion: (@MainActor (Bool) -> Void)?

        init(alert: NSAlert, completion: @escaping @MainActor (Bool) -> Void) {
            self.completion = completion
            super.init()
            let width: CGFloat = 380
            let panel = Panel(
                contentRect: NSRect(x: 0, y: 0, width: width, height: 200),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.isReleasedWhenClosed = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.hidesOnDeactivate = false
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

            let glass = ReadableLiquidGlassCapsuleView(cornerRadius: 18, readableControls: true)
            panel.contentView = glass

            let title = NSTextField(wrappingLabelWithString: alert.messageText)
            title.font = .systemFont(ofSize: 14, weight: .semibold)
            title.textColor = .labelColor
            let body = NSTextField(wrappingLabelWithString: alert.informativeText)
            body.font = .systemFont(ofSize: 12)
            body.textColor = LiquidGlassTokens.readableSecondaryText
            for label in [title, body] {
                label.preferredMaxLayoutWidth = width - 40
                label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            }

            let confirm = NSButton(title: alert.buttons[0].title, target: self, action: #selector(confirmClicked))
            confirm.bezelStyle = .rounded
            confirm.keyEquivalent = "\r"
            let cancel = NSButton(title: alert.buttons[1].title, target: self, action: #selector(cancelClicked))
            cancel.bezelStyle = .rounded
            cancel.keyEquivalent = "\u{1b}"
            let buttons = NSStackView(views: [cancel, confirm])
            buttons.orientation = .horizontal
            buttons.spacing = 8

            let stack = NSStackView(views: [title, body, buttons])
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 10
            stack.translatesAutoresizingMaskIntoConstraints = false
            glass.contentContainer.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: glass.contentContainer.leadingAnchor, constant: 20),
                stack.trailingAnchor.constraint(equalTo: glass.contentContainer.trailingAnchor, constant: -20),
                stack.topAnchor.constraint(equalTo: glass.contentContainer.topAnchor, constant: 18),
                stack.bottomAnchor.constraint(equalTo: glass.contentContainer.bottomAnchor, constant: -16),
                buttons.trailingAnchor.constraint(equalTo: stack.trailingAnchor),
                title.widthAnchor.constraint(equalTo: stack.widthAnchor),
                body.widthAnchor.constraint(equalTo: stack.widthAnchor)
            ])
            glass.layoutSubtreeIfNeeded()
            let fitting = stack.fittingSize
            panel.setContentSize(NSSize(width: width, height: fitting.height + 34))
            panel.onCancel = { [weak self] in self?.cancel() }
            self.panel = panel
        }

        func show(near host: NSWindow?) {
            guard let panel else { return }
            let screen = host?.screen ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
            if let host, host.isVisible {
                let size = panel.frame.size
                panel.setFrameOrigin(NSPoint(x: host.frame.midX - size.width / 2, y: host.frame.maxY - size.height - 12))
            } else if let screen {
                let visible = screen.visibleFrame
                let size = panel.frame.size
                panel.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2))
            }
            panel.orderFrontRegardless()
            panel.makeKey()
        }

        func cancel() { finish(false) }

        @objc private func confirmClicked() { finish(true) }
        @objc private func cancelClicked() { finish(false) }

        private func finish(_ accepted: Bool) {
            guard let completion else { return }
            self.completion = nil
            let panel = self.panel
            self.panel = nil
            panel?.delegate = nil
            panel?.orderOut(nil)
            panel?.close()
            completion(accepted)
        }
    }
}



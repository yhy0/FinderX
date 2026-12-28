import AppKit
import Foundation

/// First-launch onboarding window guiding users through Full Disk Access,
/// default file viewer setup, and single-pane external reveal.
@MainActor
final class OnboardingWindowController: NSWindowController, NSWindowDelegate {
    private static var activeInstance: OnboardingWindowController?
    static var shared: OnboardingWindowController {
        if let existing = activeInstance { return existing }
        let created = OnboardingWindowController()
        activeInstance = created
        return created
    }

    private let fdaIcon = NSImageView()
    private let fdaLabel = NSTextField(labelWithString: "")
    private let defaultViewerSwitch = NSSwitch()
    private let defaultViewerStatusLabel = NSTextField(wrappingLabelWithString: "")
    private let singlePaneSwitch = NSSwitch()
    private var updatingDefaultViewer = false

    private init(auditFixture: Bool = false) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 500),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = L("欢迎使用 Finder X", "Welcome to Finder X")
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
        window.delegate = self
        setupUI()
        if !auditFixture {
            syncState()
            NotificationCenter.default.addObserver(self, selector: #selector(syncRevealRoutingStatus),
                                                   name: SelectiveRevealRouting.statusDidChange, object: nil)
        }
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func present() {
        syncState()
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        syncState()
    }

    func windowWillClose(_ notification: Notification) {
        AppSettings.shared.hasCompletedOnboarding = true
        DispatchQueue.main.async {
            if Self.activeInstance === self {
                Self.activeInstance = nil
            }
        }
    }

    private func setupUI() {
        guard let contentView = window?.contentView else { return }

        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 16
        root.edgeInsets = NSEdgeInsets(top: 22, left: 24, bottom: 20, right: 24)
        root.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: contentView.topAnchor),
            root.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            root.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: contentView.trailingAnchor)
        ])

        // Header
        let iconView = NSImageView(image: NSApp.applicationIconImage)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 52).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 52).isActive = true

        let titleLabel = NSTextField(labelWithString: L("欢迎使用 Finder X", "Welcome to Finder X"))
        titleLabel.font = .systemFont(ofSize: 20, weight: .bold)
        titleLabel.textColor = .labelColor

        let subtitleLabel = NSTextField(wrappingLabelWithString: L(
            "完成以下推荐配置后，你可以像使用原生访达一样流畅管理文件，随时可在「设置 (⌘,)」中调整。",
            "Complete these recommended steps for the best experience. You can change them anytime in Settings (⌘,)."
        ))
        subtitleLabel.font = .systemFont(ofSize: 12)
        subtitleLabel.textColor = .secondaryLabelColor

        let titleStack = NSStackView(views: [titleLabel, subtitleLabel])
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 4

        let header = NSStackView(views: [iconView, titleStack])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 14
        root.addArrangedSubview(header)
        header.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -48).isActive = true

        // Card 1: Full Disk Access
        fdaIcon.translatesAutoresizingMaskIntoConstraints = false
        fdaIcon.widthAnchor.constraint(equalToConstant: 18).isActive = true
        fdaIcon.heightAnchor.constraint(equalToConstant: 18).isActive = true
        fdaLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .semibold)

        let fdaBadge = NSStackView(views: [fdaIcon, fdaLabel])
        fdaBadge.orientation = .horizontal
        fdaBadge.alignment = .centerY
        fdaBadge.spacing = 6

        let openFdaBtn = NSButton(title: L("前往授权…", "Grant Access…"), target: self, action: #selector(openFDASettings))
        openFdaBtn.bezelStyle = .rounded

        let fdaTop = NSStackView(views: [fdaBadge, NSView(), openFdaBtn])
        fdaTop.orientation = .horizontal
        fdaTop.alignment = .centerY

        let fdaDesc = NSTextField(wrappingLabelWithString: L(
            "授予「完全磁盘访问权限」后，可正常读取桌面、文稿、下载目录、外接磁盘以及访达收藏夹与标签。",
            "Allows reading Desktop, Documents, Downloads, external drives, and Finder favorites & tags."
        ))
        fdaDesc.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        fdaDesc.textColor = .secondaryLabelColor

        let fdaContent = NSStackView(views: [fdaTop, fdaDesc])
        fdaContent.orientation = .vertical
        fdaContent.alignment = .leading
        fdaContent.spacing = 6
        fdaTop.widthAnchor.constraint(equalTo: fdaContent.widthAnchor).isActive = true
        fdaDesc.widthAnchor.constraint(equalTo: fdaContent.widthAnchor).isActive = true

        let fdaCard = makeCard(rows: [fdaContent])
        root.addArrangedSubview(fdaCard)
        fdaCard.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -48).isActive = true

        // Card 2: Default File Viewer
        defaultViewerSwitch.target = self
        defaultViewerSwitch.action = #selector(defaultViewerToggled)

        defaultViewerStatusLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        defaultViewerStatusLabel.textColor = .secondaryLabelColor

        let takeoverCard = makeCard(rows: [
            makeSwitchRow(
                title: L("自动兼容「在访达中显示」", "Compatible Show in Finder Routing"),
                subtitle: L("非沙盒应用单独配置，沙盒与未知应用保留原生。部分应用需重启。", "Configure compatible apps individually; sandboxed and unknown apps stay native. Some apps need a restart."),
                toggle: defaultViewerSwitch
            ),
            defaultViewerStatusLabel
        ])
        root.addArrangedSubview(takeoverCard)
        takeoverCard.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -48).isActive = true

        // Card 3: Single-pane reveal
        singlePaneSwitch.target = self
        singlePaneSwitch.action = #selector(singlePaneToggled)

        let singlePaneCard = makeCard(rows: [
            makeSwitchRow(
                title: L("外部路径使用独立单分区窗口", "Open External Paths in Single-Pane Window"),
                subtitle: L("从其他 App 定位文件时弹出轻量单分区窗口并高亮目标，不覆盖主窗口布局", "Reveals external files in a dedicated single-pane window without touching main panes"),
                toggle: singlePaneSwitch
            )
        ])
        root.addArrangedSubview(singlePaneCard)
        singlePaneCard.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -48).isActive = true

        // Footer buttons
        let skipBtn = NSButton(title: L("稍后设置", "Set Up Later"), target: self, action: #selector(finishOnboarding))
        skipBtn.bezelStyle = .rounded

        let startBtn = NSButton(title: L("开始使用 Finder X", "Get Started"), target: self, action: #selector(finishOnboarding))
        startBtn.bezelStyle = .rounded
        startBtn.keyEquivalent = "\r"

        let footer = NSStackView(views: [NSView(), skipBtn, startBtn])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 10
        root.addArrangedSubview(footer)
        footer.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -48).isActive = true
    }

    private func makeCard(rows: [NSView]) -> NSView {
        SettingsUI.makeCard(rows: rows, inset: 12, verticalPadding: 10)
    }

    private func makeSwitchRow(title: String, subtitle: String, toggle: NSSwitch) -> NSView {
        SettingsUI.makeRow(title: title, subtitle: subtitle, control: toggle, titleWeight: .medium, wrappingSubtitle: true)
    }

    private func syncState() {
        renderFDA(granted: PermissionManager.isGranted(.fullDiskAccess))
        singlePaneSwitch.state = AppSettings.shared.openExternalPathsInSinglePane ? .on : .off
        syncRevealRoutingStatus()
    }

    private func renderFDA(granted: Bool) {
        fdaIcon.image = NSImage(
            systemSymbolName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill",
            accessibilityDescription: nil
        )
        fdaIcon.contentTintColor = granted ? .systemGreen : .systemOrange
        fdaLabel.stringValue = granted
            ? L("完全磁盘访问权限（已授权）", "Full Disk Access (Granted)")
            : L("完全磁盘访问权限（未授权）", "Full Disk Access (Not Granted)")

    }

    #if DEBUG
    static func layoutAuditFixture(granted: Bool, routingRecovery: Bool) -> OnboardingWindowController {
        let controller = OnboardingWindowController(auditFixture: true)
        controller.window?.delegate = nil
        controller.renderFDA(granted: granted)
        controller.singlePaneSwitch.state = .on
        controller.defaultViewerSwitch.state = routingRecovery ? .off : .on
        controller.defaultViewerStatusLabel.stringValue = routingRecovery
            ? L("部分应用配置需要恢复，未触及其他应用的原有偏好。", "Some app configurations need recovery. Existing preferences in other apps are untouched.")
            : L("已启用兼容定位；未知应用保留原生。", "Compatible routing enabled; unknown apps remain native.")
        controller.defaultViewerStatusLabel.textColor = routingRecovery ? .systemOrange : .secondaryLabelColor
        return controller
    }
    #endif

    @objc private func syncRevealRoutingStatus() {
        let viewerStatus = DefaultFileViewer.shared.status
        defaultViewerSwitch.state = viewerStatus.isRevealEnabled ? .on : .off
        defaultViewerStatusLabel.stringValue = viewerStatus.description
        defaultViewerStatusLabel.textColor = viewerStatus.needsRevealRecovery ? .systemOrange : .secondaryLabelColor
    }

    @objc private func openFDASettings() {
        PermissionManager.openSettings(for: .fullDiskAccess)
    }

    @objc private func defaultViewerToggled() {
        guard !updatingDefaultViewer else { return }
        let enabled = defaultViewerSwitch.state == .on
        if enabled {
            let confirmation = NSAlert()
            confirmation.messageText = L("开启自动兼容定位？", "Enable compatible reveal routing?")
            confirmation.informativeText = L("只配置已识别的非沙盒应用且不覆盖其已有偏好；部分应用下次启动生效，关闭时撤销。", "Only identified non-sandboxed apps without an existing preference are configured. Some apps need a restart; turning off restores our changes.")
            confirmation.addButton(withTitle: L("保留原生访达", "Keep Native Finder"))
            confirmation.addButton(withTitle: L("开启兼容定位", "Enable Routing"))
            guard confirmation.runModal() == .alertSecondButtonReturn else { syncState(); return }
        }
        updatingDefaultViewer = true
        defaultViewerSwitch.isEnabled = false
        Task {
            defer {
                updatingDefaultViewer = false
                defaultViewerSwitch.isEnabled = true
                syncState()
            }
            do {
                try await DefaultFileViewer.shared.setRevealEnabled(enabled)
            } catch {
                guard let window, window.isVisible else { return }
                AlertPresenter.showError(
                    title: L("默认文件管理器设置未完成", "Couldn’t finish changing the default file manager"),
                    error: error,
                    in: window
                )
            }
        }
    }

    @objc private func singlePaneToggled() {
        AppSettings.shared.openExternalPathsInSinglePane = (singlePaneSwitch.state == .on)
    }

    @objc private func finishOnboarding() {
        AppSettings.shared.hasCompletedOnboarding = true
        close()
    }
}

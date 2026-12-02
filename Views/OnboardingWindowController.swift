import AppKit
import Foundation

private final class OnboardingCardView: NSView {
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        super.updateLayer()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.72).cgColor
            layer?.borderColor = NSColor.separatorColor.cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

/// First-launch onboarding window guiding users through Full Disk Access,
/// default file viewer setup, and single-pane external reveal.
@MainActor
final class OnboardingWindowController: NSWindowController, NSWindowDelegate {
    static let shared = OnboardingWindowController()

    private let fdaIcon = NSImageView()
    private let fdaLabel = NSTextField(labelWithString: "")
    private let defaultViewerSwitch = NSSwitch()
    private let autoSwitchFinderSwitch = NSSwitch()
    private let singlePaneSwitch = NSSwitch()
    private var updatingDefaultViewer = false

    private init() {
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
        syncState()
    }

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
        fdaLabel.font = .systemFont(ofSize: 13, weight: .semibold)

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
        fdaDesc.font = .systemFont(ofSize: 11.5)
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

        // Card 2: Default File Viewer & Auto-Switch
        defaultViewerSwitch.target = self
        defaultViewerSwitch.action = #selector(defaultViewerToggled)

        autoSwitchFinderSwitch.target = self
        autoSwitchFinderSwitch.action = #selector(autoSwitchToggled)

        let takeoverNote = NSTextField(wrappingLabelWithString: L(
            "提示：开启后部分已运行的 App 需重启才生效；接管原生访达窗口时系统会弹一次「自动化」授权，点允许即可。",
            "Tip: Already-running apps may need a restart; macOS will ask once for Automation permission to hand off Finder windows."
        ))
        takeoverNote.font = .systemFont(ofSize: 11)
        takeoverNote.textColor = .tertiaryLabelColor

        let takeoverCard = makeCard(rows: [
            makeSwitchRow(
                title: L("设为系统默认文件浏览器 (NSFileViewer)", "Set as Default File Viewer (NSFileViewer)"),
                subtitle: L("终端 open . 或其他 App「在访达中显示」时直接拉起 Finder X", "Opens Finder X for open . and Show in Finder"),
                toggle: defaultViewerSwitch
            ),
            makeSwitchRow(
                title: L("激活访达时自动切回 Finder X", "Auto-Switch from Native Finder"),
                subtitle: L("自动接管原生访达定位到的目录与选中文件（废纸篓除外）", "Hands off revealed Finder windows automatically (except Trash)"),
                toggle: autoSwitchFinderSwitch
            ),
            takeoverNote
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
        let box = OnboardingCardView()
        box.wantsLayer = true
        box.layer?.cornerRadius = 10
        box.layer?.borderWidth = 1
        box.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false

        for (idx, row) in rows.enumerated() {
            if idx > 0 {
                let sep = NSBox()
                sep.boxType = .separator
                sep.translatesAutoresizingMaskIntoConstraints = false
                stack.addArrangedSubview(sep)
                sep.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -24).isActive = true
                sep.leadingAnchor.constraint(equalTo: stack.leadingAnchor, constant: 12).isActive = true
            }
            let wrapper = NSView()
            wrapper.translatesAutoresizingMaskIntoConstraints = false
            row.translatesAutoresizingMaskIntoConstraints = false
            wrapper.addSubview(row)
            NSLayoutConstraint.activate([
                row.topAnchor.constraint(equalTo: wrapper.topAnchor, constant: 10),
                row.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor, constant: -10),
                row.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: 12),
                row.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor, constant: -12)
            ])
            stack.addArrangedSubview(wrapper)
            wrapper.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        box.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: box.topAnchor),
            stack.bottomAnchor.constraint(equalTo: box.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: box.trailingAnchor)
        ])
        return box
    }

    private func makeSwitchRow(title: String, subtitle: String, toggle: NSSwitch) -> NSView {
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        titleLabel.textColor = .labelColor

        let subLabel = NSTextField(wrappingLabelWithString: subtitle)
        subLabel.font = .systemFont(ofSize: 11)
        subLabel.textColor = .secondaryLabelColor

        let left = NSStackView(views: [titleLabel, subLabel])
        left.orientation = .vertical
        left.alignment = .leading
        left.spacing = 2

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let row = NSStackView(views: [left, spacer, toggle])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        return row
    }

    private func syncState() {
        let granted = AppSettings.shared.hasFullDiskAccess()
        fdaIcon.image = NSImage(
            systemSymbolName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill",
            accessibilityDescription: nil
        )
        fdaIcon.contentTintColor = granted ? .systemGreen : .systemOrange
        fdaLabel.stringValue = granted
            ? L("完全磁盘访问权限（已授权）", "Full Disk Access (Granted)")
            : L("完全磁盘访问权限（未授权）", "Full Disk Access (Not Granted)")

        defaultViewerSwitch.state = DefaultFileViewer.isEnabled ? .on : .off
        autoSwitchFinderSwitch.state = AppSettings.shared.autoSwitchFromFinder ? .on : .off
        singlePaneSwitch.state = AppSettings.shared.openExternalPathsInSinglePane ? .on : .off
    }

    @objc private func openFDASettings() {
        AppSettings.shared.openFullDiskAccessSettings()
    }

    @objc private func defaultViewerToggled() {
        guard !updatingDefaultViewer else { return }
        updatingDefaultViewer = true
        defaultViewerSwitch.isEnabled = false
        let enabled = defaultViewerSwitch.state == .on
        Task {
            defer {
                updatingDefaultViewer = false
                defaultViewerSwitch.isEnabled = true
                syncState()
            }
            try? await DefaultFileViewer.setEnabled(enabled)
        }
    }

    @objc private func autoSwitchToggled() {
        AppSettings.shared.autoSwitchFromFinder = (autoSwitchFinderSwitch.state == .on)
    }

    @objc private func singlePaneToggled() {
        AppSettings.shared.openExternalPathsInSinglePane = (singlePaneSwitch.state == .on)
    }

    @objc private func finishOnboarding() {
        AppSettings.shared.hasCompletedOnboarding = true
        close()
    }
}

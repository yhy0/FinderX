import AppKit

// MARK: - Strict Anti-Nagging Prompt Policy

/// Governs when the post-cleanup appreciation sheet is eligible to appear.
/// Never triggers on first launch or first cleanup, enforces a 30-day + 3-cleanups
/// cooldown after "Maybe Later", and permanently opts out once dismissed or supported.
enum CleanupSupportPromptPolicy {
    private static let defaults = UserDefaults.standard
    private static let keyPermanentlyDismissed = "FinderX.SupportPrompt.PermanentlyDismissed.v1"
    private static let keyLastPromptTimestamp = "FinderX.SupportPrompt.LastPromptTimestamp.v1"
    private static let keyLastPromptCleanupCount = "FinderX.SupportPrompt.LastPromptCleanupCount.v1"

    /// Minimum completed cleanups before the prompt can ever appear.
    static let minimumCleanups = 3
    /// Minimum cumulative freed space (500 MiB) before showing the milestone prompt.
    static let minimumCumulativeBytes: Int64 = 500 * 1024 * 1024
    /// Minimum elapsed seconds between prompts when the user chose "Maybe Later" (30 days).
    static let cooldownSeconds: TimeInterval = 30 * 24 * 3600
    /// Minimum additional cleanups since the last prompt before showing again.
    static let minimumAdditionalCleanups = 3

    static func shouldPresent(
        totalCleanupCount: Int,
        totalFreedBytes: Int64,
        latestFreedBytes: Int64,
        allSucceeded: Bool,
        now: Date = Date()
    ) -> Bool {
        guard allSucceeded, latestFreedBytes > 0 else { return false }
        guard !defaults.bool(forKey: keyPermanentlyDismissed) else { return false }
        guard totalCleanupCount >= minimumCleanups else { return false }
        guard totalFreedBytes >= minimumCumulativeBytes else { return false }

        let lastTs = defaults.double(forKey: keyLastPromptTimestamp)
        if lastTs > 0 {
            let elapsed = now.timeIntervalSince1970 - lastTs
            guard elapsed >= cooldownSeconds else { return false }
            let lastCount = defaults.integer(forKey: keyLastPromptCleanupCount)
            guard totalCleanupCount - lastCount >= minimumAdditionalCleanups else { return false }
        }
        return true
    }

    static func recordDeferred(currentCleanupCount: Int, now: Date = Date()) {
        defaults.set(now.timeIntervalSince1970, forKey: keyLastPromptTimestamp)
        defaults.set(currentCleanupCount, forKey: keyLastPromptCleanupCount)
    }

    static func recordPermanentOptOut() {
        defaults.set(true, forKey: keyPermanentlyDismissed)
    }
}

// MARK: - Post-Cleanup Milestone Appreciation Sheet

/// Restrained native macOS sheet presented after qualifying cleanup milestones.
/// Shows cumulative freed space and lets the user reveal the personal WeChat sponsor QR
/// inline or jump to Settings -> About, with zero pressure and instant opt-out.
@MainActor
final class CleanupSupportSheetController {
    private static var activeController: CleanupSupportSheetController?

    private weak var hostWindow: NSWindow?
    let sheetPanel: NSPanel
    private let totalCleanupCount: Int
    private let heroStack = NSStackView()
    private let qrRevealStack = NSStackView()
    private let dontAskButton = NSButton()
    private let laterButton = NSButton()
    private let supportButton = NSButton()
    private var showingQR = false

    static func presentIfEligible(
        in window: NSWindow?,
        latestFreedBytes: Int64,
        allSucceeded: Bool
    ) {
        guard let window, activeController == nil else { return }
        let records = JunkCleanupHistoryStore.shared.loadRecords()
        let totalCount = records.count
        let totalBytes = records.reduce(Int64(0)) { $0 + $1.freedBytes }
        guard CleanupSupportPromptPolicy.shouldPresent(
            totalCleanupCount: totalCount,
            totalFreedBytes: totalBytes,
            latestFreedBytes: latestFreedBytes,
            allSucceeded: allSucceeded
        ) else { return }

        let controller = CleanupSupportSheetController(
            hostWindow: window,
            totalFreedBytes: totalBytes,
            totalCleanupCount: totalCount
        )
        activeController = controller
        controller.present()
    }

    init(hostWindow: NSWindow, totalFreedBytes: Int64, totalCleanupCount: Int) {
        self.hostWindow = hostWindow
        self.totalCleanupCount = totalCleanupCount

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 396, height: 268),
            styleMask: [.titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        self.sheetPanel = panel

        buildUI(totalFreedBytes: totalFreedBytes)
    }

    private func buildUI(totalFreedBytes: Int64) {
        let glass = GlassSurfaceView(role: .floatingPanel, cornerRadius: 16, enablesRimGlint: true, allowsNonKeyGlint: true)
        sheetPanel.contentView = glass

        let content = glass.contentContainer

        // --- Milestone Hero View ---
        let leadLabel = NSTextField(labelWithString: L("Finder X 已累计为你释放", "Finder X has helped you free"))
        leadLabel.font = .systemFont(ofSize: 13, weight: .medium)
        leadLabel.textColor = .secondaryLabelColor
        leadLabel.alignment = .center

        let heroNumber = NSTextField(labelWithString: FileItem.formattedSize(totalFreedBytes))
        heroNumber.font = .monospacedDigitSystemFont(ofSize: 34, weight: .bold)
        heroNumber.textColor = .controlAccentColor
        heroNumber.alignment = .center

        let warmLine = NSTextField(wrappingLabelWithString: L(
            "很高兴能让你的 Mac 轻松一点。\n喜欢 Finder X？欢迎支持它的下一次进化。",
            "Glad to keep your Mac feeling light.\nEnjoying Finder X? Support its next evolution."
        ))
        warmLine.font = .systemFont(ofSize: 13)
        warmLine.textColor = .labelColor
        warmLine.alignment = .center
        warmLine.maximumNumberOfLines = 3

        let noteLine = NSTextField(labelWithString: L("开源免费 · 赞赏完全自愿，不影响任何功能", "Free & open-source · Support is completely voluntary"))
        noteLine.font = .systemFont(ofSize: 11)
        noteLine.textColor = LiquidGlassTokens.readableSecondaryText
        noteLine.alignment = .center

        heroStack.orientation = .vertical
        heroStack.alignment = .centerX
        heroStack.spacing = 8
        heroStack.addArrangedSubview(leadLabel)
        heroStack.addArrangedSubview(heroNumber)
        heroStack.addArrangedSubview(warmLine)
        heroStack.addArrangedSubview(noteLine)
        // NSStackView asserts if custom spacing refers to a view that is not
        // already arranged. This sheet is first constructed at a cleanup milestone.
        heroStack.setCustomSpacing(14, after: heroNumber)

        // --- Inline Unified Support Reveal View (Ko-fi + WeChat + Alipay) ---
        let revealTitle = NSTextField(labelWithString: "Good software. Good coffee.")
        revealTitle.font = .systemFont(ofSize: 16, weight: .bold)
        revealTitle.textColor = .labelColor
        revealTitle.alignment = .center

        let kofiButton = SupportGlassActionButton(title: "Buy me a coffee", detail: "Ko-fi")
        kofiButton.toolTip = "https://ko-fi.com/yhy00"
        kofiButton.onClick = { SupportSponsorResources.openKoFi() }

        let wechatTile = SupportSponsorResources.makeQRTile(
            image: SupportSponsorResources.loadWeChatQRImage(),
            title: L("微信赞赏", "WeChat"),
            accentColor: .systemGreen,
            width: 152,
            imageHeight: 154
        )
        let alipayTile = SupportSponsorResources.makeQRTile(
            image: SupportSponsorResources.loadAlipayQRImage(),
            title: L("支付宝赞赏", "Alipay"),
            accentColor: .systemBlue,
            width: 152,
            imageHeight: 154
        )
        let qrPairRow = NSStackView(views: [wechatTile, alipayTile])
        qrPairRow.orientation = .horizontal
        qrPairRow.alignment = .top
        qrPairRow.spacing = 12

        let qrHint = NSTextField(labelWithString: "Free & Open Source · No Ads · No Subscriptions")
        qrHint.font = .systemFont(ofSize: 11)
        qrHint.textColor = LiquidGlassTokens.readableSecondaryText
        qrHint.alignment = .center

        qrRevealStack.orientation = .vertical
        qrRevealStack.alignment = .centerX
        qrRevealStack.spacing = 10
        qrRevealStack.addArrangedSubview(revealTitle)
        qrRevealStack.addArrangedSubview(kofiButton)
        qrRevealStack.addArrangedSubview(qrPairRow)
        qrRevealStack.addArrangedSubview(qrHint)
        kofiButton.widthAnchor.constraint(equalTo: qrRevealStack.widthAnchor).isActive = true
        qrRevealStack.isHidden = true

        // --- Bottom Action Bar ---
        dontAskButton.title = L("不再提示", "Don't Ask Again")
        dontAskButton.bezelStyle = .inline
        dontAskButton.isBordered = false
        dontAskButton.font = .systemFont(ofSize: 11.5)
        dontAskButton.contentTintColor = LiquidGlassTokens.readableSecondaryText
        dontAskButton.target = self
        dontAskButton.action = #selector(dontAskClicked)

        laterButton.title = L("下次再说", "Maybe Later")
        laterButton.bezelStyle = .rounded
        laterButton.keyEquivalent = "\u{1b}"
        laterButton.target = self
        laterButton.action = #selector(laterClicked)

        supportButton.title = L("支持开发", "Support Finder X")
        supportButton.bezelStyle = .rounded
        supportButton.keyEquivalent = "\r"
        supportButton.contentTintColor = .controlAccentColor
        supportButton.target = self
        supportButton.action = #selector(supportClicked)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let actionRow = NSStackView(views: [dontAskButton, spacer, laterButton, supportButton])
        actionRow.orientation = .horizontal
        actionRow.alignment = .centerY
        actionRow.spacing = 8

        let sep = SoftSeparatorView(axis: .horizontal)

        let rootStack = NSStackView(views: [heroStack, qrRevealStack, sep, actionRow])
        rootStack.orientation = .vertical
        rootStack.alignment = .centerX
        rootStack.spacing = 14
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(rootStack)

        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: content.topAnchor, constant: 24),
            rootStack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -18),
            rootStack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 22),
            rootStack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -22),
            heroStack.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            qrRevealStack.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            sep.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            actionRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor)
        ])
    }

    private func present() {
        guard let hostWindow else {
            Self.activeController = nil
            return
        }
        sheetPanel.contentView?.layoutSubtreeIfNeeded()
        hostWindow.beginSheet(sheetPanel) { [weak self] _ in
            guard let self else { return }
            if Self.activeController === self {
                Self.activeController = nil
            }
        }
    }

    private func closeSheet() {
        if let hostWindow {
            hostWindow.endSheet(sheetPanel)
        } else {
            sheetPanel.orderOut(nil)
        }
        Self.activeController = nil
    }

    @objc private func dontAskClicked() {
        CleanupSupportPromptPolicy.recordPermanentOptOut()
        closeSheet()
    }

    @objc private func laterClicked() {
        if showingQR {
            // User already viewed QR and clicked "打开关于页"
            closeSheet()
            SettingsWindowController.shared.showAbout()
            return
        }
        CleanupSupportPromptPolicy.recordDeferred(currentCleanupCount: totalCleanupCount)
        closeSheet()
    }

    @objc private func supportClicked() {
        if showingQR {
            closeSheet()
            return
        }
        // Mark permanently opted-out so supporters aren't prompted again.
        CleanupSupportPromptPolicy.recordPermanentOptOut()
        revealSupportOptions(animate: !FinderMotion.shouldReduceMotion)
    }

    #if DEBUG
    func layoutAuditReveal() { revealSupportOptions(animate: false) }
    #endif

    private func revealSupportOptions(animate: Bool) {
        showingQR = true
        heroStack.isHidden = true
        qrRevealStack.isHidden = false
        dontAskButton.isHidden = true
        laterButton.title = L("打开关于页", "Open About")
        supportButton.title = L("完成", "Done")

        // Smoothly resize sheet to fit Ko-fi button + WeChat & Alipay QR tiles cleanly.
        var frame = sheetPanel.frame
        let targetHeight: CGFloat = 408
        let delta = targetHeight - frame.height
        frame.origin.y -= delta
        frame.size.height = targetHeight
        sheetPanel.setFrame(frame, display: sheetPanel.isVisible, animate: animate)
    }
}

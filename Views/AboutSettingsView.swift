import AppKit

/// Shared resource loader & native Liquid Glass UI primitives for supporting Finder X
/// across About Settings and the post-cleanup milestone sheet.
@MainActor
enum SupportSponsorResources {
    static let koFiURL = URL(string: "https://ko-fi.com/yhy00")!

    static func loadWeChatQRImage() -> NSImage? { loadImage(named: "wechat_sponsor") }
    static func loadAlipayQRImage() -> NSImage? { loadImage(named: "alipay_sponsor") }

    private static func loadImage(named name: String) -> NSImage? {
        #if SWIFT_PACKAGE
        if let url = Bundle.module.url(forResource: name, withExtension: "jpg", subdirectory: "Support"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        #endif
        if let url = Bundle.main.url(forResource: name, withExtension: "jpg", subdirectory: "Support"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        if let url = Bundle.main.resourceURL?.appendingPathComponent("Support/\(name).jpg"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        return nil
    }

    static func openKoFi() {
        NSWorkspace.shared.open(koFiURL)
    }

    /// Warm, understated coffee emblem inside a soft circular glass badge.
    static func makeCoffeeBadge(size: CGFloat = 46) -> NSView {
        let badge = AppearanceAwareView()
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.wantsLayer = true
        badge.layer?.cornerRadius = size * 0.5
        badge.layer?.cornerCurve = .continuous
        let updateStyle: () -> Void = { [weak badge] in
            badge?.effectiveAppearance.performAsCurrentDrawingAppearance {
                badge?.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.13).cgColor
                badge?.layer?.borderWidth = 0.75
                badge?.layer?.borderColor = NSColor.systemOrange.withAlphaComponent(0.32).cgColor
            }
        }
        badge.onAppearanceChanged = updateStyle
        updateStyle()

        let cfg = NSImage.SymbolConfiguration(pointSize: size * 0.44, weight: .medium)
        let icon = NSImageView(image: NSImage(systemSymbolName: "cup.and.saucer.fill", accessibilityDescription: nil)?.withSymbolConfiguration(cfg) ?? NSImage())
        icon.contentTintColor = NSColor(calibratedRed: 0.90, green: 0.64, blue: 0.36, alpha: 1.0)
        icon.translatesAutoresizingMaskIntoConstraints = false
        badge.addSubview(icon)

        NSLayoutConstraint.activate([
            badge.widthAnchor.constraint(equalToConstant: size),
            badge.heightAnchor.constraint(equalToConstant: size),
            icon.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: badge.centerYAnchor)
        ])
        return badge
    }

    /// Builds a clean, uncropped glass QR code tile preserving each code's original aspect ratio.
    nonisolated static let qrTileGeometry = LiquidGlassTokens.ContainerGeometry(
        outerRadius: LiquidGlassTokens.Radius.sectionCard,
        inset: LiquidGlassTokens.Spacing.control
    )

    static func makeQRTile(
        image: NSImage?,
        title: String,
        accentColor: NSColor,
        width: CGFloat = 148,
        imageHeight: CGFloat = 152
    ) -> NSView {
        let tile = AppearanceAwareView()
        tile.translatesAutoresizingMaskIntoConstraints = false
        tile.wantsLayer = true
        tile.layer?.cornerRadius = qrTileGeometry.outerRadius
        tile.layer?.cornerCurve = .continuous
        let updateStyle: () -> Void = { [weak tile] in
            tile?.effectiveAppearance.performAsCurrentDrawingAppearance {
                tile?.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.055).cgColor
                tile?.layer?.borderWidth = 0.75
                tile?.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
            }
        }
        tile.onAppearanceChanged = updateStyle
        updateStyle()

        let imageView = NSImageView()
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.imageScaling = .scaleProportionallyDown
        imageView.imageAlignment = .alignCenter
        imageView.image = image
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = qrTileGeometry.innerRadius
        imageView.layer?.cornerCurve = .continuous
        imageView.layer?.masksToBounds = true

        let dot = NSView()
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3.5
        dot.layer?.backgroundColor = accentColor.cgColor
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 7),
            dot.heightAnchor.constraint(equalToConstant: 7)
        ])

        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 11.5, weight: .semibold)
        label.textColor = .labelColor

        let captionRow = NSStackView(views: [dot, label])
        captionRow.orientation = .horizontal
        captionRow.alignment = .centerY
        captionRow.spacing = 5

        let stack = NSStackView(views: [imageView, captionRow])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 7
        stack.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(stack)

        NSLayoutConstraint.activate([
            tile.widthAnchor.constraint(equalToConstant: width),
            imageView.widthAnchor.constraint(equalToConstant: width - 16),
            imageView.heightAnchor.constraint(equalToConstant: imageHeight),
            stack.topAnchor.constraint(equalTo: tile.topAnchor, constant: qrTileGeometry.inset),
            stack.bottomAnchor.constraint(equalTo: tile.bottomAnchor, constant: -qrTileGeometry.inset),
            stack.leadingAnchor.constraint(equalTo: tile.leadingAnchor, constant: qrTileGeometry.inset),
            stack.trailingAnchor.constraint(equalTo: tile.trailingAnchor, constant: -qrTileGeometry.inset)
        ])
        return tile
    }
}

/// Restrained Liquid Glass pill CTA button for Ko-fi support (avoids garish third-party buttons).
@MainActor
final class SupportGlassActionButton: NSView {
    var onClick: (() -> Void)?
    private var isHovered = false
    private var hoverArea: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    init(title: String, detail: String) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 11
        layer?.cornerCurve = .continuous
        updateSurface()

        let coffeeCfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        let coffeeIcon = NSImageView(image: NSImage(systemSymbolName: "cup.and.saucer", accessibilityDescription: nil)?.withSymbolConfiguration(coffeeCfg) ?? NSImage())
        coffeeIcon.contentTintColor = NSColor(calibratedRed: 0.90, green: 0.64, blue: 0.36, alpha: 1.0)

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        titleLabel.textColor = .labelColor

        let detailLabel = NSTextField(labelWithString: detail)
        detailLabel.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .medium)
        detailLabel.textColor = .secondaryLabelColor

        let arrowCfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        let arrowIcon = NSImageView(image: NSImage(systemSymbolName: "arrow.up.right", accessibilityDescription: nil)?.withSymbolConfiguration(arrowCfg) ?? NSImage())
        arrowIcon.contentTintColor = .secondaryLabelColor

        let row = NSStackView(views: [coffeeIcon, titleLabel, detailLabel, arrowIcon])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 7
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 42),
            row.centerXAnchor.constraint(equalTo: centerXAnchor),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
            row.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateSurface()
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateSurface()
        FinderMotion.animateHoverLift(self, hovering: true)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateSurface()
        FinderMotion.animateHoverLift(self, hovering: false)
    }

    override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if bounds.contains(pt) {
            FinderMotion.animateTapPop(self, scale: 0.98)
            FinderHaptics.tap()
            onClick?()
        }
    }

    private func updateSurface() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let bgAlpha: CGFloat = self.isHovered ? 0.13 : 0.08
            let borderAlpha: CGFloat = self.isHovered ? 0.45 : 0.25
            self.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(bgAlpha).cgColor
            self.layer?.borderWidth = 0.85
            self.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(borderAlpha).cgColor
        }
    }
}

@MainActor
final class AboutSettingsView: NSStackView {
    private let updater = AppUpdater.shared
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let dateLabel = NSTextField(labelWithString: "")
    private let notes = NSTextView()
    private let notesScroll = GlassScrollView()
    private var notesHeight: NSLayoutConstraint?
    private let checkButton = NSButton()
    private let updateButton = NSButton()
    private let pageButton = NSButton()
    private let spinner = NSProgressIndicator()
    private let cleanupMilestoneBadge = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 14

        setupHeroHeader()
        setupSupportCard()
        addSeparator()
        setupUpdateSection()

        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: AppUpdater.didChange, object: updater)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: - Hero Header

    private func setupHeroHeader() {
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 54),
            icon.heightAnchor.constraint(equalToConstant: 54)
        ])

        let name = NSTextField(labelWithString: "Finder X")
        name.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.title, weight: .bold)
        name.textColor = .labelColor

        let version = NSTextField(labelWithString: L(
            "版本 \(updater.currentVersion) · GPL-3.0 开源 · 本地运行 · 无广告",
            "Version \(updater.currentVersion) · GPL-3.0 Open Source · Local-First · Ad-Free"
        ))
        version.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        version.textColor = .secondaryLabelColor

        let repoBtn = makeLinkButton(title: L("GitHub 仓库", "GitHub Repo"), symbol: "chevron.left.forwardslash.chevron.right", action: #selector(openRepository))
        let issueBtn = makeLinkButton(title: L("反馈建议", "Feedback"), symbol: "bubble.left.and.exclamationmark.bubble.right", action: #selector(openIssues))
        let linkRow = NSStackView(views: [repoBtn, issueBtn])
        linkRow.orientation = .horizontal
        linkRow.alignment = .centerY
        linkRow.spacing = 10

        let titleCol = NSStackView(views: [name, version, linkRow])
        titleCol.orientation = .vertical
        titleCol.alignment = .leading
        titleCol.spacing = 4

        let header = NSStackView(views: [icon, titleCol])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 14
        addArrangedSubview(header)
        header.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
    }

    // MARK: - Unified Liquid Glass Support Card ("Good software. Good coffee.")

    private func setupSupportCard() {
        let glassCard = GlassSurfaceView(
            role: .popoverCard,
            cornerRadius: 16,
            enablesRimGlint: true,
            allowsNonKeyGlint: true
        )
        glassCard.translatesAutoresizingMaskIntoConstraints = false

        let eyebrow = NSTextField(labelWithString: "Support Finder X")
        eyebrow.font = .systemFont(ofSize: 11.5, weight: .medium)
        eyebrow.textColor = .secondaryLabelColor
        eyebrow.alignment = .center

        let coffeeBadge = SupportSponsorResources.makeCoffeeBadge(size: 48)

        let headline = NSTextField(labelWithString: "Good software. Good coffee.")
        headline.font = .systemFont(ofSize: 21, weight: .bold)
        headline.textColor = .labelColor
        headline.alignment = .center

        let subEn = NSTextField(labelWithString: "Built with care. Free for everyone.")
        subEn.font = .systemFont(ofSize: 12.5, weight: .regular)
        subEn.textColor = .secondaryLabelColor
        subEn.alignment = .center

        let subZh = NSTextField(labelWithString: "让每一台 Mac，都更好用一点。")
        subZh.font = .systemFont(ofSize: 12.5, weight: .regular)
        subZh.textColor = .secondaryLabelColor
        subZh.alignment = .center

        cleanupMilestoneBadge.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        cleanupMilestoneBadge.textColor = .controlAccentColor
        cleanupMilestoneBadge.alignment = .center
        updateCleanupMilestoneBadge()

        // Full-width Liquid Glass Ko-fi CTA pill
        let kofiButton = SupportGlassActionButton(
            title: "Buy me a coffee",
            detail: "Ko-fi"
        )
        kofiButton.toolTip = "https://ko-fi.com/yhy00"
        kofiButton.onClick = { SupportSponsorResources.openKoFi() }

        // Quiet domestic QR section
        let domesticHint = NSTextField(labelWithString: L("或使用微信 / 支付宝扫码赞赏", "Or scan with WeChat / Alipay"))
        domesticHint.font = .systemFont(ofSize: 11, weight: .medium)
        domesticHint.textColor = LiquidGlassTokens.readableSecondaryText
        domesticHint.alignment = .center

        let wechatTile = SupportSponsorResources.makeQRTile(
            image: SupportSponsorResources.loadWeChatQRImage(),
            title: L("微信赞赏", "WeChat"),
            accentColor: .systemGreen,
            width: 148,
            imageHeight: 152
        )
        let alipayTile = SupportSponsorResources.makeQRTile(
            image: SupportSponsorResources.loadAlipayQRImage(),
            title: L("支付宝赞赏", "Alipay"),
            accentColor: .systemBlue,
            width: 148,
            imageHeight: 152
        )
        let qrRow = NSStackView(views: [wechatTile, alipayTile])
        qrRow.orientation = .horizontal
        qrRow.alignment = .top
        qrRow.spacing = 14

        let traitsLine = NSTextField(labelWithString: "Free & Open Source · No Ads · No Subscriptions")
        traitsLine.font = .systemFont(ofSize: 11.5, weight: .medium)
        traitsLine.textColor = .secondaryLabelColor
        traitsLine.alignment = .center

        let cardSep = SoftSeparatorView(axis: .horizontal)

        let footerNote = NSTextField(labelWithString: "Independent software, supported by people like you.")
        footerNote.font = .systemFont(ofSize: 11.5, weight: .regular)
        footerNote.textColor = LiquidGlassTokens.readableSecondaryText
        footerNote.alignment = .center

        let cardStack = NSStackView(views: [
            eyebrow,
            coffeeBadge,
            headline,
            subEn,
            subZh,
            cleanupMilestoneBadge,
            kofiButton,
            domesticHint,
            qrRow,
            traitsLine,
            cardSep,
            footerNote
        ])
        cardStack.orientation = .vertical
        cardStack.alignment = .centerX
        cardStack.spacing = 8
        cardStack.setCustomSpacing(12, after: eyebrow)
        cardStack.setCustomSpacing(12, after: coffeeBadge)
        cardStack.setCustomSpacing(6, after: headline)
        cardStack.setCustomSpacing(4, after: subEn)
        cardStack.setCustomSpacing(14, after: cleanupMilestoneBadge)
        cardStack.setCustomSpacing(14, after: kofiButton)
        cardStack.setCustomSpacing(10, after: domesticHint)
        cardStack.setCustomSpacing(12, after: qrRow)
        cardStack.setCustomSpacing(12, after: traitsLine)
        cardStack.setCustomSpacing(10, after: cardSep)
        cardStack.translatesAutoresizingMaskIntoConstraints = false

        let container = glassCard.contentContainer
        container.addSubview(cardStack)
        NSLayoutConstraint.activate([
            cardStack.topAnchor.constraint(equalTo: container.topAnchor, constant: 18),
            cardStack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -16),
            cardStack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 22),
            cardStack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -22),
            kofiButton.widthAnchor.constraint(equalTo: cardStack.widthAnchor),
            cardSep.widthAnchor.constraint(equalTo: cardStack.widthAnchor)
        ])

        addArrangedSubview(glassCard)
        glassCard.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
    }

    // MARK: - Software Updates

    private func setupUpdateSection() {
        let sectionTitle = NSTextField(labelWithString: L("软件更新", "Software Updates"))
        sectionTitle.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .semibold)
        sectionTitle.textColor = .labelColor
        addArrangedSubview(sectionTitle)

        let autoCheck = NSButton(checkboxWithTitle: L("自动检查更新并提醒", "Automatically check for updates"),
                                 target: self, action: #selector(changeAutoCheck(_:)))
        autoCheck.state = updater.automaticallyChecks ? .on : .off
        addArrangedSubview(autoCheck)

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        SettingsUI.configureWrappingLabel(statusLabel)
        let statusRow = NSStackView(views: [statusLabel, spinner])
        statusRow.alignment = .centerY
        addArrangedSubview(statusRow)
        statusRow.widthAnchor.constraint(equalTo: widthAnchor).isActive = true

        dateLabel.textColor = .secondaryLabelColor
        dateLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        SettingsUI.configureTruncatingLabel(dateLabel)
        addArrangedSubview(dateLabel)

        notes.isEditable = false
        notes.isSelectable = true
        notes.autoresizingMask = .width
        notes.textContainer?.widthTracksTextView = true
        notes.isAutomaticLinkDetectionEnabled = true
        notes.textContainerInset = NSSize(width: 9, height: 7)
        notes.font = .systemFont(ofSize: 12)
        notesScroll.documentView = notes
        notesScroll.borderType = .bezelBorder
        notesScroll.hasVerticalScroller = true
        notesScroll.autohidesScrollers = true
        notesHeight = notesScroll.heightAnchor.constraint(equalToConstant: 145)
        notesHeight?.isActive = true
        addArrangedSubview(notesScroll)
        notesScroll.widthAnchor.constraint(equalTo: widthAnchor).isActive = true

        for (button, title, action) in [
            (checkButton, L("检查更新", "Check for Updates"), #selector(checkUpdates)),
            (updateButton, L("下载更新", "Download Update"), #selector(performUpdate)),
            (pageButton, L("GitHub 发布", "GitHub Releases"), #selector(openReleasePage))
        ] {
            button.title = title
            button.bezelStyle = .rounded
            button.target = self
            button.action = action
        }
        let buttons = NSStackView(views: [checkButton, updateButton, pageButton])
        buttons.alignment = .centerY
        addArrangedSubview(buttons)
    }

    private func addSeparator() {
        let sep = SoftSeparatorView(axis: .horizontal)
        addArrangedSubview(sep)
        sep.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
    }

    private func makeLinkButton(title: String, symbol: String, action: Selector) -> NSButton {
        let btn = NSButton(title: title, target: self, action: action)
        btn.bezelStyle = .inline
        btn.isBordered = false
        btn.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        btn.contentTintColor = .controlAccentColor
        let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        btn.imagePosition = .imageLeading
        return btn
    }

    private func updateCleanupMilestoneBadge() {
        let records = JunkCleanupHistoryStore.shared.loadRecords()
        let totalBytes = records.reduce(Int64(0)) { $0 + $1.freedBytes }
        if totalBytes > 0, !records.isEmpty {
            let sizeText = FileItem.formattedSize(totalBytes)
            cleanupMilestoneBadge.stringValue = L(
                "✦ 已累计为你清理 \(sizeText) 冗余空间（共 \(records.count) 次）",
                "✦ \(sizeText) cleaned across \(records.count) sessions"
            )
            cleanupMilestoneBadge.isHidden = false
        } else {
            cleanupMilestoneBadge.isHidden = true
        }
    }

    // MARK: - Actions

    @objc private func refresh() {
        updateCleanupMilestoneBadge()
        let release = updater.release
        statusLabel.stringValue = updater.status.title
        if let release { statusLabel.stringValue += "  ·  " + release.tag_name }

        if let date = updater.lastChecked {
            let formatted = date.formatted(date: .abbreviated, time: .shortened)
            dateLabel.stringValue = L("最近一次检查 · \(formatted)", "Last checked · \(formatted)")
        }
        dateLabel.toolTip = dateLabel.stringValue
        dateLabel.isHidden = updater.lastChecked == nil
        if updater.status.isBusy { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        let latest = updater.latestRelease
        if let latest, notes.string != latest.notes {
            notes.string = latest.notes
            notes.checkTextInDocument(nil)
            let rows = latest.notes.split(separator: "\n", omittingEmptySubsequences: false).count
            notesHeight?.constant = min(170, max(58, CGFloat(rows) * 18 + 24))
        }
        notesScroll.isHidden = latest?.notes.isEmpty != false
        checkButton.isEnabled = !updater.status.isBusy
        updateButton.isHidden = release == nil
        updateButton.isEnabled = !updater.status.isBusy
    }

    @objc private func checkUpdates() { updater.check() }
    @objc private func changeAutoCheck(_ sender: NSButton) { updater.automaticallyChecks = sender.state == .on }

    @objc private func openRepository() {
        NSWorkspace.shared.open(GitHubReleases.repository)
    }

    @objc private func openIssues() {
        NSWorkspace.shared.open(GitHubReleases.repository.appendingPathComponent("issues"))
    }

    @objc private func openReleasePage() {
        NSWorkspace.shared.open(updater.latestRelease?.url ?? GitHubReleases.repository.appendingPathComponent("releases"))
    }

    @objc private func performUpdate() {
        if let release = updater.release { NSWorkspace.shared.open(release.downloadURL) }
    }
}

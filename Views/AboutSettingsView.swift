import AppKit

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

    init() {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 10

        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.widthAnchor.constraint(equalToConstant: 52).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 52).isActive = true
        let name = NSTextField(labelWithString: "Finder X")
        name.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.title, weight: .semibold)
        let version = NSTextField(labelWithString: L("版本 \(updater.currentVersion)", "Version \(updater.currentVersion)"))
        version.textColor = .secondaryLabelColor
        let title = NSStackView(views: [name, version])
        title.orientation = .vertical
        title.alignment = .leading
        title.spacing = 2
        let header = NSStackView(views: [icon, title])
        header.alignment = .centerY
        addArrangedSubview(header)
        setCustomSpacing(14, after: header)

        let autoCheck = NSButton(checkboxWithTitle: L("自动检查更新并提醒", "Automatically check for updates"),
                                 target: self, action: #selector(changeAutoCheck(_:)))
        autoCheck.state = updater.automaticallyChecks ? .on : .off
        addArrangedSubview(autoCheck)

        setCustomSpacing(14, after: autoCheck)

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

        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: AppUpdater.didChange, object: updater)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func refresh() {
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

    @objc private func openReleasePage() {
        NSWorkspace.shared.open(updater.latestRelease?.url ?? GitHubReleases.repository.appendingPathComponent("releases"))
    }

    @objc private func performUpdate() {
        if let release = updater.release { NSWorkspace.shared.open(release.downloadURL) }
    }
}

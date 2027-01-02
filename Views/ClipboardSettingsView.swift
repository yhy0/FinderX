import AppKit
import Foundation
import UniformTypeIdentifiers

// MARK: - Interactive Shortcut Recorder Button

@MainActor
final class ClipboardShortcutRecorderButton: NSButton {
    var shortcut: ClipboardShortcut = .defaultDrawerShortcut {
        didSet { updateLabel() }
    }
    var onShortcutRecorded: ((ClipboardShortcut) -> Void)?

    private var isRecording = false {
        didSet { updateLabel() }
    }
    private var localMonitor: Any?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        bezelStyle = .rounded
        font = .monospacedSystemFont(ofSize: 12, weight: .semibold)
        target = self
        action = #selector(toggleRecording)
        updateLabel()
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        if let m = localMonitor {
            NSEvent.removeMonitor(m)
        }
    }

    private func updateLabel() {
        if isRecording {
            title = L("请按下快捷键… (Esc 取消)", "Press Shortcut… (Esc)")
            contentTintColor = .controlAccentColor
        } else {
            title = shortcut.displayString
            contentTintColor = nil
        }
    }

    @objc private func toggleRecording() {
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    private func startRecording() {
        isRecording = true
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53 { // Escape
                self.stopRecording()
                return nil
            }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard !flags.isEmpty else {
                NSSound.beep()
                return nil
            }
            let keyName = ClipboardShortcut.keyDisplayName(for: event.keyCode, characters: event.charactersIgnoringModifiers)
            guard !keyName.isEmpty else {
                NSSound.beep()
                return nil
            }
            let recorded = ClipboardShortcut(
                modifiersRawValue: flags.rawValue,
                keyCode: event.keyCode,
                displayKey: keyName
            )
            self.shortcut = recorded
            self.stopRecording()
            self.onShortcutRecorded?(recorded)
            return nil
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil, isRecording { stopRecording() }
    }

    func cancelRecording() { if isRecording { stopRecording() } }

    private func stopRecording() {
        if let m = localMonitor {
            NSEvent.removeMonitor(m)
            localMonitor = nil
        }
        isRecording = false
    }
}

// MARK: - Finder X Native Clipboard Settings Page

@MainActor
final class ClipboardSettingsView: NSView {
    private let stack = NSStackView()

    private let enabledSwitch = NSSwitch()
    private let directPasteSwitch = NSSwitch()
    private let accessibilityStatusLabel = NSTextField(wrappingLabelWithString: "")
    private let accessibilityBtn = NSButton()
    private let plainTextSwitch = NSSwitch()
    private let trimNewlineSwitch = NSSwitch()
    private let soundSwitch = NSSwitch()


    private let ignoreSensitiveSwitch = NSSwitch()
    private let ignoreEphemeralSwitch = NSSwitch()
    private let screenShareSwitch = NSSwitch()
    private let ignoredAppsStack = NSStackView()

    private let retentionPopup = NSPopUpButton()
    private let importPasteButton = NSButton()
    private let importMaccyButton = NSButton()
    private let importRaycastButton = NSButton()
    private let storageStatsLabel = NSTextField(labelWithString: "")
    private var statsRefreshInFlight = false
    private var statsNeedsRefresh = false
    private var renderedIgnoredApps: [ClipboardIgnoredApp]?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
        syncFromSettings()
        NotificationCenter.default.addObserver(
            self, selector: #selector(historyStatsDidChange), name: .clipboardHistoryDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(relevantSettingsDidChange(_:)), name: .appSettingsDidChange, object: nil
        )
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func setupUI() {
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])

        // 1. 基础与粘贴行为
        stack.addArrangedSubview(makeHeader(L("基础与粘贴行为", "General & Paste Behavior")))

        enabledSwitch.target = self
        enabledSwitch.action = #selector(enabledChanged)

        let openDrawerBtn = NSButton(title: L("打开剪贴板抽屉", "Open Drawer"), target: self, action: #selector(openDrawerClicked))
        openDrawerBtn.bezelStyle = .rounded

        let enabledControls = NSStackView(views: [openDrawerBtn, enabledSwitch])
        enabledControls.orientation = .horizontal
        enabledControls.alignment = .centerY
        enabledControls.spacing = 10

        directPasteSwitch.target = self
        directPasteSwitch.action = #selector(directPasteChanged)

        accessibilityStatusLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        accessibilityStatusLabel.textColor = .secondaryLabelColor
        SettingsUI.configureWrappingLabel(accessibilityStatusLabel)
        accessibilityBtn.title = L("打开辅助功能设置…", "Open Accessibility…")
        accessibilityBtn.bezelStyle = .rounded
        accessibilityBtn.target = self
        accessibilityBtn.action = #selector(openAccessibilityClicked)

        let directRow = makeRow(
            title: L("直接粘贴到当前应用", "Paste Directly to Active App"),
            subtitle: L("选中条目后自动隐藏抽屉并发送 ⌘V；未授权辅助功能时将仅复制到剪贴板", "Auto-sends ⌘V after dismissing drawer; falls back to copy-only without Accessibility"),
            control: directPasteSwitch
        )
        let directGroup = NSStackView(views: [directRow, accessibilityStatusLabel, accessibilityBtn])
        directGroup.orientation = .vertical
        directGroup.alignment = .leading
        directGroup.spacing = 6
        directRow.widthAnchor.constraint(equalTo: directGroup.widthAnchor).isActive = true
        accessibilityStatusLabel.widthAnchor.constraint(lessThanOrEqualTo: directGroup.widthAnchor).isActive = true

        plainTextSwitch.target = self
        plainTextSwitch.action = #selector(plainTextChanged)

        trimNewlineSwitch.target = self
        trimNewlineSwitch.action = #selector(trimNewlineChanged)

        soundSwitch.target = self
        soundSwitch.action = #selector(soundChanged)

        let generalCard = makeCard(rows: [
            makeRow(
                title: L("启用剪贴板历史监听", "Enable Clipboard History"),
                subtitle: L("在后台低开销记录文本、富文本、图片（含 OCR）、文件与颜色", "Records text, rich text, images (with OCR), files & colors in background"),
                control: enabledControls
            ),
            directGroup,
            makeRow(
                title: L("默认粘贴为纯文本", "Paste as Plain Text by Default"),
                subtitle: L("去除字体与富文本格式，按 ⇧↩ 也可临时纯文本粘贴", "Strips rich formatting; press ⇧↩ anytime for one-off plain text"),
                control: plainTextSwitch
            ),
            makeRow(
                title: L("粘贴时去除末尾换行符", "Trim Trailing Newlines"),
                subtitle: L("粘贴纯文本或富文本时自动去掉尾部多余空行", "Removes trailing newline characters when pasting text"),
                control: trimNewlineSwitch
            ),
            makeRow(
                title: L("复制 / 粘贴提示音", "Copy & Paste Sound Effects"),
                subtitle: L("记录新条目或执行粘贴时播放轻提示音", "Play subtle sound feedback on copy and paste"),
                control: soundSwitch
            )
        ])
        stack.addArrangedSubview(generalCard)
        generalCard.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        // 2. 快捷键入口（已统一收纳至独立「快捷键」功能页）
        let goShortcutsBtn = NSButton(title: L("前往「快捷键」管理…", "Manage in Shortcuts…"), target: self, action: #selector(openShortcutsTabClicked))
        goShortcutsBtn.bezelStyle = .rounded
        let shortcutCard = makeCard(rows: [
            makeRow(
                title: L("剪贴板快捷键与快速粘贴", "Clipboard Hotkey & Quick Paste"),
                subtitle: L("呼出抽屉快捷键与前 9 条快速粘贴修饰键已统一收纳至「设置 → 快捷键」分类管理", "Toggle hotkey and 1–9 quick-paste modifier are unified under Settings → Shortcuts"),
                control: goShortcutsBtn
            )
        ])
        stack.addArrangedSubview(shortcutCard)
        shortcutCard.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        // 3. 隐私与过滤
        stack.addArrangedSubview(makeHeader(L("隐私与忽略应用", "Privacy & Ignored Apps")))

        ignoreSensitiveSwitch.target = self
        ignoreSensitiveSwitch.action = #selector(ignoreSensitiveChanged)

        ignoreEphemeralSwitch.target = self
        ignoreEphemeralSwitch.action = #selector(ignoreEphemeralChanged)

        screenShareSwitch.target = self
        screenShareSwitch.action = #selector(screenShareChanged)

        let addIgnoredBtn = NSButton(title: L("添加应用…", "Add App…"), target: self, action: #selector(addIgnoredAppClicked))
        addIgnoredBtn.bezelStyle = .rounded

        let ignoredHeader = makeRow(
            title: L("忽略的应用列表", "Ignored Applications"),
            subtitle: L("来自以下应用的复制内容不会被记录到剪贴板历史", "Copies from these apps will never be recorded"),
            control: addIgnoredBtn
        )

        ignoredAppsStack.orientation = .vertical
        ignoredAppsStack.alignment = .leading
        ignoredAppsStack.spacing = 6

        let ignoredContainer = NSStackView(views: [ignoredHeader, ignoredAppsStack])
        ignoredContainer.orientation = .vertical
        ignoredContainer.alignment = .leading
        ignoredContainer.spacing = 8
        ignoredHeader.widthAnchor.constraint(equalTo: ignoredContainer.widthAnchor).isActive = true
        ignoredAppsStack.widthAnchor.constraint(equalTo: ignoredContainer.widthAnchor).isActive = true

        let privacyCard = makeCard(rows: [
            makeRow(
                title: L("忽略机密与密码管理器内容", "Ignore Sensitive & Password Manager Data"),
                subtitle: L("自动跳过 1Password、Bitwarden、钥匙串等标记为 Concealed 的敏感复制", "Skips ConcealedType and password manager clipboard entries"),
                control: ignoreSensitiveSwitch
            ),
            makeRow(
                title: L("忽略瞬时与自动生成内容", "Ignore Transient & Auto-Generated Content"),
                subtitle: L("跳过翻译、文本扩展工具等临时写入剪贴板的中间数据", "Skips TransientType / AutoGeneratedType temporary pasteboard writes"),
                control: ignoreEphemeralSwitch
            ),
            makeRow(
                title: L("屏幕共享时允许显示抽屉", "Visible During Screen Sharing"),
                subtitle: L("关闭时在录屏或会议共享中自动隐藏剪贴板抽屉保护隐私", "When off, hides drawer from screen capture & screen sharing"),
                control: screenShareSwitch
            ),
            ignoredContainer
        ])
        stack.addArrangedSubview(privacyCard)
        privacyCard.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        // 4. 历史保留与存储
        stack.addArrangedSubview(makeHeader(L("历史保留与存储", "History Retention & Storage")))

        for opt in ClipboardRetentionOption.allCases {
            retentionPopup.addItem(withTitle: opt.title)
        }
        retentionPopup.target = self
        retentionPopup.action = #selector(retentionChanged)

        storageStatsLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        storageStatsLabel.textColor = .secondaryLabelColor

        let clearBtn = NSButton(title: L("清空历史记录…", "Clear History…"), target: self, action: #selector(clearHistoryClicked))
        clearBtn.bezelStyle = .rounded

        let statsControls = NSStackView(views: [storageStatsLabel, clearBtn])
        statsControls.orientation = .horizontal
        statsControls.alignment = .centerY
        statsControls.spacing = 10

        importPasteButton.title = L("Paste…", "Paste…")
        importPasteButton.bezelStyle = .rounded
        importPasteButton.target = self
        importPasteButton.action = #selector(importFromPasteClicked)

        importMaccyButton.title = L("Maccy…", "Maccy…")
        importMaccyButton.bezelStyle = .rounded
        importMaccyButton.target = self
        importMaccyButton.action = #selector(importFromMaccyClicked)

        importRaycastButton.title = L("Raycast…", "Raycast…")
        importRaycastButton.bezelStyle = .rounded
        importRaycastButton.target = self
        importRaycastButton.action = #selector(importFromRaycastClicked)

        let importControls = NSStackView(views: [importPasteButton, importMaccyButton, importRaycastButton])
        importControls.orientation = .horizontal
        importControls.alignment = .centerY
        importControls.spacing = 6

        let storageCard = makeCard(rows: [
            makeRow(
                title: L("自动保留时长", "Retention Period"),
                subtitle: L("超期条目自动清理，已收藏条目永久保留", "Older entries are pruned automatically; favorited items are always kept"),
                control: retentionPopup
            ),
            makeRow(
                title: L("本地 SQLite 存储占用", "Local SQLite Storage"),
                subtitle: L("位于 ~/Library/Application Support/FinderX/Clipboard", "Stored in ~/Library/Application Support/FinderX/Clipboard"),
                control: statsControls
            ),
            makeRow(
                title: L("从其他剪贴板工具迁移", "Migrate from Other Clipboard Apps"),
                subtitle: L("只读预览并导入历史记录；支持 Paste（含固定板）、Maccy 与 Raycast（.rayconfig）", "Read-only preview and import history from Paste (with pinboards), Maccy, and Raycast (.rayconfig)"),
                control: importControls
            )
        ])
        stack.addArrangedSubview(storageCard)
        storageCard.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        SettingsUI.applySectionSpacing(to: stack)
    }

    @objc private func relevantSettingsDidChange(_ note: Notification) {
        guard note.affectsSettingsDomain(.clipboard, .language) else { return }
        if note.affectsSettingsDomain(.language) { renderedIgnoredApps = nil }
        syncFromSettings()
    }

    @objc private func historyStatsDidChange() {
        guard window?.isVisible == true, !isHiddenOrHasHiddenAncestor else { return }
        requestStorageStats()
    }

    private func requestStorageStats() {
        guard !statsRefreshInFlight else { statsNeedsRefresh = true; return }
        statsRefreshInFlight = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let stats = ClipboardDatabase.shared.storageStats()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.statsRefreshInFlight = false
                self.storageStatsLabel.stringValue = L(
                    "\(stats.itemCount) 条 · \(FileItem.formattedSize(stats.diskBytes))",
                    "\(stats.itemCount) items · \(FileItem.formattedSize(stats.diskBytes))")
                if self.statsNeedsRefresh {
                    self.statsNeedsRefresh = false
                    // A continuous copy stream should not trigger full disk enumeration
                    // faster than the settings page can make the result useful.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                        guard let self, self.window?.isVisible == true, !self.isHiddenOrHasHiddenAncestor else { return }
                        self.requestStorageStats()
                    }
                }
            }
        }
    }

    @objc func syncFromSettings() {
        let s = AppSettings.shared
        importPasteButton.title = L("Paste…", "Paste…")
        importMaccyButton.title = L("Maccy…", "Maccy…")
        importRaycastButton.title = L("Raycast…", "Raycast…")
        enabledSwitch.state = s.clipboardEnabled ? .on : .off
        directPasteSwitch.state = s.clipboardDirectPaste ? .on : .off
        plainTextSwitch.state = s.clipboardPasteAsPlainText ? .on : .off
        trimNewlineSwitch.state = s.clipboardRemoveTrailingNewline ? .on : .off
        soundSwitch.state = s.clipboardSoundEnabled ? .on : .off


        ignoreSensitiveSwitch.state = s.clipboardIgnoreSensitive ? .on : .off
        ignoreEphemeralSwitch.state = s.clipboardIgnoreEphemeral ? .on : .off
        screenShareSwitch.state = s.clipboardShowDuringScreenShare ? .on : .off

        let trusted = PermissionManager.isGranted(.accessibility)
        if s.clipboardDirectPaste && !trusted {
            accessibilityStatusLabel.stringValue = L("未授予辅助功能权限，直接粘贴将降级为「仅复制到剪贴板」。", "Accessibility permission not granted; direct paste falls back to copy-only.")
            accessibilityStatusLabel.textColor = .systemOrange
            accessibilityStatusLabel.isHidden = false
            accessibilityBtn.isHidden = false
        } else if s.clipboardDirectPaste {
            accessibilityStatusLabel.stringValue = L("辅助功能已授权，可直接粘贴到目标应用。", "Accessibility granted — ready for direct paste.")
            accessibilityStatusLabel.textColor = .systemGreen
            accessibilityStatusLabel.isHidden = false
            accessibilityBtn.isHidden = true
        } else {
            accessibilityStatusLabel.isHidden = true
            accessibilityBtn.isHidden = true
        }

        if let idx = ClipboardRetentionOption.allCases.firstIndex(where: { $0.rawValue == s.clipboardRetentionDays }) {
            retentionPopup.selectItem(at: idx)
        } else if let foreverIdx = ClipboardRetentionOption.allCases.firstIndex(of: .forever) {
            retentionPopup.selectItem(at: foreverIdx)
        }

        if renderedIgnoredApps != s.clipboardIgnoredApps {
            renderedIgnoredApps = s.clipboardIgnoredApps
            rebuildIgnoredAppsList()
        }
        requestStorageStats()
    }

    private func rebuildIgnoredAppsList() {
        for v in ignoredAppsStack.arrangedSubviews {
            ignoredAppsStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        let apps = AppSettings.shared.clipboardIgnoredApps
        if apps.isEmpty {
            let empty = NSTextField(labelWithString: L("暂无忽略应用", "No ignored apps"))
            empty.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
            empty.textColor = LiquidGlassTokens.readableSecondaryText
            ignoredAppsStack.addArrangedSubview(empty)
            return
        }
        for (idx, app) in apps.enumerated() {
            let icon = NSImageView()
            icon.translatesAutoresizingMaskIntoConstraints = false
            icon.widthAnchor.constraint(equalToConstant: 16).isActive = true
            icon.heightAnchor.constraint(equalToConstant: 16).isActive = true
            icon.image = FileManager.default.fileExists(atPath: app.path)
                ? FileIconCache.shared.icon(forPath: app.path, pointSize: 18)
                : NSImage(systemSymbolName: "app", accessibilityDescription: nil)

            let nameLbl = NSTextField(labelWithString: app.name)
            nameLbl.font = .systemFont(ofSize: 12, weight: .medium)
            SettingsUI.configureTruncatingLabel(nameLbl)
            nameLbl.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(251), for: .horizontal)
            nameLbl.toolTip = app.name
            let idLbl = NSTextField(labelWithString: app.bundleIdentifier ?? app.path)
            idLbl.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
            idLbl.textColor = .secondaryLabelColor
            SettingsUI.configureTruncatingLabel(idLbl, mode: .byTruncatingMiddle)
            idLbl.toolTip = idLbl.stringValue

            let removeBtn = NSButton(title: L("移除", "Remove"), target: self, action: #selector(removeIgnoredApp(_:)))
            removeBtn.bezelStyle = .inline
            removeBtn.controlSize = .small
            removeBtn.tag = idx

            let row = NSStackView(views: [icon, nameLbl, idLbl, NSView(), removeBtn])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 6
            ignoredAppsStack.addArrangedSubview(row)
            nameLbl.widthAnchor.constraint(lessThanOrEqualTo: row.widthAnchor, multiplier: 0.55).isActive = true
            row.widthAnchor.constraint(equalTo: ignoredAppsStack.widthAnchor).isActive = true
        }
    }

    // MARK: - Actions

    @objc private func openDrawerClicked() {
        ClipboardDrawerController.shared.show()
    }

    @objc private func enabledChanged() {
        AppSettings.shared.clipboardEnabled = (enabledSwitch.state == .on)
        syncFromSettings()
    }

    @objc private func directPasteChanged() {
        AppSettings.shared.clipboardDirectPaste = (directPasteSwitch.state == .on)
        syncFromSettings()
    }

    @objc private func openAccessibilityClicked() {
        PermissionManager.openSettings(for: .accessibility)
    }

    @objc private func plainTextChanged() {
        AppSettings.shared.clipboardPasteAsPlainText = (plainTextSwitch.state == .on)
    }

    @objc private func trimNewlineChanged() {
        AppSettings.shared.clipboardRemoveTrailingNewline = (trimNewlineSwitch.state == .on)
    }

    @objc private func soundChanged() {
        AppSettings.shared.clipboardSoundEnabled = (soundSwitch.state == .on)
    }

    @objc private func openShortcutsTabClicked() {
        SettingsWindowController.shared.showShortcutsSettings()
    }

    @objc private func ignoreSensitiveChanged() {
        AppSettings.shared.clipboardIgnoreSensitive = (ignoreSensitiveSwitch.state == .on)
    }

    @objc private func ignoreEphemeralChanged() {
        AppSettings.shared.clipboardIgnoreEphemeral = (ignoreEphemeralSwitch.state == .on)
    }

    @objc private func screenShareChanged() {
        AppSettings.shared.clipboardShowDuringScreenShare = (screenShareSwitch.state == .on)
    }

    @objc private func addIgnoredAppClicked() {
        let panel = NSOpenPanel()
        panel.title = L("选择要忽略的应用", "Choose Application to Ignore")
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let bundle = Bundle(url: url)
        let bid = bundle?.bundleIdentifier
        let name = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        let entry = ClipboardIgnoredApp(name: name, bundleIdentifier: bid, path: url.path)

        var current = AppSettings.shared.clipboardIgnoredApps
        if !current.contains(where: { $0.id == entry.id }) {
            current.append(entry)
            AppSettings.shared.clipboardIgnoredApps = current
            syncFromSettings()
        }
    }

    @objc private func removeIgnoredApp(_ sender: NSButton) {
        var current = AppSettings.shared.clipboardIgnoredApps
        guard current.indices.contains(sender.tag) else { return }
        current.remove(at: sender.tag)
        AppSettings.shared.clipboardIgnoredApps = current
        syncFromSettings()
    }

    @objc private func importFromPasteClicked() {
        PasteImportFlowController.shared.start(from: window)
    }

    @objc private func importFromMaccyClicked() {
        PasteImportFlowController.shared.startMaccy(from: window)
    }

    @objc private func importFromRaycastClicked() {
        PasteImportFlowController.shared.startRaycast(from: window)
    }

    @objc private func retentionChanged() {
        let idx = retentionPopup.indexOfSelectedItem
        if ClipboardRetentionOption.allCases.indices.contains(idx) {
            let days = ClipboardRetentionOption.allCases[idx].rawValue
            AppSettings.shared.clipboardRetentionDays = days
            ClipboardDatabase.shared.pruneExpired(retentionDays: days)
            syncFromSettings()
        }
    }

    @objc private func clearHistoryClicked() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("清空剪贴板历史？", "Clear Clipboard History?")
        alert.informativeText = L("可以选择仅清理未收藏的记录，或彻底清空全部历史记录。", "You can clear non-favorite items only, or remove all clipboard history.")
        alert.addButton(withTitle: L("仅清空未收藏", "Clear Non-Favorites"))
        alert.addButton(withTitle: L("全部清空", "Clear Everything"))
        alert.addButton(withTitle: L("取消", "Cancel"))
        let res = alert.runModal()
        if res == .alertFirstButtonReturn {
            ClipboardDatabase.shared.clearAllAsync(keepPinned: true) { [weak self] in
                NotificationCenter.default.post(name: .clipboardHistoryDidChange, object: nil)
                self?.syncFromSettings()
            }
        } else if res == .alertSecondButtonReturn {
            ClipboardDatabase.shared.clearAllAsync(keepPinned: false) { [weak self] in
                NotificationCenter.default.post(name: .clipboardHistoryDidChange, object: nil)
                self?.syncFromSettings()
            }
        }
    }

    // MARK: - Card Helpers (delegated to shared SettingsUI)

    private func makeHeader(_ title: String) -> NSTextField {
        SettingsUI.makeSectionHeader(title)
    }

    private func makeCard(rows: [NSView]) -> NSView {
        SettingsUI.makeCard(rows: rows)
    }

    private func makeRow(title: String, subtitle: String?, control: NSView) -> NSView {
        SettingsUI.makeRow(title: title, subtitle: subtitle, control: control)
    }
}

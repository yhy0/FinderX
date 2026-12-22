import AppKit
import Foundation
import UniformTypeIdentifiers

/// 系统增强设置模块（挂载于「设置 → 系统」页内）：
/// 1. Dock 再次点击收起（ClickAgain 风格）
/// 2. 极简按应用自动切换输入法 + 轻量气泡提示
@MainActor
final class SystemEnhancementsSettingsView: NSView {
    private let stack = NSStackView()

    // MARK: - Dock Click Minimize Controls
    private let dockClickSwitch = NSSwitch()
    private let dockClickStatusLabel = NSTextField(wrappingLabelWithString: "")
    private let dockClickPermissionBtn = NSButton()
    private let dockBehaviorPopup = NSPopUpButton()
    private let dockFallbackSwitch = NSSwitch()
    private let dockExcludedStack = NSStackView()

    // MARK: - Per-App Input Source Controls
    private let inputAutoSwitch = NSSwitch()
    private let inputIndicatorSwitch = NSSwitch()
    private let inputPositionPopup = NSPopUpButton()
    private let inputRulesStack = NSStackView()
    private var cachedInputSources: [SystemInputSource] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
        syncFromSettings()
        NotificationCenter.default.addObserver(
            self, selector: #selector(updateDockClickStatus), name: DockClickMinimizeService.statusDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(syncFromSettings), name: NSApplication.didBecomeActiveNotification, object: nil
        )
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func setupUI() {
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])

        setupDockClickSection()
        setupInputSourceSection()
    }

    // MARK: - Section 1: Dock Click Minimize

    private func setupDockClickSection() {
        stack.addArrangedSubview(SettingsUI.makeSectionHeader(L("Dock 再次点击收起", "Dock Click to Minimize")))

        dockClickSwitch.target = self
        dockClickSwitch.action = #selector(dockClickEnabledChanged)

        dockClickStatusLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        dockClickStatusLabel.textColor = .secondaryLabelColor
        dockClickPermissionBtn.title = L("打开辅助功能设置…", "Open Accessibility…")
        dockClickPermissionBtn.bezelStyle = .rounded
        dockClickPermissionBtn.target = self
        dockClickPermissionBtn.action = #selector(openAccessibilityClicked)

        let enabledRow = SettingsUI.makeRow(
            title: L("再次点击当前应用 Dock 图标自动收起", "Click Active App Dock Icon Again to Minimize/Hide"),
            subtitle: L("类似 Windows 任务栏体验，点击当前前台应用的 Dock 图标自动收起窗口；关闭即零后台监听", "Click the frontmost app’s Dock icon again to minimize or hide it; zero overhead when off"),
            control: dockClickSwitch
        )
        let enabledGroup = NSStackView(views: [enabledRow, dockClickStatusLabel, dockClickPermissionBtn])
        enabledGroup.orientation = .vertical
        enabledGroup.alignment = .leading
        enabledGroup.spacing = 6
        enabledGroup.detachesHiddenViews = true
        enabledRow.widthAnchor.constraint(equalTo: enabledGroup.widthAnchor).isActive = true

        for behavior in DockClickBehavior.allCases {
            dockBehaviorPopup.addItem(withTitle: behavior.title)
        }
        dockBehaviorPopup.target = self
        dockBehaviorPopup.action = #selector(dockBehaviorChanged)

        dockFallbackSwitch.target = self
        dockFallbackSwitch.action = #selector(dockFallbackChanged)

        let addExcludedBtn = NSButton(title: L("添加应用…", "Add App…"), target: self, action: #selector(addDockExcludedAppClicked))
        addExcludedBtn.bezelStyle = .rounded

        let excludedHeader = SettingsUI.makeRow(
            title: L("排除的应用", "Excluded Applications"),
            subtitle: L("点击以下应用的 Dock 图标时保持 macOS 原生行为", "Keep native macOS Dock behavior for these apps"),
            control: addExcludedBtn
        )

        dockExcludedStack.orientation = .vertical
        dockExcludedStack.alignment = .leading
        dockExcludedStack.spacing = 6

        let excludedContainer = NSStackView(views: [excludedHeader, dockExcludedStack])
        excludedContainer.orientation = .vertical
        excludedContainer.alignment = .leading
        excludedContainer.spacing = 8
        excludedHeader.widthAnchor.constraint(equalTo: excludedContainer.widthAnchor).isActive = true
        dockExcludedStack.widthAnchor.constraint(equalTo: excludedContainer.widthAnchor).isActive = true

        let card = SettingsUI.makeCard(rows: [
            enabledGroup,
            SettingsUI.makeRow(
                title: L("收起方式", "Action"),
                subtitle: L("最小化窗口会保留系统动画；隐藏应用等效 ⌘H，不在 Dock 右侧产生缩略图", "Minimize uses native animation; Hide equals ⌘H without Dock thumbnails"),
                control: dockBehaviorPopup
            ),
            SettingsUI.makeRow(
                title: L("无法最小化时回退为隐藏", "Fallback to Hide if Unminimizable"),
                subtitle: L("当应用窗口不支持标准最小化时自动隐藏应用（原生全屏窗口除外）", "Hides the app when its windows do not support standard minimize (skips full-screen)"),
                control: dockFallbackSwitch
            ),
            excludedContainer
        ])
        stack.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    // MARK: - Section 2: Per-App Input Source Auto-Switch

    private func setupInputSourceSection() {
        stack.addArrangedSubview(SettingsUI.makeSectionHeader(L("按应用自动切换输入法", "Per-App Input Source Switching")))

        inputAutoSwitch.target = self
        inputAutoSwitch.action = #selector(inputAutoSwitchChanged)

        inputIndicatorSwitch.target = self
        inputIndicatorSwitch.action = #selector(inputIndicatorChanged)

        for pos in InputSourceIndicatorPosition.allCases {
            inputPositionPopup.addItem(withTitle: pos.title)
        }
        inputPositionPopup.target = self
        inputPositionPopup.action = #selector(inputPositionChanged)

        let previewBtn = NSButton(title: L("预览提示", "Preview"), target: self, action: #selector(previewIndicatorClicked))
        previewBtn.bezelStyle = .rounded

        let positionControls = NSStackView(views: [inputPositionPopup, previewBtn])
        positionControls.orientation = .horizontal
        positionControls.alignment = .centerY
        positionControls.spacing = 8

        let restoreDefaultsBtn = NSButton(title: L("恢复默认预设", "Restore Defaults"), target: self, action: #selector(restoreDefaultInputRulesClicked))
        restoreDefaultsBtn.bezelStyle = .rounded
        restoreDefaultsBtn.controlSize = .small

        let addRunningBtn = NSButton(title: L("从运行中应用添加…", "Add Running App…"), target: self, action: #selector(showRunningAppsMenu(_:)))
        addRunningBtn.bezelStyle = .rounded
        addRunningBtn.controlSize = .small

        let addCustomBtn = NSButton(title: L("选择应用…", "Choose App…"), target: self, action: #selector(addInputRuleFromPanelClicked))
        addCustomBtn.bezelStyle = .rounded
        addCustomBtn.controlSize = .small

        let addButtons = NSStackView(views: [restoreDefaultsBtn, addRunningBtn, addCustomBtn])
        addButtons.orientation = .horizontal
        addButtons.alignment = .centerY
        addButtons.spacing = 6

        let rulesHeader = SettingsUI.makeRow(
            title: L("应用输入法规则", "Application Rules"),
            subtitle: L("仅监听前台应用切换并调用系统原生输入法接口，不监控按键与浏览器网址", "Switches via native macOS TIS API on app focus only — no keystroke or browser monitoring"),
            control: addButtons
        )

        inputRulesStack.orientation = .vertical
        inputRulesStack.alignment = .leading
        inputRulesStack.spacing = 8

        let rulesContainer = NSStackView(views: [rulesHeader, inputRulesStack])
        rulesContainer.orientation = .vertical
        rulesContainer.alignment = .leading
        rulesContainer.spacing = 10
        rulesHeader.widthAnchor.constraint(equalTo: rulesContainer.widthAnchor).isActive = true
        inputRulesStack.widthAnchor.constraint(equalTo: rulesContainer.widthAnchor).isActive = true

        let card = SettingsUI.makeCard(rows: [
            SettingsUI.makeRow(
                title: L("切换应用时自动切换默认输入法", "Auto-Switch Input Source by Active App"),
                subtitle: L("无需辅助功能或输入监控权限，关闭即彻底注销监听", "Requires no Accessibility or Input Monitoring permission; zero overhead when off"),
                control: inputAutoSwitch
            ),
            SettingsUI.makeRow(
                title: L("切换时弹出轻量气泡提示", "Show Floating Indicator on Switch"),
                subtitle: L("仅在自动切换输入法时短暂停留并淡出，不抢占焦点", "Briefly displays a non-activating pill when auto-switching"),
                control: inputIndicatorSwitch
            ),
            SettingsUI.makeRow(
                title: L("气泡显示位置", "Indicator Position"),
                subtitle: nil,
                control: positionControls
            ),
            rulesContainer
        ])
        stack.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    // MARK: - Sync

    @objc func syncFromSettings() {
        AppInputSourceService.shared.seedDefaultRulesIfNeeded()
        let s = AppSettings.shared
        cachedInputSources = AppInputSourceService.shared.availableInputSources()

        dockClickSwitch.state = s.dockClickMinimizeEnabled ? .on : .off
        if let idx = DockClickBehavior.allCases.firstIndex(of: s.dockClickBehavior) {
            dockBehaviorPopup.selectItem(at: idx)
        }
        dockFallbackSwitch.state = s.dockClickFallbackToHide ? .on : .off
        dockFallbackSwitch.isEnabled = (s.dockClickBehavior == .minimizeWindows)
        updateDockClickStatus()
        rebuildDockExcludedList()

        inputAutoSwitch.state = s.appInputSourceAutoSwitchEnabled ? .on : .off
        inputIndicatorSwitch.state = s.appInputSourceShowIndicator ? .on : .off
        if let idx = InputSourceIndicatorPosition.allCases.firstIndex(of: s.appInputSourceIndicatorPosition) {
            inputPositionPopup.selectItem(at: idx)
        }
        inputPositionPopup.isEnabled = s.appInputSourceShowIndicator
        rebuildInputRulesList()
    }

    @objc private func updateDockClickStatus() {
        let enabled = AppSettings.shared.dockClickMinimizeEnabled
        dockClickSwitch.state = enabled ? .on : .off
        dockClickStatusLabel.isHidden = !enabled
        dockClickPermissionBtn.isHidden = true
        guard enabled else { return }

        if !PermissionManager.isGranted(.accessibility) {
            dockClickStatusLabel.stringValue = L("需要辅助功能权限才能识别 Dock 图标并收起窗口。", "Accessibility permission is required to inspect Dock icons and minimize windows.")
            dockClickStatusLabel.textColor = .systemOrange
            dockClickPermissionBtn.isHidden = false
        } else if DockClickMinimizeService.shared.isRunning {
            dockClickStatusLabel.stringValue = L("已启用", "Enabled")
            dockClickStatusLabel.textColor = .systemGreen
        } else {
            dockClickStatusLabel.stringValue = L("监听启动中…", "Starting listener…")
            dockClickStatusLabel.textColor = .secondaryLabelColor
        }
    }

    private func rebuildDockExcludedList() {
        for v in dockExcludedStack.arrangedSubviews {
            dockExcludedStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        let apps = AppSettings.shared.dockClickExcludedApps
        if apps.isEmpty {
            let empty = NSTextField(labelWithString: L("暂无排除应用", "No excluded apps"))
            empty.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
            empty.textColor = .tertiaryLabelColor
            dockExcludedStack.addArrangedSubview(empty)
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
            let idLbl = NSTextField(labelWithString: app.bundleIdentifier ?? app.path)
            idLbl.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
            idLbl.textColor = .secondaryLabelColor
            idLbl.lineBreakMode = .byTruncatingMiddle

            let removeBtn = NSButton(title: L("移除", "Remove"), target: self, action: #selector(removeDockExcludedApp(_:)))
            removeBtn.bezelStyle = .inline
            removeBtn.controlSize = .small
            removeBtn.tag = idx

            let row = NSStackView(views: [icon, nameLbl, idLbl, NSView(), removeBtn])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 6
            dockExcludedStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: dockExcludedStack.widthAnchor).isActive = true
        }
    }

    private func rebuildInputRulesList() {
        for v in inputRulesStack.arrangedSubviews {
            inputRulesStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        let rules = AppSettings.shared.appInputSourceRules
        if rules.isEmpty {
            let empty = NSTextField(labelWithString: L("暂无规则 — 例如为终端 / VS Code 指定 ABC，为微信指定中文输入法", "No rules yet — e.g. assign ABC for Terminal/VS Code, Chinese for WeChat"))
            empty.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
            empty.textColor = .tertiaryLabelColor
            inputRulesStack.addArrangedSubview(empty)
            return
        }

        let sources = cachedInputSources
        for (idx, rule) in rules.enumerated() {
            let icon = NSImageView()
            icon.translatesAutoresizingMaskIntoConstraints = false
            icon.widthAnchor.constraint(equalToConstant: 18).isActive = true
            icon.heightAnchor.constraint(equalToConstant: 18).isActive = true
            if let path = rule.appPath, FileManager.default.fileExists(atPath: path) {
                icon.image = FileIconCache.shared.icon(forPath: path, pointSize: 18)
            } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: rule.bundleIdentifier) {
                icon.image = FileIconCache.shared.icon(forPath: url.path, pointSize: 18)
            } else {
                icon.image = NSImage(systemSymbolName: "app", accessibilityDescription: nil)
            }

            let nameLbl = NSTextField(labelWithString: rule.appName)
            nameLbl.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .medium)
            nameLbl.lineBreakMode = .byTruncatingTail
            nameLbl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            let sourcePopup = NSPopUpButton()
            sourcePopup.controlSize = .small
            sourcePopup.tag = idx
            sourcePopup.target = self
            sourcePopup.action = #selector(inputRuleSourceChanged(_:))
            sourcePopup.widthAnchor.constraint(lessThanOrEqualToConstant: 200).isActive = true

            var matchedIndex: Int?
            for (sIdx, src) in sources.enumerated() {
                sourcePopup.addItem(withTitle: src.localizedName)
                sourcePopup.lastItem?.representedObject = src.id
                if src.id == rule.inputSourceID {
                    matchedIndex = sIdx
                }
            }
            if let matchedIndex {
                sourcePopup.selectItem(at: matchedIndex)
            } else {
                sourcePopup.addItem(withTitle: rule.inputSourceName)
                sourcePopup.lastItem?.representedObject = rule.inputSourceID
                sourcePopup.selectItem(at: sourcePopup.numberOfItems - 1)
            }

            let removeBtn = NSButton(title: L("移除", "Remove"), target: self, action: #selector(removeInputRule(_:)))
            removeBtn.bezelStyle = .inline
            removeBtn.controlSize = .small
            removeBtn.tag = idx

            let row = NSStackView(views: [icon, nameLbl, NSView(), sourcePopup, removeBtn])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8
            inputRulesStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: inputRulesStack.widthAnchor).isActive = true
        }
    }

    // MARK: - Actions: Dock Click

    @objc private func dockClickEnabledChanged() {
        let enabled = (dockClickSwitch.state == .on)
        AppSettings.shared.dockClickMinimizeEnabled = enabled
        if enabled && !PermissionManager.isGranted(.accessibility) {
            _ = PermissionManager.requestAccessibilityPrompt()
        }
        DockClickMinimizeService.shared.syncRunningState()
        updateDockClickStatus()
    }

    @objc private func openAccessibilityClicked() {
        PermissionManager.openSettings(for: .accessibility)
    }

    @objc private func dockBehaviorChanged() {
        let idx = dockBehaviorPopup.indexOfSelectedItem
        guard DockClickBehavior.allCases.indices.contains(idx) else { return }
        let behavior = DockClickBehavior.allCases[idx]
        AppSettings.shared.dockClickBehavior = behavior
        dockFallbackSwitch.isEnabled = (behavior == .minimizeWindows)
    }

    @objc private func dockFallbackChanged() {
        AppSettings.shared.dockClickFallbackToHide = (dockFallbackSwitch.state == .on)
    }

    @objc private func addDockExcludedAppClicked() {
        guard let picked = pickAppViaPanel(title: L("选择要排除的应用", "Choose Application to Exclude")) else { return }
        let entry = DockClickExcludedApp(name: picked.name, bundleIdentifier: picked.bundleID, path: picked.path)
        var current = AppSettings.shared.dockClickExcludedApps
        if !current.contains(where: { $0.id == entry.id }) {
            current.append(entry)
            AppSettings.shared.dockClickExcludedApps = current
            rebuildDockExcludedList()
        }
    }

    @objc private func removeDockExcludedApp(_ sender: NSButton) {
        var current = AppSettings.shared.dockClickExcludedApps
        guard current.indices.contains(sender.tag) else { return }
        current.remove(at: sender.tag)
        AppSettings.shared.dockClickExcludedApps = current
        rebuildDockExcludedList()
    }

    // MARK: - Actions: Input Source

    @objc private func inputAutoSwitchChanged() {
        AppSettings.shared.appInputSourceAutoSwitchEnabled = (inputAutoSwitch.state == .on)
        AppInputSourceService.shared.syncRunningState()
    }

    @objc private func inputIndicatorChanged() {
        let on = (inputIndicatorSwitch.state == .on)
        AppSettings.shared.appInputSourceShowIndicator = on
        inputPositionPopup.isEnabled = on
    }

    @objc private func inputPositionChanged() {
        let idx = inputPositionPopup.indexOfSelectedItem
        guard InputSourceIndicatorPosition.allCases.indices.contains(idx) else { return }
        AppSettings.shared.appInputSourceIndicatorPosition = InputSourceIndicatorPosition.allCases[idx]
    }

    @objc private func previewIndicatorClicked() {
        AppInputSourceService.shared.previewIndicator()
    }

    @objc private func restoreDefaultInputRulesClicked() {
        cachedInputSources = AppInputSourceService.shared.availableInputSources()
        AppInputSourceService.shared.restoreDefaultRules()
        rebuildInputRulesList()
    }

    @objc private func showRunningAppsMenu(_ sender: NSButton) {
        let existingIDs = Set(AppSettings.shared.appInputSourceRules.map(\.id))
        let running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> (name: String, bundleID: String, path: String?)? in
                guard let bid = app.bundleIdentifier, !bid.isEmpty else { return nil }
                guard !existingIDs.contains(bid.lowercased()) else { return nil }
                return (app.localizedName ?? bid, bid, app.bundleURL?.path)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        let menu = NSMenu()
        if running.isEmpty {
            let empty = NSMenuItem(title: L("没有可添加的运行中应用", "No remaining running apps"), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            for app in running {
                let item = NSMenuItem(title: app.name, action: #selector(pickRunningAppForInputRule(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = [app.bundleID, app.name, app.path ?? ""]
                if let path = app.path {
                    let icon = FileIconCache.shared.icon(forPath: path, pointSize: 16)
                    item.image = icon
                }
                menu.addItem(item)
            }
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func pickRunningAppForInputRule(_ sender: NSMenuItem) {
        guard let arr = sender.representedObject as? [String], arr.count >= 2 else { return }
        let path = arr.count >= 3 && !arr[2].isEmpty ? arr[2] : nil
        appendInputRule(bundleID: arr[0], appName: arr[1], appPath: path)
    }

    @objc private func addInputRuleFromPanelClicked() {
        guard let picked = pickAppViaPanel(title: L("选择要配置输入法的应用", "Choose Application for Input Source Rule")),
              let bundleID = picked.bundleID, !bundleID.isEmpty else {
            return
        }
        appendInputRule(bundleID: bundleID, appName: picked.name, appPath: picked.path)
    }

    private func appendInputRule(bundleID: String, appName: String, appPath: String?) {
        var rules = AppSettings.shared.appInputSourceRules
        guard !rules.contains(where: { $0.id == bundleID.lowercased() }) else { return }

        let defaultSource = AppInputSourceService.shared.currentInputSource()
            ?? cachedInputSources.first
            ?? SystemInputSource(id: "com.apple.keylayout.ABC", localizedName: "ABC", isASCII: true)

        rules.append(AppInputSourceRule(
            bundleIdentifier: bundleID,
            appName: appName,
            appPath: appPath,
            inputSourceID: defaultSource.id,
            inputSourceName: defaultSource.localizedName
        ))
        AppSettings.shared.appInputSourceRules = rules
        rebuildInputRulesList()
    }

    @objc private func inputRuleSourceChanged(_ sender: NSPopUpButton) {
        var rules = AppSettings.shared.appInputSourceRules
        guard rules.indices.contains(sender.tag),
              let selectedID = sender.selectedItem?.representedObject as? String else {
            return
        }
        let selectedName = sender.selectedItem?.title ?? selectedID
        rules[sender.tag].inputSourceID = selectedID
        rules[sender.tag].inputSourceName = selectedName
        AppSettings.shared.appInputSourceRules = rules
    }

    @objc private func removeInputRule(_ sender: NSButton) {
        var rules = AppSettings.shared.appInputSourceRules
        guard rules.indices.contains(sender.tag) else { return }
        rules.remove(at: sender.tag)
        AppSettings.shared.appInputSourceRules = rules
        rebuildInputRulesList()
    }

    // MARK: - Helpers

    private func pickAppViaPanel(title: String) -> (name: String, bundleID: String?, path: String)? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return nil }

        let bundle = Bundle(url: url)
        let bid = bundle?.bundleIdentifier
        let name = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        return (name, bid, url.path)
    }
}

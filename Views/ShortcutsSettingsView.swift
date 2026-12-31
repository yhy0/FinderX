import AppKit
import Foundation

/// Owns the search, window, and shortcut controls; navigation mounts each group once.
@MainActor
final class ShortcutsSettingsView: NSObject {
    // Each group is mounted once by the Settings navigation controller.
    let search = NSStackView()
    let shortcuts = NSStackView()
    let windows = NSStackView()
    private(set) var windowShortcutsDisclosure: SettingsDisclosureView?
    private(set) var clipboardSectionHeader: NSView?

    // MARK: - 1. 聚焦搜索与命令面板
    private let spotlightHotKeySwitch = NSSwitch()
    private let spotlightShortcutRecorder = ClipboardShortcutRecorderButton()
    private let directoryUsageSwitch=NSSwitch()
    private let githubAliasField=NSTextField(string:"gh")
    private let googleAliasField=NSTextField(string:"g")
    private let clipboardAliasField=NSTextField(string:"cb")
    private let cleanAliasField=NSTextField(string:"clean")
    private let removeAliasField=NSTextField(string:"remove")
    private let aliasFeedback=NSTextField(labelWithString:"")

    // MARK: - 2. 剪贴板历史
    private let clipboardShortcutRecorder = ClipboardShortcutRecorderButton()
    private let clipboardQuickPastePopup = NSPopUpButton()

    // MARK: - 3. 窗口管理（分屏与排布）
    private let windowMgmtSwitch = NSSwitch()
    private let linkedDividerSwitch = NSSwitch()
    private let windowMgmtStatusLabel = NSTextField(wrappingLabelWithString: "")
    private let windowMgmtPermissionBtn = NSButton()
    private var windowShortcutRecorders: [WindowSnapAction: ClipboardShortcutRecorderButton] = [:]
    private let resetWindowShortcutsBtn = NSButton()

    override init() {
        super.init()
        setupUI()
        syncFromSettings()
        NotificationCenter.default.addObserver(
            self, selector: #selector(syncFromSettings), name: NSApplication.didBecomeActiveNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(relevantSettingsDidChange(_:)), name: .appSettingsDidChange, object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func setupUI() {
        for stack in [search, shortcuts, windows] {
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 12
        }
        setupSpotlightSection(search)
        setupClipboardSection(shortcuts)
        setupWindowManagementSection(windows)
        setupBuiltinReferenceSection(shortcuts)
        for stack in [search, shortcuts, windows] { SettingsUI.applySectionSpacing(to: stack) }
    }

    // MARK: - Category 1: 聚焦搜索与命令面板

    private func setupSpotlightSection(_ stack: NSStackView) {
        stack.addArrangedSubview(SettingsUI.makeSectionHeader(L("聚焦搜索与命令面板", "Spotlight & Command Palette")))

        spotlightHotKeySwitch.target = self
        spotlightHotKeySwitch.action = #selector(spotlightHotKeyEnabledChanged)

        let openNowBtn = NSButton(title: L("立即呼出", "Open Now"), target: self, action: #selector(openSpotlightPaletteClicked))
        openNowBtn.bezelStyle = .rounded

        let enableControls = NSStackView(views: [openNowBtn, spotlightHotKeySwitch])
        enableControls.orientation = .horizontal
        enableControls.alignment = .centerY
        enableControls.spacing = 10

        spotlightShortcutRecorder.onShortcutRecorded = { newShortcut in
            AppSettings.shared.spotlightHotKey = newShortcut
        }
        let resetBtn = NSButton(title: L("恢复默认", "Reset"), target: self, action: #selector(resetSpotlightShortcutClicked))
        resetBtn.bezelStyle = .rounded

        let shortcutControls = NSStackView(views: [spotlightShortcutRecorder, resetBtn])
        shortcutControls.orientation = .horizontal
        shortcutControls.alignment = .centerY
        shortcutControls.spacing = 8

        let card = SettingsUI.makeCard(rows: [
            SettingsUI.makeRow(
                title: L("启用全局快捷键呼出命令面板", "Enable Global Command Palette Hotkey"),
                subtitle: L("保留系统原生 ⌘ + Space 不冲突，任意应用内一键搜索文件、应用、计算换算、进程/端口与窗口分屏", "Leaves macOS ⌘ + Space untouched; search files, apps, calculator, processes & window snap anywhere"),
                control: enableControls
            ),
            SettingsUI.makeRow(
                title: L("全局呼出快捷键", "Global Toggle Shortcut"),
                subtitle: L("默认 ⌥ + Space（Option + 空格），点击右侧按钮可自由录制修改", "Default ⌥ + Space; click to record any custom shortcut"),
                control: shortcutControls
            )
        ])
        stack.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        directoryUsageSwitch.target=self
        directoryUsageSwitch.action=#selector(directoryUsageChanged)
        let clearHistory=NSButton(title:L("清空记录","Clear History"),target:self,action:#selector(clearDirectoryUsage))
        clearHistory.bezelStyle = .rounded
        let historyControls=NSStackView(views:[clearHistory,directoryUsageSwitch])
        historyControls.orientation = .horizontal;historyControls.alignment = .centerY;historyControls.spacing=8
        for (field,label) in [(githubAliasField,"GitHub"),(googleAliasField,"Google"),
                              (clipboardAliasField,L("剪贴板","Clipboard")),(cleanAliasField,L("垃圾清理","Junk Cleanup")),
                              (removeAliasField,L("应用卸载","App Uninstaller"))] {
            field.placeholderString=L("停用","Off")
            field.setAccessibilityLabel(label+L(" 搜索别名"," Search Alias"))
            field.font = .monospacedSystemFont(ofSize:13,weight:.regular)
            field.widthAnchor.constraint(equalToConstant:92).isActive=true
            field.target=self;field.action=#selector(saveWebSearchAliases)
        }
        let save=NSButton(title:L("保存","Save"),target:self,action:#selector(saveWebSearchAliases))
        save.bezelStyle = .rounded
        aliasFeedback.font = .systemFont(ofSize:11)
        aliasFeedback.textColor = .secondaryLabelColor
        let aliasControls=NSStackView(views:[save,aliasFeedback])
        aliasControls.orientation = .horizontal;aliasControls.alignment = .centerY;aliasControls.spacing=8
        let suggestions=SettingsUI.makeCard(rows:[
            SettingsUI.makeRow(title:L("常用目录优先","Prioritize Frequently Opened Folders"),
                subtitle:L("仅在本机记录明确打开的目录，关闭会清空记录；名称相关性始终优先","Learn explicit folder visits locally; disabling clears history. Filename relevance stays first."),control:historyControls),
            SettingsUI.makeRow(title:L("GitHub 搜索别名","GitHub Search Alias"),
                subtitle:L("例如 gh FinderX，回车用默认浏览器搜索仓库","For example gh FinderX, then Return to search repositories"),control:githubAliasField),
            SettingsUI.makeRow(title:L("Google 搜索别名","Google Search Alias"),
                subtitle:L("例如 g SwiftUI，回车用默认浏览器搜索","For example g SwiftUI, then Return to search"),control:googleAliasField),
            SettingsUI.makeRow(title:L("剪贴板搜索别名","Clipboard Search Alias"),
                subtitle:L("例如 cb 关键词，在聚焦中搜索剪贴板历史；只输入别名列出最近记录","For example cb keyword, to search clipboard history in Spotlight; the alias alone lists recent items"),control:clipboardAliasField),
            SettingsUI.makeRow(title:L("垃圾清理别名","Junk Cleanup Alias"),
                subtitle:L("例如 clean 缓存，在聚焦中显示「垃圾清理」入口，回车只打开页面，不会自动清理","For example clean cache, to show the Junk Cleanup entry in Spotlight; Return only opens the page and never cleans"),control:cleanAliasField),
            SettingsUI.makeRow(title:L("应用卸载别名","App Uninstaller Alias"),
                subtitle:L("例如 remove Safari，在聚焦中显示「应用卸载」入口，回车只打开页面，不会自动卸载","For example remove Safari, to show the App Uninstaller entry in Spotlight; Return only opens the page and never uninstalls"),control:removeAliasField),
            SettingsUI.makeRow(title:L("聚焦快捷前缀","Spotlight Prefixes"),
                subtitle:L("别名可自定义，清空即停用，别名之间不能重复；输入时不联网","Customize aliases or leave empty to disable; aliases must be distinct. Typing never sends a network request."),control:aliasControls)
        ])
        stack.addArrangedSubview(suggestions)
        suggestions.widthAnchor.constraint(equalTo:stack.widthAnchor).isActive=true
    }

    // MARK: - Category 2: 剪贴板历史

    private func setupClipboardSection(_ stack: NSStackView) {
        let header = SettingsUI.makeSectionHeader(L("剪贴板历史", "Clipboard History"))
        clipboardSectionHeader = header
        stack.addArrangedSubview(header)

        clipboardShortcutRecorder.onShortcutRecorded = { newShortcut in
            AppSettings.shared.clipboardHotKey = newShortcut
        }
        let resetKeyBtn = NSButton(title: L("恢复默认", "Reset"), target: self, action: #selector(resetClipboardShortcutClicked))
        resetKeyBtn.bezelStyle = .rounded

        let shortcutControls = NSStackView(views: [clipboardShortcutRecorder, resetKeyBtn])
        shortcutControls.orientation = .horizontal
        shortcutControls.alignment = .centerY
        shortcutControls.spacing = 8

        for mod in ClipboardQuickPasteModifier.allCases {
            clipboardQuickPastePopup.addItem(withTitle: mod.title)
        }
        clipboardQuickPastePopup.target = self
        clipboardQuickPastePopup.action = #selector(clipboardQuickPasteChanged)

        let card = SettingsUI.makeCard(rows: [
            SettingsUI.makeRow(
                title: L("呼出 / 隐藏剪贴板抽屉", "Toggle Clipboard Drawer"),
                subtitle: L("全局快捷键，默认 ⌘⇧V，任意应用内可用", "Global hotkey (default ⌘⇧V), works in any app"),
                control: shortcutControls
            ),
            SettingsUI.makeRow(
                title: L("快速粘贴前 9 条修饰键", "Quick Paste Modifier (1–9)"),
                subtitle: L("抽屉打开时按下修饰键 + 数字键 1–9 立即粘贴对应卡片", "Press modifier + 1–9 while drawer is open to paste immediately"),
                control: clipboardQuickPastePopup
            )
        ])
        stack.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    // MARK: - Category 3: 窗口管理（分屏与排布）

    private func setupWindowManagementSection(_ stack: NSStackView) {
        stack.addArrangedSubview(SettingsUI.makeSectionHeader(L("窗口管理（分屏与排布）", "Window Management")))

        windowMgmtSwitch.target = self
        windowMgmtSwitch.action = #selector(windowMgmtEnabledChanged)

        windowMgmtStatusLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        windowMgmtStatusLabel.textColor = .secondaryLabelColor
        SettingsUI.configureWrappingLabel(windowMgmtStatusLabel)
        windowMgmtPermissionBtn.title = L("打开辅助功能设置…", "Open Accessibility…")
        windowMgmtPermissionBtn.bezelStyle = .rounded
        windowMgmtPermissionBtn.target = self
        windowMgmtPermissionBtn.action = #selector(openAccessibilityClicked)

        resetWindowShortcutsBtn.title = L("恢复全部默认", "Reset All")
        resetWindowShortcutsBtn.bezelStyle = .rounded
        resetWindowShortcutsBtn.controlSize = .small
        resetWindowShortcutsBtn.target = self
        resetWindowShortcutsBtn.action = #selector(resetWindowShortcutsClicked)

        let topControls = NSStackView(views: [resetWindowShortcutsBtn, windowMgmtSwitch])
        topControls.orientation = .horizontal
        topControls.alignment = .centerY
        topControls.spacing = 10

        let enabledRow = SettingsUI.makeRow(
            title: L("启用全局窗口分屏与快捷键", "Enable Global Window Snapping Shortcuts"),
            subtitle: L("原生替代 Magnet / Rectangle：支持半屏、四分屏、居中、最大化、跨屏移动及与 Finder X 一键左右并排，所有快捷键均支持点击自由录制", "Snap any window into halves, quarters, center, maximize, across displays, or side-by-side with Finder X — click any shortcut to record"),
            control: topControls
        )
        let enabledGroup = NSStackView(views: [enabledRow, windowMgmtStatusLabel, windowMgmtPermissionBtn])
        enabledGroup.orientation = .vertical
        enabledGroup.alignment = .leading
        enabledGroup.spacing = 6
        enabledGroup.detachesHiddenViews = true
        enabledRow.widthAnchor.constraint(equalTo: enabledGroup.widthAnchor).isActive = true
        windowMgmtStatusLabel.widthAnchor.constraint(lessThanOrEqualTo: enabledGroup.widthAnchor).isActive = true

        linkedDividerSwitch.target = self
        linkedDividerSwitch.action = #selector(linkedDividerEnabledChanged)
        let linkedDividerRow = SettingsUI.makeRow(
            title: L("液态玻璃联动分割桥", "Liquid Glass Split Divider Bridge"),
            subtitle: L("在相邻分屏窗口之间显示液态玻璃连接桥，拖动可双向联动缩放，支持 50/50 吸附与双击等分", "Show a Liquid Glass bridge between adjacent tiled windows for bidirectional linked resize, 50/50 snap, and double-click equalize"),
            control: linkedDividerSwitch
        )

        let masterCard = SettingsUI.makeCard(rows: [enabledGroup, linkedDividerRow])
        stack.addArrangedSubview(masterCard)
        masterCard.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        var rows: [NSView] = []
        windowShortcutRecorders.removeAll()
        for action in WindowSnapAction.allCases {
            let recorder = ClipboardShortcutRecorderButton()
            recorder.onShortcutRecorded = { newShortcut in
                AppSettings.shared.setWindowManagementShortcut(newShortcut, for: action)
                WindowManagementService.shared.reloadHotKeys()
            }
            windowShortcutRecorders[action] = recorder
            rows.append(SettingsUI.makeRow(
                title: action.title,
                subtitle: action.subtitle,
                control: recorder
            ))
        }

        let disclosure = SettingsDisclosureView(
            title: L("自定义窗口分屏快捷键", "Customize Window Snapping Shortcuts"),
            content: SettingsUI.makeCard(rows: rows)
        )
        windowShortcutsDisclosure = disclosure
        stack.addArrangedSubview(disclosure)
        disclosure.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    // MARK: - Category 4: 文件浏览与暂存架内置快捷键一览

    private func setupBuiltinReferenceSection(_ stack: NSStackView) {
        stack.addArrangedSubview(SettingsUI.makeSectionHeader(L("文件浏览与暂存架（内置快捷键）", "File Browsing & Shelf (Built-in)")))

        let entries: [(String, String, String)] = [
            (L("快速预览选中文件", "Quick Preview Selected File"), L("文件列表、暂存架、剪贴板与聚焦搜索均通用", "Works across file list, File Shelf, Clipboard & Spotlight"), "Space"),
            (L("呼出 / 隐藏文件暂存架", "Toggle File Shelf"), L("也可通过拖文件碰屏边或快速左右晃动唤起", "Also triggered by edge-drag or quick horizontal shake"), "⌥⇧S"),
            (L("在默认终端打开当前目录", "Open Current Folder in Terminal"), L("可在「快捷启动」页更换终端应用", "Configure terminal app in Quick Launch"), "⌘T"),
            (L("在默认编辑器打开", "Open in Editor"), L("可在「快捷启动」页更换代码编辑器", "Configure editor app in Quick Launch"), "⌘E"),
            (L("显示 / 隐藏隐藏文件", "Toggle Hidden Files"), L("立即切换点文件（.开头）可见性", "Instantly toggles dotfiles visibility"), "⌘⇧H")
        ]

        let rows: [NSView] = entries.map { title, subtitle, badge in
            let pill = NSTextField(labelWithString: " \(badge) ")
            pill.font = .monospacedSystemFont(ofSize: 11.5, weight: .semibold)
            pill.textColor = .secondaryLabelColor
            pill.alignment = .center
            pill.wantsLayer = true
            pill.layer?.cornerRadius = 6
            pill.layer?.cornerCurve = .continuous
            pill.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
            pill.setContentHuggingPriority(.required, for: .horizontal)
            return SettingsUI.makeRow(title: title, subtitle: subtitle, control: pill)
        }

        let card = SettingsUI.makeCard(rows: rows)
        stack.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    // MARK: - Sync

    @objc private func relevantSettingsDidChange(_ note: Notification) {
        guard note.affectsSettingsDomain(.spotlight, .clipboard, .language) else { return }
        syncFromSettings()
    }

    @objc func syncFromSettings() {
        let s = AppSettings.shared

        spotlightHotKeySwitch.state = s.spotlightGlobalHotKeyEnabled ? .on : .off
        spotlightShortcutRecorder.shortcut = s.spotlightHotKey
        spotlightShortcutRecorder.isEnabled = s.spotlightGlobalHotKeyEnabled
        directoryUsageSwitch.state=DirectoryUsageStore.shared.isEnabled ? .on:.off
        githubAliasField.stringValue=s.spotlightGitHubSearchAlias
        googleAliasField.stringValue=s.spotlightGoogleSearchAlias
        clipboardAliasField.stringValue=s.spotlightClipboardSearchAlias
        cleanAliasField.stringValue=s.spotlightCleanSearchAlias
        removeAliasField.stringValue=s.spotlightRemoveSearchAlias

        clipboardShortcutRecorder.shortcut = s.clipboardHotKey
        if let idx = ClipboardQuickPasteModifier.allCases.firstIndex(of: s.clipboardQuickPasteModifier) {
            clipboardQuickPastePopup.selectItem(at: idx)
        }

        windowMgmtSwitch.state = s.windowManagementEnabled ? .on : .off
        linkedDividerSwitch.state = s.linkedWindowDividerEnabled ? .on : .off
        linkedDividerSwitch.isEnabled = s.windowManagementEnabled
        resetWindowShortcutsBtn.isEnabled = s.windowManagementEnabled
        for action in WindowSnapAction.allCases {
            if let recorder = windowShortcutRecorders[action] {
                recorder.shortcut = s.windowManagementShortcut(for: action)
                recorder.isEnabled = s.windowManagementEnabled
            }
        }
        updateWindowMgmtStatus()
    }

    private func updateWindowMgmtStatus() {
        let enabled = AppSettings.shared.windowManagementEnabled
        windowMgmtStatusLabel.isHidden = !enabled
        windowMgmtPermissionBtn.isHidden = true
        guard enabled else { return }
        if !PermissionManager.isGranted(.accessibility) {
            windowMgmtStatusLabel.stringValue = L("需要辅助功能权限才能调整其他应用的窗口位置与大小。", "Accessibility permission is required to resize and move other apps' windows.")
            windowMgmtStatusLabel.textColor = .systemOrange
            windowMgmtPermissionBtn.isHidden = false
        } else {
            windowMgmtStatusLabel.stringValue = L("辅助功能已授权，全局分屏快捷键与命令面板窗口操作已就绪。", "Accessibility granted — global snapping shortcuts and palette actions ready.")
            windowMgmtStatusLabel.textColor = .systemGreen
        }
    }

    // MARK: - Actions

    @objc private func spotlightHotKeyEnabledChanged() {
        let on = (spotlightHotKeySwitch.state == .on)
        AppSettings.shared.spotlightGlobalHotKeyEnabled = on
        spotlightShortcutRecorder.isEnabled = on
    }

    @objc private func directoryUsageChanged() {
        DirectoryUsageStore.shared.setEnabled(directoryUsageSwitch.state == .on)
    }
    @objc private func clearDirectoryUsage() {
        let alert=NSAlert()
        alert.messageText=L("清空常用目录记录？","Clear frequently opened folders?")
        alert.informativeText=L("仅清空排序使用记录，不会删除任何文件或目录。","Only local ranking history is removed. No files or folders are deleted.")
        alert.addButton(withTitle:L("清空记录","Clear History"))
        alert.addButton(withTitle:L("取消","Cancel"))
        if let window=search.window {
            alert.beginSheetModal(for:window){response in
                if response == .alertFirstButtonReturn {MainActor.assumeIsolated{DirectoryUsageStore.shared.clear()}}
            }
        }
    }
    @objc private func saveWebSearchAliases() {
        if AppSettings.shared.setSpotlightSearchAliases(github:githubAliasField.stringValue,google:googleAliasField.stringValue,
            clipboard:clipboardAliasField.stringValue,clean:cleanAliasField.stringValue,remove:removeAliasField.stringValue) {
            aliasFeedback.stringValue=L("已保存","Saved")
            aliasFeedback.textColor = .secondaryLabelColor
            githubAliasField.stringValue=AppSettings.shared.spotlightGitHubSearchAlias
            googleAliasField.stringValue=AppSettings.shared.spotlightGoogleSearchAlias
            clipboardAliasField.stringValue=AppSettings.shared.spotlightClipboardSearchAlias
            cleanAliasField.stringValue=AppSettings.shared.spotlightCleanSearchAlias
            removeAliasField.stringValue=AppSettings.shared.spotlightRemoveSearchAlias
        } else {
            aliasFeedback.stringValue=L("别名无效或重复","Invalid or duplicate alias")
            aliasFeedback.textColor = .systemRed
        }
    }

    @objc private func resetSpotlightShortcutClicked() {
        AppSettings.shared.spotlightHotKey = .defaultSpotlightShortcut
        spotlightShortcutRecorder.shortcut = AppSettings.shared.spotlightHotKey
    }

    @objc private func openSpotlightPaletteClicked() {
        SpotlightSearchPanel.shared.toggleGlobal()
    }

    @objc private func resetClipboardShortcutClicked() {
        AppSettings.shared.clipboardHotKey = .defaultDrawerShortcut
        clipboardShortcutRecorder.shortcut = AppSettings.shared.clipboardHotKey
    }

    @objc private func clipboardQuickPasteChanged() {
        let idx = clipboardQuickPastePopup.indexOfSelectedItem
        if ClipboardQuickPasteModifier.allCases.indices.contains(idx) {
            AppSettings.shared.clipboardQuickPasteModifier = ClipboardQuickPasteModifier.allCases[idx]
        }
    }

    @objc private func windowMgmtEnabledChanged() {
        let enabled = (windowMgmtSwitch.state == .on)
        AppSettings.shared.windowManagementEnabled = enabled
        linkedDividerSwitch.isEnabled = enabled
        resetWindowShortcutsBtn.isEnabled = enabled
        for recorder in windowShortcutRecorders.values {
            recorder.isEnabled = enabled
        }
        if enabled && !PermissionManager.isGranted(.accessibility) {
            _ = PermissionManager.requestAccessibilityPrompt()
        }
        WindowManagementService.shared.syncRunningState()
        updateWindowMgmtStatus()
    }

    @objc private func linkedDividerEnabledChanged() {
        AppSettings.shared.linkedWindowDividerEnabled = (linkedDividerSwitch.state == .on)
        WindowManagementService.shared.syncRunningState()
    }

    @objc private func resetWindowShortcutsClicked() {
        AppSettings.shared.resetWindowManagementShortcuts()
        WindowManagementService.shared.reloadHotKeys()
        let s = AppSettings.shared
        for action in WindowSnapAction.allCases {
            windowShortcutRecorders[action]?.shortcut = s.windowManagementShortcut(for: action)
        }
    }

    @objc private func openAccessibilityClicked() {
        PermissionManager.openSettings(for: .accessibility)
    }
}

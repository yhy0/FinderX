import AppKit
import Foundation
import UniformTypeIdentifiers

final class SettingsWindowController: NSWindowController {
    static let shared = SettingsWindowController()

    // Appearance (Material, Glass Translucency & Language)
    private let materialPopup = NSPopUpButton()
    private let translucencySlider = NSSlider(value: 0.55, minValue: 0.0, maxValue: 1.0, target: nil, action: nil)
    private let translucencyValueLabel = NSTextField(labelWithString: "55%")
    private let languagePopup = NSPopUpButton()

    // Quick launch (Terminal & Editor)
    private let terminalPopup = NSPopUpButton()
    private let editorPopup = NSPopUpButton()
    private var terminalOptions: [String] = []
    private var editorOptions: [String] = []

    // Habits & Display
    private let enterPopup = NSPopUpButton()
    private let backspacePopup = NSPopUpButton()
    private let confirmTrashSwitch = NSSwitch()
    private let calcSizeSwitch = NSSwitch()

    // Font settings
    private let fontFamilyPopup = NSPopUpButton()
    private let fontSizePopup = NSPopUpButton()
    private let fontWeightPopup = NSPopUpButton()
    private let fontPreviewLabel = NSTextField(labelWithString: "Finder X 字体预览 · Documents · 2026/12/02 · 128 MB")
    private var fontFamilies: [String] = []

    // Takeover & Permissions
    private let defaultViewerSwitch = NSSwitch()
    private let autoSwitchFinderSwitch = NSSwitch()
    private let fdaStatusIcon = NSImageView()
    private let fdaStatusLabel = NSTextField(labelWithString: "")

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 700),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = L("设置 - Finder X", "Settings - Finder X")
        window.minSize = NSSize(width: 560, height: 500)
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
        setupUI()
        syncFromSettings()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showSettings() {
        syncFromSettings()
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func setupUI() {
        guard let contentView = window?.contentView else { return }

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let mainStack = NSStackView()
        mainStack.orientation = .vertical
        mainStack.alignment = .leading
        mainStack.spacing = 18
        mainStack.edgeInsets = NSEdgeInsets(top: 20, left: 22, bottom: 22, right: 22)
        mainStack.translatesAutoresizingMaskIntoConstraints = false

        // 1. 外观、玻璃材质与语言
        mainStack.addArrangedSubview(makeSectionHeader(L("外观与玻璃材质", "Appearance & Glass")))

        for mat in AppBackgroundMaterial.allCases {
            materialPopup.addItem(withTitle: mat.title)
        }
        materialPopup.target = self
        materialPopup.action = #selector(materialChanged)

        translucencySlider.isContinuous = true
        translucencySlider.target = self
        translucencySlider.action = #selector(translucencyChanged)
        translucencySlider.widthAnchor.constraint(equalToConstant: 170).isActive = true

        translucencyValueLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        translucencyValueLabel.textColor = .secondaryLabelColor
        translucencyValueLabel.alignment = .right
        translucencyValueLabel.widthAnchor.constraint(equalToConstant: 38).isActive = true

        let sliderStack = NSStackView(views: [translucencySlider, translucencyValueLabel])
        sliderStack.orientation = .horizontal
        sliderStack.alignment = .centerY
        sliderStack.spacing = 8

        for lang in AppLanguage.allCases {
            languagePopup.addItem(withTitle: lang.displayName)
        }
        languagePopup.target = self
        languagePopup.action = #selector(languageChanged)

        let appearanceCard = makeCard(rows: [
            makeRow(
                title: L("窗口与侧边栏材质", "Window & Sidebar Material"),
                subtitle: L("macOS 26+ 支持原生液态玻璃，旧版 macOS 自动兼容毛玻璃", "Liquid Glass on macOS 26+, Classic Frosted Glass on macOS 13–15"),
                control: materialPopup
            ),
            makeRow(
                title: L("玻璃通透程度", "Glass Translucency"),
                subtitle: L("拖动实时调节侧边栏与四分区的通透度与对比度", "Adjust translucency and readability veil live"),
                control: sliderStack
            ),
            makeRow(
                title: L("界面语言 (Language)", "Interface Language"),
                subtitle: L("也可点击顶部工具栏地球图标一键切换中英文", "Also toggleable from the top toolbar globe button"),
                control: languagePopup
            )
        ])
        mainStack.addArrangedSubview(appearanceCard)
        appearanceCard.widthAnchor.constraint(equalTo: mainStack.widthAnchor, constant: -44).isActive = true

        // 2. 快捷启动（终端 & 编辑器）
        mainStack.addArrangedSubview(makeSectionHeader(L("快捷启动", "Quick Launch")))

        terminalPopup.target = self
        terminalPopup.action = #selector(terminalAppChanged)
        terminalPopup.widthAnchor.constraint(lessThanOrEqualToConstant: 280).isActive = true

        let pickTerminalBtn = NSButton(title: "...", target: self, action: #selector(pickCustomTerminalApp))
        pickTerminalBtn.bezelStyle = .rounded

        let terminalRight = NSStackView(views: [terminalPopup, pickTerminalBtn])
        terminalRight.orientation = .horizontal
        terminalRight.alignment = .centerY
        terminalRight.spacing = 6

        editorPopup.target = self
        editorPopup.action = #selector(editorAppChanged)
        editorPopup.widthAnchor.constraint(lessThanOrEqualToConstant: 280).isActive = true

        let pickEditorBtn = NSButton(title: "...", target: self, action: #selector(pickCustomEditorApp))
        pickEditorBtn.bezelStyle = .rounded

        let editorRight = NSStackView(views: [editorPopup, pickEditorBtn])
        editorRight.orientation = .horizontal
        editorRight.alignment = .centerY
        editorRight.spacing = 6

        let launchCard = makeCard(rows: [
            makeRow(title: L("在终端打开", "Open in Terminal"), subtitle: L("快捷键 ⌘T，或点击顶部终端按钮", "Shortcut ⌘T or toolbar button"), control: terminalRight),
            makeRow(title: L("在编辑器打开", "Open in Editor"), subtitle: L("快捷键 ⌘E，或点击顶部编辑器按钮", "Shortcut ⌘E or toolbar button"), control: editorRight)
        ])
        mainStack.addArrangedSubview(launchCard)
        launchCard.widthAnchor.constraint(equalTo: mainStack.widthAnchor, constant: -44).isActive = true

        // 3. 字体
        mainStack.addArrangedSubview(makeSectionHeader(L("字体", "Typography")))

        fontFamilies = NSFontManager.shared.availableFontFamilies.sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
        fontFamilyPopup.addItem(withTitle: L("系统默认", "System Default"))
        for family in fontFamilies {
            fontFamilyPopup.addItem(withTitle: family)
        }
        fontFamilyPopup.target = self
        fontFamilyPopup.action = #selector(fontFamilyChanged)
        fontFamilyPopup.widthAnchor.constraint(lessThanOrEqualToConstant: 220).isActive = true

        for size in AppSettings.availableFontSizes {
            fontSizePopup.addItem(withTitle: "\(Int(size)) pt")
        }
        fontSizePopup.target = self
        fontSizePopup.action = #selector(fontSizeChanged)

        for weight in AppFontWeight.allCases {
            fontWeightPopup.addItem(withTitle: weight.title)
        }
        fontWeightPopup.target = self
        fontWeightPopup.action = #selector(fontWeightChanged)

        let resetFontBtn = NSButton(title: L("恢复默认字体", "Reset Font"), target: self, action: #selector(resetFontClicked))
        resetFontBtn.bezelStyle = .rounded

        fontPreviewLabel.textColor = .labelColor
        fontPreviewLabel.lineBreakMode = .byTruncatingTail

        let previewRow = NSStackView(views: [fontPreviewLabel, NSView(), resetFontBtn])
        previewRow.orientation = .horizontal
        previewRow.alignment = .centerY
        previewRow.spacing = 10

        let fontCard = makeCard(rows: [
            makeRow(title: L("系统字体", "Font Family"), subtitle: L("从已安装的 macOS 系统字体中选择", "Choose from installed macOS fonts"), control: fontFamilyPopup),
            makeRow(title: L("字体大小", "Font Size"), subtitle: L("实时调整文件列表与侧边栏字号及行高", "Adjusts list & sidebar font size and row height"), control: fontSizePopup),
            makeRow(title: L("字重", "Font Weight"), subtitle: L("细体 / 常规 / 中等 / 半粗 / 粗体", "Light / Regular / Medium / Semibold / Bold"), control: fontWeightPopup),
            previewRow
        ])
        mainStack.addArrangedSubview(fontCard)
        fontCard.widthAnchor.constraint(equalTo: mainStack.widthAnchor, constant: -44).isActive = true

        // 4. 使用习惯
        mainStack.addArrangedSubview(makeSectionHeader(L("使用习惯", "Behavior")))

        for action in EnterKeyAction.allCases {
            enterPopup.addItem(withTitle: action.title)
        }
        enterPopup.target = self
        enterPopup.action = #selector(enterActionChanged)

        for action in BackspaceKeyAction.allCases {
            backspacePopup.addItem(withTitle: action.title)
        }
        backspacePopup.target = self
        backspacePopup.action = #selector(backspaceActionChanged)

        confirmTrashSwitch.target = self
        confirmTrashSwitch.action = #selector(confirmTrashChanged)

        let habitCard = makeCard(rows: [
            makeRow(title: L("按下 Enter", "Press Enter"), subtitle: nil, control: enterPopup),
            makeRow(title: L("按下 Backspace", "Press Backspace"), subtitle: L("删除默认移到废纸篓，不会直接彻底抹除", "Moves to Trash safely"), control: backspacePopup),
            makeRow(title: L("删除前弹窗确认", "Confirm Before Trash"), subtitle: L("执行移到废纸篓前先弹出确认提示", "Show confirmation dialog before trashing"), control: confirmTrashSwitch)
        ])
        mainStack.addArrangedSubview(habitCard)
        habitCard.widthAnchor.constraint(equalTo: mainStack.widthAnchor, constant: -44).isActive = true

        // 5. 显示与计算
        mainStack.addArrangedSubview(makeSectionHeader(L("显示与计算", "Display & Calculation")))

        calcSizeSwitch.target = self
        calcSizeSwitch.action = #selector(calcSizeChanged)

        let warningLabel = NSTextField(labelWithString: L("“可能会影响浏览速度，建议仅必要时开启”", "\"May affect browsing speed\""))
        warningLabel.font = .systemFont(ofSize: 12, weight: .medium)
        warningLabel.textColor = .systemOrange

        let sizeRightStack = NSStackView(views: [warningLabel, calcSizeSwitch])
        sizeRightStack.orientation = .horizontal
        sizeRightStack.alignment = .centerY
        sizeRightStack.spacing = 10

        let displayCard = makeCard(rows: [
            makeRow(title: L("计算所有大小", "Calculate All Sizes"), subtitle: L("后台异步计算并显示文件夹大小", "Compute folder sizes asynchronously"), control: sizeRightStack)
        ])
        mainStack.addArrangedSubview(displayCard)
        displayCard.widthAnchor.constraint(equalTo: mainStack.widthAnchor, constant: -44).isActive = true

        // 6. 接管原生访达
        mainStack.addArrangedSubview(makeSectionHeader(L("接管原生访达", "Default File Manager")))

        defaultViewerSwitch.target = self
        defaultViewerSwitch.action = #selector(defaultViewerChanged)

        autoSwitchFinderSwitch.target = self
        autoSwitchFinderSwitch.action = #selector(autoSwitchFinderChanged)

        let restoreButton = NSButton(title: L("一键恢复系统默认", "Restore Defaults"), target: self, action: #selector(restoreFinderDefaults))
        restoreButton.bezelStyle = .rounded

        let takeoverCard = makeCard(rows: [
            makeRow(title: L("设为系统默认文件浏览器 (NSFileViewer)", "Set as Default File Viewer (NSFileViewer)"), subtitle: L("浏览器“在访达中显示”或终端 open . 时自动拉起 Finder X", "Opens Finder X for Show in Finder / open ."), control: defaultViewerSwitch),
            makeRow(title: L("激活访达时自动切回 Finder X", "Auto-Switch from Finder"), subtitle: L("点击 Dock 原生访达时自动切到 Finder X（废纸篓除外）", "Switches to Finder X except for native Trash"), control: autoSwitchFinderSwitch),
            makeRow(title: L("恢复原生访达", "Restore Native Finder"), subtitle: L("随时可撤回所有接管设置，不影响系统稳定性", "Revert all takeover settings safely"), control: restoreButton)
        ])
        mainStack.addArrangedSubview(takeoverCard)
        takeoverCard.widthAnchor.constraint(equalTo: mainStack.widthAnchor, constant: -44).isActive = true

        // 7. 权限
        mainStack.addArrangedSubview(makeSectionHeader(L("权限", "Permissions")))

        fdaStatusIcon.translatesAutoresizingMaskIntoConstraints = false
        fdaStatusIcon.widthAnchor.constraint(equalToConstant: 18).isActive = true
        fdaStatusIcon.heightAnchor.constraint(equalToConstant: 18).isActive = true

        fdaStatusLabel.font = .systemFont(ofSize: 13, weight: .semibold)

        let fdaBadge = NSStackView(views: [fdaStatusIcon, fdaStatusLabel])
        fdaBadge.orientation = .horizontal
        fdaBadge.alignment = .centerY
        fdaBadge.spacing = 6

        let openFdaBtn = NSButton(title: L("前往系统设置授权...", "Open System Settings..."), target: self, action: #selector(openFDASettings))
        openFdaBtn.bezelStyle = .rounded

        let refreshFdaBtn = NSButton(title: L("刷新状态", "Refresh"), target: self, action: #selector(refreshFDAStatus))
        refreshFdaBtn.bezelStyle = .rounded

        let fdaButtons = NSStackView(views: [refreshFdaBtn, openFdaBtn])
        fdaButtons.orientation = .horizontal
        fdaButtons.spacing = 8

        let fdaTopRow = NSStackView(views: [fdaBadge, NSView(), fdaButtons])
        fdaTopRow.orientation = .horizontal
        fdaTopRow.alignment = .centerY

        let fdaDesc = NSTextField(wrappingLabelWithString: L(
            "如果您想通过 Finder X 完整管理隐私目录（如桌面、文稿、可移动卷宗、访达个人收藏与标签配置等），请在系统设置 → 隐私与安全性 →「完全磁盘访问权限」中添加并勾选 Finder X.app。",
            "To access protected folders (Desktop, Documents, external volumes, Finder favorites & tags), enable Finder X.app in System Settings → Privacy & Security → Full Disk Access."
        ))
        fdaDesc.font = .systemFont(ofSize: 12)
        fdaDesc.textColor = .secondaryLabelColor

        let fdaContent = NSStackView(views: [fdaTopRow, fdaDesc])
        fdaContent.orientation = .vertical
        fdaContent.alignment = .leading
        fdaContent.spacing = 10
        fdaTopRow.widthAnchor.constraint(equalTo: fdaContent.widthAnchor).isActive = true
        fdaDesc.widthAnchor.constraint(equalTo: fdaContent.widthAnchor).isActive = true

        let permCard = makeCard(rows: [fdaContent])
        mainStack.addArrangedSubview(permCard)
        permCard.widthAnchor.constraint(equalTo: mainStack.widthAnchor, constant: -44).isActive = true

        scroll.documentView = mainStack
        contentView.addSubview(scroll)

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: contentView.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),

            mainStack.widthAnchor.constraint(equalTo: scroll.widthAnchor)
        ])
    }

    private func populateAppPopup(_ popup: NSPopUpButton, options: [String], selectedPath: String) {
        popup.removeAllItems()
        for path in options {
            let item = NSMenuItem(title: path, action: nil, keyEquivalent: "")
            let icon = NSWorkspace.shared.icon(forFile: path)
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
            popup.menu?.addItem(item)
        }
        if let idx = options.firstIndex(of: selectedPath) {
            popup.selectItem(at: idx)
        } else if !options.isEmpty {
            popup.selectItem(at: 0)
        }
    }

    private func makeSectionHeader(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13, weight: .bold)
        label.textColor = .labelColor
        return label
    }

    private func makeCard(rows: [NSView]) -> NSView {
        let box = NSView()
        box.wantsLayer = true
        box.layer?.cornerRadius = 10
        box.layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.65).cgColor
        box.layer?.borderWidth = 1
        box.layer?.borderColor = NSColor.separatorColor.cgColor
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
                sep.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -28).isActive = true
                sep.leadingAnchor.constraint(equalTo: stack.leadingAnchor, constant: 14).isActive = true
            }
            let wrapper = NSView()
            wrapper.translatesAutoresizingMaskIntoConstraints = false
            row.translatesAutoresizingMaskIntoConstraints = false
            wrapper.addSubview(row)
            NSLayoutConstraint.activate([
                row.topAnchor.constraint(equalTo: wrapper.topAnchor, constant: 11),
                row.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor, constant: -11),
                row.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: 14),
                row.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor, constant: -14)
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

    private func makeRow(title: String, subtitle: String?, control: NSView) -> NSView {
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 13)
        titleLabel.textColor = .labelColor

        let leftStack = NSStackView(views: [titleLabel])
        leftStack.orientation = .vertical
        leftStack.alignment = .leading
        leftStack.spacing = 2

        if let sub = subtitle {
            let subLabel = NSTextField(labelWithString: sub)
            subLabel.font = .systemFont(ofSize: 11)
            subLabel.textColor = .secondaryLabelColor
            leftStack.addArrangedSubview(subLabel)
        }

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let row = NSStackView(views: [leftStack, spacer, control])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        return row
    }

    private func syncFromSettings() {
        let s = AppSettings.shared

        // Appearance
        if let matIdx = AppBackgroundMaterial.allCases.firstIndex(of: s.backgroundMaterial) {
            materialPopup.selectItem(at: matIdx)
        }
        translucencySlider.doubleValue = Double(s.glassTranslucency)
        translucencySlider.isEnabled = (s.backgroundMaterial != .solid)
        translucencyValueLabel.stringValue = "\(Int(round(s.glassTranslucency * 100)))%"

        if let langIdx = AppLanguage.allCases.firstIndex(of: s.language) {
            languagePopup.selectItem(at: langIdx)
        }

        // Quick launch apps
        terminalOptions = AppSettings.installedApps(from: AppSettings.knownTerminalPaths, ensuring: s.terminalAppPath)
        populateAppPopup(terminalPopup, options: terminalOptions, selectedPath: s.terminalAppPath)

        editorOptions = AppSettings.installedApps(from: AppSettings.knownEditorPaths, ensuring: s.editorAppPath)
        populateAppPopup(editorPopup, options: editorOptions, selectedPath: s.editorAppPath)

        // Font controls
        if s.fontFamilyName.isEmpty {
            fontFamilyPopup.selectItem(at: 0)
        } else if let famIdx = fontFamilies.firstIndex(of: s.fontFamilyName) {
            fontFamilyPopup.selectItem(at: famIdx + 1)
        } else {
            fontFamilyPopup.selectItem(at: 0)
        }

        if let sizeIdx = AppSettings.availableFontSizes.firstIndex(of: s.fontSize) {
            fontSizePopup.selectItem(at: sizeIdx)
        } else {
            fontSizePopup.selectItem(at: 2)
        }

        if let weightIdx = AppFontWeight.allCases.firstIndex(of: s.fontWeight) {
            fontWeightPopup.selectItem(at: weightIdx)
        }

        updateFontPreview()

        // Habits & others
        if let idx = EnterKeyAction.allCases.firstIndex(of: s.enterKeyAction) {
            enterPopup.selectItem(at: idx)
        }
        if let idx = BackspaceKeyAction.allCases.firstIndex(of: s.backspaceKeyAction) {
            backspacePopup.selectItem(at: idx)
        }
        confirmTrashSwitch.state = s.confirmBeforeTrash ? .on : .off
        calcSizeSwitch.state = s.calculateFolderSizes ? .on : .off
        defaultViewerSwitch.state = s.isDefaultFileViewer() ? .on : .off
        autoSwitchFinderSwitch.state = s.autoSwitchFromFinder ? .on : .off
        refreshFDAStatus()
    }

    private func updateFontPreview() {
        fontPreviewLabel.font = AppSettings.shared.listFont()
    }

    // MARK: - Actions

    @objc private func materialChanged() {
        let idx = materialPopup.indexOfSelectedItem
        if idx >= 0 && idx < AppBackgroundMaterial.allCases.count {
            AppSettings.shared.backgroundMaterial = AppBackgroundMaterial.allCases[idx]
            translucencySlider.isEnabled = (AppSettings.shared.backgroundMaterial != .solid)
        }
    }

    @objc private func translucencyChanged() {
        let val = CGFloat(translucencySlider.doubleValue)
        translucencyValueLabel.stringValue = "\(Int(round(val * 100)))%"
        AppSettings.shared.glassTranslucency = val
    }

    @objc private func languageChanged() {
        let idx = languagePopup.indexOfSelectedItem
        if idx >= 0 && idx < AppLanguage.allCases.count {
            AppSettings.shared.language = AppLanguage.allCases[idx]
        }
    }

    @objc private func terminalAppChanged() {
        let idx = terminalPopup.indexOfSelectedItem
        if idx >= 0 && idx < terminalOptions.count {
            AppSettings.shared.terminalAppPath = terminalOptions[idx]
        }
    }

    @objc private func editorAppChanged() {
        let idx = editorPopup.indexOfSelectedItem
        if idx >= 0 && idx < editorOptions.count {
            AppSettings.shared.editorAppPath = editorOptions[idx]
        }
    }

    @objc private func pickCustomTerminalApp() {
        pickApplication(title: L("选择默认终端应用", "Choose Terminal App")) { [weak self] path in
            AppSettings.shared.terminalAppPath = path
            self?.syncFromSettings()
        }
    }

    @objc private func pickCustomEditorApp() {
        pickApplication(title: L("选择默认编辑器应用", "Choose Editor App")) { [weak self] path in
            AppSettings.shared.editorAppPath = path
            self?.syncFromSettings()
        }
    }

    private func pickApplication(title: String, onPicked: @escaping (String) -> Void) {
        let panel = NSOpenPanel()
        panel.title = title
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            onPicked(url.path)
        }
    }

    @objc private func fontFamilyChanged() {
        let idx = fontFamilyPopup.indexOfSelectedItem
        if idx <= 0 {
            AppSettings.shared.fontFamilyName = ""
        } else if idx - 1 < fontFamilies.count {
            AppSettings.shared.fontFamilyName = fontFamilies[idx - 1]
        }
        updateFontPreview()
    }

    @objc private func fontSizeChanged() {
        let idx = fontSizePopup.indexOfSelectedItem
        if idx >= 0 && idx < AppSettings.availableFontSizes.count {
            AppSettings.shared.fontSize = AppSettings.availableFontSizes[idx]
        }
        updateFontPreview()
    }

    @objc private func fontWeightChanged() {
        let idx = fontWeightPopup.indexOfSelectedItem
        if idx >= 0 && idx < AppFontWeight.allCases.count {
            AppSettings.shared.fontWeight = AppFontWeight.allCases[idx]
        }
        updateFontPreview()
    }

    @objc private func resetFontClicked() {
        AppSettings.shared.resetFontToDefault()
        syncFromSettings()
    }

    @objc private func enterActionChanged() {
        let idx = enterPopup.indexOfSelectedItem
        if idx >= 0 && idx < EnterKeyAction.allCases.count {
            AppSettings.shared.enterKeyAction = EnterKeyAction.allCases[idx]
        }
    }

    @objc private func backspaceActionChanged() {
        let idx = backspacePopup.indexOfSelectedItem
        if idx >= 0 && idx < BackspaceKeyAction.allCases.count {
            AppSettings.shared.backspaceKeyAction = BackspaceKeyAction.allCases[idx]
        }
    }

    @objc private func confirmTrashChanged() {
        AppSettings.shared.confirmBeforeTrash = (confirmTrashSwitch.state == .on)
    }

    @objc private func calcSizeChanged() {
        let enabled = (calcSizeSwitch.state == .on)
        if !enabled {
            FolderSizeCalculator.shared.invalidateAll()
        }
        AppSettings.shared.calculateFolderSizes = enabled
    }

    @objc private func defaultViewerChanged() {
        let enabled = (defaultViewerSwitch.state == .on)
        AppSettings.shared.setAsDefaultFileViewer(enabled)
        let alert = NSAlert()
        alert.messageText = enabled ? L("已设为系统默认文件浏览器", "Set as Default File Viewer") : L("已取消默认文件浏览器设置", "Default File Viewer Disabled")
        alert.informativeText = enabled
            ? L("建议将 Finder X.app 放入 /Applications 目录。之后在其他软件点击“在访达中显示”或终端执行 open . 时，会自动用 Finder X 打开。", "Move Finder X.app to /Applications for best results.")
            : L("已恢复系统默认行为。", "System default restored.")
        alert.runModal()
    }

    @objc private func autoSwitchFinderChanged() {
        AppSettings.shared.autoSwitchFromFinder = (autoSwitchFinderSwitch.state == .on)
    }

    @objc private func restoreFinderDefaults() {
        AppSettings.shared.setAsDefaultFileViewer(false)
        AppSettings.shared.autoSwitchFromFinder = false
        syncFromSettings()
        let alert = NSAlert()
        alert.messageText = L("已恢复系统默认访达设置", "Native Finder Defaults Restored")
        alert.informativeText = L("已清除 NSFileViewer 默认接管配置并关闭自动切换。", "Cleared NSFileViewer and disabled auto-switching.")
        alert.runModal()
    }

    @objc private func openFDASettings() {
        AppSettings.shared.openFullDiskAccessSettings()
    }

    @objc private func refreshFDAStatus() {
        let granted = AppSettings.shared.hasFullDiskAccess()
        if granted {
            fdaStatusIcon.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: "Granted")
            fdaStatusIcon.contentTintColor = .systemGreen
            fdaStatusLabel.stringValue = L("完全磁盘访问权限（已授权）", "Full Disk Access (Granted)")
        } else {
            fdaStatusIcon.image = NSImage(systemSymbolName: "exclamationmark.circle.fill", accessibilityDescription: "Not Granted")
            fdaStatusIcon.contentTintColor = .systemOrange
            fdaStatusLabel.stringValue = L("完全磁盘访问权限（未授权）", "Full Disk Access (Not Granted)")
        }
    }
}

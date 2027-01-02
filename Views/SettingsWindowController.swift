import AppKit
import Foundation
import UniformTypeIdentifiers

@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate {
    private static var activeInstance: SettingsWindowController?
    static var shared: SettingsWindowController {
        if let existing = activeInstance { return existing }
        let created = SettingsWindowController()
        activeInstance = created
        return created
    }
    let navigation = SettingsNavigationController()

    private enum ToolbarID {
        static let pageTitle = NSToolbarItem.Identifier("settingsPageTitle")
    }
    private let toolbarTitleLabel = NSTextField(labelWithString: "")

    // Appearance (Material, Glass Translucency & Language)
    private let appearancePopup = NSPopUpButton()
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
    private let oldFileDaysPopup = NSPopUpButton()
    private let activeProjectDaysPopup = NSPopUpButton()
    private let thumbnailSizePopup = NSPopUpButton()

    // Font settings
    private let fontFamilyPopup = NSPopUpButton()
    private let fontSizePopup = NSPopUpButton()
    private let fontWeightPopup = NSPopUpButton()
    private let fontPreviewLabel = NSTextField(labelWithString: "Finder X 字体预览 · Documents · 2026/12/02 · 128 MB")
    private var fontFamilies: [String] = []

    private lazy var compressionOptions = ArchiveOptionsView(action: .compress, settings: ArchiveSettings.load(.compress), isPreferences: true)
    private lazy var extractionOptions = ArchiveOptionsView(action: .extract, settings: ArchiveSettings.load(.extract), isPreferences: true)
    private lazy var clipboardSettingsView = ClipboardSettingsView()
    private lazy var shortcutsSettingsView = ShortcutsSettingsView()
    private lazy var inputSourceSettingsView = InputSourceSettingsView()
    private lazy var systemEnhancementsView = SystemEnhancementsSettingsView()
    private lazy var presenceSettingsView = PresenceSettingsView(embedded: true)

    // Archive Password Book
    private let autoTryPasswordBookSwitch = NSSwitch()
    private let autoSaveDecryptionPasswordSwitch = NSSwitch()

    // Takeover & Permissions
    private let launchAtLoginSwitch = NSSwitch()
    private let launchAtLoginApprovalBtn = NSButton()
    private let menuBarIconSwitch = NSSwitch()
    private let defaultViewerSwitch = NSSwitch()
    private let nativeRevealButton = NSButton()
    private let folderHandlerButton = NSButton()
    private let defaultViewerStatusLabel = NSTextField(wrappingLabelWithString: "")
    private let singlePaneExternalSwitch = NSSwitch()
    private let finderRightClickSwitch = NSSwitch()
    private let finderRightClickStatus = NSTextField(wrappingLabelWithString: "")
    private let finderRightClickPermission = NSButton()
    private let fileDialogCompanionSwitch = NSSwitch()
    private let fileDialogCompanionStatus = NSTextField(wrappingLabelWithString: "")
    private let fileDialogCompanionPermission = NSButton()
    private let fileDialogJumpHotKeySwitch = NSSwitch()
    private let fileDialogJumpHotKeyRecorder = ClipboardShortcutRecorderButton()
    private let activeFoldersSwitch = NSSwitch()
    private let activeFoldersStatus = NSTextField(wrappingLabelWithString: "")
    private let activeFoldersRevealButton = NSButton()
    private let activeFoldersDragButton = ActiveFoldersDragButton()
    private let finderSyncStatus = NSTextField(wrappingLabelWithString: "")
    private let finderSyncButton = NSButton()

    private var changingFolderHandler = false
    private struct PermissionRowRefs {
        let kind: PermissionKind
        let statusIcon: NSImageView
        let titleLabel: NSTextField
        let featuresLabel: NSTextField
        let unusedHintLabel: NSTextField
        let actionButton: NSButton
    }
    private var permissionRows: [PermissionRowRefs] = []
    private let fanHelperStatusIcon = NSImageView()
    private let fanHelperStatusLabel = NSTextField(labelWithString: "")
    private let fanHelperDescLabel = NSTextField(wrappingLabelWithString: "")
    private let fanHelperActionBtn = NSButton()
    private let fanHelperRefreshBtn = NSButton()
    private var isUpdatingFanHelper = false
    private let debugLoggingSwitch = NSSwitch()
    private let interfaceLanguage = AppSettings.shared.language

    init() {
        let window = SettingsHostWindow(
            contentRect: NSRect(origin: .zero, size: SettingsNavigationController.initialSize),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = L("设置 - Finder X", "Settings - Finder X")
        window.titleVisibility = .hidden
        window.toolbarStyle = .unified
        window.isOpaque = false
        window.backgroundColor = .clear
        window.keepActiveGlassAppearance()
        window.minSize = SettingsNavigationController.minimumSize
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
        window.delegate = self
        setupToolbar()
        setupUI()
        window.focusSettingsSearch = { [weak self] in self?.navigation.focusSearch() }
        syncFromSettings()
        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsAppearanceDidChange(_:)), name: .appSettingsDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(updateFinderRightClickStatus), name: FinderRightClickMenu.statusDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(updateFileDialogCompanionStatus), name: FileDialogCompanionService.statusDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(syncRevealRoutingStatus), name: SelectiveRevealRouting.statusDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(updateFanHelperStatusUI), name: SystemMonitorService.fanHelperStatusDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshAllPermissionsStatus), name: NSApplication.didBecomeActiveNotification, object: nil
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func windowWillClose(_ notification: Notification) {
        navigation.deactivateCurrentPage()
        DispatchQueue.main.async {
            if Self.activeInstance === self {
                Self.activeInstance = nil
            }
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        navigation.cancelShortcutRecording()
    }

    func showSettings() {
        syncFromSettings()
        if window?.isVisible != true { window?.center() }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        navigation.activateCurrentPage()
        NSApp.activate(ignoringOtherApps: true)
    }

    func showClipboardSettings() {
        navigation.selectPage(.clipboard)
        showSettings()
    }

    func showShortcutsSettings() {
        navigation.selectPage(.shortcuts, target: shortcutsSettingsView.clipboardSectionHeader)
        showSettings()
    }

    func showInputSourceSettings() {
        navigation.selectPage(.inputSource)
        showSettings()
    }

    func showAbout(checkForUpdates: Bool = false) {
        navigation.selectPage(.about)
        showSettings()
        if checkForUpdates { AppUpdater.shared.check() }
    }

    private func setupUI() {
        guard let window else { return }
        for label in [defaultViewerStatusLabel, finderRightClickStatus, fileDialogCompanionStatus,
                      activeFoldersStatus, finderSyncStatus, fanHelperDescLabel] {
            SettingsUI.configureWrappingLabel(label)
        }

        let general = navigation.addPage(.general)
        let appearance = navigation.addPage(.appearance)
        let behavior = navigation.addPage(.files)
        let archive = navigation.addPage(.archive)
        let system = navigation.addPage(.finderIntegration)
        let search = navigation.addPage(.search)
        let clipboard = navigation.addPage(.clipboard)
        let shelf = navigation.addPage(.shelf)
        let launcher = navigation.addPage(.shortcuts)
        let dock = navigation.addPage(.dock)
        let hud = navigation.addPage(.hud)
        let inputSource = navigation.addPage(.inputSource)
        let presence = navigation.addPage(.presence)
        let cleanup = navigation.addPage(.cleanup)
        let developer = navigation.addPage(.developer)
        let performance = navigation.addPage(.performance)
        let permissions = navigation.addPage(.permissions)
        let advanced = navigation.addPage(.advanced)
        let about = navigation.addPage(.about)

        let horizontalPadding = SettingsNavigationController.pageHorizontalInset * 2
        func mount(_ section: NSView, in stack: NSStackView) {
            stack.addArrangedSubview(section)
            section.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -horizontalPadding).isActive = true
        }
        mount(clipboardSettingsView, in: clipboard)
        mount(inputSourceSettingsView, in: inputSource)
        mount(systemEnhancementsView.hud, in: hud)
        mount(systemEnhancementsView.shelf, in: shelf)
        mount(systemEnhancementsView.dock, in: dock)
        mount(shortcutsSettingsView.search, in: search)
        mount(shortcutsSettingsView.windows, in: dock)
        mount(presenceSettingsView, in: presence)
        mount(DeveloperIndexGuardSettingsSection(frame: .zero), in: developer)
        mount(makeCard(rows: [AboutSettingsView()]), in: about)

        // 1. 外观、玻璃材质与语言
        appearance.addArrangedSubview(makeSectionHeader(L("外观与玻璃材质", "Appearance & Glass")))

        for mode in AppAppearance.allCases {
            appearancePopup.addItem(withTitle: mode.title)
        }
        appearancePopup.target = self
        appearancePopup.action = #selector(appearanceChanged)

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
            makeRow(title: L("界面外观", "Appearance"), subtitle: nil, control: appearancePopup),
            makeRow(
                title: L("全局材质", "Global Material"),
                subtitle: L("macOS 26+ 使用原生液态玻璃，旧版 macOS 自动兼容毛玻璃", "Native Liquid Glass on macOS 26+, Classic Frosted Glass on macOS 13–15"),
                control: materialPopup
            ),
            makeRow(
                title: L("全局玻璃通透程度", "Global Glass Translucency"),
                subtitle: L("实时调节主窗口、Finder X、卡片与悬浮面板的玻璃通透度", "Adjust glass translucency globally across windows, cards, and floating panels"),
                control: sliderStack
            )
        ])
        mount(appearanceCard, in: appearance)
        general.addArrangedSubview(makeSectionHeader(L("语言", "Language")))
        mount(makeCard(rows: [
            makeRow(
                title: L("界面语言 (Language)", "Interface Language"),
                subtitle: L("也可用顶部工具栏的语言按钮切换中英文", "You can also switch languages from the toolbar"),
                control: languagePopup
            )
        ]), in: general)

        // 2. 快捷启动（终端 & 编辑器）
        launcher.addArrangedSubview(makeSectionHeader(L("快捷启动", "Quick Launch")))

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
        mount(launchCard, in: launcher)
        mount(shortcutsSettingsView.shortcuts, in: launcher)
        launcher.setCustomSpacing(22, after: launchCard)
        launcher.addArrangedSubview(makeSectionHeader(L("更多全局快捷键", "More Global Shortcuts")))
        let searchLink = NSButton(title: L("搜索与命令…", "Search & Commands…"), target: self, action: #selector(showSearchShortcuts))
        searchLink.bezelStyle = .rounded
        let windowsLink = NSButton(title: L("Dock 与窗口…", "Dock & Windows…"), target: self, action: #selector(showWindowShortcuts))
        windowsLink.bezelStyle = .rounded
        mount(makeCard(rows: [
            makeRow(title: L("聚焦搜索与命令面板快捷键", "Command Palette Shortcut"), subtitle: nil, control: searchLink),
            makeRow(title: L("窗口分屏快捷键", "Window Snapping Shortcuts"), subtitle: nil, control: windowsLink)
        ]), in: launcher)

        // 3. 字体
        appearance.addArrangedSubview(makeSectionHeader(L("字体", "Typography")))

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
        SettingsUI.configureTruncatingLabel(fontPreviewLabel)
        fontPreviewLabel.toolTip = fontPreviewLabel.stringValue

        let previewRow = NSStackView(views: [fontPreviewLabel, NSView(), resetFontBtn])
        previewRow.orientation = .horizontal
        previewRow.alignment = .centerY
        previewRow.spacing = 10

        let fontCard = makeCard(rows: [
            makeRow(title: L("文件列表字体", "File List Font"), subtitle: L("从已安装的 macOS 字体中选择", "Choose from installed macOS fonts"), control: fontFamilyPopup),
            makeRow(title: L("字体大小", "Font Size"), subtitle: L("实时调整文件列表字号及行高", "Adjusts the file list font size and row height"), control: fontSizePopup),
            makeRow(title: L("字重", "Font Weight"), subtitle: L("细体 / 常规 / 中等 / 半粗 / 粗体", "Light / Regular / Medium / Semibold / Bold"), control: fontWeightPopup),
            previewRow
        ])
        mount(fontCard, in: appearance)

        // 4. 使用习惯
        behavior.addArrangedSubview(makeSectionHeader(L("使用习惯", "Behavior")))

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
        mount(habitCard, in: behavior)

        // 5. 显示与计算
        behavior.addArrangedSubview(makeSectionHeader(L("显示与计算", "Display & Calculation")))

        calcSizeSwitch.target = self
        calcSizeSwitch.action = #selector(calcSizeChanged)

        let warningLabel = NSTextField(labelWithString: L("“可能会影响浏览速度，建议仅必要时开启”", "\"May affect browsing speed\""))
        warningLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        warningLabel.textColor = .systemOrange
        SettingsUI.configureTruncatingLabel(warningLabel)

        let sizeRightStack = NSStackView(views: [warningLabel, calcSizeSwitch])
        sizeRightStack.orientation = .horizontal
        sizeRightStack.alignment = .centerY
        sizeRightStack.spacing = 10

        for days in AppSettings.availableOldFileDays {
            oldFileDaysPopup.addItem(withTitle: L("\(days) 天", "\(days) days"))
        }
        oldFileDaysPopup.target = self
        oldFileDaysPopup.action = #selector(oldFileDaysChanged)

        for days in AppSettings.availableActiveProjectDays {
            activeProjectDaysPopup.addItem(withTitle: L("\(days) 天", "\(days) days"))
        }
        activeProjectDaysPopup.target = self
        activeProjectDaysPopup.action = #selector(activeProjectDaysChanged)

        let thumbLabels = [L("小 (76 pt)", "Small (76 pt)"), L("中 (96 pt)", "Medium (96 pt)"), L("大 (128 pt)", "Large (128 pt)"), L("特大 (156 pt)", "Extra Large (156 pt)")]
        for label in thumbLabels {
            thumbnailSizePopup.addItem(withTitle: label)
        }
        thumbnailSizePopup.target = self
        thumbnailSizePopup.action = #selector(thumbnailSizeChanged)

        let displayCard = makeCard(rows: [
            makeRow(title: L("计算所有大小", "Calculate All Sizes"), subtitle: L("后台异步计算并显示文件夹大小", "Compute folder sizes asynchronously"), control: sizeRightStack),
            makeRow(title: L("缩略图尺寸", "Thumbnail Size"), subtitle: L("调整缩略图视图中每个文件卡片的显示大小", "Adjust card size in Thumbnails view"), control: thumbnailSizePopup)
        ])
        mount(displayCard, in: behavior)
        cleanup.addArrangedSubview(makeSectionHeader(L("空间分析规则", "Space Analysis Rules")))
        mount(makeCard(rows: [
            makeRow(title: L("旧下载与安装包阈值", "Old Downloads & Installers Threshold"), subtitle: L("空间用量视图中判定为旧下载或旧安装包的未修改天数", "Days unmodified before flagging as older downloads/installers"), control: oldFileDaysPopup),
            makeRow(title: L("活跃项目判定窗口", "Active Project Window"), subtitle: L("构建产物候选中标记为「近期活跃」的项目修改天数", "Days modified to mark build candidates as Active"), control: activeProjectDaysPopup)
        ]), in: cleanup)
        let openCleanup = NSButton(title: L("打开空间清理…", "Open Storage Cleanup…"), target: self, action: #selector(openCleanupHub))
        openCleanup.bezelStyle = .rounded
        mount(makeCard(rows: [makeRow(title: L("清理工作区", "Cleanup Workspace"),
            subtitle: L("查看垃圾文件候选和执行清理；此处仅配置分析规则。", "Review cleanup candidates in the workspace; settings only configure analysis rules."),
            control: openCleanup)]), in: cleanup)

        // 6. 接管原生访达
        system.addArrangedSubview(makeSectionHeader(L("接管原生访达", "Default File Manager")))

        defaultViewerSwitch.target = self
        defaultViewerSwitch.action = #selector(defaultViewerChanged)
        folderHandlerButton.target = self
        folderHandlerButton.action = #selector(folderHandlerChanged)
        folderHandlerButton.bezelStyle = .rounded

        launchAtLoginSwitch.target = self
        launchAtLoginSwitch.action = #selector(launchAtLoginChanged)
        launchAtLoginApprovalBtn.title = L("前往登录项批准…", "Allow in Login Items…")
        launchAtLoginApprovalBtn.bezelStyle = .rounded
        launchAtLoginApprovalBtn.controlSize = .small
        launchAtLoginApprovalBtn.target = self
        launchAtLoginApprovalBtn.action = #selector(openLoginItemsSettingsClicked)
        launchAtLoginApprovalBtn.isHidden = true
        let launchAtLoginRight = NSStackView(views: [launchAtLoginApprovalBtn, launchAtLoginSwitch])
        launchAtLoginRight.orientation = .horizontal
        launchAtLoginRight.alignment = .centerY
        launchAtLoginRight.spacing = 8

        menuBarIconSwitch.target = self
        menuBarIconSwitch.action = #selector(menuBarIconChanged)

        singlePaneExternalSwitch.target = self
        singlePaneExternalSwitch.action = #selector(singlePaneExternalChanged)

        finderRightClickSwitch.target = self
        finderRightClickSwitch.action = #selector(finderRightClickChanged)
        finderRightClickPermission.target = self
        finderRightClickPermission.action = #selector(requestFinderRightClickPermission)
        finderRightClickPermission.bezelStyle = .rounded
        finderRightClickStatus.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        finderRightClickStatus.textColor = .secondaryLabelColor
        let rightClickRow = makeRow(
            title: L("使用 Finder X 的访达右键菜单", "Use Finder X’s Menu in Finder"),
            subtitle: L("Finder X 运行时生效。按住 ⌘ 右键打开原菜单。", "Works while Finder X is running. ⌘-right-click opens the original menu."),
            control: finderRightClickSwitch
        )
        let rightClickControls = NSStackView(views: [rightClickRow, finderRightClickStatus, finderRightClickPermission])
        rightClickControls.orientation = .vertical
        rightClickControls.alignment = .leading
        rightClickControls.spacing = 8
        rightClickRow.widthAnchor.constraint(equalTo: rightClickControls.widthAnchor).isActive = true
        finderRightClickStatus.widthAnchor.constraint(lessThanOrEqualTo: rightClickControls.widthAnchor).isActive = true

        fileDialogCompanionSwitch.target = self
        fileDialogCompanionSwitch.action = #selector(fileDialogCompanionChanged)
        fileDialogCompanionPermission.target = self
        fileDialogCompanionPermission.action = #selector(requestFileDialogCompanionPermission)
        fileDialogCompanionPermission.bezelStyle = .rounded
        fileDialogCompanionStatus.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        fileDialogCompanionStatus.textColor = .secondaryLabelColor
        let fileDialogRow = makeRow(
            title: L("文件选择器伴随增强条（输入路径直达 / 快速跳转）", "File Dialog Companion Bar (Path Input & Quick Jump)"),
            subtitle: L("在其他 App 弹出系统「打开 / 存储」文件选择窗口时，自动贴靠悬浮条，支持直接输入或粘贴路径定位、一键跳转 Finder X 已打开目录、收藏与最近路径。", "Attaches a floating bar to macOS Open/Save panels for typing/pasting paths, jumping to open Finder X folders, favorites, and recent paths."),
            control: fileDialogCompanionSwitch
        )

        fileDialogJumpHotKeySwitch.target = self
        fileDialogJumpHotKeySwitch.action = #selector(fileDialogJumpHotKeyEnabledChanged)
        fileDialogJumpHotKeyRecorder.shortcut = AppSettings.shared.fileDialogJumpHotKey
        fileDialogJumpHotKeyRecorder.onShortcutRecorded = { [weak self] newShortcut in
            AppSettings.shared.fileDialogJumpHotKey = newShortcut
            FileDialogCompanionService.shared.syncRunningState()
            self?.updateFileDialogCompanionStatus()
        }
        let jumpHotKeyControls = NSStackView(views: [fileDialogJumpHotKeyRecorder, fileDialogJumpHotKeySwitch])
        jumpHotKeyControls.orientation = .horizontal
        jumpHotKeyControls.alignment = .centerY
        jumpHotKeyControls.spacing = 10
        let jumpHotKeyRow = makeRow(
            title: L("打开/保存面板跳到 Finder X 当前文件夹", "Jump Open/Save Panel to Finder X Current Folder"),
            subtitle: L("仅在系统打开/保存面板位于前台时生效（默认 ⌥⌘G），无面板时不占用该快捷键。可点击录制自定义组合。", "Works only while a system Open/Save panel is frontmost (default ⌥⌘G). The shortcut is unregistered when no panel is attached."),
            control: jumpHotKeyControls
        )

        activeFoldersSwitch.target = self
        activeFoldersSwitch.action = #selector(activeFoldersEnabledChanged)
        activeFoldersStatus.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        activeFoldersStatus.textColor = .secondaryLabelColor
        activeFoldersRevealButton.title = L("在访达中显示", "Show in Finder")
        activeFoldersRevealButton.bezelStyle = .rounded
        activeFoldersRevealButton.target = self
        activeFoldersRevealButton.action = #selector(revealActiveFoldersClicked)
        activeFoldersDragButton.title = L("活动文件夹", "Active Folders")
        activeFoldersDragButton.toolTip = L("拖到访达侧边栏「个人收藏」", "Drag into Finder sidebar Favorites")
        activeFoldersDragButton.folderURL = ActiveFoldersService.shared.rootURL
        let activeFoldersButtons = NSStackView(views: [activeFoldersDragButton, activeFoldersRevealButton, activeFoldersSwitch])
        activeFoldersButtons.orientation = .horizontal
        activeFoldersButtons.alignment = .centerY
        activeFoldersButtons.spacing = 10
        let activeFoldersRow = makeRow(
            title: L("活动文件夹（同步到访达侧边栏）", "Active Folders (Finder Sidebar Sync)"),
            subtitle: L("在 Application Support 下维护可拖入访达收藏的「活动文件夹」，用符号链接实时同步 Finder X 当前打开的标签页/工作区目录，不复制文件内容。", "Maintains a draggable Active Folders directory under Application Support. Symlinks mirror Finder X’s open tabs/workspaces without copying contents."),
            control: activeFoldersButtons
        )

        let fileDialogControls = NSStackView(views: [
            fileDialogRow, fileDialogCompanionStatus, fileDialogCompanionPermission,
            jumpHotKeyRow,
            activeFoldersRow, activeFoldersStatus
        ])
        fileDialogControls.orientation = .vertical
        fileDialogControls.alignment = .leading
        fileDialogControls.spacing = 8
        fileDialogRow.widthAnchor.constraint(equalTo: fileDialogControls.widthAnchor).isActive = true
        jumpHotKeyRow.widthAnchor.constraint(equalTo: fileDialogControls.widthAnchor).isActive = true
        activeFoldersRow.widthAnchor.constraint(equalTo: fileDialogControls.widthAnchor).isActive = true
        fileDialogCompanionStatus.widthAnchor.constraint(lessThanOrEqualTo: fileDialogControls.widthAnchor).isActive = true
        activeFoldersStatus.widthAnchor.constraint(lessThanOrEqualTo: fileDialogControls.widthAnchor).isActive = true

        let onboardingButton = NSButton(title: L("打开新手引导…", "Open Setup Guide…"), target: self, action: #selector(openOnboardingAction))
        onboardingButton.bezelStyle = .rounded

        let restoreButton = NSButton(title: L("恢复", "Restore"), target: self, action: #selector(restoreFinderDefaults))
        restoreButton.bezelStyle = .rounded

        defaultViewerStatusLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        defaultViewerStatusLabel.textColor = .secondaryLabelColor
        let defaultViewerRow = makeRow(title: L("自动兼容「在访达中显示」", "Compatible Show in Finder Routing"),
                                       subtitle: L("识别非沙盒应用并单独配置；沙盒与未知应用保留原生。部分应用需重启。", "Configure compatible apps individually; sandboxed and unknown apps stay native. Some apps need a restart."),
                                       control: defaultViewerSwitch)
        nativeRevealButton.title = L("恢复原生访达", "Restore Native Finder")
        nativeRevealButton.bezelStyle = .rounded
        nativeRevealButton.controlSize = .small
        nativeRevealButton.target = self
        nativeRevealButton.action = #selector(restoreNativeRevealClicked)
        nativeRevealButton.isHidden = true
        nativeRevealButton.toolTip = L("仅恢复「在访达中显示」的系统关联，不更改默认打开文件夹应用", "Restore Show in Finder only; leave the default folder app unchanged")
        let defaultViewerControls = NSStackView(views: [defaultViewerRow, defaultViewerStatusLabel, nativeRevealButton])
        defaultViewerControls.detachesHiddenViews = true
        defaultViewerControls.orientation = .vertical
        defaultViewerControls.alignment = .leading
        defaultViewerControls.spacing = 8
        defaultViewerRow.widthAnchor.constraint(equalTo: defaultViewerControls.widthAnchor).isActive = true
        defaultViewerStatusLabel.widthAnchor.constraint(lessThanOrEqualTo: defaultViewerControls.widthAnchor).isActive = true

        finderSyncButton.title = L("打开扩展设置…", "Open Extension Settings…")
        finderSyncButton.target = self
        finderSyncButton.action = #selector(openFinderSyncSettings)
        finderSyncButton.bezelStyle = .rounded
        finderSyncStatus.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        finderSyncStatus.textColor = .secondaryLabelColor
        let finderSyncRow = makeRow(
            title: L("访达原生右键扩展（FinderSync）", "Finder Native Context Menu Extension"),
            subtitle: L("在原生访达与桌面右键菜单中追加快捷项，无需辅助功能权限。", "Adds Finder X actions to native Finder & Desktop menus without Accessibility access."),
            control: finderSyncButton
        )
        let finderSyncControls = NSStackView(views: [finderSyncRow, finderSyncStatus])
        finderSyncControls.orientation = .vertical
        finderSyncControls.alignment = .leading
        finderSyncControls.spacing = 6
        finderSyncRow.widthAnchor.constraint(equalTo: finderSyncControls.widthAnchor).isActive = true
        finderSyncStatus.widthAnchor.constraint(lessThanOrEqualTo: finderSyncControls.widthAnchor).isActive = true

        general.addArrangedSubview(makeSectionHeader(L("启动与菜单栏", "Startup & Menu Bar")))
        mount(makeCard(rows: [
            makeRow(
                title: L("登录时自动启动 Finder X", "Launch Finder X at Login"),
                subtitle: L("开机登录时在后台静默就绪（剪贴板历史、桌面小组件、风扇温控等立即生效，不弹窗打扰）", "Silently start in the background at login so clipboard, widgets, and fan control are ready"),
                control: launchAtLoginRight
            ),
            makeRow(title: L("显示菜单栏常驻图标", "Show Menu Bar Icon"), subtitle: L("在顶部菜单栏保留 Finder X 快捷入口，关闭主窗口后仍可快速唤起", "Keep a Finder X quick-access menu in the macOS menu bar"), control: menuBarIconSwitch)
        ]), in: general)
        let takeoverCard = makeCard(rows: [
            defaultViewerControls,
            makeRow(title: L("默认打开文件夹的应用", "Default App for Folders"),
                    subtitle: L("由 macOS 决定是否允许更改。也可在访达中使用「服务 → 在 Finder X 中打开」。",
                                "macOS controls this association. You can also use Services → Open in Finder X from Finder."),
                    control: folderHandlerButton),
            finderSyncControls,
            rightClickControls,
            fileDialogControls,
            makeRow(title: L("外部路径使用独立单分区窗口", "Open External Paths in Single-Pane Window"), subtitle: L("从其他 App 定位文件/目录时弹出独立单分区窗口并高亮目标，不覆盖主窗口布局", "Reveals external paths in a single-pane window without changing main panes"), control: singlePaneExternalSwitch),
            makeRow(title: L("首次使用引导", "Setup Guide"), subtitle: L("检查权限、默认文件管理器与外部窗口设置", "Review permissions, default file manager, and external window settings"), control: onboardingButton),
            makeRow(title: L("恢复之前的默认应用", "Restore Previous Default Apps"), subtitle: nil, control: restoreButton)
        ])
        mount(takeoverCard, in: system)

        // 7. 权限与功能映射
        let permHeaderTitle = makeSectionHeader(L("权限与功能映射", "Permissions & Feature Mapping"))
        let refreshAllPermBtn = NSButton(title: L("刷新全部状态", "Refresh All"), target: self, action: #selector(refreshAllPermissionsStatus))
        refreshAllPermBtn.bezelStyle = .rounded
        refreshAllPermBtn.controlSize = .small
        let permHeaderRow = NSStackView(views: [permHeaderTitle, NSView(), refreshAllPermBtn])
        permHeaderRow.orientation = .horizontal
        permHeaderRow.alignment = .centerY
        mount(permHeaderRow, in: permissions)

        permissionRows.removeAll()
        var permCardRows: [NSView] = []
        for (index, kind) in PermissionKind.allCases.enumerated() {
            let icon = NSImageView()
            icon.translatesAutoresizingMaskIntoConstraints = false
            icon.widthAnchor.constraint(equalToConstant: 16).isActive = true
            icon.heightAnchor.constraint(equalToConstant: 16).isActive = true

            let titleLbl = NSTextField(labelWithString: kind.displayName)
            titleLbl.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .semibold)
            SettingsUI.configureTruncatingLabel(titleLbl)

            let badgeStack = NSStackView(views: [icon, titleLbl])
            badgeStack.orientation = .horizontal
            badgeStack.alignment = .centerY
            badgeStack.spacing = 6

            let actionBtn = NSButton(
                title: kind == .finderSync ? L("扩展设置…", "Extensions…") : L("前往设置…", "Settings…"),
                target: self,
                action: #selector(openPermissionSettingsClicked(_:))
            )
            actionBtn.bezelStyle = .rounded
            actionBtn.controlSize = .small
            actionBtn.tag = index

            let topRow = NSStackView(views: [badgeStack, NSView(), actionBtn])
            topRow.orientation = .horizontal
            topRow.alignment = .centerY

            let featuresLbl = NSTextField(wrappingLabelWithString: "")
            featuresLbl.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
            featuresLbl.textColor = .secondaryLabelColor
            SettingsUI.configureWrappingLabel(featuresLbl)

            let unusedLbl = NSTextField(wrappingLabelWithString: "")
            unusedLbl.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
            unusedLbl.textColor = .systemOrange
            SettingsUI.configureWrappingLabel(unusedLbl)
            unusedLbl.isHidden = true

            let rowStack = NSStackView(views: [topRow, featuresLbl, unusedLbl])
            rowStack.orientation = .vertical
            rowStack.alignment = .leading
            rowStack.spacing = 5
            rowStack.detachesHiddenViews = true
            topRow.widthAnchor.constraint(equalTo: rowStack.widthAnchor).isActive = true
            featuresLbl.widthAnchor.constraint(equalTo: rowStack.widthAnchor).isActive = true
            unusedLbl.widthAnchor.constraint(equalTo: rowStack.widthAnchor).isActive = true

            permissionRows.append(PermissionRowRefs(
                kind: kind,
                statusIcon: icon,
                titleLabel: titleLbl,
                featuresLabel: featuresLbl,
                unusedHintLabel: unusedLbl,
                actionButton: actionBtn
            ))
            permCardRows.append(rowStack)
            navigation.registerSearchAnchor(.permissions, title: kind.displayName, detail: kind.featureSummary,
                aliases: kind.rawValue + (kind == .fullDiskAccess ? " 全磁盘访问 Full Disk Access" : ""), target: rowStack)
        }

        fanHelperStatusIcon.translatesAutoresizingMaskIntoConstraints = false
        fanHelperStatusIcon.widthAnchor.constraint(equalToConstant: 18).isActive = true
        fanHelperStatusIcon.heightAnchor.constraint(equalToConstant: 18).isActive = true
        fanHelperStatusLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .semibold)
        SettingsUI.configureTruncatingLabel(fanHelperStatusLabel)

        let fanHelperBadge = NSStackView(views: [fanHelperStatusIcon, fanHelperStatusLabel])
        fanHelperBadge.orientation = .horizontal
        fanHelperBadge.alignment = .centerY
        fanHelperBadge.spacing = 6

        fanHelperRefreshBtn.title = L("重新检测", "Re-check")
        fanHelperRefreshBtn.bezelStyle = .rounded
        fanHelperRefreshBtn.target = self
        fanHelperRefreshBtn.action = #selector(refreshFanHelperStatus)

        fanHelperActionBtn.bezelStyle = .rounded
        fanHelperActionBtn.target = self
        fanHelperActionBtn.action = #selector(fanHelperActionClicked)

        let fanHelperButtons = NSStackView(views: [fanHelperRefreshBtn, fanHelperActionBtn])
        fanHelperButtons.orientation = .horizontal
        fanHelperButtons.spacing = 8

        let fanHelperTopRow = NSStackView(views: [fanHelperBadge, NSView(), fanHelperButtons])
        fanHelperTopRow.orientation = .horizontal
        fanHelperTopRow.alignment = .centerY

        fanHelperDescLabel.font = .systemFont(ofSize: 12)
        fanHelperDescLabel.textColor = .secondaryLabelColor

        let fanHelperContent = NSStackView(views: [fanHelperTopRow, fanHelperDescLabel])
        fanHelperContent.orientation = .vertical
        fanHelperContent.alignment = .leading
        fanHelperContent.spacing = 10
        fanHelperTopRow.widthAnchor.constraint(equalTo: fanHelperContent.widthAnchor).isActive = true
        fanHelperDescLabel.widthAnchor.constraint(equalTo: fanHelperContent.widthAnchor).isActive = true

        mount(makeCard(rows: permCardRows), in: permissions)
        performance.addArrangedSubview(makeSectionHeader(L("风扇控制权限与服务", "Fan Control Permission & Helper")))
        mount(makeCard(rows: [fanHelperContent]), in: performance)
        navigation.registerSearchAnchor(.performance, title: L("风扇控制服务", "Fan Control Helper"),
            aliases: "fan helper service 风扇 权限", target: fanHelperContent)
        let openPerformance = NSButton(title: L("打开系统状态…", "Open System Status…"), target: self, action: #selector(openPerformanceHub))
        openPerformance.bezelStyle = .rounded
        mount(makeCard(rows: [makeRow(title: L("实时性能与风扇模式", "Live Performance & Fan Modes"),
            subtitle: L("CPU、内存、温度及风扇模式统一在系统状态面板查看与调整。", "View CPU, memory, temperatures and fan modes in the System Status dashboard."),
            control: openPerformance)]), in: performance)

        // 8. 开发与调试
        advanced.addArrangedSubview(makeSectionHeader(L("诊断日志", "Diagnostics & Logs")))

        debugLoggingSwitch.target = self
        debugLoggingSwitch.action = #selector(debugLoggingChanged)

        let openLogBtn = NSButton(title: L("打开日志文件", "Reveal Log File"), target: self, action: #selector(openDebugLogClicked))
        openLogBtn.bezelStyle = .rounded

        let debugCard = makeCard(rows: [
            makeRow(
                title: L("开启开发调试日志", "Enable Debug Logging"),
                subtitle: L("记录应用自身资源心跳、主线程卡顿、桌宠渲染耗时、扫描内存增量及风扇实际转速到 ~/Library/Logs/FinderX/finderx-debug.log（单文件 50 MB 轮转，关闭零开销）", "Logs self-perf heartbeat, main-thread stalls, pet render time, scan memory delta, and fan RPM to ~/Library/Logs/FinderX/finderx-debug.log (50 MB rotation, zero overhead when off)"),
                control: debugLoggingSwitch
            ),
            makeRow(
                title: L("调试日志位置", "Log File Location"),
                subtitle: DebugLog.logFileURL.path,
                control: openLogBtn
            )
        ])
        mount(debugCard, in: advanced)

        addArchiveOptions(compressionOptions, action: .compress, to: archive)
        addArchiveOptions(extractionOptions, action: .extract, to: archive)
        addPasswordBookCard(to: archive)

        navigation.onRouteVisibility = { [weak self] route, active in
            if route == .presence { self?.presenceSettingsView.setPresentationActive(active && self?.window?.isVisible == true) }
        }
        navigation.onTitleChanged = { [weak self] _, title in
            guard let self else { return }
            self.toolbarTitleLabel.stringValue = title
            self.window?.title = "\(title) - Finder X"
        }
        window.contentViewController = navigation
        navigation.finishSetup()
        window.setContentSize(SettingsNavigationController.initialSize)
        navigation.setInitialSidebarWidth()
    }

    private func setupToolbar() {
        let toolbar = NSToolbar(identifier: "FinderXSettingsToolbarV1")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window?.toolbar = toolbar
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.sidebarTrackingSeparator, ToolbarID.pageTitle, .flexibleSpace]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.sidebarTrackingSeparator, ToolbarID.pageTitle, .flexibleSpace]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard itemIdentifier == ToolbarID.pageTitle else { return nil }
        let item = WindowChromeHelper.makeTitleToolbarItem(id: itemIdentifier, label: toolbarTitleLabel, maxWidth: 280)
        if #available(macOS 26, *) {
            item.isBordered = false
        }
        return item
    }

    @objc private func showSearchShortcuts() { navigation.selectPage(.search) }
    @objc private func showWindowShortcuts() {
        let section = shortcutsSettingsView.windowShortcutsDisclosure
        section?.setExpanded(true)
        navigation.selectPage(.dock, target: section)
    }
    @objc private func openCleanupHub() { (NSApp.delegate as? AppDelegate)?.openSettingsMaintenance(.cleanup) }
    @objc private func openPerformanceHub() { (NSApp.delegate as? AppDelegate)?.openSettingsMaintenance(.performance) }

    private func addArchiveOptions(_ options: ArchiveOptionsView, action: ArchiveAction, to page: NSStackView) {
        options.onChange = { $0.save(for: action) }
        let title = action == .compress ? L("压缩默认值", "Compression Defaults") : L("解压默认值", "Extraction Defaults")
        page.addArrangedSubview(makeSectionHeader(title))
        let restore = NSButton(title: L("恢复默认值", "Restore Defaults"), target: self, action: #selector(resetArchiveOptions(_:)))
        restore.bezelStyle = .rounded
        restore.tag = action == .compress ? 0 : 1
        restore.setContentHuggingPriority(.required, for: .horizontal)
        let actions = NSStackView(views: [NSView(), restore])
        let card = makeCard(rows: [options, actions])
        page.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: page.widthAnchor, constant: -(SettingsNavigationController.pageHorizontalInset * 2)).isActive = true
    }

    private func addPasswordBookCard(to page: NSStackView) {
        page.addArrangedSubview(makeSectionHeader(L("归档密码本 (Keychain)", "Archive Password Book (Keychain)")))
        autoTryPasswordBookSwitch.target = self
        autoTryPasswordBookSwitch.action = #selector(autoTryPasswordBookChanged)
        autoSaveDecryptionPasswordSwitch.target = self
        autoSaveDecryptionPasswordSwitch.action = #selector(autoSaveDecryptionPasswordChanged)

        let manageButton = NSButton(title: L("管理密码本…", "Manage Password Book…"), target: self, action: #selector(openPasswordBookClicked))
        manageButton.bezelStyle = .rounded

        let card = makeCard(rows: [
            makeRow(
                title: L("解压与预览时自动尝试密码本", "Auto-Try Password Book"),
                subtitle: L("遇到加密归档时按顺序自动尝试保存在系统钥匙串中的常用解压密码", "Automatically tries saved decryption passwords from your login Keychain"),
                control: autoTryPasswordBookSwitch
            ),
            makeRow(
                title: L("自动保存成功解压的密码", "Auto-Save Working Decryption Passwords"),
                subtitle: L("手动输入密码成功解压后，自动追加到系统钥匙串解压密码本", "Saves manually entered passwords that succeed into your Keychain book"),
                control: autoSaveDecryptionPasswordSwitch
            ),
            makeRow(
                title: L("密码本管理", "Password Book"),
                subtitle: L("密码仅保存在本机登录钥匙串中，支持导入/导出与分标签管理", "Passwords are stored only in your login Keychain"),
                control: manageButton
            )
        ])
        page.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: page.widthAnchor, constant: -(SettingsNavigationController.pageHorizontalInset * 2)).isActive = true
    }

    @objc private func resetArchiveOptions(_ sender: NSButton) {
        let action: ArchiveAction = sender.tag == 0 ? .compress : .extract
        let settings = ArchiveSettings.defaults(for: action)
        settings.save(for: action)
        if action == .compress { compressionOptions.settings = settings }
        else { extractionOptions.settings = settings }
    }

    @objc private func autoTryPasswordBookChanged() {
        ArchivePasswords.autoTryPasswordBook = (autoTryPasswordBookSwitch.state == .on)
    }

    @objc private func autoSaveDecryptionPasswordChanged() {
        ArchivePasswords.autoSaveDecryptionPassword = (autoSaveDecryptionPasswordSwitch.state == .on)
    }

    @objc private func openPasswordBookClicked() {
        ArchivePasswordBookWindowController.shared.showWindow(tab: .decryption)
    }

    private func populateAppPopup(_ popup: NSPopUpButton, options: [String], selectedPath: String) {
        popup.removeAllItems()
        for path in options {
            let item = NSMenuItem(title: path, action: nil, keyEquivalent: "")
            let icon = FileIconCache.shared.icon(forPath: path, pointSize: 16)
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
        SettingsUI.makeSectionHeader(title)
    }

    private func makeCard(rows: [NSView]) -> NSView {
        SettingsUI.makeCard(rows: rows)
    }

    private func makeRow(title: String, subtitle: String?, control: NSView) -> NSView {
        SettingsUI.makeRow(title: title, subtitle: subtitle, control: control)
    }

    private func syncFromSettings() {
        let s = AppSettings.shared
        compressionOptions.settings = ArchiveSettings.load(.compress)
        extractionOptions.settings = ArchiveSettings.load(.extract)
        clipboardSettingsView.syncFromSettings()
        shortcutsSettingsView.syncFromSettings()
        inputSourceSettingsView.syncFromSettings()
        systemEnhancementsView.syncFromSettings()

        // Appearance
        syncAppearance()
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
        if let idx = AppSettings.availableOldFileDays.firstIndex(of: s.spaceOldFileDays) {
            oldFileDaysPopup.selectItem(at: idx)
        } else {
            oldFileDaysPopup.selectItem(at: 2)
        }
        if let idx = AppSettings.availableActiveProjectDays.firstIndex(of: s.spaceActiveProjectDays) {
            activeProjectDaysPopup.selectItem(at: idx)
        } else {
            activeProjectDaysPopup.selectItem(at: 1)
        }
        if let idx = AppSettings.availableThumbnailSizes.firstIndex(of: s.thumbnailItemSize) {
            thumbnailSizePopup.selectItem(at: idx)
        } else {
            thumbnailSizePopup.selectItem(at: 1)
        }
        syncRevealRoutingStatus()
        menuBarIconSwitch.state = s.showMenuBarIcon ? .on : .off
        syncLaunchAtLoginUI()
        singlePaneExternalSwitch.state = s.openExternalPathsInSinglePane ? .on : .off
        autoTryPasswordBookSwitch.state = ArchivePasswords.autoTryPasswordBook ? .on : .off
        autoSaveDecryptionPasswordSwitch.state = ArchivePasswords.autoSaveDecryptionPassword ? .on : .off
        updateFinderRightClickStatus()
        updateFileDialogCompanionStatus()
        finderSyncStatus.stringValue = PermissionManager.isGranted(.finderSync)
            ? L("状态：已在系统设置中启用", "Status: Enabled in System Settings")
            : L("状态：未启用（点击右侧按钮在「登录项与扩展 → 文件提供程序 / 访达」中勾选 Finder X 右键扩展）", "Status: Disabled (enable “Finder X Finder Extension” in System Settings)")

        debugLoggingSwitch.state = s.debugLoggingEnabled ? .on : .off
        refreshAllPermissionsStatus()
        updateFanHelperStatusUI()
    }

    @objc private func syncRevealRoutingStatus() {
        let viewerStatus = DefaultFileViewer.shared.status
        defaultViewerSwitch.state = viewerStatus.isRevealEnabled ? .on : .off
        defaultViewerStatusLabel.stringValue = viewerStatus.description
        defaultViewerStatusLabel.textColor = viewerStatus.needsRevealRecovery ? .systemOrange : .secondaryLabelColor
        nativeRevealButton.isHidden = !viewerStatus.needsRevealRecovery
        folderHandlerButton.title = viewerStatus.isFolderEnabled
            ? L("恢复文件夹关联", "Restore Folder App")
            : L("设为默认…", "Set as Default…")
    }

    private func updateFontPreview() {
        fontPreviewLabel.font = AppSettings.shared.listFont()
    }

    // MARK: - Actions

    @objc private func settingsAppearanceDidChange(_ note: Notification) {
        if note.affectsSettingsDomain(.language), interfaceLanguage != AppSettings.shared.language {
            // Localized rows, sidebar and search metadata are generated together.
            // Rebuild them atomically rather than mixing languages after a switch.
            DispatchQueue.main.async { [weak self] in
                guard let self, Self.activeInstance === self,
                      let oldWindow = self.window, oldWindow.isVisible,
                      self.interfaceLanguage != AppSettings.shared.language else { return }
                let route = self.navigation.selectedRoute
                let frame = oldWindow.frame
                let next = SettingsWindowController()
                Self.activeInstance = next
                next.navigation.selectPage(route, animated: false)
                next.window?.setFrame(frame, display: false)
                oldWindow.close()
                next.showWindow(nil)
                next.window?.makeKeyAndOrderFront(nil)
                next.navigation.activateCurrentPage()
            }
        }
        guard note.affectsSettings(.appearance) else { return }
        if let index = AppAppearance.allCases.firstIndex(of: AppSettings.shared.appearance) {
            appearancePopup.selectItem(at: index)
        }
    }

    @objc private func syncAppearance() {
        if let index = AppAppearance.allCases.firstIndex(of: AppSettings.shared.appearance) {
            appearancePopup.selectItem(at: index)
        }
        refreshAllPermissionsStatus()
    }

    @objc private func appearanceChanged() {
        let index = appearancePopup.indexOfSelectedItem
        guard AppAppearance.allCases.indices.contains(index) else { return }
        AppearanceTransitionAnimator.setNextOrigin(NSEvent.mouseLocation)
        AppSettings.shared.appearance = AppAppearance.allCases[index]
    }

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
            FolderSizeCalculator.shared.cancelAll()
            FolderSizeCalculator.shared.stopWatches()
        }
        AppSettings.shared.calculateFolderSizes = enabled
    }

    @objc private func oldFileDaysChanged() {
        let idx = oldFileDaysPopup.indexOfSelectedItem
        if AppSettings.availableOldFileDays.indices.contains(idx) {
            AppSettings.shared.spaceOldFileDays = AppSettings.availableOldFileDays[idx]
        }
    }

    @objc private func activeProjectDaysChanged() {
        let idx = activeProjectDaysPopup.indexOfSelectedItem
        if AppSettings.availableActiveProjectDays.indices.contains(idx) {
            AppSettings.shared.spaceActiveProjectDays = AppSettings.availableActiveProjectDays[idx]
        }
    }

    @objc private func thumbnailSizeChanged() {
        let idx = thumbnailSizePopup.indexOfSelectedItem
        if AppSettings.availableThumbnailSizes.indices.contains(idx) {
            AppSettings.shared.thumbnailItemSize = AppSettings.availableThumbnailSizes[idx]
        }
    }

    @objc private func menuBarIconChanged() {
        AppSettings.shared.showMenuBarIcon = (menuBarIconSwitch.state == .on)
    }

    private func syncLaunchAtLoginUI() {
        launchAtLoginSwitch.state = (LaunchAtLoginManager.isEnabled || LaunchAtLoginManager.requiresApproval) ? .on : .off
        launchAtLoginApprovalBtn.isHidden = !LaunchAtLoginManager.requiresApproval
    }

    @objc private func launchAtLoginChanged() {
        let wantOn = (launchAtLoginSwitch.state == .on)
        do {
            try LaunchAtLoginManager.setEnabled(wantOn)
        } catch let conflict as LaunchAtLoginPathConflict {
            LaunchAtLoginManager.presentPathConflict(conflict, in: window)
        } catch {
            AlertPresenter.showError(
                title: L("无法更新开机自启动设置", "Could Not Update Launch at Login"),
                error: error,
                in: window
            )
        }
        syncLaunchAtLoginUI()
    }

    @objc private func openLoginItemsSettingsClicked() {
        LaunchAtLoginManager.openLoginItemsSettings()
    }

    @objc private func defaultViewerChanged() {
        let enabled = defaultViewerSwitch.state == .on
        if enabled {
            let confirmation = NSAlert()
            confirmation.messageText = L("开启自动兼容定位？", "Enable compatible reveal routing?")
            confirmation.informativeText = L("Finder X 仅为已识别的非沙盒应用写入尚未设置的定位偏好，不改变原生全局关联。部分应用下次启动生效，关闭时撤销 Finder X 写入的偏好。", "Finder X sets an app-specific reveal preference only for identified non-sandboxed apps without an override. The global Finder stays native. Some apps need a restart. Turning off removes Finder X’s own preferences.")
            confirmation.addButton(withTitle: L("保留原生访达", "Keep Native Finder"))
            confirmation.addButton(withTitle: L("开启兼容定位", "Enable Routing"))
            guard confirmation.runModal() == .alertSecondButtonReturn else {
                syncFromSettings()
                return
            }
        }
        changeSystemAssociation { try await $0.setRevealEnabled(enabled) }
    }

    @objc private func restoreNativeRevealClicked() {
        changeSystemAssociation { try await $0.restoreNativeReveal() }
    }

    @objc private func folderHandlerChanged() {
        let enabled = !DefaultFileViewer.shared.status.isFolderEnabled
        changeSystemAssociation { try await $0.setFolderEnabled(enabled) }
    }

    @objc private func singlePaneExternalChanged() {
        AppSettings.shared.openExternalPathsInSinglePane = (singlePaneExternalSwitch.state == .on)
    }

    @objc private func finderRightClickChanged() {
        let enabled = finderRightClickSwitch.state == .on
        AppSettings.shared.replacesFinderContextMenu = enabled
        FinderRightClickMenu.shared.refresh(requestAccessibility: enabled)
    }

    @objc private func updateFinderRightClickStatus() {
        let enabled = AppSettings.shared.replacesFinderContextMenu
        finderRightClickSwitch.state = enabled ? .on : .off
        finderRightClickStatus.isHidden = !enabled
        finderRightClickPermission.isHidden = true
        guard enabled else { return }
        if !PermissionManager.isGranted(.accessibility) {
            finderRightClickStatus.stringValue = L("开启右键菜单需要辅助功能权限。", "Accessibility access is required to show the menu.")
            finderRightClickPermission.title = L("打开辅助功能设置", "Open Accessibility Settings")
            finderRightClickPermission.isHidden = false
        } else if !FinderRightClickMenu.shared.isRunning {
            finderRightClickStatus.stringValue = L("右键监听未启动。", "The right-click listener is unavailable.")
        } else if !FinderRightClickMenu.shared.canReadFinderWindow {
            finderRightClickStatus.stringValue = L("已启用。允许访达自动化后，也能识别隐藏路径栏的文件夹。", "Enabled. Finder automation also lets Finder X recognize folders with the path bar hidden.")
            finderRightClickPermission.title = L("授权访达自动化", "Allow Finder Automation")
            finderRightClickPermission.isHidden = false
        } else {
            finderRightClickStatus.stringValue = L("已启用", "Enabled")
        }
    }

    @objc private func requestFinderRightClickPermission() {
        if PermissionManager.isGranted(.accessibility) {
            FinderRightClickMenu.shared.requestFinderAutomation()
        } else {
            PermissionManager.openSettings(for: .accessibility)
        }
    }

    @objc private func fileDialogCompanionChanged() {
        let enabled = fileDialogCompanionSwitch.state == .on
        AppSettings.shared.fileDialogCompanionEnabled = enabled
        if enabled && !PermissionManager.isGranted(.accessibility) {
            _ = PermissionManager.requestAccessibilityPrompt()
        }
        FileDialogCompanionService.shared.syncRunningState()
        updateFileDialogCompanionStatus()
    }

    @objc private func fileDialogJumpHotKeyEnabledChanged() {
        let enabled = fileDialogJumpHotKeySwitch.state == .on
        AppSettings.shared.fileDialogJumpHotKeyEnabled = enabled
        if enabled && !PermissionManager.isGranted(.accessibility) {
            _ = PermissionManager.requestAccessibilityPrompt()
        }
        FileDialogCompanionService.shared.syncRunningState()
        updateFileDialogCompanionStatus()
    }

    @objc private func activeFoldersEnabledChanged() {
        AppSettings.shared.activeFoldersEnabled = (activeFoldersSwitch.state == .on)
        ActiveFoldersService.shared.syncRunningState()
        updateFileDialogCompanionStatus()
    }

    @objc private func revealActiveFoldersClicked() {
        ActiveFoldersService.shared.revealInFinder()
    }

    @objc private func updateFileDialogCompanionStatus() {
        let companionEnabled = AppSettings.shared.fileDialogCompanionEnabled
        let jumpEnabled = AppSettings.shared.fileDialogJumpHotKeyEnabled
        let activeEnabled = AppSettings.shared.activeFoldersEnabled

        fileDialogCompanionSwitch.state = companionEnabled ? .on : .off
        fileDialogJumpHotKeySwitch.state = jumpEnabled ? .on : .off
        fileDialogJumpHotKeyRecorder.shortcut = AppSettings.shared.fileDialogJumpHotKey
        fileDialogJumpHotKeyRecorder.isEnabled = jumpEnabled
        activeFoldersSwitch.state = activeEnabled ? .on : .off
        activeFoldersRevealButton.isEnabled = activeEnabled
        activeFoldersDragButton.isEnabled = activeEnabled
        activeFoldersDragButton.folderURL = ActiveFoldersService.rootDirectoryURL()

        fileDialogCompanionPermission.isHidden = true
        let needsAX = companionEnabled || jumpEnabled
        fileDialogCompanionStatus.isHidden = !needsAX
        if needsAX {
            if !PermissionManager.isGranted(.accessibility) {
                fileDialogCompanionStatus.stringValue = L("打开/保存面板增强需要辅助功能权限。", "Accessibility access is required for Open/Save panel enhancements.")
                fileDialogCompanionPermission.title = L("打开辅助功能设置", "Open Accessibility Settings")
                fileDialogCompanionPermission.isHidden = false
            } else if FileDialogCompanionService.shared.isRunning {
                fileDialogCompanionStatus.stringValue = L("已启用", "Enabled")
            } else {
                fileDialogCompanionStatus.stringValue = L("正在监听系统文件选择窗口…", "Listening for system Open/Save dialogs…")
            }
        }

        activeFoldersStatus.isHidden = !activeEnabled
        if activeEnabled {
            activeFoldersStatus.stringValue = L(
                "位置：\(ActiveFoldersService.rootDirectoryURL().path) — 把「活动文件夹」拖进访达侧边栏收藏即可。",
                "Path: \(ActiveFoldersService.rootDirectoryURL().path) — drag Active Folders into Finder Favorites."
            )
        }
    }

    @objc private func requestFileDialogCompanionPermission() {
        PermissionManager.openSettings(for: .accessibility)
    }

    @objc private func openFinderSyncSettings() {
        PermissionManager.openSettings(for: .finderSync)
    }



    @objc private func openOnboardingAction() {
        OnboardingWindowController.shared.present()
    }

    @objc private func restoreFinderDefaults() {
        changeSystemAssociation { try await $0.restoreDefaults() }
    }

    private func changeSystemAssociation(_ change: @escaping (DefaultFileViewer) async throws -> Void) {
        guard !changingFolderHandler else { return }
        changingFolderHandler = true
        defaultViewerSwitch.isEnabled = false
        nativeRevealButton.isEnabled = false
        folderHandlerButton.isEnabled = false
        Task {
            defer {
                changingFolderHandler = false
                defaultViewerSwitch.isEnabled = true
                nativeRevealButton.isEnabled = true
                folderHandlerButton.isEnabled = true
                syncFromSettings()
            }
            do {
                try await change(DefaultFileViewer.shared)
            } catch {
                AlertPresenter.showError(
                    title: L("默认文件管理器设置未完成", "Couldn’t finish changing the default file manager"),
                    error: error,
                    in: window
                )
            }
        }
    }

    @objc private func debugLoggingChanged() {
        let enabled = (debugLoggingSwitch.state == .on)
        AppSettings.shared.debugLoggingEnabled = enabled
        DebugLog.syncRuntimeMonitoring()
        if enabled {
            DebugLog.info("Settings", "Debug logging enabled by user")
        }
    }

    @objc private func openDebugLogClicked() {
        let logURL = DebugLog.logFileURL
        if FileManager.default.fileExists(atPath: logURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([logURL])
        } else {
            try? FileManager.default.createDirectory(at: DebugLog.logDirectoryURL, withIntermediateDirectories: true)
            NSWorkspace.shared.open(DebugLog.logDirectoryURL)
        }
    }

    @objc private func openPermissionSettingsClicked(_ sender: NSButton) {
        let kinds = PermissionKind.allCases
        guard kinds.indices.contains(sender.tag) else { return }
        PermissionManager.openSettings(for: kinds[sender.tag])
    }

    @objc private func refreshAllPermissionsStatus() {
        for row in permissionRows {
            let granted = PermissionManager.isGranted(row.kind)
            let deps = PermissionManager.dependentFeatures(for: row.kind)
            let unused = PermissionManager.isGrantedButCurrentlyUnused(row.kind)
            let anyEnabled = deps.contains { $0.isEnabled }

            if granted {
                row.statusIcon.image = NSImage(systemSymbolName: unused ? "checkmark.circle" : "checkmark.circle.fill", accessibilityDescription: "Granted")
                row.statusIcon.contentTintColor = unused ? .secondaryLabelColor : .systemGreen
                let stateText = unused
                    ? L("已授权 · 当前闲置", "Granted · Idle")
                    : L("已授权", "Granted")
                row.titleLabel.stringValue = "\(row.kind.displayName)（\(stateText)）"
            } else if anyEnabled {
                row.statusIcon.image = NSImage(systemSymbolName: "exclamationmark.circle.fill", accessibilityDescription: "Not Granted")
                row.statusIcon.contentTintColor = .systemOrange
                row.titleLabel.stringValue = "\(row.kind.displayName)（\(L("未授权", "Not Granted"))）"
            } else {
                row.statusIcon.image = NSImage(systemSymbolName: "minus.circle", accessibilityDescription: "Optional")
                row.statusIcon.contentTintColor = .tertiaryLabelColor
                row.titleLabel.stringValue = "\(row.kind.displayName)（\(L("未启用相关功能", "Not Needed"))）"
            }

            let attr = NSMutableAttributedString(
                string: L("依赖功能：", "Used by: "),
                attributes: [.font: NSFont.systemFont(ofSize: LiquidGlassTokens.FontSize.secondary), .foregroundColor: NSColor.secondaryLabelColor]
            )
            for (i, dep) in deps.enumerated() {
                if i > 0 {
                    attr.append(NSAttributedString(
                        string: "   ",
                        attributes: [.font: NSFont.systemFont(ofSize: LiquidGlassTokens.FontSize.secondary), .foregroundColor: NSColor.tertiaryLabelColor]
                    ))
                }
                let dot = dep.isEnabled ? "● " : "○ "
                let dotColor: NSColor = dep.isEnabled ? .systemGreen : .tertiaryLabelColor
                let nameColor: NSColor = dep.isEnabled ? .labelColor : .tertiaryLabelColor
                attr.append(NSAttributedString(
                    string: dot,
                    attributes: [.font: NSFont.systemFont(ofSize: LiquidGlassTokens.FontSize.secondary), .foregroundColor: dotColor]
                ))
                attr.append(NSAttributedString(
                    string: dep.name,
                    attributes: [.font: NSFont.systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: dep.isEnabled ? .medium : .regular), .foregroundColor: nameColor]
                ))
            }
            row.featuresLabel.attributedStringValue = attr
            row.titleLabel.toolTip = row.titleLabel.stringValue

            if unused {
                row.unusedHintLabel.stringValue = L(
                    "提示：依赖此权限的功能当前均已关闭，你可以在系统设置中安全收回该权限。",
                    "Tip: All features using this permission are currently off. You can safely revoke it in System Settings."
                )
                row.unusedHintLabel.isHidden = false
            } else {
                row.unusedHintLabel.isHidden = true
            }
        }
    }

    @objc private func refreshFanHelperStatus() {
        _ = SystemMonitorService.shared.refreshFanHelperStatus()
        updateFanHelperStatusUI()
    }

    @objc private func updateFanHelperStatusUI() {
        let installed = SystemMonitorService.shared.isFanHelperInstalled
        fanHelperRefreshBtn.isEnabled = !isUpdatingFanHelper
        fanHelperActionBtn.isEnabled = !isUpdatingFanHelper
        if installed {
            fanHelperStatusIcon.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: "Installed")
            fanHelperStatusIcon.contentTintColor = .systemGreen
            fanHelperStatusLabel.stringValue = L("风扇控速助手（已安装）", "Fan Control Helper (Installed)")
            fanHelperActionBtn.title = L("卸载助手…", "Uninstall Helper…")
            fanHelperDescLabel.stringValue = L(
                "已安装持久化提权助手（/Library/PrivilegedHelperTools/FinderXFanHelper），智能控温与强力降温可自动写入 SMC 调节风扇转速，无需重复输入密码。",
                "Persistent privileged helper is installed at /Library/PrivilegedHelperTools/FinderXFanHelper. Smart Cool and Max Cool can write SMC fan speed automatically without repeated password prompts."
            )
        } else {
            fanHelperStatusIcon.image = NSImage(systemSymbolName: "exclamationmark.circle.fill", accessibilityDescription: "Not Installed")
            fanHelperStatusIcon.contentTintColor = .systemOrange
            fanHelperStatusLabel.stringValue = L("风扇控速助手（未安装）", "Fan Control Helper (Not Installed)")
            fanHelperActionBtn.title = L("安装控速助手…", "Install Helper…")
            fanHelperDescLabel.stringValue = L(
                "macOS 修改风扇转速需要写入 Apple SMC（仅 root 可写）。安装一次轻量化控速助手后，智能控温在升温超过 76°C 时即可自动起转风扇，不再提示授权失败。",
                "Controlling Mac fan speed requires root SMC write access. Install the lightweight privileged helper once so Smart Cool can ramp fans automatically above 76°C."
            )
        }
        fanHelperStatusLabel.toolTip = fanHelperStatusLabel.stringValue
    }

    @objc private func fanHelperActionClicked() {
        guard !isUpdatingFanHelper else { return }
        let installed = SystemMonitorService.shared.isFanHelperInstalled
        isUpdatingFanHelper = true
        fanHelperActionBtn.isEnabled = false
        fanHelperRefreshBtn.isEnabled = false
        if installed {
            SystemMonitorService.shared.uninstallFanHelper { [weak self] _ in
                guard let self else { return }
                self.isUpdatingFanHelper = false
                self.updateFanHelperStatusUI()
            }
        } else {
            SystemMonitorService.shared.authorizeFanControl { [weak self] _ in
                guard let self else { return }
                self.isUpdatingFanHelper = false
                self.updateFanHelperStatusUI()
            }
        }
    }
}

@MainActor
private final class SettingsHostWindow: NSWindow {
    var focusSettingsSearch: (() -> Void)?
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .control, .shift, .option]) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "f" {
            focusSettingsSearch?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}


// MARK: - Active Folders drag chip

/// Small folder chip users can drag into Finder’s Favorites sidebar.
final class ActiveFoldersDragButton: NSButton, NSDraggingSource {
    var folderURL: URL? {
        didSet { toolTip = folderURL?.path }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        bezelStyle = .rounded
        image = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: nil)
        imagePosition = .imageLeading
        isBordered = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled, let url = folderURL else {
            super.mouseDown(with: event)
            return
        }
        // Ensure the folder exists before dragging.
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        item.setDraggingFrame(bounds, contents: self)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }
}

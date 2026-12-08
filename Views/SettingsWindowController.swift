import AppKit
import ApplicationServices
import FinderSync
import Foundation
import UniformTypeIdentifiers

private final class SettingsPageView: NSView {
    override var isFlipped: Bool { true }
}

private final class SettingsCardView: NSView {
    override func updateLayer() {
        super.updateLayer()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.65).cgColor
            layer?.borderColor = NSColor.separatorColor.cgColor
        }
    }

    override var wantsUpdateLayer: Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

@MainActor
private final class MenuBarSettingsTabViewController: NSViewController {
    let managerView = MenuBarManagerView()

    override func loadView() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 520))
        managerView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(managerView)
        NSLayoutConstraint.activate([
            managerView.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            managerView.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -10),
            managerView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 18),
            managerView.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -18)
        ])
        view = container
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        managerView.startMonitoring()
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        managerView.stopMonitoring()
    }
}

final class SettingsWindowController: NSWindowController {
    static let shared = SettingsWindowController()
    private let tabs = NSTabViewController()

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
    private lazy var extractionOptions = ArchiveOptionsView(action: .extract, settings: ArchiveSettings.load(.extract))
    private lazy var clipboardSettingsView = ClipboardSettingsView()
    private var clipboardTabIndex: Int = 5
    private lazy var menuBarTabVC = MenuBarSettingsTabViewController()
    private var menuBarTabIndex: Int = 6

    // Archive Password Book
    private let autoTryPasswordBookSwitch = NSSwitch()
    private let autoSaveDecryptionPasswordSwitch = NSSwitch()

    // Takeover & Permissions
    private let menuBarIconSwitch = NSSwitch()
    private let defaultViewerSwitch = NSSwitch()
    private let folderHandlerButton = NSButton()
    private let defaultViewerStatusLabel = NSTextField(wrappingLabelWithString: "")
    private let singlePaneExternalSwitch = NSSwitch()
    private let finderRightClickSwitch = NSSwitch()
    private let finderRightClickStatus = NSTextField(wrappingLabelWithString: "")
    private let finderRightClickPermission = NSButton()
    private let finderSyncStatus = NSTextField(wrappingLabelWithString: "")
    private let finderSyncButton = NSButton()
    private let desktopWidgetsSwitch = NSSwitch()
    private let systemMonitorWidgetSwitch = NSSwitch()
    private let desktopBoxWidgetSwitch = NSSwitch()
    private let hideNativeDesktopIconsSwitch = NSSwitch()
    private let lockDesktopWidgetsSwitch = NSSwitch()
    private var changingFolderHandler = false
    private let fdaStatusIcon = NSImageView()
    private let fdaStatusLabel = NSTextField(labelWithString: "")
    private let debugLoggingSwitch = NSSwitch()

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 560),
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
        NotificationCenter.default.addObserver(
            self, selector: #selector(syncAppearance), name: .appSettingsDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(updateFinderRightClickStatus), name: FinderRightClickMenu.statusDidChange, object: nil
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func showSettings() {
        syncFromSettings()
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func showClipboardSettings() {
        tabs.selectedTabViewItemIndex = clipboardTabIndex
        showSettings()
    }

    func showMenuBarSettings() {
        tabs.selectedTabViewItemIndex = menuBarTabIndex
        showSettings()
    }

    func showAbout(checkForUpdates: Bool = false) {
        tabs.selectedTabViewItemIndex = tabs.tabViewItems.count - 1
        showSettings()
        if checkForUpdates { AppUpdater.shared.check() }
    }

    private func setupUI() {
        guard let window else { return }
        tabs.tabStyle = .toolbar
        tabs.transitionOptions = []

        let appearance = makeSettingsTab(in: tabs, title: L("外观", "Appearance"), symbol: "paintbrush")
        let behavior = makeSettingsTab(in: tabs, title: L("操作", "Behavior"), symbol: "slider.horizontal.3")
        let launcher = makeSettingsTab(in: tabs, title: L("快捷启动", "Quick Launch"), symbol: "terminal")
        let compression = makeSettingsTab(in: tabs, title: L("压缩", "Compression"), symbol: "doc.zipper")
        let extraction = makeSettingsTab(in: tabs, title: L("解压", "Extraction"), symbol: "shippingbox")
        let clipboard = makeSettingsTab(in: tabs, title: L("粘贴板", "Clipboard"), symbol: "doc.on.clipboard")
        clipboardTabIndex = tabs.tabViewItems.count - 1
        clipboard.addArrangedSubview(clipboardSettingsView)
        clipboardSettingsView.widthAnchor.constraint(equalTo: clipboard.widthAnchor, constant: -44).isActive = true

        let menuBarTab = NSTabViewItem(viewController: menuBarTabVC)
        menuBarTab.label = L("菜单栏", "Menu Bar")
        menuBarTab.image = NSImage(systemSymbolName: "menubar.rectangle", accessibilityDescription: menuBarTab.label)
        tabs.addTabViewItem(menuBarTab)
        menuBarTabIndex = tabs.tabViewItems.count - 1

        let system = makeSettingsTab(in: tabs, title: L("系统", "System"), symbol: "gear")
        let about = makeSettingsTab(in: tabs, title: L("关于", "About"), symbol: "info.circle")
        let aboutCard = makeCard(rows: [AboutSettingsView()])
        about.addArrangedSubview(aboutCard)
        aboutCard.widthAnchor.constraint(equalTo: about.widthAnchor, constant: -44).isActive = true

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
                title: L("工作区材质", "Workspace Material"),
                subtitle: L("macOS 26+ 支持原生液态玻璃，旧版 macOS 自动兼容毛玻璃", "Liquid Glass on macOS 26+, Classic Frosted Glass on macOS 13–15"),
                control: materialPopup
            ),
            makeRow(
                title: L("玻璃通透程度", "Glass Translucency"),
                subtitle: L("调节四个工作区的玻璃通透度", "Adjust glass translucency in all four panes"),
                control: sliderStack
            ),
            makeRow(
                title: L("界面语言 (Language)", "Interface Language"),
                subtitle: L("也可用顶部工具栏的语言按钮切换中英文", "You can also switch languages from the toolbar"),
                control: languagePopup
            )
        ])
        appearance.addArrangedSubview(appearanceCard)
        appearanceCard.widthAnchor.constraint(equalTo: appearance.widthAnchor, constant: -44).isActive = true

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
        launcher.addArrangedSubview(launchCard)
        launchCard.widthAnchor.constraint(equalTo: launcher.widthAnchor, constant: -44).isActive = true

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
        fontPreviewLabel.lineBreakMode = .byTruncatingTail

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
        appearance.addArrangedSubview(fontCard)
        fontCard.widthAnchor.constraint(equalTo: appearance.widthAnchor, constant: -44).isActive = true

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
        behavior.addArrangedSubview(habitCard)
        habitCard.widthAnchor.constraint(equalTo: behavior.widthAnchor, constant: -44).isActive = true

        // 5. 显示与计算
        behavior.addArrangedSubview(makeSectionHeader(L("显示与计算", "Display & Calculation")))

        calcSizeSwitch.target = self
        calcSizeSwitch.action = #selector(calcSizeChanged)

        let warningLabel = NSTextField(labelWithString: L("“可能会影响浏览速度，建议仅必要时开启”", "\"May affect browsing speed\""))
        warningLabel.font = .systemFont(ofSize: 12, weight: .medium)
        warningLabel.textColor = .systemOrange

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
            makeRow(title: L("缩略图尺寸", "Thumbnail Size"), subtitle: L("调整缩略图视图中每个文件卡片的显示大小", "Adjust card size in Thumbnails view"), control: thumbnailSizePopup),
            makeRow(title: L("旧下载与安装包阈值", "Old Downloads & Installers Threshold"), subtitle: L("空间用量视图中判定为旧下载或旧安装包的未修改天数", "Days unmodified before flagging as older downloads/installers"), control: oldFileDaysPopup),
            makeRow(title: L("活跃项目判定窗口", "Active Project Window"), subtitle: L("构建产物候选中标记为「近期活跃」的项目修改天数", "Days modified to mark build candidates as Active"), control: activeProjectDaysPopup)
        ])
        behavior.addArrangedSubview(displayCard)
        displayCard.widthAnchor.constraint(equalTo: behavior.widthAnchor, constant: -44).isActive = true

        // 6. 接管原生访达
        system.addArrangedSubview(makeSectionHeader(L("接管原生访达", "Default File Manager")))

        defaultViewerSwitch.target = self
        defaultViewerSwitch.action = #selector(defaultViewerChanged)
        folderHandlerButton.target = self
        folderHandlerButton.action = #selector(folderHandlerChanged)
        folderHandlerButton.bezelStyle = .rounded

        menuBarIconSwitch.target = self
        menuBarIconSwitch.action = #selector(menuBarIconChanged)

        singlePaneExternalSwitch.target = self
        singlePaneExternalSwitch.action = #selector(singlePaneExternalChanged)

        finderRightClickSwitch.target = self
        finderRightClickSwitch.action = #selector(finderRightClickChanged)
        finderRightClickPermission.target = self
        finderRightClickPermission.action = #selector(requestFinderRightClickPermission)
        finderRightClickPermission.bezelStyle = .rounded
        finderRightClickStatus.font = .systemFont(ofSize: 11)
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

        let onboardingButton = NSButton(title: L("打开新手引导…", "Open Setup Guide…"), target: self, action: #selector(openOnboardingAction))
        onboardingButton.bezelStyle = .rounded

        let restoreButton = NSButton(title: L("恢复", "Restore"), target: self, action: #selector(restoreFinderDefaults))
        restoreButton.bezelStyle = .rounded

        defaultViewerStatusLabel.font = .systemFont(ofSize: 11)
        defaultViewerStatusLabel.textColor = .secondaryLabelColor
        let defaultViewerRow = makeRow(title: L("让 Finder X 处理「在访达中显示」", "Use Finder X for Show in Finder"),
                                       subtitle: L("部分已运行的 App 需重启", "Some running apps may need a restart"),
                                       control: defaultViewerSwitch)
        let defaultViewerControls = NSStackView(views: [defaultViewerRow, defaultViewerStatusLabel])
        defaultViewerControls.orientation = .vertical
        defaultViewerControls.alignment = .leading
        defaultViewerControls.spacing = 8
        defaultViewerRow.widthAnchor.constraint(equalTo: defaultViewerControls.widthAnchor).isActive = true
        defaultViewerStatusLabel.widthAnchor.constraint(lessThanOrEqualTo: defaultViewerControls.widthAnchor).isActive = true

        finderSyncButton.title = L("打开扩展设置…", "Open Extension Settings…")
        finderSyncButton.target = self
        finderSyncButton.action = #selector(openFinderSyncSettings)
        finderSyncButton.bezelStyle = .rounded
        finderSyncStatus.font = .systemFont(ofSize: 11)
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

        let takeoverCard = makeCard(rows: [
            defaultViewerControls,
            makeRow(title: L("默认打开文件夹的应用", "Default App for Folders"),
                    subtitle: L("由 macOS 决定是否允许更改。也可在访达中使用「服务 → 在 Finder X 中打开」。",
                                "macOS controls this association. You can also use Services → Open in Finder X from Finder."),
                    control: folderHandlerButton),
            finderSyncControls,
            rightClickControls,
            makeRow(title: L("显示菜单栏常驻图标", "Show Menu Bar Icon"), subtitle: L("在顶部菜单栏保留 Finder X 快捷入口，关闭主窗口后仍可快速唤起", "Keep a Finder X quick-access menu in the macOS menu bar"), control: menuBarIconSwitch),
            makeRow(title: L("外部路径使用独立单分区窗口", "Open External Paths in Single-Pane Window"), subtitle: L("从其他 App 定位文件/目录时弹出独立单分区窗口并高亮目标，不覆盖主窗口布局", "Reveals external paths in a single-pane window without changing main panes"), control: singlePaneExternalSwitch),
            makeRow(title: L("首次使用引导", "Setup Guide"), subtitle: L("检查权限、默认文件管理器与外部窗口设置", "Review permissions, default file manager, and external window settings"), control: onboardingButton),
            makeRow(title: L("恢复之前的默认应用", "Restore Previous Default Apps"), subtitle: nil, control: restoreButton)
        ])
        system.addArrangedSubview(takeoverCard)
        takeoverCard.widthAnchor.constraint(equalTo: system.widthAnchor, constant: -44).isActive = true

        // 7. 权限
        system.addArrangedSubview(makeSectionHeader(L("权限", "Permissions")))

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
        system.addArrangedSubview(permCard)
        permCard.widthAnchor.constraint(equalTo: system.widthAnchor, constant: -44).isActive = true

        // 8. Finder X 桌面小组件
        system.addArrangedSubview(makeSectionHeader(L("Finder X 桌面小组件", "Finder X Desktop Widgets")))

        desktopWidgetsSwitch.target = self
        desktopWidgetsSwitch.action = #selector(desktopWidgetsChanged)
        systemMonitorWidgetSwitch.target = self
        systemMonitorWidgetSwitch.action = #selector(systemMonitorWidgetChanged)
        desktopBoxWidgetSwitch.target = self
        desktopBoxWidgetSwitch.action = #selector(desktopBoxWidgetChanged)
        hideNativeDesktopIconsSwitch.target = self
        hideNativeDesktopIconsSwitch.action = #selector(hideNativeDesktopIconsChanged)
        lockDesktopWidgetsSwitch.target = self
        lockDesktopWidgetsSwitch.action = #selector(lockDesktopWidgetsChanged)

        let resetWidgetsBtn = NSButton(title: L("重置位置", "Reset Positions"), target: self, action: #selector(resetDesktopWidgetPositionsClicked))
        resetWidgetsBtn.bezelStyle = .rounded

        let widgetsCard = makeCard(rows: [
            makeRow(
                title: L("开启 Finder X 桌面小组件", "Enable Finder X Desktop Widgets"),
                subtitle: L("在桌面壁纸上贴放原生液态玻璃小组件，拖动标题栏即可调整位置", "Pins native Liquid Glass cards on your desktop; drag headers to move"),
                control: desktopWidgetsSwitch
            ),
            makeRow(
                title: L("系统状态卡片（CPU / 内存 / Swap / 磁盘 / 温度与 Top 进程）", "System Status Card (CPU / RAM / Swap / Disk / Thermal & Top)"),
                subtitle: L("每 2 秒低功耗刷新，点击磁盘条直达空间与清理", "Low-overhead 2s refresh; click Disk to open Space & Cleanup"),
                control: systemMonitorWidgetSwitch
            ),
            makeRow(
                title: L("桌面文件收纳盒（含一键按类型整理）", "Desktop Organizer Box (One-Click Tidy)"),
                subtitle: L("可折叠收纳卡片，支持分类筛选、拖入文件、按类型整理并一键撤销", "Collapsible glass box with filters, drag-and-drop, and undoable category tidy"),
                control: desktopBoxWidgetSwitch
            ),
            makeRow(
                title: L("隐藏原生桌面图标", "Hide Native Desktop Icons"),
                subtitle: L("配合桌面收纳盒保持桌面清爽；关闭小组件或退出 Finder X 时自动恢复显示", "Keeps your desktop clean while using the box; automatically restored on disable or quit"),
                control: hideNativeDesktopIconsSwitch
            ),
            makeRow(
                title: L("锁定小组件位置", "Lock Widget Positions"),
                subtitle: L("防止在桌面上误拖动小组件", "Prevents accidental dragging on the desktop"),
                control: lockDesktopWidgetsSwitch
            ),
            makeRow(
                title: L("小组件布局", "Widget Layout"),
                subtitle: L("将桌面小组件恢复到屏幕右上角默认排布", "Restore widgets to default top-right desktop positions"),
                control: resetWidgetsBtn
            )
        ])
        system.addArrangedSubview(widgetsCard)
        widgetsCard.widthAnchor.constraint(equalTo: system.widthAnchor, constant: -44).isActive = true

        // 9. 开发与调试
        system.addArrangedSubview(makeSectionHeader(L("开发与调试", "Developer & Debug")))

        debugLoggingSwitch.target = self
        debugLoggingSwitch.action = #selector(debugLoggingChanged)

        let openLogBtn = NSButton(title: L("打开日志文件", "Reveal Log File"), target: self, action: #selector(openDebugLogClicked))
        openLogBtn.bezelStyle = .rounded

        let debugCard = makeCard(rows: [
            makeRow(
                title: L("开启开发调试日志", "Enable Debug Logging"),
                subtitle: L("记录风扇控温、磁盘健康、空间/垃圾扫描、文件传输与快捷键等关键事件到 ~/Library/Logs/FinderX/finderx-debug.log", "Logs fan control, disk health, scans, file transfers, and hotkeys to ~/Library/Logs/FinderX/finderx-debug.log"),
                control: debugLoggingSwitch
            ),
            makeRow(
                title: L("调试日志位置", "Log File Location"),
                subtitle: DebugLog.logFileURL.path,
                control: openLogBtn
            )
        ])
        system.addArrangedSubview(debugCard)
        debugCard.widthAnchor.constraint(equalTo: system.widthAnchor, constant: -44).isActive = true

        addArchiveOptions(compressionOptions, action: .compress, to: compression)
        addArchiveOptions(extractionOptions, action: .extract, to: extraction)
        addPasswordBookCard(to: extraction)
        window.contentViewController = tabs
    }

    private func makeSettingsTab(in tabs: NSTabViewController, title: String, symbol: String) -> NSStackView {
        let page = NSViewController()
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        let document = SettingsPageView()
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 18
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 22, bottom: 22, right: 22)
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        NSLayoutConstraint.activate([
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor)
        ])

        page.view = scroll
        let tab = NSTabViewItem(viewController: page)
        tab.label = title
        tab.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        tabs.addTabViewItem(tab)
        return stack
    }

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
        card.widthAnchor.constraint(equalTo: page.widthAnchor, constant: -44).isActive = true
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
        card.widthAnchor.constraint(equalTo: page.widthAnchor, constant: -44).isActive = true
    }

    @objc private func resetArchiveOptions(_ sender: NSButton) {
        let action: ArchiveAction = sender.tag == 0 ? .compress : .extract
        let settings = ArchiveSettings.defaults(for: action)
        settings.save(for: action)
        if action == .compress { compressionOptions.settings = settings }
        else { extractionOptions.settings = settings }
    }

    @objc private func autoTryPasswordBookChanged() {
        ArchivePasswordPreferences.shared.autoTryPasswordBook = (autoTryPasswordBookSwitch.state == .on)
    }

    @objc private func autoSaveDecryptionPasswordChanged() {
        ArchivePasswordPreferences.shared.autoSaveDecryptionPassword = (autoSaveDecryptionPasswordSwitch.state == .on)
    }

    @objc private func openPasswordBookClicked() {
        ArchivePasswordBookWindowController.shared.showWindow(tab: .decryption)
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
        let box = SettingsCardView()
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
        compressionOptions.settings = ArchiveSettings.load(.compress)
        extractionOptions.settings = ArchiveSettings.load(.extract)
        clipboardSettingsView.syncFromSettings()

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
        let viewerStatus = DefaultFileViewer.shared.status
        defaultViewerSwitch.state = viewerStatus.isRevealEnabled ? .on : .off
        defaultViewerStatusLabel.stringValue = viewerStatus.description
        folderHandlerButton.title = viewerStatus.isFolderEnabled
            ? L("恢复文件夹关联", "Restore Folder App")
            : L("设为默认…", "Set as Default…")
        menuBarIconSwitch.state = s.showMenuBarIcon ? .on : .off
        singlePaneExternalSwitch.state = s.openExternalPathsInSinglePane ? .on : .off
        autoTryPasswordBookSwitch.state = ArchivePasswordPreferences.shared.autoTryPasswordBook ? .on : .off
        autoSaveDecryptionPasswordSwitch.state = ArchivePasswordPreferences.shared.autoSaveDecryptionPassword ? .on : .off
        updateFinderRightClickStatus()
        finderSyncStatus.stringValue = FIFinderSyncController.isExtensionEnabled
            ? L("状态：已在系统设置中启用", "Status: Enabled in System Settings")
            : L("状态：未启用（点击右侧按钮在「登录项与扩展 → 文件提供程序 / 访达」中勾选 Finder X 右键扩展）", "Status: Disabled (enable “Finder X Finder Extension” in System Settings)")
        desktopWidgetsSwitch.state = s.desktopWidgetsEnabled ? .on : .off
        systemMonitorWidgetSwitch.state = s.showSystemMonitorWidget ? .on : .off
        desktopBoxWidgetSwitch.state = s.showDesktopBoxWidget ? .on : .off
        hideNativeDesktopIconsSwitch.state = s.hideNativeDesktopIcons ? .on : .off
        lockDesktopWidgetsSwitch.state = s.desktopWidgetsLocked ? .on : .off
        systemMonitorWidgetSwitch.isEnabled = s.desktopWidgetsEnabled
        desktopBoxWidgetSwitch.isEnabled = s.desktopWidgetsEnabled
        hideNativeDesktopIconsSwitch.isEnabled = s.desktopWidgetsEnabled && s.showDesktopBoxWidget
        lockDesktopWidgetsSwitch.isEnabled = s.desktopWidgetsEnabled
        debugLoggingSwitch.state = s.debugLoggingEnabled ? .on : .off
        refreshFDAStatus()
    }

    private func updateFontPreview() {
        fontPreviewLabel.font = AppSettings.shared.listFont()
    }

    // MARK: - Actions

    @objc private func syncAppearance() {
        if let index = AppAppearance.allCases.firstIndex(of: AppSettings.shared.appearance) {
            appearancePopup.selectItem(at: index)
        }
    }

    @objc private func appearanceChanged() {
        let index = appearancePopup.indexOfSelectedItem
        guard AppAppearance.allCases.indices.contains(index) else { return }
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

    @objc private func defaultViewerChanged() {
        let enabled = defaultViewerSwitch.state == .on
        changeSystemAssociation { try await $0.setRevealEnabled(enabled) }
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
        if !AXIsProcessTrusted() {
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
        if AXIsProcessTrusted() {
            FinderRightClickMenu.shared.requestFinderAutomation()
        } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openFinderSyncSettings() {
        FIFinderSyncController.showExtensionManagementInterface()
    }

    @objc private func desktopWidgetsChanged() {
        let enabled = (desktopWidgetsSwitch.state == .on)
        AppSettings.shared.desktopWidgetsEnabled = enabled
        systemMonitorWidgetSwitch.isEnabled = enabled
        desktopBoxWidgetSwitch.isEnabled = enabled
        hideNativeDesktopIconsSwitch.isEnabled = enabled && AppSettings.shared.showDesktopBoxWidget
        lockDesktopWidgetsSwitch.isEnabled = enabled
    }

    @objc private func systemMonitorWidgetChanged() {
        AppSettings.shared.showSystemMonitorWidget = (systemMonitorWidgetSwitch.state == .on)
    }

    @objc private func desktopBoxWidgetChanged() {
        let enabled = (desktopBoxWidgetSwitch.state == .on)
        AppSettings.shared.showDesktopBoxWidget = enabled
        hideNativeDesktopIconsSwitch.isEnabled = AppSettings.shared.desktopWidgetsEnabled && enabled
    }

    @objc private func hideNativeDesktopIconsChanged() {
        AppSettings.shared.hideNativeDesktopIcons = (hideNativeDesktopIconsSwitch.state == .on)
    }

    @objc private func lockDesktopWidgetsChanged() {
        AppSettings.shared.desktopWidgetsLocked = (lockDesktopWidgetsSwitch.state == .on)
    }

    @objc private func resetDesktopWidgetPositionsClicked() {
        DesktopWidgetsController.shared.resetPositions()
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
        folderHandlerButton.isEnabled = false
        Task {
            defer {
                changingFolderHandler = false
                defaultViewerSwitch.isEnabled = true
                folderHandlerButton.isEnabled = true
                syncFromSettings()
            }
            do {
                try await change(DefaultFileViewer.shared)
            } catch {
                let alert = NSAlert()
                alert.messageText = L("默认文件管理器设置未完成", "Couldn’t finish changing the default file manager")
                alert.informativeText = error.localizedDescription
                if let window { alert.beginSheetModal(for: window, completionHandler: nil) }
                else { alert.runModal() }
            }
        }
    }

    @objc private func debugLoggingChanged() {
        let enabled = (debugLoggingSwitch.state == .on)
        AppSettings.shared.debugLoggingEnabled = enabled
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

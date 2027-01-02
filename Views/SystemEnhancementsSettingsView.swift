import AppKit
import Foundation
import UniformTypeIdentifiers

/// Owns one set of HUD, Shelf and Dock controls mounted on separate settings routes.
@MainActor
final class SystemEnhancementsSettingsView: NSObject {
    // Each group is mounted once by the Settings navigation controller.
    let hud = NSStackView()
    let shelf = NSStackView()
    let dock = NSStackView()

    // MARK: - Dynamic Island & System HUD Controls
    private let dynamicIslandHUDSwitch = NSSwitch()
    private let notchControlCenterHoverSwitch = NSSwitch()
    private let menuBarExtrasHideSwitch = NSSwitch()
    private let notchDropZoneSwitch = NSSwitch()
    private let islandInputSourceHUDSwitch = NSSwitch()
    private let islandScreenshotPreviewSwitch = NSSwitch()
    private let islandScrollVolumeSwitch = NSSwitch()
    private let systemMediaVolumeHUDSwitch = NSSwitch()

    // MARK: - File Shelf Lifecycle & Auto-Capture Controls
    private let fileShelfTTLPopup = NSPopUpButton()
    private let fileShelfAutoScreenshotsSwitch = NSSwitch()
    private let fileShelfAutoCopiedFilesSwitch = NSSwitch()
    private let fileShelfRemoveAfterDragOutSwitch = NSSwitch()

    // MARK: - Dock Click Minimize Controls
    private let dockClickSwitch = NSSwitch()
    private let dockHoverSwitch = NSSwitch()
    private let dockChromeProfilesSwitch = NSSwitch()
    private let spatialDockModePopup = NSPopUpButton()
    private let spatialDockMovePopup = NSPopUpButton()
    private let activityPicker = NSPopUpButton(frame: .zero, pullsDown: true)
    private let musicStylePopup = NSPopUpButton()
    private let activityStore: SpatialDockActivityStore
    private struct ActivityChoice {
        let kind: SpatialDockActivityKind
        var replacing: SpatialDockActivityKind?
    }
    private let spatialNativeDockSwitch = NSSwitch()
    private let spatialNativeDockStatus = NSTextField(wrappingLabelWithString: "")
    private let dockClickStatusLabel = NSTextField(wrappingLabelWithString: "")
    private let dockClickPermissionBtn = NSButton()
    private let dockBehaviorPopup = NSPopUpButton()
    private let dockFallbackSwitch = NSSwitch()
    private let dockExcludedStack = NSStackView()
    private var dockExcludedAppPanel: NSOpenPanel?
    private var dockExcludedAppPanelCloseObserver: NSObjectProtocol?
    #if DEBUG
    var dockExcludedAppPanelPresenter: ((NSOpenPanel, NSWindow?, @escaping @MainActor (NSApplication.ModalResponse, URL?) -> Void) -> Void)?
    #endif

    override convenience init() {
        self.init(activityStore: SpatialDockActivityStore())
    }

    init(activityStore: SpatialDockActivityStore) {
        self.activityStore = activityStore
        super.init()
        setupUI()
        syncFromSettings()
        NotificationCenter.default.addObserver(
            self, selector: #selector(updateDockClickStatus), name: DockClickMinimizeService.statusDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(syncFromSettings), name: NSApplication.didBecomeActiveNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(updateNativeDockStatus), name: SpatialNativeDockVisibility.didChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(relevantSettingsDidChange(_:)), name: .appSettingsDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(updateActivityPicker), name: SpatialDockActivityStore.didChange, object: activityStore.defaults
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        if let observer = dockExcludedAppPanelCloseObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func setupUI() {
        for stack in [hud, shelf, dock] {
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 12
        }
        setupDynamicIslandHUDSection(hud)
        setupFileShelfSection(shelf)
        setupDockClickSection(dock)
    }

    // MARK: - Section 1: Dynamic Island & System HUD

    private func setupDynamicIslandHUDSection(_ stack: NSStackView) {
        stack.addArrangedSubview(SettingsUI.makeSectionHeader(L("灵动岛与系统 HUD", "Dynamic Island & System HUD")))

        dynamicIslandHUDSwitch.target = self
        dynamicIslandHUDSwitch.action = #selector(dynamicIslandHUDChanged)

        let previewBtn = NSButton(title: L("预览效果", "Preview"), target: self, action: #selector(previewDynamicIslandHUDClicked))
        previewBtn.bezelStyle = .rounded

        let mainControls = NSStackView(views: [previewBtn, dynamicIslandHUDSwitch])
        mainControls.orientation = .horizontal
        mainControls.alignment = .centerY
        mainControls.spacing = 10

        notchControlCenterHoverSwitch.target = self
        notchControlCenterHoverSwitch.action = #selector(notchControlCenterHoverChanged)
        menuBarExtrasHideSwitch.target = self
        menuBarExtrasHideSwitch.action = #selector(menuBarExtrasHideChanged)
        menuBarExtrasHideSwitch.identifier = NSUserInterfaceItemIdentifier("settings.menuBarExtrasHideOriginalIcons")
        notchDropZoneSwitch.target = self
        notchDropZoneSwitch.action = #selector(notchDropZoneChanged)
        islandInputSourceHUDSwitch.target = self
        islandInputSourceHUDSwitch.action = #selector(islandInputSourceHUDChanged)
        islandScreenshotPreviewSwitch.target = self
        islandScreenshotPreviewSwitch.action = #selector(islandScreenshotPreviewChanged)
        islandScrollVolumeSwitch.target = self
        islandScrollVolumeSwitch.action = #selector(islandScrollVolumeChanged)
        systemMediaVolumeHUDSwitch.target = self
        systemMediaVolumeHUDSwitch.action = #selector(systemMediaVolumeHUDChanged)

        let card = SettingsUI.makeCard(rows: [
            SettingsUI.makeRow(
                title: L("启用顶部悬浮玻璃状态 HUD", "Enable Floating Glass Status HUD"),
                subtitle: L("在风扇切档、撤销/重做文件移动、复制成功、切换隐藏文件时，以原生通透液态玻璃胶囊贴顶展示", "Shows a top-docked clear Liquid Glass pill for fan mode switches, file undo/redo, copy confirmations, and hidden file toggles"),
                control: mainControls
            ),
            SettingsUI.makeRow(
                title: L("悬停刘海打开控制中心", "Hover Notch to Open Control Center"),
                subtitle: L("仅在具备实体刘海且不由系统灵动岛接管的内屏启用。菜单栏图标始终可手动打开控制中心。", "Only on a physical built-in notch not owned by the system Dynamic Island. The menu bar icon can still open Control Center."),
                control: notchControlCenterHoverSwitch
            ),
            SettingsUI.makeRow(
                title: L("收起原菜单栏图标（高级）", "Hide Original Menu Bar Icons (Advanced)"),
                subtitle: L("使用未公开的 macOS「允许出现在菜单栏」开关，把第三方菜单栏图标收进控制中心。系统更新后可能失效；不会隐藏 Wi‑Fi、电池、时钟等系统图标。关闭此开关或退出 Finder X 时会自动恢复。", "Uses the undocumented macOS “Allow in the Menu Bar” switch to gather third-party menu bar icons into Control Center. A system update may break hiding. Never hides Wi‑Fi, Battery, Clock, or other system icons. Turning this off or quitting Finder X restores them automatically."),
                control: menuBarExtrasHideSwitch
            ),
            SettingsUI.makeRow(
                title: L("文件拖向顶部灵动岛三区展开", "Drag Files to Top Island Three-Zone Drop"),
                subtitle: L("拖动文件逼近屏幕顶部中央时，弹性展开「暂存架 / 隔空投送 / 快转压缩」三个投递靶区", "Expands Shelf, AirDrop, and Quick Convert/Compress drop zones when dragging files near the top center"),
                control: notchDropZoneSwitch
            ),
            SettingsUI.makeRow(
                title: L("输入法切换走灵动岛瞬态提示", "Route Input Source Switch to Dynamic Island"),
                subtitle: L("开启后由顶部灵动岛统一呈现输入法切换瞬态，自动抑制独立输入法浮窗避免重叠", "Displays input source transitions in the top Dynamic Island instead of a separate floating pill"),
                control: islandInputSourceHUDSwitch
            ),
            SettingsUI.makeRow(
                title: L("新截图在灵动岛展示 4 秒轻预览卡片", "Show 4s Screenshot Preview Card in Dynamic Island"),
                subtitle: L("自动捕获新截图后在顶部展示可拖出缩略图及 OCR / 隔空投送 / 留架快捷操作", "Displays a 4-second draggable thumbnail card with OCR, AirDrop, and Keep actions for newly captured screenshots"),
                control: islandScreenshotPreviewSwitch
            ),
            SettingsUI.makeRow(
                title: L("悬停灵动岛滚轮微调音量", "Scroll on Dynamic Island to Adjust Volume"),
                subtitle: L("默认关闭防误触。开启后将鼠标移至顶部灵动岛并滚动滚轮即可平滑微调系统输出音量", "Off by default to prevent accidental scrolling. When enabled, scroll over the top island to adjust volume"),
                control: islandScrollVolumeSwitch
            ),
            SettingsUI.makeRow(
                title: L("系统音量、亮度与媒体播放灵动岛", "System Volume, Brightness & Now Playing Island"),
                subtitle: L("零轮询事件驱动监听系统音量、屏幕亮度及 Apple Music / Spotify 播放切换，原生 16 段刻度通透玻璃胶囊", "Event-driven (zero polling, no Accessibility needed) top-docked clear glass HUD for volume, brightness, and Apple Music / Spotify"),
                control: systemMediaVolumeHUDSwitch
            )
        ])
        stack.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    // MARK: - Section 2: File Shelf Lifecycle & Auto-Capture

    private func setupFileShelfSection(_ stack: NSStackView) {
        stack.addArrangedSubview(SettingsUI.makeSectionHeader(L("文件暂存架与自动收束", "File Shelf Lifecycle & Auto-Capture")))

        fileShelfTTLPopup.removeAllItems()
        for opt in AppSettings.fileShelfTTLOptions {
            fileShelfTTLPopup.addItem(withTitle: L(opt.zh, opt.en))
            fileShelfTTLPopup.lastItem?.tag = opt.seconds
        }
        fileShelfTTLPopup.target = self
        fileShelfTTLPopup.action = #selector(fileShelfTTLChanged)

        let openShelfBtn = NSButton(title: L("打开暂存架", "Open Shelf"), target: self, action: #selector(openFileShelfClicked))
        openShelfBtn.bezelStyle = .rounded

        let ttlControls = NSStackView(views: [fileShelfTTLPopup, openShelfBtn])
        ttlControls.orientation = .horizontal
        ttlControls.alignment = .centerY
        ttlControls.spacing = 8

        fileShelfAutoScreenshotsSwitch.target = self
        fileShelfAutoScreenshotsSwitch.action = #selector(fileShelfAutoScreenshotsChanged)

        fileShelfAutoCopiedFilesSwitch.target = self
        fileShelfAutoCopiedFilesSwitch.action = #selector(fileShelfAutoCopiedFilesChanged)

        fileShelfRemoveAfterDragOutSwitch.target = self
        fileShelfRemoveAfterDragOutSwitch.action = #selector(fileShelfRemoveAfterDragOutChanged)

        let card = SettingsUI.makeCard(rows: [
            SettingsUI.makeRow(
                title: L("暂存内容生命周期（自动清空）", "Shelf Item Lifecycle (Auto-Clear)"),
                subtitle: L("默认 5 分钟自动清理未固定条目，保持暂存架干净；仅清空暂存架列表，绝不删除磁盘上的原文件（也可在暂存架右上角随时修改或暂停倒计时）", "Auto-clears unpinned shelf entries after the selected duration (default 5m). Original files on disk are never touched."),
                control: ttlControls
            ),
            SettingsUI.makeRow(
                title: L("新截图自动液滴飞入暂存架", "Auto-Capture Screenshots to File Shelf"),
                subtitle: L("系统截图与剪贴板图片自动以水滴融入并去重；剪贴板图片可能保存为本机副本，未引用且超过 24 小时后在启动时清理", "Saved screenshots and clipboard images merge into the shelf with deduplication. Local clipboard copies may remain until next launch after 24 hours unreferenced."),
                control: fileShelfAutoScreenshotsSwitch, searchAliases: "Shelf screenshot 水滴 液滴 截图 暂存架"
            ),
            SettingsUI.makeRow(
                title: L("复制本地文件自动液滴飞入暂存架", "Auto-Capture Copied Files to File Shelf"),
                subtitle: L("在访达或任意应用内 ⌘C 复制文件后自动以水滴弧线收入暂存架，方便跨应用连续拖拽投递", "Automatically tucks copied local files (⌘C) into the File Shelf for effortless cross-app drag & drop"),
                control: fileShelfAutoCopiedFilesSwitch
            ),
            SettingsUI.makeRow(
                title: L("拖出后自动移除暂存条目", "Auto-Remove Items After Drag-Out"),
                subtitle: L("将文件从暂存架成功拖出到其他应用后，自动移除对应列表记录（绝不删除磁盘原文件）", "Automatically remove shelf entries once dragged out to another app. Original files on disk are never deleted."),
                control: fileShelfRemoveAfterDragOutSwitch, searchAliases: "Shelf drag remove 拖出 自动移除 暂存架"
            )
        ])
        stack.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    // MARK: - Section 3: Dock Click Minimize

    private func setupDockClickSection(_ stack: NSStackView) {
        stack.addArrangedSubview(SettingsUI.makeSectionHeader(L("Dock 与窗口", "Dock & Windows")))

        dockClickSwitch.target = self
        dockClickSwitch.action = #selector(dockClickEnabledChanged)
        dockHoverSwitch.target = self
        dockHoverSwitch.action = #selector(dockHoverEnabledChanged)
        dockChromeProfilesSwitch.target = self
        dockChromeProfilesSwitch.action = #selector(dockChromeProfilesChanged)
        dockChromeProfilesSwitch.identifier = .init("dockHover.chromeProfiles")
        dockChromeProfilesSwitch.setAccessibilityLabel(L("Chrome 窗口个人资料", "Chrome Window Profile Labels"))
        for mode in SpatialDockMode.allCases { spatialDockModePopup.addItem(withTitle: mode.title) }
        spatialDockModePopup.target = self
        spatialDockModePopup.action = #selector(spatialDockModeChanged)
        spatialDockMovePopup.target = self
        spatialDockMovePopup.action = #selector(spatialDockMoveChanged)
        activityPicker.setAccessibilityLabel(L("常驻组件", "Pinned Activities"))
        activityPicker.identifier = .init("spatialDock.activityPicker")
        musicStylePopup.identifier = .init("spatialDock.musicStyle")
        musicStylePopup.setAccessibilityLabel(L("音乐显示样式", "Music Display Style"))
        for style in SpatialDockMusicStyle.allCases { musicStylePopup.addItem(withTitle:style.title) }
        musicStylePopup.target = self
        musicStylePopup.action = #selector(musicStyleChanged)
        spatialNativeDockSwitch.target = self
        spatialNativeDockSwitch.action = #selector(spatialNativeDockChanged)
        spatialNativeDockStatus.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        spatialNativeDockStatus.textColor = .secondaryLabelColor
        SettingsUI.configureWrappingLabel(spatialNativeDockStatus)

        dockClickStatusLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        dockClickStatusLabel.textColor = .secondaryLabelColor
        SettingsUI.configureWrappingLabel(dockClickStatusLabel)
        dockClickPermissionBtn.title = L("打开辅助功能设置…", "Open Accessibility…")
        dockClickPermissionBtn.bezelStyle = .rounded
        dockClickPermissionBtn.target = self
        dockClickPermissionBtn.action = #selector(openAccessibilityClicked)

        let enabledRow = SettingsUI.makeRow(
            title: L("再次点击当前应用 Dock 图标自动收起", "Click Active App Dock Icon Again to Minimize/Hide"),
            subtitle: L("原生最小化当前桌面的窗口，再次点击仅尝试恢复本功能收起的窗口；原生与空间 Dock 共用", "Natively minimize current-Space windows; another click restores only windows minimized by Finder X, shared by the native and Spatial Dock"),
            control: dockClickSwitch
        )
        let enabledGroup = NSStackView(views: [enabledRow, dockClickStatusLabel, dockClickPermissionBtn])
        enabledGroup.orientation = .vertical
        enabledGroup.alignment = .leading
        enabledGroup.spacing = 6
        enabledGroup.detachesHiddenViews = true
        enabledRow.widthAnchor.constraint(equalTo: enabledGroup.widthAnchor).isActive = true
        dockClickStatusLabel.widthAnchor.constraint(lessThanOrEqualTo: enabledGroup.widthAnchor).isActive = true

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

        let nativeRow = SettingsUI.makeRow(
            title: L("替代系统 Dock", "Replace Native Dock"),
            subtitle: L("空间 Dock 生效时隐藏原生 Dock，关闭或退出自动恢复。切换时系统 Dock 会短暂重载。", "Hide the native Dock while Spatial Dock is active. Restore on disable or quit; the system Dock briefly reloads."),
            control: spatialNativeDockSwitch, searchAliases: "hide native dock replacement autohide 隐藏 原生 Dock 替换 程序坞"
        )
        let nativeGroup = NSStackView(views: [nativeRow, spatialNativeDockStatus])
        nativeGroup.orientation = .vertical
        nativeGroup.alignment = .leading
        nativeGroup.spacing = 4
        nativeGroup.detachesHiddenViews = true
        nativeRow.widthAnchor.constraint(equalTo: nativeGroup.widthAnchor).isActive = true
        spatialNativeDockStatus.widthAnchor.constraint(lessThanOrEqualTo: nativeGroup.widthAnchor).isActive = true
        let card = SettingsUI.makeCard(rows: [
            enabledGroup,
            SettingsUI.makeRow(
                title: L("悬停窗口速览", "Hover Window List"),
                subtitle: L("原生与空间 Dock 均支持。悬停已运行应用即可查看并选择窗口，无需录屏权限。", "Browse and select windows on hover in both native and Spatial Dock. No screen recording."),
                control: dockHoverSwitch, searchAliases: "Dock hover window preview 悬停 速览 缩略图"
            ),
            SettingsUI.makeRow(
                title: L("Chrome 窗口个人资料", "Chrome Window Profile Labels"),
                subtitle: L("空间 Dock 速览按需显示可确认的个人资料名称，仅在本机临时保留，不读取邮箱或登录信息。", "Show verified profile names in Spatial Dock previews on demand. Temporary and on-device; no email or sign-in data."),
                control: dockChromeProfilesSwitch, searchAliases: "Chrome profile accounts 个人资料 账号 窗口"
            ),
            SettingsUI.makeRow(
                title: L("空间感知 Dock（实验）", "Spatial Dock (Experimental)"),
                subtitle: L("统一 Dock：每个屏幕与桌面显示同一应用列表，窗口跟随当前桌面，即时活动照常使用。按屏幕/桌面模式保持独立窗口分组。替代系统 Dock 时，全屏底边可唤出。", "Unified Dock: the same apps on every display and Space, with app-following and live activities. Scoped modes group windows by display and desktop. Dwell at the bottom edge to reveal the replacement in full screen."),
                control: spatialDockModePopup, searchAliases: "Spatial Dock Spaces virtual desktop multi monitor display 多屏 多桌面 显示器 独立 程序坞"
            ),
            SettingsUI.makeRow(
                title: L("跨桌面打开应用", "Open Apps Across Desktops"),
                subtitle: L("按桌面模式迁移常驻应用；统一 Dock 中所有明确的运行应用均可跟随当前桌面。整个进程模式包含所有普通窗口及后续新窗口，macOS 27.3 起自动使用。", "Bring pinned apps here in scoped modes, or any unambiguous running app in Unified Dock. Entire-process mode includes ordinary and future windows; automatic on macOS 27.3 and later."),
                control: spatialDockMovePopup, searchAliases: "Space app process move window 迁移 搬移 单窗口 进程"
            ),
            SettingsUI.makeRow(
                title: L("常驻组件", "Pinned Activities"),
                subtitle: L("最多选两项，空闲时也保留在各屏幕的空间 Dock 中。取消勾选可恢复自动显示。",
                            "Keep up to two activities on each Spatial Dock, even when idle. Uncheck to show automatically."),
                control: activityPicker, searchAliases: "正在播放 播放器 QQ 音乐 日历 暂存架 固定 传输 系统压力 music player calendar pin widgets transfers Agent"
            ),
            SettingsUI.makeRow(
                title: L("音乐显示样式", "Music Display Style"),
                subtitle: L("智能：自动活动紧凑、常驻活动详细；紧凑：唱片和播放键；详细：显示真实曲名和歌手。窄屏自动收起，悬停均可展开控制。", "Automatic: compact when automatic, detailed when pinned. Compact: record and playback button. Detailed: verified track and artist. Narrow rails shrink; hover expands controls."),
                control: musicStylePopup, searchAliases: "播放器 音乐 样式 紧凑 详细 music display style compact detailed"
            ),
            nativeGroup,
            SettingsUI.makeRow(
                title: L("收起方式", "Action"),
                subtitle: L("最小化保留原生系统动画；隐藏应用适用于非 Finder 应用，不生成 Dock 缩略图", "Minimize keeps native animation; Hide applies to apps other than Finder, with no Dock thumbnails"),
                control: dockBehaviorPopup
            ),
            SettingsUI.makeRow(
                title: L("无法最小化时回退为隐藏", "Fallback to Hide if Unminimizable"),
                subtitle: L("仅当确定窗口均不支持原生最小化时回退；Finder、全屏、跨桌面不确定状态和辅助功能超时不会触发隐藏", "Fallback only for confirmed unsupported windows; never on Finder, full-screen, uncertain Space state, or AX timeout"),
                control: dockFallbackSwitch
            ),
            excludedContainer
        ])
        stack.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    // MARK: - Sync

    @objc private func relevantSettingsDidChange(_ note: Notification) {
        guard note.affectsSettingsDomain(.shelf, .hud, .dock, .language) else { return }
        syncFromSettings()
    }

    @objc func syncFromSettings() {
        let s = AppSettings.shared

        let currentTTL = s.fileShelfTTLSeconds
        if let matchIdx = AppSettings.fileShelfTTLOptions.firstIndex(where: { $0.seconds == currentTTL }) {
            fileShelfTTLPopup.selectItem(at: matchIdx)
        } else if let defaultIdx = AppSettings.fileShelfTTLOptions.firstIndex(where: { $0.seconds == 300 }) {
            fileShelfTTLPopup.selectItem(at: defaultIdx)
        }
        fileShelfAutoScreenshotsSwitch.state = s.fileShelfAutoCaptureScreenshots ? .on : .off
        fileShelfAutoCopiedFilesSwitch.state = s.fileShelfAutoCaptureCopiedFiles ? .on : .off
        fileShelfRemoveAfterDragOutSwitch.state = s.fileShelfRemoveAfterDragOut ? .on : .off

        dynamicIslandHUDSwitch.state = s.dynamicIslandHUDEnabled ? .on : .off
        notchControlCenterHoverSwitch.state = s.notchControlCenterHoverEnabled ? .on : .off
        menuBarExtrasHideSwitch.state = s.menuBarExtrasHideOriginalIcons ? .on : .off
        notchControlCenterHoverSwitch.isEnabled = s.dynamicIslandHUDEnabled
        notchDropZoneSwitch.state = s.notchDropZoneEnabled ? .on : .off
        notchDropZoneSwitch.isEnabled = s.dynamicIslandHUDEnabled
        islandInputSourceHUDSwitch.state = s.islandInputSourceHUDEnabled ? .on : .off
        islandInputSourceHUDSwitch.isEnabled = s.dynamicIslandHUDEnabled
        islandScreenshotPreviewSwitch.state = s.islandScreenshotPreviewEnabled ? .on : .off
        islandScreenshotPreviewSwitch.isEnabled = s.dynamicIslandHUDEnabled
        islandScrollVolumeSwitch.state = s.islandScrollVolumeEnabled ? .on : .off
        islandScrollVolumeSwitch.isEnabled = s.dynamicIslandHUDEnabled
        systemMediaVolumeHUDSwitch.state = s.systemMediaVolumeHUDEnabled ? .on : .off
        systemMediaVolumeHUDSwitch.isEnabled = s.dynamicIslandHUDEnabled

        dockClickSwitch.state = s.dockClickMinimizeEnabled ? .on : .off
        dockHoverSwitch.state = s.dockHoverWindowListEnabled ? .on : .off
        dockChromeProfilesSwitch.state = s.dockHoverChromeProfileLabelsEnabled ? .on : .off
        dockChromeProfilesSwitch.isEnabled = s.dockHoverWindowListEnabled
        for (idx, mode) in SpatialDockMode.allCases.enumerated() {
            if spatialDockModePopup.item(at: idx)?.title != mode.title { spatialDockModePopup.item(at: idx)?.title = mode.title }
        }
        if let idx = SpatialDockMode.allCases.firstIndex(of: s.spatialDockMode) { spatialDockModePopup.selectItem(at: idx) }
        let choices = SpatialDockAppMoveMode.availableChoices
        spatialDockMovePopup.removeAllItems()
        for choice in choices {
            let title = choice == .automatic
                ? "\(choice.title) · \(choice.effectiveOnCurrentSystem?.title ?? L("不可用", "Unavailable"))"
                : choice.title
            spatialDockMovePopup.addItem(withTitle: title)
        }
        spatialDockMovePopup.selectItem(at: choices.firstIndex(of: s.spatialDockAppMoveMode) ?? 0)
        spatialDockMovePopup.isEnabled = s.spatialDockMode.enabled && choices.count > 1
        updateActivityPicker()
        spatialNativeDockSwitch.state = s.spatialDockHidesNativeDock ? .on : .off
        spatialNativeDockSwitch.isEnabled = s.spatialDockMode.enabled && SpatialNativeDockLease.isSupported
        updateNativeDockStatus()
        if let idx = DockClickBehavior.allCases.firstIndex(of: s.dockClickBehavior) {
            dockBehaviorPopup.selectItem(at: idx)
        }
        dockFallbackSwitch.state = s.dockClickFallbackToHide ? .on : .off
        dockFallbackSwitch.isEnabled = (s.dockClickBehavior == .minimizeWindows)
        updateDockClickStatus()
        rebuildDockExcludedList()
    }

    @objc private func updateDockClickStatus() {
        let clickEnabled = AppSettings.shared.dockClickMinimizeEnabled
        let hoverEnabled = AppSettings.shared.dockHoverWindowListEnabled
        let enabled = clickEnabled || hoverEnabled
        dockClickSwitch.state = clickEnabled ? .on : .off
        dockHoverSwitch.state = hoverEnabled ? .on : .off
        dockChromeProfilesSwitch.state = AppSettings.shared.dockHoverChromeProfileLabelsEnabled ? .on : .off
        dockChromeProfilesSwitch.isEnabled = hoverEnabled
        dockClickStatusLabel.isHidden = !enabled
        dockClickPermissionBtn.isHidden = true
        guard enabled else { return }

        if !PermissionManager.isGranted(.accessibility) {
            dockClickStatusLabel.stringValue = L("需要辅助功能权限才能识别 Dock 图标与窗口。", "Accessibility permission is required to inspect Dock icons and windows.")
            dockClickStatusLabel.textColor = .systemOrange
            dockClickPermissionBtn.isHidden = false
        } else if (!clickEnabled || DockClickMinimizeService.shared.isRunning) && (!hoverEnabled || DockHoverWindowListService.shared.isRunning) {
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
            empty.textColor = LiquidGlassTokens.readableSecondaryText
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
            SettingsUI.configureTruncatingLabel(nameLbl)
            nameLbl.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(251), for: .horizontal)
            nameLbl.toolTip = app.name
            let idLbl = NSTextField(labelWithString: app.bundleIdentifier ?? app.path)
            idLbl.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
            idLbl.textColor = .secondaryLabelColor
            SettingsUI.configureTruncatingLabel(idLbl, mode: .byTruncatingMiddle)
            idLbl.toolTip = idLbl.stringValue

            let removeBtn = NSButton(title: L("移除", "Remove"), target: self, action: #selector(removeDockExcludedApp(_:)))
            removeBtn.bezelStyle = .inline
            removeBtn.controlSize = .small
            removeBtn.tag = idx

            let row = NSStackView(views: [icon, nameLbl, idLbl, NSView(), removeBtn])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 6
            dockExcludedStack.addArrangedSubview(row)
            nameLbl.widthAnchor.constraint(lessThanOrEqualTo: row.widthAnchor, multiplier: 0.55).isActive = true
            row.widthAnchor.constraint(equalTo: dockExcludedStack.widthAnchor).isActive = true
        }
    }

    // MARK: - Actions

    @objc private func fileShelfTTLChanged() {
        let idx = fileShelfTTLPopup.indexOfSelectedItem
        guard AppSettings.fileShelfTTLOptions.indices.contains(idx) else { return }
        AppSettings.shared.fileShelfTTLSeconds = AppSettings.fileShelfTTLOptions[idx].seconds
    }

    @objc private func openFileShelfClicked() {
        FileShelfController.shared.show()
    }

    @objc private func fileShelfAutoScreenshotsChanged() {
        AppSettings.shared.fileShelfAutoCaptureScreenshots = (fileShelfAutoScreenshotsSwitch.state == .on)
    }

    @objc private func fileShelfAutoCopiedFilesChanged() {
        AppSettings.shared.fileShelfAutoCaptureCopiedFiles = (fileShelfAutoCopiedFilesSwitch.state == .on)
    }

    @objc private func fileShelfRemoveAfterDragOutChanged() {
        AppSettings.shared.fileShelfRemoveAfterDragOut = (fileShelfRemoveAfterDragOutSwitch.state == .on)
    }

    @objc private func dynamicIslandHUDChanged() {
        let on = (dynamicIslandHUDSwitch.state == .on)
        AppSettings.shared.dynamicIslandHUDEnabled = on
        notchControlCenterHoverSwitch.isEnabled = on
        notchDropZoneSwitch.isEnabled = on
        islandInputSourceHUDSwitch.isEnabled = on
        islandScreenshotPreviewSwitch.isEnabled = on
        islandScrollVolumeSwitch.isEnabled = on
        systemMediaVolumeHUDSwitch.isEnabled = on
    }

    @objc private func menuBarExtrasHideChanged() {
        let wantsOn = menuBarExtrasHideSwitch.state == .on
        if !wantsOn {
            _ = MenuBarExtrasHideController.shared.restoreAll()
            AppSettings.shared.menuBarExtrasHideOriginalIcons = false
            menuBarExtrasHideSwitch.state = .off
            return
        }
        // Keep the switch visually off until the user confirms and access succeeds.
        menuBarExtrasHideSwitch.state = .off
        MenuBarExtrasHideConfirmation.confirmEnable(host: menuBarExtrasHideSwitch.window) { [weak self] accepted in
            guard let self else { return }
            guard accepted else {
                self.menuBarExtrasHideSwitch.state = .off
                AppSettings.shared.menuBarExtrasHideOriginalIcons = false
                return
            }
            let turnOn: @MainActor () -> Void = { [weak self] in
                guard let self else { return }
                MenuBarExtrasDiscovery.scan { [weak self] found in
                    DispatchQueue.main.async {
                        guard let self else { return }
                        let ok = MenuBarExtrasHideController.shared.enableHiding(bundleIDs: found.map(\.bundleID))
                        if ok {
                            AppSettings.shared.menuBarExtrasHideOriginalIcons = true
                            self.menuBarExtrasHideSwitch.state = .on
                        } else {
                            AppSettings.shared.menuBarExtrasHideOriginalIcons = false
                            self.menuBarExtrasHideSwitch.state = .off
                        }
                    }
                }
            }
            if MenuBarExtrasHideController.shared.hasFolderAccess {
                turnOn()
            } else {
                MenuBarExtrasHideController.shared.requestFolderAccess { [weak self] allowed in
                    guard let self else { return }
                    if allowed {
                        turnOn()
                    } else {
                        AppSettings.shared.menuBarExtrasHideOriginalIcons = false
                        self.menuBarExtrasHideSwitch.state = .off
                    }
                }
            }
        }
    }

    @objc private func notchControlCenterHoverChanged() {
        AppSettings.shared.notchControlCenterHoverEnabled = notchControlCenterHoverSwitch.state == .on
    }

    @objc private func notchDropZoneChanged() {
        AppSettings.shared.notchDropZoneEnabled = notchDropZoneSwitch.state == .on
    }

    @objc private func islandInputSourceHUDChanged() {
        AppSettings.shared.islandInputSourceHUDEnabled = islandInputSourceHUDSwitch.state == .on
    }

    @objc private func islandScreenshotPreviewChanged() {
        AppSettings.shared.islandScreenshotPreviewEnabled = islandScreenshotPreviewSwitch.state == .on
    }

    @objc private func islandScrollVolumeChanged() {
        AppSettings.shared.islandScrollVolumeEnabled = islandScrollVolumeSwitch.state == .on
    }

    @objc private func systemMediaVolumeHUDChanged() {
        AppSettings.shared.systemMediaVolumeHUDEnabled = (systemMediaVolumeHUDSwitch.state == .on)
    }

    @objc private func previewDynamicIslandHUDClicked() {
        DynamicIslandHUD.shared.showMeter(
            symbol: "speaker.wave.2.fill",
            label: L("音量", "Volume"),
            level: 0.625,
            accentColor: .controlAccentColor,
            isMuted: false,
            duration: 2.2
        )
    }

    @objc private func dockClickEnabledChanged() {
        let enabled = (dockClickSwitch.state == .on)
        AppSettings.shared.dockClickMinimizeEnabled = enabled
        if enabled && !PermissionManager.isGranted(.accessibility) {
            _ = PermissionManager.requestAccessibilityPrompt()
        }
        DockClickMinimizeService.shared.syncRunningState()
        updateDockClickStatus()
    }

    @objc private func dockHoverEnabledChanged() {
        let on = (dockHoverSwitch.state == .on)
        AppSettings.shared.dockHoverWindowListEnabled = on
        if on && !PermissionManager.isGranted(.accessibility) { _ = PermissionManager.requestAccessibilityPrompt() }
        DockClickMinimizeService.shared.syncRunningState()
        updateDockClickStatus()
    }

    @objc private func dockChromeProfilesChanged() {
        AppSettings.shared.dockHoverChromeProfileLabelsEnabled = dockChromeProfilesSwitch.state == .on
        DockClickMinimizeService.shared.syncRunningState()
        updateDockClickStatus()
    }

    @objc private func spatialDockMoveChanged() {
        let choices = SpatialDockAppMoveMode.availableChoices
        let index = spatialDockMovePopup.indexOfSelectedItem
        guard choices.indices.contains(index) else { return }
        AppSettings.shared.spatialDockAppMoveMode = choices[index]
    }

    @objc private func spatialDockModeChanged() {
        let idx = spatialDockModePopup.indexOfSelectedItem
        guard SpatialDockMode.allCases.indices.contains(idx) else { return }
        let mode = SpatialDockMode.allCases[idx]
        AppSettings.shared.spatialDockMode = mode
        if mode.enabled && !PermissionManager.isGranted(.accessibility) { _ = PermissionManager.requestAccessibilityPrompt() }
        SpatialDockController.shared.syncRunningState()
    }

    @objc private func updateActivityPicker() {
        let preferences = activityStore.load()
        if let index=SpatialDockMusicStyle.allCases.firstIndex(of:preferences.musicStyle) { musicStylePopup.selectItem(at:index) }
        let pinned = preferences.order.filter { preferences.pinned.contains($0) }
        let menu = NSMenu()
        let summary = pinned.isEmpty ? L("选择组件…", "Choose Activities…") : pinned.map(\.title).joined(separator: " · ")
        menu.addItem(withTitle: summary, action: nil, keyEquivalent: "")
        func choice(_ title: String, _ kind: SpatialDockActivityKind, replacing: SpatialDockActivityKind? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: #selector(selectActivity(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = ActivityChoice(kind: kind, replacing: replacing)
            return item
        }
        for kind in preferences.order {
            let item = choice(kind.title, kind)
            item.image = NSImage(systemSymbolName: kind.symbol, accessibilityDescription: nil)
            if pinned.contains(kind) {
                item.state = .on
            } else if pinned.count == SpatialDockActivityPreferences.limit {
                let replacements = NSMenu()
                for old in pinned {
                    replacements.addItem(choice(L("替换 \(old.title)", "Replace \(old.title)"), kind, replacing: old))
                }
                item.action = nil
                item.submenu = replacements
            }
            menu.addItem(item)
        }
        activityPicker.menu = menu
        activityPicker.toolTip = pinned.contains(.music)
            ? L("QQ 音乐的曲目信息和播放控制需要辅助功能权限。", "QQ Music uses Accessibility for track details and playback controls.")
            : summary
    }

    @objc private func musicStyleChanged() {
        let index=musicStylePopup.indexOfSelectedItem
        guard SpatialDockMusicStyle.allCases.indices.contains(index) else {return}
        var preferences=activityStore.load()
        preferences.musicStyle=SpatialDockMusicStyle.allCases[index]
        activityStore.save(preferences)
    }

    @objc private func selectActivity(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? ActivityChoice else { return }
        var preferences = activityStore.load()
        if preferences.pinned.contains(choice.kind) {
            preferences.unpin(choice.kind)
        } else {
            _ = preferences.pin(choice.kind, replacing: choice.replacing)
        }
        activityStore.save(preferences)
    }

    @objc private func spatialNativeDockChanged() {
        AppSettings.shared.spatialDockHidesNativeDock = (spatialNativeDockSwitch.state == .on)
        SpatialDockController.shared.syncRunningState()
        updateNativeDockStatus()
    }

    @objc private func updateNativeDockStatus() {
        let s = AppSettings.shared
        let visibility = SpatialNativeDockVisibility.shared
        var text = ""
        if visibility.hasFailure {
            text = L("系统 Dock 切换或恢复失败，可按 ⌥⌘D 临时恢复；关闭本选项后重试。", "Native Dock switch or restore failed. Press ⌥⌘D to reveal it; turn this option off and retry.")
        } else if s.spatialDockMode.enabled && s.spatialDockHidesNativeDock {
            if !SpatialNativeDockLease.isSupported { text = L("当前沙盒环境不支持替代，保留原生 Dock。", "Unavailable in the sandbox; native Dock is retained.") }
            else if !PermissionManager.isGranted(.accessibility) { text = L("授予辅助功能权限后生效。", "Requires Accessibility permission.") }
            else if !visibility.active { text = L("等待空间 Dock 就绪。", "Waiting for Spatial Dock to be ready.") }
        }
        spatialNativeDockStatus.stringValue = text
        spatialNativeDockStatus.isHidden = text.isEmpty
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
        pickAppViaPanel(title: L("选择要排除的应用", "Choose Application to Exclude")) { [weak self] picked in
            guard let self, let picked else { return }
            let entry = DockClickExcludedApp(name: picked.name, bundleIdentifier: picked.bundleID, path: picked.path)
            var current = AppSettings.shared.dockClickExcludedApps
            if !current.contains(where: { $0.id == entry.id }) {
                current.append(entry)
                AppSettings.shared.dockClickExcludedApps = current
                self.rebuildDockExcludedList()
            }
        }
    }

    @objc private func removeDockExcludedApp(_ sender: NSButton) {
        var current = AppSettings.shared.dockClickExcludedApps
        guard current.indices.contains(sender.tag) else { return }
        current.remove(at: sender.tag)
        AppSettings.shared.dockClickExcludedApps = current
        rebuildDockExcludedList()
    }

    private typealias PickedApp = (name: String, bundleID: String?, path: String)

    private func pickAppViaPanel(title: String, completion: @escaping @MainActor (PickedApp?) -> Void) {
        guard dockExcludedAppPanel == nil else { return }
        let panel = NSOpenPanel()
        panel.title = title
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        dockExcludedAppPanel = panel

        let host = dock.window ?? dockExcludedStack.window
        if let host {
            dockExcludedAppPanelCloseObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: host, queue: .main
            ) { [weak panel] _ in
                MainActor.assumeIsolated { panel?.cancel(nil) }
            }
        }

        let finish: @MainActor (NSApplication.ModalResponse, URL?) -> Void = { [weak self, weak panel] response, url in
            guard let self, let panel, self.dockExcludedAppPanel === panel else { return }
            self.dockExcludedAppPanel = nil
            if let observer = self.dockExcludedAppPanelCloseObserver {
                NotificationCenter.default.removeObserver(observer)
                self.dockExcludedAppPanelCloseObserver = nil
            }
            guard response == .OK, let url else {
                completion(nil)
                return
            }
            let bundle = Bundle(url: url)
            let bid = bundle?.bundleIdentifier
            let name = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? url.deletingPathExtension().lastPathComponent
            completion((name, bid, url.path))
        }

        #if DEBUG
        if let presenter = dockExcludedAppPanelPresenter {
            presenter(panel, host, finish)
            return
        }
        #endif

        let handler: (NSApplication.ModalResponse) -> Void = { [weak panel] response in
            MainActor.assumeIsolated { finish(response, panel?.url) }
        }
        if let host {
            panel.beginSheetModal(for: host, completionHandler: handler)
        } else {
            panel.begin(completionHandler: handler)
        }
    }
}

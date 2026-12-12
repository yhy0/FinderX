import AppKit
import Foundation
import QuartzCore

// MARK: - Pixel Pet & Desktop Widgets Studio (inside the "Finder X" Tab)

@MainActor
final class PixelPetStudioView: NSView {
    private enum StudioTab: Int {
        case pet = 0
        case widgets = 1
        case inputStats = 2
    }

    private var activeTab: StudioTab = .pet
    private let tabBar = StudioSubTabPillBar(titles: [
        L("桌宠", "Pet"),
        L("小组件", "Widgets"),
        L("键盘与鼠标", "Keyboard & Mouse")
    ])

    // Tab 1: Pet
    private let petScrollView = NSScrollView()
    private let petDocumentView = FlippedDocumentView()
    private let petStack = NSStackView()
    private let showPetSwitch = NSSwitch()
    private let scaleSegmented = NSSegmentedControl()
    private let autoRoamSwitch = NSSwitch()
    private let audioRhythmSwitch = NSSwitch()
    private let shichenAutoSwitch = NSSwitch()
    private let shichenStatusLabel = NSTextField(labelWithString: "")
    private let petWorldAutoSwitch = NSSwitch()
    private let petWorldIdlePopup = NSPopUpButton()
    private var themeCards: [PixelPetTheme: PetCharacterCardView] = [:]

    // Tab 2: Widgets
    private let widgetsScrollView = NSScrollView()
    private let widgetsDocumentView = FlippedDocumentView()
    private let widgetsStack = NSStackView()
    private let desktopWidgetsSwitch = NSSwitch()
    private let systemMonitorSwitch = NSSwitch()
    private let desktopBoxSwitch = NSSwitch()
    private let productivitySwitch = NSSwitch()
    private let hideDesktopIconsSwitch = NSSwitch()
    private let lockWidgetsSwitch = NSSwitch()
    private let openRouterKeyField = NSSecureTextField()

    // Tab 3: Pixel Keyboard & Mouse Heatmap
    private let inputHeatmapView = PixelInputHeatmapView()

    override var isHidden: Bool {
        didSet {
            syncHeatmapActiveState()
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
        syncFromSettings()
        switchTab(.pet, animated: false)
        NotificationCenter.default.addObserver(
            self, selector: #selector(syncFromSettings), name: .appSettingsDidChange, object: nil
        )
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func syncHeatmapActiveState() {
        inputHeatmapView.setActive(!isHidden && activeTab == .inputStats)
    }

    private func setupUI() {
        tabBar.onSelect = { [weak self] idx in
            guard let tab = StudioTab(rawValue: idx) else { return }
            self?.switchTab(tab, animated: true)
        }

        let tabHeaderRow = NSStackView(views: [tabBar, NSView()])
        tabHeaderRow.orientation = .horizontal
        tabHeaderRow.alignment = .centerY
        tabHeaderRow.spacing = 8
        tabHeaderRow.translatesAutoresizingMaskIntoConstraints = false

        configureScrollContainer(scrollView: petScrollView, documentView: petDocumentView, stack: petStack)
        configureScrollContainer(scrollView: widgetsScrollView, documentView: widgetsDocumentView, stack: widgetsStack)
        inputHeatmapView.translatesAutoresizingMaskIntoConstraints = false

        addSubview(tabHeaderRow)
        addSubview(petScrollView)
        addSubview(widgetsScrollView)
        addSubview(inputHeatmapView)

        NSLayoutConstraint.activate([
            tabHeaderRow.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            tabHeaderRow.leadingAnchor.constraint(equalTo: leadingAnchor),
            tabHeaderRow.trailingAnchor.constraint(equalTo: trailingAnchor),

            petScrollView.topAnchor.constraint(equalTo: tabHeaderRow.bottomAnchor, constant: 10),
            petScrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            petScrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            petScrollView.trailingAnchor.constraint(equalTo: trailingAnchor),

            widgetsScrollView.topAnchor.constraint(equalTo: tabHeaderRow.bottomAnchor, constant: 10),
            widgetsScrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            widgetsScrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            widgetsScrollView.trailingAnchor.constraint(equalTo: trailingAnchor),

            inputHeatmapView.topAnchor.constraint(equalTo: tabHeaderRow.bottomAnchor, constant: 10),
            inputHeatmapView.bottomAnchor.constraint(equalTo: bottomAnchor),
            inputHeatmapView.leadingAnchor.constraint(equalTo: leadingAnchor),
            inputHeatmapView.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])

        // Populate Tab 1: Pet
        let petControlCard = buildPetControlCard()
        petStack.addArrangedSubview(petControlCard)
        petControlCard.widthAnchor.constraint(equalTo: petStack.widthAnchor).isActive = true

        petStack.addArrangedSubview(makeSubHeader(L("十二生肖形象（点击立即切换）", "Chinese Zodiac (Click to Switch)")))
        let zodiacGrid = buildCharacterGrid(themes: PixelPetTheme.zodiacCases, columns: 6)
        petStack.addArrangedSubview(zodiacGrid)
        zodiacGrid.widthAnchor.constraint(equalTo: petStack.widthAnchor).isActive = true

        // Populate Tab 2: Widgets
        widgetsStack.addArrangedSubview(makeSectionHeader(L("桌面小组件与 AI 额度", "Desktop Widgets & AI Quotas")))
        let widgetsCard = buildWidgetsCard()
        widgetsStack.addArrangedSubview(widgetsCard)
        widgetsCard.widthAnchor.constraint(equalTo: widgetsStack.widthAnchor).isActive = true
    }

    private func configureScrollContainer(scrollView: NSScrollView, documentView: FlippedDocumentView, stack: NSStackView) {
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        documentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentView

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 4, left: 0, bottom: 20, right: 4)
        stack.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(stack)

        NSLayoutConstraint.activate([
            documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            stack.topAnchor.constraint(equalTo: documentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: documentView.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: documentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: documentView.trailingAnchor)
        ])
    }

    private func switchTab(_ tab: StudioTab, animated: Bool) {
        activeTab = tab
        tabBar.select(index: tab.rawValue, animated: animated)

        petScrollView.isHidden = (tab != .pet)
        widgetsScrollView.isHidden = (tab != .widgets)
        inputHeatmapView.isHidden = (tab != .inputStats)
        syncHeatmapActiveState()

        guard animated else { return }
        let target: NSView
        switch tab {
        case .pet: target = petScrollView
        case .widgets: target = widgetsScrollView
        case .inputStats: target = inputHeatmapView
        }
        target.wantsLayer = true
        target.alphaValue = 0.0
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            target.animator().alphaValue = 1.0
        }
    }

    private func makeSectionHeader(_ title: String) -> NSTextField {
        let lbl = NSTextField(labelWithString: title)
        lbl.font = .systemFont(ofSize: 13.5, weight: .semibold)
        lbl.textColor = .labelColor
        return lbl
    }

    private func makeSubHeader(_ title: String) -> NSTextField {
        let lbl = NSTextField(labelWithString: title)
        lbl.font = .systemFont(ofSize: 11.5, weight: .medium)
        lbl.textColor = .secondaryLabelColor
        return lbl
    }

    private func buildPetControlCard() -> NSView {
        let card = SpaceRoundedCardView(cornerRadius: 12, showsBorder: true)

        showPetSwitch.controlSize = .small
        showPetSwitch.target = self
        showPetSwitch.action = #selector(showPetChanged)

        let showTitle = NSTextField(labelWithString: L("开启桌宠", "Enable Pet"))
        showTitle.font = .systemFont(ofSize: 12.5, weight: .semibold)

        scaleSegmented.segmentCount = PixelPetScale.allCases.count
        scaleSegmented.trackingMode = .selectOne
        scaleSegmented.controlSize = .small
        for (idx, sc) in PixelPetScale.allCases.enumerated() {
            let shortLabel: String
            switch sc {
            case .small: shortLabel = L("小", "S")
            case .medium: shortLabel = L("中", "M")
            case .large: shortLabel = L("大", "L")
            }
            scaleSegmented.setLabel(shortLabel, forSegment: idx)
        }
        scaleSegmented.target = self
        scaleSegmented.action = #selector(scaleChanged)

        let sizeLbl = NSTextField(labelWithString: L("大小", "Size"))
        sizeLbl.font = .systemFont(ofSize: 12)
        sizeLbl.textColor = .secondaryLabelColor

        autoRoamSwitch.controlSize = .small
        autoRoamSwitch.target = self
        autoRoamSwitch.action = #selector(autoRoamChanged)
        let roamLbl = NSTextField(labelWithString: L("自动巡逻", "Auto Roam"))
        roamLbl.font = .systemFont(ofSize: 12)
        roamLbl.textColor = .secondaryLabelColor

        audioRhythmSwitch.controlSize = .small
        audioRhythmSwitch.target = self
        audioRhythmSwitch.action = #selector(audioRhythmChanged)
        audioRhythmSwitch.isEnabled = SystemAudioBeatService.isSupportedOnCurrentOS
        audioRhythmSwitch.toolTip = SystemAudioBeatService.isSupportedOnCurrentOS
            ? L("开启后桌宠会随着系统播放的音乐节拍跳动并飘出像素音符（仅内存分析，不录音）", "Pets bounce and emit pixel notes in sync with system audio beats (in-memory only)")
            : L("系统音频律动需要 macOS 14.2 及以上版本", "Audio rhythm requires macOS 14.2 or later")
        let audioLbl = NSTextField(labelWithString: L("音乐律动", "Music Beat"))
        audioLbl.font = .systemFont(ofSize: 12)
        audioLbl.textColor = SystemAudioBeatService.isSupportedOnCurrentOS ? .secondaryLabelColor : .tertiaryLabelColor
        audioLbl.toolTip = audioRhythmSwitch.toolTip

        let castSkillBtn = SpacePillButton(title: L("试放清理技能", "Preview Skill"), symbol: "sparkles", tone: .accent)
        castSkillBtn.target = self
        castSkillBtn.action = #selector(previewSkillClicked)

        let randomBtn = SpacePillButton(title: L("随机切换", "Random"), symbol: "shuffle", tone: .subtle)
        randomBtn.target = self
        randomBtn.action = #selector(randomThemeClicked)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let row = NSStackView(views: [
            showPetSwitch, showTitle,
            makeVerticalDivider(),
            sizeLbl, scaleSegmented,
            makeVerticalDivider(),
            autoRoamSwitch, roamLbl,
            makeVerticalDivider(),
            audioRhythmSwitch, audioLbl,
            spacer,
            randomBtn, castSkillBtn
        ])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10

        let hDivider1 = NSView()
        hDivider1.wantsLayer = true
        hDivider1.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
        hDivider1.translatesAutoresizingMaskIntoConstraints = false
        hDivider1.heightAnchor.constraint(equalToConstant: 1).isActive = true

        shichenAutoSwitch.controlSize = .small
        shichenAutoSwitch.target = self
        shichenAutoSwitch.action = #selector(shichenAutoChanged)
        let shichenLbl = NSTextField(labelWithString: L("十二时辰自动轮换", "12-Shichen Auto-Switch"))
        shichenLbl.font = .systemFont(ofSize: 12, weight: .medium)
        shichenLbl.textColor = .labelColor

        shichenStatusLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        shichenStatusLabel.textColor = .secondaryLabelColor

        let previewStageBtn = SpacePillButton(title: L("演示时辰换场", "Preview Transition"), symbol: "wand.and.stars", tone: .subtle)
        previewStageBtn.toolTip = L("立即演示当前生肖退场与下一时辰生肖登场的专属特效", "Preview signature stage exit & entrance choreography for the next Shichen zodiac")
        previewStageBtn.target = self
        previewStageBtn.action = #selector(previewStageClicked)

        let shichenSpacer = NSView()
        shichenSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let shichenRow = NSStackView(views: [
            shichenAutoSwitch, shichenLbl,
            makeVerticalDivider(),
            shichenStatusLabel,
            shichenSpacer,
            previewStageBtn
        ])
        shichenRow.orientation = .horizontal
        shichenRow.alignment = .centerY
        shichenRow.spacing = 10

        let hDivider = NSView()
        hDivider.wantsLayer = true
        hDivider.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
        hDivider.translatesAutoresizingMaskIntoConstraints = false
        hDivider.heightAnchor.constraint(equalToConstant: 1).isActive = true

        petWorldAutoSwitch.controlSize = .small
        petWorldAutoSwitch.target = self
        petWorldAutoSwitch.action = #selector(petWorldAutoChanged)
        let worldAutoLbl = NSTextField(labelWithString: L("空闲自动进入桌宠世界（全员玩耍 / 交友 / 对战）", "Auto-launch Pet World on Idle (Play / Friends / Duels)"))
        worldAutoLbl.font = .systemFont(ofSize: 12)
        worldAutoLbl.textColor = .secondaryLabelColor
        worldAutoLbl.toolTip = L("macOS 系统密码锁屏界面由系统隔离，开启后会在进入锁屏前空闲指定时间时自动展开全屏桌宠世界", "macOS isolates the system password lock screen; launches full-screen Pet World automatically after idle before lock")

        petWorldIdlePopup.controlSize = .small
        petWorldIdlePopup.font = .systemFont(ofSize: 11.5)
        petWorldIdlePopup.removeAllItems()
        for mins in [1, 3, 5, 10] {
            petWorldIdlePopup.addItem(withTitle: L("空闲 \(mins) 分钟", "Idle \(mins) min"))
            petWorldIdlePopup.lastItem?.tag = mins
        }
        petWorldIdlePopup.target = self
        petWorldIdlePopup.action = #selector(petWorldIdleChanged)

        let installSaverBtn = SpacePillButton(title: L("安装为系统屏保", "Install Screen Saver"), symbol: "display", tone: .subtle)
        installSaverBtn.toolTip = L("将「桌宠世界」安装到 macOS 系统屏幕保护程序，可在系统设置中选择", "Install Pet World as a native macOS Screen Saver in System Settings")
        installSaverBtn.target = self
        installSaverBtn.action = #selector(installPetWorldScreenSaverClicked)

        let openWorldBtn = SpacePillButton(title: L("进入桌宠世界", "Pet World"), symbol: "moon.stars", tone: .accent)
        openWorldBtn.target = self
        openWorldBtn.action = #selector(openPetWorldClicked)

        let worldSpacer = NSView()
        worldSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let worldRow = NSStackView(views: [
            petWorldAutoSwitch, worldAutoLbl,
            petWorldIdlePopup,
            worldSpacer,
            installSaverBtn,
            openWorldBtn
        ])
        worldRow.orientation = .horizontal
        worldRow.alignment = .centerY
        worldRow.spacing = 10

        let outer = NSStackView(views: [row, hDivider1, shichenRow, hDivider, worldRow])
        outer.orientation = .vertical
        outer.alignment = .leading
        outer.spacing = 10
        outer.translatesAutoresizingMaskIntoConstraints = false

        card.addSubview(outer)
        NSLayoutConstraint.activate([
            outer.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            outer.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
            outer.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            outer.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            row.widthAnchor.constraint(equalTo: outer.widthAnchor),
            hDivider1.widthAnchor.constraint(equalTo: outer.widthAnchor),
            shichenRow.widthAnchor.constraint(equalTo: outer.widthAnchor),
            hDivider.widthAnchor.constraint(equalTo: outer.widthAnchor),
            worldRow.widthAnchor.constraint(equalTo: outer.widthAnchor)
        ])
        return card
    }

    private func makeVerticalDivider() -> NSView {
        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.6).cgColor
        v.translatesAutoresizingMaskIntoConstraints = false
        v.widthAnchor.constraint(equalToConstant: 1).isActive = true
        v.heightAnchor.constraint(equalToConstant: 16).isActive = true
        return v
    }

    private func buildCharacterGrid(themes: [PixelPetTheme], columns: Int) -> NSView {
        let outer = NSStackView()
        outer.orientation = .vertical
        outer.alignment = .leading
        outer.spacing = 8

        var idx = 0
        while idx < themes.count {
            let rowStack = NSStackView()
            rowStack.orientation = .horizontal
            rowStack.distribution = .fillEqually
            rowStack.spacing = 8
            for col in 0..<columns {
                let itemIdx = idx + col
                if itemIdx < themes.count {
                    let theme = themes[itemIdx]
                    let card = PetCharacterCardView(theme: theme)
                    card.onSelect = { [weak self] selected in
                        self?.selectTheme(selected)
                    }
                    themeCards[theme] = card
                    rowStack.addArrangedSubview(card)
                } else {
                    rowStack.addArrangedSubview(NSView())
                }
            }
            outer.addArrangedSubview(rowStack)
            rowStack.widthAnchor.constraint(equalTo: outer.widthAnchor).isActive = true
            idx += columns
        }
        return outer
    }

    private func buildWidgetsCard() -> NSView {
        desktopWidgetsSwitch.target = self
        desktopWidgetsSwitch.action = #selector(desktopWidgetsChanged)
        systemMonitorSwitch.target = self
        systemMonitorSwitch.action = #selector(systemMonitorChanged)
        desktopBoxSwitch.target = self
        desktopBoxSwitch.action = #selector(desktopBoxChanged)
        productivitySwitch.target = self
        productivitySwitch.action = #selector(productivityChanged)
        hideDesktopIconsSwitch.target = self
        hideDesktopIconsSwitch.action = #selector(hideDesktopIconsChanged)
        lockWidgetsSwitch.target = self
        lockWidgetsSwitch.action = #selector(lockWidgetsChanged)

        openRouterKeyField.placeholderString = "sk-or-v1-..."
        openRouterKeyField.controlSize = .small
        openRouterKeyField.widthAnchor.constraint(equalToConstant: 200).isActive = true
        openRouterKeyField.target = self
        openRouterKeyField.action = #selector(openRouterKeyCommitted)

        let resetKeysBtn = SpacePillButton(title: L("重置今日按键", "Reset Today"), symbol: "arrow.counterclockwise", tone: .subtle)
        resetKeysBtn.target = self
        resetKeysBtn.action = #selector(resetTodayInputStatsClicked)

        let resetPosBtn = SpacePillButton(title: L("重置组件位置", "Reset Positions"), symbol: "rectangle.arrowtriangle.2.inward", tone: .subtle)
        resetPosBtn.target = self
        resetPosBtn.action = #selector(resetWidgetPositionsClicked)

        let actionStack = NSStackView(views: [resetKeysBtn, resetPosBtn])
        actionStack.orientation = .horizontal
        actionStack.spacing = 8

        return SettingsUI.makeCard(rows: [
            SettingsUI.makeRow(
                title: L("开启 Finder X 桌面小组件", "Enable Finder X Desktop Widgets"),
                subtitle: L("在桌面壁纸上贴放原生液态玻璃小组件，拖动标题栏即可调整位置", "Pins native Liquid Glass cards on your desktop; drag headers to move"),
                control: desktopWidgetsSwitch
            ),
            SettingsUI.makeRow(
                title: L("系统状态卡片", "System Status Card"),
                subtitle: L("CPU / 内存 / Swap / 磁盘 / 温度与 Top 进程，每 2 秒低功耗刷新", "CPU / RAM / Swap / Disk / Thermal & Top processes (2s refresh)"),
                control: systemMonitorSwitch
            ),
            SettingsUI.makeRow(
                title: L("桌面文件收纳盒", "Desktop Organizer Box"),
                subtitle: L("可折叠收纳卡片，支持分类筛选、拖入文件、按类型整理并一键撤销", "Collapsible glass box with category filters and undoable tidy"),
                control: desktopBoxSwitch
            ),
            SettingsUI.makeRow(
                title: L("键鼠统计与 AI 额度卡片（Claude / Codex / Antigravity / Cursor）", "Input Stats & AI Quotas Card"),
                subtitle: L("仅统计按键次数与移动距离（绝不记录输入内容），并实时读取本机 AI 额度", "Counts-only input stats + live local AI quota monitor"),
                control: productivitySwitch
            ),
            SettingsUI.makeRow(
                title: L("隐藏原生桌面图标", "Hide Native Desktop Icons"),
                subtitle: L("配合桌面收纳盒保持桌面清爽；关闭小组件或退出 Finder X 时自动恢复", "Restores automatically when widgets are disabled or Finder X quits"),
                control: hideDesktopIconsSwitch
            ),
            SettingsUI.makeRow(
                title: L("锁定小组件位置", "Lock Widget Positions"),
                subtitle: L("防止在桌面上误拖动小组件", "Prevents accidental dragging on the desktop"),
                control: lockWidgetsSwitch
            ),
            SettingsUI.makeRow(
                title: L("OpenRouter API Key（可选）", "OpenRouter API Key (Optional)"),
                subtitle: L("回车保存，用于在 AI 额度卡片中查询 OpenRouter 余额", "Press Return to save for OpenRouter credit tracking"),
                control: openRouterKeyField
            ),
            SettingsUI.makeRow(
                title: L("数据与布局维护", "Data & Layout"),
                subtitle: L("键鼠统计仅保存在本机 ~/Library/Application Support/FinderX/input_stats.json", "Stored locally only in Application Support"),
                control: actionStack
            )
        ])
    }

    @objc func syncFromSettings() {
        let s = AppSettings.shared
        showPetSwitch.state = s.showPixelPet ? .on : .off
        if let sIdx = PixelPetScale.allCases.firstIndex(of: s.pixelPetScale) {
            scaleSegmented.selectedSegment = sIdx
        }
        autoRoamSwitch.state = s.pixelPetAutoRoam ? .on : .off
        audioRhythmSwitch.state = (s.pixelPetAudioRhythm && SystemAudioBeatService.isSupportedOnCurrentOS) ? .on : .off
        shichenAutoSwitch.state = s.pixelPetZodiacShichenAutoSwitch ? .on : .off
        let curShichen = ChineseShichen.current()
        shichenStatusLabel.stringValue = L(
            "当前：\(curShichen.name)（\(curShichen.rangeText)）· 值班 \(curShichen.theme.title)",
            "Now: \(curShichen.name) (\(curShichen.rangeText)) · \(curShichen.theme.title)"
        )
        petWorldAutoSwitch.state = s.pixelPetWorldAutoTrigger ? .on : .off
        petWorldIdlePopup.isEnabled = s.pixelPetWorldAutoTrigger
        if !petWorldIdlePopup.selectItem(withTag: s.pixelPetWorldIdleMinutes) {
            petWorldIdlePopup.selectItem(withTag: 3)
        }
        for (theme, card) in themeCards {
            card.isSelected = (theme == s.pixelPetTheme)
        }

        desktopWidgetsSwitch.state = s.desktopWidgetsEnabled ? .on : .off
        systemMonitorSwitch.state = s.showSystemMonitorWidget ? .on : .off
        desktopBoxSwitch.state = s.showDesktopBoxWidget ? .on : .off
        productivitySwitch.state = s.showProductivityWidget ? .on : .off
        hideDesktopIconsSwitch.state = s.hideNativeDesktopIcons ? .on : .off
        lockWidgetsSwitch.state = s.desktopWidgetsLocked ? .on : .off

        systemMonitorSwitch.isEnabled = s.desktopWidgetsEnabled
        desktopBoxSwitch.isEnabled = s.desktopWidgetsEnabled
        productivitySwitch.isEnabled = s.desktopWidgetsEnabled
        hideDesktopIconsSwitch.isEnabled = s.desktopWidgetsEnabled && s.showDesktopBoxWidget
        lockWidgetsSwitch.isEnabled = s.desktopWidgetsEnabled

        if openRouterKeyField.currentEditor() == nil {
            openRouterKeyField.stringValue = s.openRouterAPIKey
        }
    }

    private func selectTheme(_ theme: PixelPetTheme) {
        if AppSettings.shared.pixelPetZodiacShichenAutoSwitch {
            AppSettings.shared.pixelPetZodiacShichenAutoSwitch = false
        }
        AppSettings.shared.pixelPetTheme = theme
        if !AppSettings.shared.showPixelPet {
            AppSettings.shared.showPixelPet = true
        }
    }

    @objc private func shichenAutoChanged() {
        let enabled = (shichenAutoSwitch.state == .on)
        AppSettings.shared.pixelPetZodiacShichenAutoSwitch = enabled
        if enabled && !AppSettings.shared.showPixelPet {
            AppSettings.shared.showPixelPet = true
        }
    }

    @objc private func previewStageClicked() {
        if !AppSettings.shared.showPixelPet {
            AppSettings.shared.showPixelPet = true
        }
        NotificationCenter.default.post(name: .finderXPetPreviewStageTransition, object: nil)
    }

    @objc private func showPetChanged() {
        AppSettings.shared.showPixelPet = (showPetSwitch.state == .on)
    }

    @objc private func scaleChanged() {
        let idx = scaleSegmented.selectedSegment
        if PixelPetScale.allCases.indices.contains(idx) {
            AppSettings.shared.pixelPetScale = PixelPetScale.allCases[idx]
        }
    }

    @objc private func autoRoamChanged() {
        AppSettings.shared.pixelPetAutoRoam = (autoRoamSwitch.state == .on)
    }

    @objc private func audioRhythmChanged() {
        let enabled = (audioRhythmSwitch.state == .on)
        AppSettings.shared.pixelPetAudioRhythm = enabled
        if enabled && !AppSettings.shared.showPixelPet {
            AppSettings.shared.showPixelPet = true
        }
    }

    @objc private func petWorldAutoChanged() {
        AppSettings.shared.pixelPetWorldAutoTrigger = (petWorldAutoSwitch.state == .on)
        petWorldIdlePopup.isEnabled = AppSettings.shared.pixelPetWorldAutoTrigger
        PixelPetWorldController.shared.syncIdleWatcher()
    }

    @objc private func petWorldIdleChanged() {
        if let tag = petWorldIdlePopup.selectedItem?.tag, tag >= 1 {
            AppSettings.shared.pixelPetWorldIdleMinutes = tag
            PixelPetWorldController.shared.syncIdleWatcher()
        }
    }

    @objc private func openPetWorldClicked() {
        PixelPetWorldController.shared.show(autoTriggered: false)
    }

    @objc private func installPetWorldScreenSaverClicked() {
        PixelPetWorldController.shared.installSystemScreenSaver()
    }

    @objc private func previewSkillClicked() {
        if !AppSettings.shared.showPixelPet {
            AppSettings.shared.showPixelPet = true
        }
        NotificationCenter.default.post(
            name: .finderXPetSkillCleaningExecuted,
            object: nil,
            userInfo: ["freedBytes": Int64(1_280_000_000), "itemCount": 18]
        )
    }

    @objc private func randomThemeClicked() {
        let candidates = PixelPetTheme.allCases.filter { $0 != AppSettings.shared.pixelPetTheme }
        if let picked = candidates.randomElement() {
            selectTheme(picked)
        }
    }

    @objc private func desktopWidgetsChanged() {
        AppSettings.shared.desktopWidgetsEnabled = (desktopWidgetsSwitch.state == .on)
    }

    @objc private func systemMonitorChanged() {
        AppSettings.shared.showSystemMonitorWidget = (systemMonitorSwitch.state == .on)
    }

    @objc private func desktopBoxChanged() {
        AppSettings.shared.showDesktopBoxWidget = (desktopBoxSwitch.state == .on)
    }

    @objc private func productivityChanged() {
        AppSettings.shared.showProductivityWidget = (productivitySwitch.state == .on)
    }

    @objc private func hideDesktopIconsChanged() {
        AppSettings.shared.hideNativeDesktopIcons = (hideDesktopIconsSwitch.state == .on)
    }

    @objc private func lockWidgetsChanged() {
        AppSettings.shared.desktopWidgetsLocked = (lockWidgetsSwitch.state == .on)
    }

    @objc private func openRouterKeyCommitted() {
        AppSettings.shared.openRouterAPIKey = openRouterKeyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        LLMQuotaService.shared.refreshNow()
    }

    @objc private func resetTodayInputStatsClicked() {
        GlobalInputStatsService.shared.resetTodayStats()
    }

    @objc private func resetWidgetPositionsClicked() {
        DesktopWidgetsController.shared.resetPositions()
    }
}

// MARK: - Sub-Tab Pill Bar (Matching Finder X Category Pill Style)

@MainActor
private final class StudioSubTabPillBar: NSView {
    private let indicator = NSView()
    private let stack = NSStackView()
    private var buttons: [NSButton] = []
    private(set) var selectedIndex: Int = 0
    var onSelect: ((Int) -> Void)?

    init(titles: [String]) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false

        indicator.wantsLayer = true
        indicator.layer?.cornerRadius = 6
        indicator.layer?.borderWidth = 0.75
        addSubview(indicator)

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 30),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -3),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3)
        ])

        for (idx, title) in titles.enumerated() {
            let btn = NSButton()
            btn.title = title
            btn.tag = idx
            btn.isBordered = false
            btn.bezelStyle = .inline
            btn.target = self
            btn.action = #selector(itemClicked(_:))
            btn.translatesAutoresizingMaskIntoConstraints = false
            btn.heightAnchor.constraint(equalToConstant: 24).isActive = true
            buttons.append(btn)
            stack.addArrangedSubview(btn)
        }

        updateAppearance()
        updateButtonStyles()
    }

    required init?(coder: NSCoder) { nil }

    func select(index: Int, animated: Bool) {
        guard buttons.indices.contains(index) else { return }
        selectedIndex = index
        updateButtonStyles()
        positionIndicator(animated: animated)
    }

    override func layout() {
        super.layout()
        positionIndicator(animated: false, forceStackLayout: false)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
        updateButtonStyles()
    }

    private func updateAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.06 : 0.045).cgColor
            layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.45).cgColor
            indicator.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.88 : 0.92).cgColor
            indicator.layer?.borderColor = NSColor.controlAccentColor.cgColor
        }
    }

    private func updateButtonStyles() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for (idx, btn) in buttons.enumerated() {
                let isSelected = (idx == selectedIndex)
                let color: NSColor = isSelected ? .white : .secondaryLabelColor
                let weight: NSFont.Weight = isSelected ? .semibold : .medium
                btn.attributedTitle = NSAttributedString(string: "   \(btn.title.trimmingCharacters(in: .whitespaces))   ", attributes: [
                    .font: NSFont.systemFont(ofSize: 11.5, weight: weight),
                    .foregroundColor: color
                ])
            }
        }
    }

    private func positionIndicator(animated: Bool, forceStackLayout: Bool = true) {
        guard buttons.indices.contains(selectedIndex) else { return }
        if forceStackLayout { stack.layoutSubtreeIfNeeded() }
        let targetFrame = stack.convert(buttons[selectedIndex].frame, to: self).integral
        guard targetFrame.width > 0 else { return }
        if animated && indicator.frame.width > 0 {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.20
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                indicator.animator().frame = targetFrame
            }
        } else {
            indicator.frame = targetFrame
        }
    }

    @objc private func itemClicked(_ sender: NSButton) {
        guard sender.tag != selectedIndex else { return }
        select(index: sender.tag, animated: true)
        onSelect?(sender.tag)
    }
}

// MARK: - Selectable Pixel Pet Character Card

@MainActor
private final class PetCharacterCardView: NSView {
    let theme: PixelPetTheme
    var onSelect: ((PixelPetTheme) -> Void)?

    var isSelected: Bool = false {
        didSet { updateAppearance() }
    }
    private var isHovered: Bool = false {
        didSet { updateAppearance() }
    }
    private var trackingAreaRef: NSTrackingArea?

    private let spriteImageView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let skillLabel = NSTextField(labelWithString: "")

    init(theme: PixelPetTheme) {
        self.theme = theme
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.borderWidth = 1.25
        translatesAutoresizingMaskIntoConstraints = false

        spriteImageView.image = PixelPetSpriteComposer.thumbnailImage(for: theme, size: NSSize(width: 60, height: 38))
        spriteImageView.imageScaling = .scaleProportionallyDown
        spriteImageView.translatesAutoresizingMaskIntoConstraints = false
        spriteImageView.widthAnchor.constraint(equalToConstant: 60).isActive = true
        spriteImageView.heightAnchor.constraint(equalToConstant: 38).isActive = true

        nameLabel.stringValue = theme.title
        nameLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingTail

        skillLabel.stringValue = theme.skillTitle
        skillLabel.font = .systemFont(ofSize: 10, weight: .regular)
        skillLabel.textColor = .secondaryLabelColor
        skillLabel.alignment = .center
        skillLabel.lineBreakMode = .byTruncatingTail

        let stack = NSStackView(views: [spriteImageView, nameLabel, skillLabel])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 3
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 86),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6)
        ])

        updateAppearance()
    }

    required init?(coder: NSCoder) { nil }

    override func mouseDown(with event: NSEvent) {
        onSelect?(theme)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    private func updateAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            if isSelected {
                layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.24 : 0.14).cgColor
                layer?.borderColor = NSColor.controlAccentColor.cgColor
                nameLabel.textColor = .controlAccentColor
            } else if isHovered {
                layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(isDark ? 0.60 : 0.85).cgColor
                layer?.borderColor = NSColor.separatorColor.cgColor
                nameLabel.textColor = .labelColor
            } else {
                layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(isDark ? 0.36 : 0.58).cgColor
                layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.55).cgColor
                nameLabel.textColor = .labelColor
            }
        }
    }
}

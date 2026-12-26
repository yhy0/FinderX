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
    private let tabBar = SpaceCategoryPillBar(titles: [
        L("桌宠", "Pet"),
        L("小组件", "Widgets"),
        L("键盘与鼠标", "Keyboard & Mouse")
    ])

    // Tab 1: Pet
    private let petScrollView = GlassScrollView()
    private let petDocumentView = FlippedDocumentView()
    private let petStack = NSStackView()
    private let showPetSwitch = NSSwitch()
    private let styleSegmented = NSSegmentedControl()
    private let dragonExpressionSegmented = NSSegmentedControl()
    private let scaleSegmented = NSSegmentedControl()
    private let autoRoamSwitch = NSSwitch()
    private let avoidCursorSwitch = NSSwitch()
    private let audioRhythmSwitch = NSSwitch()
    private let shichenAutoSwitch = NSSwitch()
    private let shichenStatusLabel = NSTextField(labelWithString: "")
    private var themeCards: [PixelPetTheme: PetCharacterCardView] = [:]

    // Tab 2: Widgets
    private let widgetsScrollView = GlassScrollView()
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
    private var presentationActive = false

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
            self, selector: #selector(relevantSettingsDidChange(_:)), name: .appSettingsDidChange, object: nil
        )
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func setPresentationActive(_ active: Bool) {
        guard presentationActive != active else { return }
        presentationActive = active
        syncHeatmapActiveState()
    }

    private func syncHeatmapActiveState() {
        inputHeatmapView.setActive(presentationActive && !isHiddenOrHasHiddenAncestor && window != nil && activeTab == .inputStats)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncHeatmapActiveState()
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
            ctx.timingFunction = FinderMotion.Timing.easeOut
            target.animator().alphaValue = 1.0
        }
    }

    private func makeSectionHeader(_ title: String) -> NSTextField {
        SettingsUI.makeSectionHeader(title)
    }

    private func makeSubHeader(_ title: String) -> NSTextField {
        let lbl = NSTextField(labelWithString: title)
        lbl.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        lbl.textColor = .secondaryLabelColor
        return lbl
    }

    private func buildPetControlCard() -> NSView {
        let card = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true)

        showPetSwitch.controlSize = .small
        showPetSwitch.target = self
        showPetSwitch.action = #selector(showPetChanged)

        let showTitle = NSTextField(labelWithString: L("开启桌宠", "Enable Pet"))
        showTitle.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .semibold)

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

        avoidCursorSwitch.controlSize = .small
        avoidCursorSwitch.target = self
        avoidCursorSwitch.action = #selector(avoidCursorChanged)
        avoidCursorSwitch.toolTip = L(
            "结合鼠标轨迹预测与屏幕活跃热力图，自动让桌宠沿屏幕边缘避开工作视线；缓慢靠近抚摸或拖拽时不会逃跑",
            "Uses cursor trajectory prediction and an active-zone heatmap to glide along screen edges away from your workspace; stays put when you slowly approach to pet or drag"
        )
        let avoidLbl = NSTextField(labelWithString: L("智能避让", "Avoid Cursor"))
        avoidLbl.font = .systemFont(ofSize: 12)
        avoidLbl.textColor = .secondaryLabelColor
        avoidLbl.toolTip = avoidCursorSwitch.toolTip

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
            avoidCursorSwitch, avoidLbl,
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

        shichenStatusLabel.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular)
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

        let worldTitleLbl = NSTextField(labelWithString: L("桌宠世界屏保", "Pet World Screen Saver"))
        worldTitleLbl.font = .systemFont(ofSize: 12, weight: .medium)
        worldTitleLbl.textColor = .labelColor

        let worldHintLbl = NSTextField(labelWithString: L("安装为系统屏保后，空闲触发与密码锁屏由 macOS 原生安全接管", "Install as a native macOS Screen Saver so idle & lock-screen security are handled by macOS"))
        worldHintLbl.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        worldHintLbl.textColor = .secondaryLabelColor

        let installSaverBtn = SpacePillButton(title: L("安装为系统屏保", "Install Screen Saver"), symbol: "display", tone: .accent)
        installSaverBtn.toolTip = L("将「桌宠世界」安装到 macOS 系统屏幕保护程序，在系统设置中选择后即可安全自动触发并锁屏", "Install Pet World as a native macOS Screen Saver in System Settings for secure idle & lock screen")
        installSaverBtn.target = self
        installSaverBtn.action = #selector(installPetWorldScreenSaverClicked)

        let openWorldBtn = SpacePillButton(title: L("进入桌宠世界（观赏）", "Pet World (Showcase)"), symbol: "moon.stars", tone: .subtle)
        openWorldBtn.toolTip = L("手动进入全屏桌宠世界观赏模式（不会锁定电脑）", "Manually open full-screen Pet World showcase (does not lock your Mac)")
        openWorldBtn.target = self
        openWorldBtn.action = #selector(openPetWorldClicked)

        let worldSpacer = NSView()
        worldSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let worldRow = NSStackView(views: [
            worldTitleLbl,
            makeVerticalDivider(),
            worldHintLbl,
            worldSpacer,
            installSaverBtn,
            openWorldBtn
        ])
        worldRow.orientation = .horizontal
        worldRow.alignment = .centerY
        worldRow.spacing = 10

        let styleRow = makeStyleRow()
        let expressionRow = makeDragonExpressionRow()
        let hDividerStyle = NSView()
        hDividerStyle.wantsLayer = true
        hDividerStyle.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
        hDividerStyle.translatesAutoresizingMaskIntoConstraints = false
        hDividerStyle.heightAnchor.constraint(equalToConstant: 1).isActive = true

        let outer = NSStackView(views: [row, hDividerStyle, styleRow, expressionRow, hDivider1, shichenRow, hDivider, worldRow])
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
            hDividerStyle.widthAnchor.constraint(equalTo: outer.widthAnchor),
            styleRow.widthAnchor.constraint(equalTo: outer.widthAnchor),
            expressionRow.widthAnchor.constraint(equalTo: outer.widthAnchor),
            hDivider1.widthAnchor.constraint(equalTo: outer.widthAnchor),
            shichenRow.widthAnchor.constraint(equalTo: outer.widthAnchor),
            hDivider.widthAnchor.constraint(equalTo: outer.widthAnchor),
            worldRow.widthAnchor.constraint(equalTo: outer.widthAnchor)
        ])
        return card
    }

    private func makeStyleRow() -> NSView {
        let styleLbl = NSTextField(labelWithString: L("画风材质", "Visual Style"))
        styleLbl.font = .systemFont(ofSize: 12, weight: .medium)
        styleLbl.textColor = .labelColor

        let styles = PetVisualStyle.storybookCases
        styleSegmented.segmentCount = styles.count
        styleSegmented.trackingMode = .selectOne
        styleSegmented.controlSize = .small
        for (idx, st) in styles.enumerated() {
            styleSegmented.setLabel(st.shortTitle, forSegment: idx)
        }
        styleSegmented.target = self
        styleSegmented.action = #selector(visualStyleChanged)

        let styleHint = NSTextField(labelWithString: L("十二灵兽 · 彩墨、青瓷与矿物色；保留纸雕和影戏", "Twelve Spirits · Mineral ink and celadon, with papercut and shadow play retained"))
        styleHint.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        styleHint.textColor = .secondaryLabelColor

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let styleRow = NSStackView(views: [
            styleLbl,
            styleSegmented,
            makeVerticalDivider(),
            styleHint,
            spacer
        ])
        styleRow.orientation = .horizontal
        styleRow.alignment = .centerY
        styleRow.spacing = 10
        return styleRow
    }

    private func makeDragonExpressionRow() -> NSView {
        let exprLbl = NSTextField(labelWithString: L("生肖神色", "Zodiac Mood"))
        exprLbl.font = .systemFont(ofSize: 12, weight: .medium)
        exprLbl.textColor = .labelColor

        dragonExpressionSegmented.segmentCount = DragonExpressionMode.allCases.count
        dragonExpressionSegmented.trackingMode = .selectOne
        dragonExpressionSegmented.controlSize = .small
        for (idx, mode) in DragonExpressionMode.allCases.enumerated() {
            dragonExpressionSegmented.setLabel(mode.shortTitle, forSegment: idx)
        }
        dragonExpressionSegmented.target = self
        dragonExpressionSegmented.action = #selector(dragonExpressionChanged)

        let exprHint = NSTextField(labelWithString: L("全生肖通用：随姿态自动流转，或锁定威严 · 愤怒 · 神性 · 顽皮 · 可爱", "All 12 Zodiacs: auto-match posture or lock any of the 5 moods"))
        exprHint.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        exprHint.textColor = .secondaryLabelColor

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let exprRow = NSStackView(views: [
            exprLbl,
            dragonExpressionSegmented,
            makeVerticalDivider(),
            exprHint,
            spacer
        ])
        exprRow.orientation = .horizontal
        exprRow.alignment = .centerY
        exprRow.spacing = 10
        return exprRow
    }

    private func makeVerticalDivider() -> NSView {
        let v = SoftSeparatorView(axis: .vertical)
        v.translatesAutoresizingMaskIntoConstraints = false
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

    @objc private func relevantSettingsDidChange(_ note: Notification) {
        guard note.affectsSettingsDomain(.desktop, .quota, .inputStats, .language, .appearance) else { return }
        syncFromSettings()
    }

    @objc func syncFromSettings() {
        let s = AppSettings.shared
        showPetSwitch.state = s.showPixelPet ? .on : .off
        if let styleIdx = PetVisualStyle.storybookCases.firstIndex(of: s.pixelPetVisualStyle.effectiveStorybookStyle) {
            styleSegmented.selectedSegment = styleIdx
        }
        if let exprIdx = DragonExpressionMode.allCases.firstIndex(of: s.dragonExpressionMode) {
            dragonExpressionSegmented.selectedSegment = exprIdx
        }
        if let sIdx = PixelPetScale.allCases.firstIndex(of: s.pixelPetScale) {
            scaleSegmented.selectedSegment = sIdx
        }
        autoRoamSwitch.state = s.pixelPetAutoRoam ? .on : .off
        avoidCursorSwitch.state = s.pixelPetAvoidCursor ? .on : .off
        audioRhythmSwitch.state = (s.pixelPetAudioRhythm && SystemAudioBeatService.isSupportedOnCurrentOS) ? .on : .off
        shichenAutoSwitch.state = s.pixelPetZodiacShichenAutoSwitch ? .on : .off
        let curShichen = ChineseShichen.current()
        shichenStatusLabel.stringValue = L(
            "当前：\(curShichen.name)（\(curShichen.rangeText)）· 值班 \(curShichen.theme.title)",
            "Now: \(curShichen.name) (\(curShichen.rangeText)) · \(curShichen.theme.title)"
        )

        for (theme, card) in themeCards {
            card.isSelected = (theme == s.pixelPetTheme)
            card.updateVisualStyle(s.pixelPetVisualStyle)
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

    @objc private func visualStyleChanged() {
        let idx = styleSegmented.selectedSegment
        let styles = PetVisualStyle.storybookCases
        guard styles.indices.contains(idx) else { return }
        AppSettings.shared.pixelPetVisualStyle = styles[idx]
        if !AppSettings.shared.showPixelPet {
            AppSettings.shared.showPixelPet = true
        }
    }

    @objc private func dragonExpressionChanged() {
        let idx = dragonExpressionSegmented.selectedSegment
        guard DragonExpressionMode.allCases.indices.contains(idx) else { return }
        AppSettings.shared.dragonExpressionMode = DragonExpressionMode.allCases[idx]
        if AppSettings.shared.pixelPetVisualStyle == .classicPixel {
            AppSettings.shared.pixelPetVisualStyle = .layeredPaper
        }
        if !AppSettings.shared.showPixelPet {
            AppSettings.shared.showPixelPet = true
        }
    }

    @objc private func quickSelectDragonClicked() {
        if AppSettings.shared.pixelPetVisualStyle == .classicPixel {
            AppSettings.shared.pixelPetVisualStyle = .layeredPaper
        }
        selectTheme(.zodiacDragon)
    }

    @objc private func quickSelectRabbitClicked() {
        if AppSettings.shared.pixelPetVisualStyle == .classicPixel {
            AppSettings.shared.pixelPetVisualStyle = .layeredPaper
        }
        selectTheme(.zodiacRabbit)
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

    @objc private func avoidCursorChanged() {
        AppSettings.shared.pixelPetAvoidCursor = (avoidCursorSwitch.state == .on)
    }

    @objc private func audioRhythmChanged() {
        let enabled = (audioRhythmSwitch.state == .on)
        AppSettings.shared.pixelPetAudioRhythm = enabled
        if enabled && !AppSettings.shared.showPixelPet {
            AppSettings.shared.showPixelPet = true
        }
    }

    @objc private func openPetWorldClicked() {
        PixelPetWorldController.shared.show()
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

// Uses shared SpaceCategoryPillBar from SpaceUIComponents.swift.

// MARK: - Selectable Pixel Pet Character Card

@MainActor
private final class PetCharacterCardView: NSView {
    let theme: PixelPetTheme
    var onSelect: ((PixelPetTheme) -> Void)?

    private static let goldTint = NSColor(calibratedRed: 0.78, green: 0.62, blue: 0.30, alpha: 1.0)

    var isSelected: Bool = false {
        didSet {
            updateAppearance()
            flowBorderView.setActive(isSelected, animated: window != nil)
        }
    }
    private var isHovered: Bool = false {
        didSet { updateAppearance() }
    }
    private var trackingAreaRef: NSTrackingArea?

    private let flowBorderView = BorderFlowLightView(cornerRadius: 12, restingLineWidth: 1.5, tintColor: PetCharacterCardView.goldTint)
    private let spriteImageView = NSImageView()
    private let sealBadge = NSTextField(labelWithString: "")
    private let nameLabel = NSTextField(labelWithString: "")
    private let skillLabel = NSTextField(labelWithString: "")

    init(theme: PixelPetTheme) {
        self.theme = theme
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1.25
        translatesAutoresizingMaskIntoConstraints = false

        sealBadge.stringValue = theme.earthlyBranch
        sealBadge.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .bold)
        sealBadge.textColor = NSColor(calibratedRed: 0.99, green: 0.96, blue: 0.88, alpha: 1.0)
        sealBadge.alignment = .center
        sealBadge.wantsLayer = true
        sealBadge.layer?.backgroundColor = NSColor(calibratedRed: 0.78, green: 0.27, blue: 0.17, alpha: 0.90).cgColor
        sealBadge.layer?.cornerRadius = 4
        sealBadge.translatesAutoresizingMaskIntoConstraints = false
        addSubview(sealBadge)

        loadThumbnailAsync(style: .layeredPaper)
        spriteImageView.imageScaling = .scaleProportionallyDown
        spriteImageView.translatesAutoresizingMaskIntoConstraints = false
        spriteImageView.widthAnchor.constraint(equalToConstant: 68).isActive = true
        spriteImageView.heightAnchor.constraint(equalToConstant: 46).isActive = true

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
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        flowBorderView.translatesAutoresizingMaskIntoConstraints = false
        flowBorderView.setAccessibilityElement(false)
        addSubview(flowBorderView)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 96),
            sealBadge.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            sealBadge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            sealBadge.widthAnchor.constraint(equalToConstant: 18),
            sealBadge.heightAnchor.constraint(equalToConstant: 18),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 2),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),
            flowBorderView.topAnchor.constraint(equalTo: topAnchor),
            flowBorderView.bottomAnchor.constraint(equalTo: bottomAnchor),
            flowBorderView.leadingAnchor.constraint(equalTo: leadingAnchor),
            flowBorderView.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])

        updateAppearance()
    }

    required init?(coder: NSCoder) { nil }

    private var thumbnailLoadGeneration: Int = 0

    private func loadThumbnailAsync(style: PetVisualStyle) {
        let effStyle = style.effectiveStorybookStyle
        let thumbSize = NSSize(width: 68, height: 46)
        thumbnailLoadGeneration &+= 1
        let gen = thumbnailLoadGeneration
        if let cached = StorybookPetRenderer.cachedThumbnailImage(for: theme, style: effStyle, size: thumbSize) {
            spriteImageView.image = cached
            return
        }
        StorybookPetRenderer.loadThumbnailAsync(for: theme, style: effStyle, size: thumbSize) { [weak self] img in
            guard let self, self.thumbnailLoadGeneration == gen else { return }
            self.spriteImageView.image = img
        }
    }

    func updateVisualStyle(_ style: PetVisualStyle) {
        loadThumbnailAsync(style: style)
    }

    override func mouseDown(with event: NSEvent) {
        onSelect?(theme)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        refreshTrackingArea(&trackingAreaRef)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        FinderMotion.animateHoverLift(self, hovering: true, offsetY: 2.0, animationKey: "fx.petCardHover")
    }
    override func mouseExited(with event: NSEvent) {
        isHovered = false
        FinderMotion.animateHoverLift(self, hovering: false, offsetY: 2.0, animationKey: "fx.petCardHover")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    private func updateAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance
            let gold = Self.goldTint
            if isSelected {
                layer?.backgroundColor = isDark
                    ? NSColor(calibratedRed: 0.14, green: 0.23, blue: 0.23, alpha: 0.92).cgColor
                    : NSColor(calibratedRed: 0.97, green: 0.94, blue: 0.85, alpha: 0.98).cgColor
                layer?.borderColor = nil
                layer?.borderWidth = 0
                nameLabel.textColor = isDark
                    ? NSColor(calibratedRed: 0.96, green: 0.84, blue: 0.54, alpha: 1.0)
                    : NSColor(calibratedRed: 0.15, green: 0.28, blue: 0.28, alpha: 1.0)
            } else if isHovered {
                layer?.backgroundColor = isDark
                    ? NSColor(calibratedRed: 0.12, green: 0.18, blue: 0.19, alpha: 0.78).cgColor
                    : NSColor(calibratedRed: 0.98, green: 0.96, blue: 0.90, alpha: 0.92).cgColor
                layer?.borderColor = gold.withAlphaComponent(0.68).cgColor
                layer?.borderWidth = 1.25
                nameLabel.textColor = .labelColor
            } else {
                layer?.backgroundColor = isDark
                    ? NSColor(calibratedRed: 0.10, green: 0.15, blue: 0.16, alpha: 0.52).cgColor
                    : NSColor(calibratedRed: 0.98, green: 0.96, blue: 0.90, alpha: 0.68).cgColor
                layer?.borderColor = gold.withAlphaComponent(isDark ? 0.32 : 0.42).cgColor
                layer?.borderWidth = 1.0
                nameLabel.textColor = .labelColor
            }
        }
    }
}

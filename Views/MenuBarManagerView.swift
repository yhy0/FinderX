import AppKit
import Foundation

// MARK: - 菜单栏布局拖拽剪贴板类型

private extension NSPasteboard.PasteboardType {
    static let menuBarWindowID = NSPasteboard.PasteboardType("com.local.FinderX.menubar.windowID")
    static let menuBarIdentityKey = NSPasteboard.PasteboardType("com.local.FinderX.menubar.identityKey")
}

private final class FlippedMenuBarDocumentView: NSView {
    override var isFlipped: Bool { true }
}

// MARK: - 可拖拽菜单栏图标芯片（支持拖拽排序与右键一键切换分区）

@MainActor
private final class MenuBarLayoutChipView: NSView, NSDraggingSource {
    let item: MenuBarItem
    let currentSection: MenuBarSection.Name
    var onQuickMove: ((MenuBarItem, MenuBarSection.Name) -> Void)?

    private let imageView = NSImageView()
    private var mouseDownPoint: NSPoint?

    private var isSelfControlIcon: Bool {
        item.title == ControlItem.Identifier.iceIcon.rawValue
    }

    init(item: MenuBarItem, section: MenuBarSection.Name, image: NSImage?) {
        self.item = item
        self.currentSection = section
        super.init(frame: NSRect(x: 0, y: 0, width: 32, height: 28))
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 0.75
        if isSelfControlIcon {
            toolTip = L("\(item.displayName)（主控开关图标，始终显示）", "\(item.displayName) (Control icon, always visible)")
        } else {
            toolTip = item.isMovable
                ? L("\(item.displayName)（拖拽排序 / 右键快速切换分区）", "\(item.displayName) (Drag to reorder / Right-click to move)")
                : L("\(item.displayName)（系统固定项，不可移动）", "\(item.displayName) (Immovable system item)")
        }

        translatesAutoresizingMaskIntoConstraints = false
        let width: CGFloat = {
            if let img = image, img.size.width > 18 && img.size.width <= 96 {
                return max(32, min(96, img.size.width + 12))
            }
            return 34
        }()
        widthAnchor.constraint(equalToConstant: width).isActive = true
        heightAnchor.constraint(equalToConstant: 28).isActive = true

        imageView.image = image ?? NSImage(systemSymbolName: "app.dashed", accessibilityDescription: item.displayName)
        imageView.imageScaling = .scaleProportionallyDown
        imageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageView)
        NSLayoutConstraint.activate([
            imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            imageView.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -6),
            imageView.heightAnchor.constraint(lessThanOrEqualTo: heightAnchor, constant: -6)
        ])
        updateColors()
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.10 : 0.055).cgColor
            layer?.borderColor = (isSelfControlIcon
                ? NSColor.controlAccentColor.withAlphaComponent(0.55)
                : (item.isMovable
                    ? NSColor.separatorColor.withAlphaComponent(0.55)
                    : NSColor.systemOrange.withAlphaComponent(0.45))
            ).cgColor
        }
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard item.isMovable, let start = mouseDownPoint else { return }
        let cur = convert(event.locationInWindow, from: nil)
        guard hypot(cur.x - start.x, cur.y - start.y) >= 4 else { return }

        let pbItem = NSPasteboardItem()
        pbItem.setString("\(item.windowID)", forType: .menuBarWindowID)
        pbItem.setString(item.identityKey, forType: .menuBarIdentityKey)
        let dragItem = NSDraggingItem(pasteboardWriter: pbItem)
        dragItem.setDraggingFrame(bounds, contents: imageView.image)
        beginDraggingSession(with: [dragItem], event: event, source: self)
        mouseDownPoint = nil
    }

    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        let titleItem = NSMenuItem(title: item.displayName, action: nil, keyEquivalent: "")
        titleItem.isEnabled = false
        menu.addItem(titleItem)
        menu.addItem(.separator())

        if !item.isMovable {
            let locked = NSMenuItem(title: L("系统固定项，不可移动", "Fixed system item"), action: nil, keyEquivalent: "")
            locked.isEnabled = false
            menu.addItem(locked)
        } else if isSelfControlIcon {
            let info = NSMenuItem(title: L("主控图标需保留在「始终显示」区", "Control icon stays in Visible section"), action: nil, keyEquivalent: "")
            info.isEnabled = false
            menu.addItem(info)
        } else {
            if currentSection != .visible {
                let toVis = NSMenuItem(title: L("移到「始终显示」", "Move to Visible"), action: #selector(moveToVisible), keyEquivalent: "")
                toVis.target = self
                menu.addItem(toVis)
            }
            if currentSection != .hidden {
                let toHid = NSMenuItem(title: L("移到「隐藏区」", "Move to Hidden"), action: #selector(moveToHidden), keyEquivalent: "")
                toHid.target = self
                menu.addItem(toHid)
            }
            if MenuBarSettings.enableAlwaysHidden && currentSection != .alwaysHidden {
                let toAlways = NSMenuItem(title: L("移到「始终隐藏」", "Move to Always Hidden"), action: #selector(moveToAlwaysHidden), keyEquivalent: "")
                toAlways.target = self
                menu.addItem(toAlways)
            }
        }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    @objc private func moveToVisible() { onQuickMove?(item, .visible) }
    @objc private func moveToHidden() { onQuickMove?(item, .hidden) }
    @objc private func moveToAlwaysHidden() { onQuickMove?(item, .alwaysHidden) }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }
}

// MARK: - 分区拖放条（始终显示 / 隐藏区 / 始终隐藏区）

@MainActor
private final class MenuBarSectionStripView: NSView {
    let section: MenuBarSection.Name
    var onDropItem: ((CGWindowID, String?, MenuBarSection.Name, Int) -> Void)?
    var onQuickMoveItem: ((MenuBarItem, MenuBarSection.Name) -> Void)?

    private var currentItems: [MenuBarItem] = []
    private var currentInsertionIndex: Int?

    private let titleLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    private let dropArea = NSView()
    private let scrollView = NSScrollView()
    private let chipsStack = NSStackView()
    private let emptyHintLabel = NSTextField(labelWithString: "")
    private let insertionIndicator = NSView()

    init(section: MenuBarSection.Name, title: String, accentColor: NSColor) {
        self.section = section
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 11.5, weight: .semibold)
        titleLabel.textColor = accentColor

        countLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        countLabel.textColor = .secondaryLabelColor

        let header = NSStackView(views: [titleLabel, countLabel, NSView()])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 6
        header.translatesAutoresizingMaskIntoConstraints = false

        dropArea.wantsLayer = true
        dropArea.layer?.cornerRadius = 9
        dropArea.layer?.cornerCurve = .continuous
        dropArea.layer?.borderWidth = 1
        dropArea.translatesAutoresizingMaskIntoConstraints = false

        chipsStack.orientation = .horizontal
        chipsStack.alignment = .centerY
        chipsStack.spacing = 6
        chipsStack.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
        chipsStack.translatesAutoresizingMaskIntoConstraints = false

        scrollView.documentView = chipsStack
        scrollView.drawsBackground = false
        scrollView.hasHorizontalScroller = true
        scrollView.hasVerticalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        emptyHintLabel.stringValue = L("拖拽图标到此区域（或右键上方图标快速移入）", "Drag icons here (or right-click an icon above)")
        emptyHintLabel.font = .systemFont(ofSize: 11)
        emptyHintLabel.textColor = .tertiaryLabelColor
        emptyHintLabel.translatesAutoresizingMaskIntoConstraints = false

        insertionIndicator.wantsLayer = true
        insertionIndicator.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        insertionIndicator.layer?.cornerRadius = 1.5
        insertionIndicator.isHidden = true

        dropArea.addSubview(scrollView)
        dropArea.addSubview(emptyHintLabel)
        dropArea.addSubview(insertionIndicator)
        addSubview(header)
        addSubview(dropArea)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor),
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),

            dropArea.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 5),
            dropArea.leadingAnchor.constraint(equalTo: leadingAnchor),
            dropArea.trailingAnchor.constraint(equalTo: trailingAnchor),
            dropArea.bottomAnchor.constraint(equalTo: bottomAnchor),
            dropArea.heightAnchor.constraint(equalToConstant: 44),

            scrollView.topAnchor.constraint(equalTo: dropArea.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: dropArea.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: dropArea.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: dropArea.trailingAnchor),

            emptyHintLabel.centerXAnchor.constraint(equalTo: dropArea.centerXAnchor),
            emptyHintLabel.centerYAnchor.constraint(equalTo: dropArea.centerYAnchor)
        ])

        registerForDraggedTypes([.menuBarWindowID, .menuBarIdentityKey])
        updateDropStyle(highlighted: false)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateDropStyle(highlighted: currentInsertionIndex != nil)
    }

    func update(items: [MenuBarItem], imageCache: MenuBarItemImageCache) {
        currentItems = items
        countLabel.stringValue = L("(\(items.count) 项)", "(\(items.count))")
        for v in chipsStack.arrangedSubviews {
            chipsStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        emptyHintLabel.isHidden = !items.isEmpty
        for item in items {
            let img: NSImage?
            if let nsImg = imageCache.nsImage(for: item) {
                img = nsImg
            } else if let fallback = MenuBarItemNaming.fallbackIcon(for: item) {
                let copy = (fallback.copy() as? NSImage) ?? fallback
                copy.size = NSSize(width: 18, height: 18)
                img = copy
            } else {
                img = nil
            }
            let chip = MenuBarLayoutChipView(item: item, section: section, image: img)
            chip.onQuickMove = { [weak self] movedItem, dest in
                self?.onQuickMoveItem?(movedItem, dest)
            }
            chipsStack.addArrangedSubview(chip)
        }
    }

    private func updateDropStyle(highlighted: Bool) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            if highlighted {
                dropArea.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor
                dropArea.layer?.borderColor = NSColor.controlAccentColor.cgColor
            } else {
                dropArea.layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(isDark ? 0.35 : 0.55).cgColor
                dropArea.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.55).cgColor
            }
        }
    }

    private func computeInsertionSlot(for draggingInfo: NSDraggingInfo) -> (index: Int, indicatorXInDropArea: CGFloat) {
        let locInStack = chipsStack.convert(draggingInfo.draggingLocation, from: nil)
        let chips = chipsStack.arrangedSubviews
        if chips.isEmpty {
            return (0, 10)
        }
        for (i, chip) in chips.enumerated() {
            if locInStack.x < chip.frame.midX {
                let ptInDrop = dropArea.convert(NSPoint(x: chip.frame.minX - 3, y: 0), from: chipsStack)
                return (i, max(5, min(dropArea.bounds.width - 7, ptInDrop.x)))
            }
        }
        let lastMaxX = chips.last?.frame.maxX ?? 8
        let ptInDrop = dropArea.convert(NSPoint(x: lastMaxX + 3, y: 0), from: chipsStack)
        return (chips.count, max(5, min(dropArea.bounds.width - 7, ptInDrop.x)))
    }

    private func updateInsertionIndicator(for sender: NSDraggingInfo) {
        let (index, xPos) = computeInsertionSlot(for: sender)
        currentInsertionIndex = index
        insertionIndicator.isHidden = false
        insertionIndicator.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        insertionIndicator.frame = NSRect(x: xPos - 1.5, y: 7, width: 3, height: dropArea.bounds.height - 14)
    }

    private func clearDragFeedback() {
        currentInsertionIndex = nil
        insertionIndicator.isHidden = true
        updateDropStyle(highlighted: false)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        updateDropStyle(highlighted: true)
        updateInsertionIndicator(for: sender)
        return .move
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        updateInsertionIndicator(for: sender)
        return .move
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        clearDragFeedback()
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        clearDragFeedback()
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let index = currentInsertionIndex ?? computeInsertionSlot(for: sender).index
        clearDragFeedback()
        let pb = sender.draggingPasteboard
        let identKey = pb.string(forType: .menuBarIdentityKey)
        let winID = pb.string(forType: .menuBarWindowID).flatMap { UInt32($0) }.map { CGWindowID($0) } ?? 0
        guard winID != 0 || identKey != nil else { return false }
        onDropItem?(winID, identKey, section, index)
        return true
    }
}

// MARK: - 菜单栏管理主视图

@MainActor
final class MenuBarManagerView: NSView {
    private let scrollView = NSScrollView()
    private let documentView = FlippedMenuBarDocumentView()
    private let mainStack = NSStackView()

    private let masterSwitch = NSSwitch()
    private let toggleHiddenBtn = SpacePillButton(title: L("展开 / 收起", "Toggle Hidden"), symbol: "eye.slash", tone: .subtle)
    private let refreshBtn = SpacePillButton(title: L("刷新图标", "Refresh"), symbol: "arrow.clockwise", tone: .subtle)

    private let activeContentStack = NSStackView()

    private let issueBanner = NSStackView()
    private let issueLabel = NSTextField(wrappingLabelWithString: "")
    private let issueActionBtn = SpacePillButton(title: L("打开设置", "Open Settings"), symbol: "lock.open", tone: .accent)
    private var currentIssueAction: IssueAction = .refresh
    private let moveStatusLabel = NSTextField(labelWithString: "")
    private let visibleStrip = MenuBarSectionStripView(section: .visible, title: L("始终显示", "Visible"), accentColor: .systemGreen)
    private let hiddenStrip = MenuBarSectionStripView(section: .hidden, title: L("隐藏区", "Hidden"), accentColor: .systemOrange)
    private let alwaysHiddenStrip = MenuBarSectionStripView(section: .alwaysHidden, title: L("始终隐藏区", "Always Hidden"), accentColor: .systemRed)

    private let displayModeSegmented = NSSegmentedControl()
    private let hoverCheck = NSButton(checkboxWithTitle: L("悬停空白处", "Hover"), target: nil, action: nil)
    private let clickCheck = NSButton(checkboxWithTitle: L("点击空白处", "Click"), target: nil, action: nil)
    private let scrollCheck = NSButton(checkboxWithTitle: L("滚轮滑动", "Scroll"), target: nil, action: nil)
    private let autoRehideSwitch = NSSwitch()
    private let showIceIconSwitch = NSSwitch()

    private let moreToggleBtn = NSButton()
    private let moreOptionsStack = NSStackView()
    private var isMoreExpanded = false

    private let hoverDelaySlider = NSSlider(value: 0.2, minValue: 0.0, maxValue: 2.0, target: nil, action: nil)
    private let hoverDelayValue = NSTextField(labelWithString: "0.2s")
    private let strategySegmented = NSSegmentedControl()
    private let rehideDelaySlider = NSSlider(value: 15, minValue: 1, maxValue: 30, target: nil, action: nil)
    private let rehideDelayValue = NSTextField(labelWithString: "15s")
    private let enableAlwaysHiddenSwitch = NSSwitch()
    private let showDividersSwitch = NSSwitch()
    private let hideAppMenusSwitch = NSSwitch()

    private var refreshTimer: Timer?
    private var moveFeedbackTask: Task<Void, Never>?
    private var isMonitoringVisible = false
    private var searchFilter = ""

    private enum IssueAction {
        case refresh, accessibility, screenRecording
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
        syncFromState()
        NotificationCenter.default.addObserver(
            self, selector: #selector(stateDidChange), name: .menuBarStateDidChange, object: nil
        )
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        NotificationCenter.default.removeObserver(self)
        refreshTimer?.invalidate()
        moveFeedbackTask?.cancel()
    }

    func startMonitoring() {
        isMonitoringVisible = true
        if MenuBarSettings.enabled && !MenuBarController.shared.isActive {
            MenuBarController.shared.enable()
        }
        Task { @MainActor in
            if MenuBarController.shared.isActive {
                await MenuBarController.shared.refreshMenuBarAssets()
            }
            syncFromState()
        }
        refreshTimer?.invalidate()
        let t = Timer(timeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isMonitoringVisible, MenuBarSettings.enabled, MenuBarController.shared.isActive else { return }
                guard !MenuBarItemManager.shared.isMovingItem else { return }
                MenuBarController.shared.refreshMenuBarItems()
                if MenuBarItemImageCache.shared.needsAssetRefresh(for: MenuBarController.shared.layoutModel.allItems) {
                    await MenuBarController.shared.refreshMenuBarAssets()
                }
                self.syncFromState()
            }
        }
        RunLoop.main.add(t, forMode: .default)
        refreshTimer = t
    }

    func stopMonitoring() {
        isMonitoringVisible = false
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    func applySearchFilter(_ text: String) {
        searchFilter = text.trimmingCharacters(in: .whitespacesAndNewlines)
        syncFromState()
    }

    // MARK: - 界面搭建

    private func setupUI() {
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        documentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentView
        addSubview(scrollView)

        mainStack.orientation = .vertical
        mainStack.alignment = .leading
        mainStack.spacing = 12
        mainStack.edgeInsets = NSEdgeInsets(top: 4, left: 0, bottom: 14, right: 0)
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(mainStack)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),

            documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            mainStack.topAnchor.constraint(equalTo: documentView.topAnchor),
            mainStack.bottomAnchor.constraint(equalTo: documentView.bottomAnchor),
            mainStack.leadingAnchor.constraint(equalTo: documentView.leadingAnchor),
            mainStack.trailingAnchor.constraint(equalTo: documentView.trailingAnchor)
        ])

        let heroCard = buildHeroCard()
        mainStack.addArrangedSubview(heroCard)
        heroCard.widthAnchor.constraint(equalTo: mainStack.widthAnchor).isActive = true

        activeContentStack.orientation = .vertical
        activeContentStack.alignment = .leading
        activeContentStack.spacing = 12
        mainStack.addArrangedSubview(activeContentStack)
        activeContentStack.widthAnchor.constraint(equalTo: mainStack.widthAnchor).isActive = true

        let layoutCard = buildLayoutCard()
        activeContentStack.addArrangedSubview(layoutCard)
        layoutCard.widthAnchor.constraint(equalTo: activeContentStack.widthAnchor).isActive = true

        let settingsCard = buildStreamlinedSettingsCard()
        activeContentStack.addArrangedSubview(settingsCard)
        settingsCard.widthAnchor.constraint(equalTo: activeContentStack.widthAnchor).isActive = true
    }

    private func buildHeroCard() -> NSView {
        let card = SpaceRoundedCardView(cornerRadius: 12, showsBorder: true)

        let icon = NSImageView()
        let cfg = NSImage.SymbolConfiguration(pointSize: 22, weight: .semibold)
        icon.image = NSImage(systemSymbolName: "menubar.rectangle", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        icon.contentTintColor = .controlAccentColor

        let title = NSTextField(labelWithString: L("菜单栏管理", "Menu Bar Manager"))
        title.font = .systemFont(ofSize: 14.5, weight: .bold)

        let subtitle = NSTextField(labelWithString: L(
            "折叠整理多屏顶部菜单栏图标，支持拖拽/右键移入隐藏区，也可按住 ⌘ 拖动顶部 `<` 分隔符批量隐藏",
            "Organize multi-display menu bar icons via drag/right-click or ⌘-dragging the `<` divider"
        ))
        subtitle.font = .systemFont(ofSize: 11.5)
        subtitle.textColor = .secondaryLabelColor
        subtitle.lineBreakMode = .byTruncatingTail

        let titleCol = NSStackView(views: [title, subtitle])
        titleCol.orientation = .vertical
        titleCol.alignment = .leading
        titleCol.spacing = 2

        toggleHiddenBtn.target = self
        toggleHiddenBtn.action = #selector(toggleHiddenClicked)
        refreshBtn.target = self
        refreshBtn.action = #selector(refreshClicked)
        masterSwitch.target = self
        masterSwitch.action = #selector(masterSwitchChanged)

        let row = NSStackView(views: [icon, titleCol, NSView(), toggleHiddenBtn, refreshBtn, masterSwitch])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false

        card.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            row.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
            row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 15),
            row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -15)
        ])
        return card
    }

    private func buildLayoutCard() -> NSView {
        let card = SpaceRoundedCardView(cornerRadius: 12, showsBorder: true)

        let title = NSTextField(labelWithString: L("分区布局（拖拽排序，或右键图标快速切换分区）", "Section Layout (Drag to Reorder or Right-Click Icon)"))
        title.font = .systemFont(ofSize: 13, weight: .semibold)

        moveStatusLabel.font = .systemFont(ofSize: 11, weight: .medium)
        moveStatusLabel.textColor = .secondaryLabelColor
        moveStatusLabel.isHidden = true

        let headerRow = NSStackView(views: [title, NSView(), moveStatusLabel])
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 8

        let warnIcon = NSImageView(image: NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil) ?? NSImage())
        warnIcon.contentTintColor = .systemOrange
        issueLabel.font = .systemFont(ofSize: 11.5)
        issueLabel.textColor = .secondaryLabelColor
        issueActionBtn.target = self
        issueActionBtn.action = #selector(issueActionClicked)

        issueBanner.orientation = .horizontal
        issueBanner.alignment = .centerY
        issueBanner.spacing = 8
        issueBanner.addArrangedSubview(warnIcon)
        issueBanner.addArrangedSubview(issueLabel)
        issueBanner.addArrangedSubview(NSView())
        issueBanner.addArrangedSubview(issueActionBtn)
        issueBanner.isHidden = true

        let dropHandler: (CGWindowID, String?, MenuBarSection.Name, Int) -> Void = { [weak self] winID, identKey, destSection, insertIdx in
            self?.handleDrop(windowID: winID, identityKey: identKey, into: destSection, at: insertIdx)
        }
        let quickMoveHandler: (MenuBarItem, MenuBarSection.Name) -> Void = { [weak self] item, destSection in
            self?.handleDrop(windowID: item.windowID, identityKey: item.identityKey, into: destSection, at: nil)
        }
        for strip in [visibleStrip, hiddenStrip, alwaysHiddenStrip] {
            strip.onDropItem = dropHandler
            strip.onQuickMoveItem = quickMoveHandler
        }

        let stack = NSStackView(views: [headerRow, issueBanner, visibleStrip, hiddenStrip, alwaysHiddenStrip])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 9
        stack.translatesAutoresizingMaskIntoConstraints = false
        for v in [headerRow, issueBanner, visibleStrip, hiddenStrip, alwaysHiddenStrip] {
            v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 13),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -13),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 15),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -15)
        ])
        return card
    }

    private func buildStreamlinedSettingsCard() -> NSView {
        let card = SpaceRoundedCardView(cornerRadius: 12, showsBorder: true)

        let title = NSTextField(labelWithString: L("常用设置", "Settings"))
        title.font = .systemFont(ofSize: 13, weight: .semibold)

        displayModeSegmented.segmentCount = 2
        displayModeSegmented.segmentStyle = .texturedRounded
        displayModeSegmented.controlSize = .small
        displayModeSegmented.setLabel(L("玻璃悬浮栏", "Floating Bar"), forSegment: 0)
        displayModeSegmented.setLabel(L("顶部直接展开", "Expand Inline"), forSegment: 1)
        displayModeSegmented.target = self
        displayModeSegmented.action = #selector(displayModeChanged)

        for cb in [hoverCheck, clickCheck, scrollCheck] {
            cb.controlSize = .small
            cb.font = .systemFont(ofSize: 11.5)
            cb.target = self
            cb.action = #selector(triggerChanged)
        }
        let triggersRow = NSStackView(views: [hoverCheck, clickCheck, scrollCheck])
        triggersRow.orientation = .horizontal
        triggersRow.alignment = .centerY
        triggersRow.spacing = 12

        autoRehideSwitch.target = self; autoRehideSwitch.action = #selector(rehideChanged)
        showIceIconSwitch.target = self; showIceIconSwitch.action = #selector(advancedChanged)

        moreToggleBtn.bezelStyle = .inline
        moreToggleBtn.isBordered = false
        moreToggleBtn.font = .systemFont(ofSize: 11.5, weight: .medium)
        moreToggleBtn.contentTintColor = .secondaryLabelColor
        moreToggleBtn.target = self
        moreToggleBtn.action = #selector(toggleMoreOptions)
        updateMoreToggleTitle()

        hoverDelaySlider.isContinuous = true
        hoverDelaySlider.target = self; hoverDelaySlider.action = #selector(hoverDelayChanged)
        hoverDelaySlider.widthAnchor.constraint(equalToConstant: 110).isActive = true
        hoverDelayValue.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        hoverDelayValue.textColor = .secondaryLabelColor
        hoverDelayValue.widthAnchor.constraint(equalToConstant: 36).isActive = true
        hoverDelayValue.alignment = .right
        let hoverDelayStack = NSStackView(views: [hoverDelaySlider, hoverDelayValue])
        hoverDelayStack.orientation = .horizontal
        hoverDelayStack.alignment = .centerY
        hoverDelayStack.spacing = 6

        strategySegmented.segmentCount = MenuBarSettings.RehideStrategy.allCases.count
        strategySegmented.segmentStyle = .texturedRounded
        strategySegmented.controlSize = .small
        for (i, s) in MenuBarSettings.RehideStrategy.allCases.enumerated() {
            strategySegmented.setLabel(s.title, forSegment: i)
        }
        strategySegmented.target = self; strategySegmented.action = #selector(rehideChanged)

        rehideDelaySlider.isContinuous = true
        rehideDelaySlider.target = self; rehideDelaySlider.action = #selector(rehideDelayChanged)
        rehideDelaySlider.widthAnchor.constraint(equalToConstant: 110).isActive = true
        rehideDelayValue.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        rehideDelayValue.textColor = .secondaryLabelColor
        rehideDelayValue.widthAnchor.constraint(equalToConstant: 36).isActive = true
        rehideDelayValue.alignment = .right
        let rehideDelayStack = NSStackView(views: [rehideDelaySlider, rehideDelayValue])
        rehideDelayStack.orientation = .horizontal
        rehideDelayStack.alignment = .centerY
        rehideDelayStack.spacing = 6

        enableAlwaysHiddenSwitch.target = self; enableAlwaysHiddenSwitch.action = #selector(advancedChanged)
        showDividersSwitch.target = self; showDividersSwitch.action = #selector(advancedChanged)
        hideAppMenusSwitch.target = self; hideAppMenusSwitch.action = #selector(advancedChanged)

        let moreSep = NSBox()
        moreSep.boxType = .separator

        let moreRows: [NSView] = [
            moreSep,
            makeSettingRow(L("悬停触发延迟", "Hover Delay"), control: hoverDelayStack),
            makeSettingRow(L("自动隐藏策略", "Rehide Strategy"), control: strategySegmented),
            makeSettingRow(L("定时隐藏延迟", "Timed Delay"), control: rehideDelayStack),
            makeSettingRow(L("启用第三分区「始终隐藏」", "Enable “Always Hidden” Section"), control: enableAlwaysHiddenSwitch),
            makeSettingRow(L("展开时显示分区箭头分隔符", "Show Section Divider Arrows"), control: showDividersSwitch),
            makeSettingRow(L("展开图标过多时自动避让应用菜单", "Hide Overlapping Application Menus"), control: hideAppMenusSwitch)
        ]
        moreOptionsStack.orientation = .vertical
        moreOptionsStack.alignment = .leading
        moreOptionsStack.spacing = 8
        for r in moreRows {
            moreOptionsStack.addArrangedSubview(r)
            r.widthAnchor.constraint(equalTo: moreOptionsStack.widthAnchor).isActive = true
        }
        moreOptionsStack.isHidden = !isMoreExpanded

        let rows: [NSView] = [
            title,
            makeSettingRow(L("隐藏项展示方式", "Hidden Items Display"), control: displayModeSegmented),
            makeSettingRow(L("展开触发方式", "Show Triggers"), control: triggersRow),
            makeSettingRow(L("展开后自动重新隐藏", "Auto-Rehide"), control: autoRehideSwitch),
            makeSettingRow(L("在菜单栏显示主控图标", "Show Control Icon"), control: showIceIconSwitch),
            moreToggleBtn,
            moreOptionsStack
        ]

        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 9
        stack.translatesAutoresizingMaskIntoConstraints = false
        for r in rows where r !== moreToggleBtn {
            r.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 13),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -13),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 15),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -15)
        ])
        return card
    }

    private func updateMoreToggleTitle() {
        moreToggleBtn.title = isMoreExpanded
            ? L("收起更多选项 ▴", "Hide More Options ▴")
            : L("更多选项（延迟、第三分区、外观）▾", "More Options (Delays, 3rd Section, Appearance) ▾")
    }

    private func makeSettingRow(_ title: String, control: NSView) -> NSView {
        let lbl = NSTextField(labelWithString: title)
        lbl.font = .systemFont(ofSize: 12)
        lbl.textColor = .labelColor
        lbl.lineBreakMode = .byTruncatingTail
        lbl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let row = NSStackView(views: [lbl, NSView(), control])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        return row
    }

    // MARK: - 状态同步

    @objc private func stateDidChange() {
        syncFromState()
    }

    func syncFromState() {
        let enabled = MenuBarSettings.enabled
        let controller = MenuBarController.shared
        let layout = controller.layoutModel
        let cache = MenuBarItemImageCache.shared

        masterSwitch.state = enabled ? .on : .off
        activeContentStack.isHidden = !enabled
        toggleHiddenBtn.isHidden = !enabled
        refreshBtn.isHidden = !enabled

        if !enabled { return }

        displayModeSegmented.selectedSegment = MenuBarSettings.useIceBar ? 0 : 1
        hoverCheck.state = MenuBarSettings.showOnHover ? .on : .off
        clickCheck.state = MenuBarSettings.showOnClick ? .on : .off
        scrollCheck.state = MenuBarSettings.showOnScroll ? .on : .off
        autoRehideSwitch.state = MenuBarSettings.autoRehide ? .on : .off
        showIceIconSwitch.state = MenuBarSettings.showIceIcon ? .on : .off

        hoverDelaySlider.doubleValue = MenuBarSettings.showOnHoverDelay
        hoverDelaySlider.isEnabled = MenuBarSettings.showOnHover
        hoverDelayValue.stringValue = String(format: "%.1fs", MenuBarSettings.showOnHoverDelay)

        strategySegmented.selectedSegment = MenuBarSettings.rehideStrategy.rawValue
        strategySegmented.isEnabled = MenuBarSettings.autoRehide
        rehideDelaySlider.doubleValue = MenuBarSettings.rehideDelay
        rehideDelaySlider.isEnabled = MenuBarSettings.autoRehide && MenuBarSettings.rehideStrategy == .timed
        rehideDelayValue.stringValue = String(format: "%.0fs", MenuBarSettings.rehideDelay)

        enableAlwaysHiddenSwitch.state = MenuBarSettings.enableAlwaysHidden ? .on : .off
        showDividersSwitch.state = MenuBarSettings.showSectionDividers ? .on : .off
        hideAppMenusSwitch.state = MenuBarSettings.hideApplicationMenus ? .on : .off

        // 状态与权限引导横幅
        if let issue = layout.refreshIssue {
            issueBanner.isHidden = false
            issueLabel.stringValue = issue.message
            if issue == .needsAccessibility {
                currentIssueAction = .accessibility
                issueActionBtn.title = L("打开辅助功能设置", "Open Accessibility")
            } else {
                currentIssueAction = .refresh
                issueActionBtn.title = L("刷新", "Refresh")
            }
        } else if !PermissionManager.isGranted(.accessibility) {
            issueBanner.isHidden = false
            issueLabel.stringValue = L("请开启「辅助功能」权限，才能完整读取并拖拽隐藏菜单栏图标。", "Grant Accessibility permission to list and drag-hide menu bar icons.")
            currentIssueAction = .accessibility
            issueActionBtn.title = L("打开辅助功能设置", "Open Accessibility")
        } else if !PermissionManager.isGranted(.screenRecording) && !layout.allItems.isEmpty {
            issueBanner.isHidden = false
            issueLabel.stringValue = L("未开启「屏幕录制」权限，当前使用应用图标代替，拖拽隐藏与排序仍可正常使用。", "Screen Recording not granted; showing app icons (drag-and-drop still works).")
            currentIssueAction = .screenRecording
            issueActionBtn.title = L("打开屏幕录制设置", "Open Screen Recording")
        } else {
            issueBanner.isHidden = true
        }

        let filter: (MenuBarItem) -> Bool = { [weak self] item in
            guard let self, !self.searchFilter.isEmpty else { return true }
            return item.displayName.localizedCaseInsensitiveContains(self.searchFilter)
        }

        visibleStrip.update(items: layout.items(in: .visible).filter(filter), imageCache: cache)
        hiddenStrip.update(items: layout.items(in: .hidden).filter(filter), imageCache: cache)
        alwaysHiddenStrip.isHidden = !MenuBarSettings.enableAlwaysHidden
        if MenuBarSettings.enableAlwaysHidden {
            alwaysHiddenStrip.update(items: layout.items(in: .alwaysHidden).filter(filter), imageCache: cache)
        }
    }

    // MARK: - 交互动作

    @objc private func masterSwitchChanged() {
        let on = (masterSwitch.state == .on)
        MenuBarSettings.enabled = on
        if on {
            MenuBarController.shared.enable()
        } else {
            MenuBarController.shared.disable()
        }
        syncFromState()
    }

    @objc private func toggleHiddenClicked() {
        if MenuBarSettings.useIceBar,
           let panel = MenuBarController.shared.iceBarPanel,
           panel.didDismissFromOutsideClickRecently
        {
            return
        }
        MenuBarController.shared.toggleSection(.hidden)
    }

    @objc private func refreshClicked() {
        Task { @MainActor in
            await MenuBarController.shared.refreshMenuBarAssets(force: true)
            syncFromState()
        }
    }

    @objc private func toggleMoreOptions() {
        isMoreExpanded.toggle()
        moreOptionsStack.isHidden = !isMoreExpanded
        updateMoreToggleTitle()
    }

    @objc private func issueActionClicked() {
        switch currentIssueAction {
        case .refresh:
            refreshClicked()
        case .accessibility:
            PermissionManager.openSettings(for: .accessibility)
        case .screenRecording:
            PermissionManager.openSettings(for: .screenRecording)
        }
    }

    @objc private func displayModeChanged() {
        let newUseFloatingBar = (displayModeSegmented.selectedSegment == 0)
        if newUseFloatingBar != MenuBarSettings.useIceBar {
            MenuBarSettings.useIceBar = newUseFloatingBar
            MenuBarController.shared.hideIceBar()
            MenuBarController.shared.refreshControlItems()
        }
    }

    @objc private func triggerChanged() {
        MenuBarSettings.showOnHover = (hoverCheck.state == .on)
        MenuBarSettings.showOnClick = (clickCheck.state == .on)
        MenuBarSettings.showOnScroll = (scrollCheck.state == .on)
        hoverDelaySlider.isEnabled = MenuBarSettings.showOnHover
    }

    @objc private func hoverDelayChanged() {
        let val = round(hoverDelaySlider.doubleValue * 10) / 10.0
        MenuBarSettings.showOnHoverDelay = val
        hoverDelayValue.stringValue = String(format: "%.1fs", val)
    }

    @objc private func rehideChanged() {
        MenuBarSettings.autoRehide = (autoRehideSwitch.state == .on)
        if let strategy = MenuBarSettings.RehideStrategy(rawValue: strategySegmented.selectedSegment) {
            MenuBarSettings.rehideStrategy = strategy
        }
        syncFromState()
    }

    @objc private func rehideDelayChanged() {
        let val = round(rehideDelaySlider.doubleValue)
        MenuBarSettings.rehideDelay = val
        rehideDelayValue.stringValue = String(format: "%.0fs", val)
    }

    @objc private func advancedChanged() {
        let controller = MenuBarController.shared

        let newShowIcon = (showIceIconSwitch.state == .on)
        if newShowIcon != MenuBarSettings.showIceIcon {
            MenuBarSettings.showIceIcon = newShowIcon
            if newShowIcon { controller.visibleSection?.controlItem.addToMenuBar() }
            else { controller.visibleSection?.controlItem.removeFromMenuBar() }
        }

        let newAlways = (enableAlwaysHiddenSwitch.state == .on)
        if newAlways != MenuBarSettings.enableAlwaysHidden {
            MenuBarSettings.enableAlwaysHidden = newAlways
            if newAlways { controller.alwaysHiddenSection?.controlItem.addToMenuBar() }
            else { controller.alwaysHiddenSection?.controlItem.removeFromMenuBar() }
        }

        MenuBarSettings.showSectionDividers = (showDividersSwitch.state == .on)
        MenuBarSettings.hideApplicationMenus = (hideAppMenusSwitch.state == .on)

        controller.refreshControlItems()
        syncFromState()
    }

    private func showMoveStatus(_ text: String, isError: Bool = false) {
        moveFeedbackTask?.cancel()
        moveStatusLabel.stringValue = text
        moveStatusLabel.textColor = isError ? .systemRed : .secondaryLabelColor
        moveStatusLabel.isHidden = false
        moveFeedbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(isError ? 4.5 : 2.2))
            guard !Task.isCancelled else { return }
            self?.moveStatusLabel.isHidden = true
        }
    }

    private func handleDrop(
        windowID: CGWindowID,
        identityKey: String?,
        into targetSection: MenuBarSection.Name,
        at insertionIndex: Int?
    ) {
        guard !MenuBarItemManager.shared.isMovingItem else { return }
        let layout = MenuBarController.shared.layoutModel
        guard let item = layout.allItems.first(where: {
            (identityKey != nil && $0.identityKey == identityKey) || (windowID != 0 && $0.windowID == windowID)
        }), item.isMovable else {
            return
        }

        if item.title == ControlItem.Identifier.iceIcon.rawValue && targetSection != .visible {
            showMoveStatus(L("主控图标需保留在「始终显示」区（可在下方设置关闭显示）", "Control icon must stay in Visible section"), isError: true)
            return
        }

        let targetItems = layout.items(in: targetSection)
        let currentSection = layout.section(containing: item)

        // 同分区原地松手无操作忽略
        if let idx = insertionIndex, currentSection == targetSection,
           let oldIdx = targetItems.firstIndex(where: { $0.identityKey == item.identityKey }),
           (idx == oldIdx || idx == oldIdx + 1)
        {
            return
        }

        // 解析移动落点：
        // 跨分区移到分区边界或空分区时，优先以真实分区边界分隔项（HItem / AHItem）作为锚点，路径最短且最稳定
        let destination: MoveDestination?
        let hiddenDivider = layout.controlItem(for: .hidden)
        let alwaysDivider = layout.controlItem(for: .alwaysHidden)

        if let idx = insertionIndex, !targetItems.isEmpty {
            let clamped = max(0, min(idx, targetItems.count))
            if currentSection != targetSection && targetSection == .hidden && clamped == targetItems.count,
               let hiddenDivider
            {
                destination = .leftOfItem(hiddenDivider)
            } else if currentSection != targetSection && targetSection == .visible && clamped == 0,
                      let hiddenDivider
            {
                destination = .rightOfItem(hiddenDivider)
            } else if clamped < targetItems.count, targetItems[clamped].identityKey != item.identityKey {
                destination = .leftOfItem(targetItems[clamped])
            } else if clamped > 0, targetItems[clamped - 1].identityKey != item.identityKey {
                destination = .rightOfItem(targetItems[clamped - 1])
            } else {
                destination = nil
            }
        } else {
            switch targetSection {
            case .visible:
                destination = hiddenDivider.map { .rightOfItem($0) }
                    ?? targetItems.first.map { .leftOfItem($0) }
            case .hidden:
                destination = hiddenDivider.map { .leftOfItem($0) }
                    ?? targetItems.last.map { .rightOfItem($0) }
            case .alwaysHidden:
                if let alwaysDivider {
                    destination = .leftOfItem(alwaysDivider)
                } else {
                    destination = hiddenDivider.map { .leftOfItem($0) }
                }
            }
        }

        guard let destination else {
            showMoveStatus(L("分隔项正在就绪中，请点击「刷新图标」后重试", "Divider initializing. Click Refresh first."), isError: true)
            return
        }

        showMoveStatus(L("正在移动「\(item.displayName)」...", "Moving “\(item.displayName)”..."))

        Task { @MainActor in
            do {
                try await MenuBarItemManager.shared.move(item: item, to: destination)
                layout.recordMovedItem(item, to: targetSection)
                try? await Task.sleep(for: .milliseconds(160))
                await MenuBarController.shared.refreshMenuBarAssets()
                syncFromState()
                showMoveStatus(L("已移动到「\(targetSection.displayString)」", "Moved to \(targetSection.displayString)"))
            } catch {
                DebugLog.error("MenuBar.Controller", "Move menu bar item failed: \(error.localizedDescription)")
                showMoveStatus(error.localizedDescription, isError: true)
            }
        }
    }
}

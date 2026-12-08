import AppKit
import Foundation

// MARK: - Drag & Drop Pasteboard Type for Menu Bar Layout Items

private extension NSPasteboard.PasteboardType {
    static let menuBarWindowID = NSPasteboard.PasteboardType("com.local.FinderX.menubar.windowID")
}

private final class FlippedMenuBarDocumentView: NSView {
    override var isFlipped: Bool { true }
}

// MARK: - Draggable Menu Bar Icon Chip

@MainActor
private final class MenuBarLayoutChipView: NSView, NSDraggingSource {
    let item: MenuBarItem
    private let imageView = NSImageView()
    private var mouseDownPoint: NSPoint?

    init(item: MenuBarItem, image: NSImage?) {
        self.item = item
        super.init(frame: NSRect(x: 0, y: 0, width: 32, height: 28))
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 0.75
        toolTip = item.isMovable
            ? L("\(item.displayName)（可拖拽重排或移到其他分区）", "\(item.displayName) (Drag to reorder or move section)")
            : L("\(item.displayName)（系统固定项，不可移动）", "\(item.displayName) (Immovable system item)")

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
            layer?.borderColor = (item.isMovable
                ? NSColor.separatorColor.withAlphaComponent(0.55)
                : NSColor.systemOrange.withAlphaComponent(0.45)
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
        let dragItem = NSDraggingItem(pasteboardWriter: pbItem)
        dragItem.setDraggingFrame(bounds, contents: imageView.image)
        beginDraggingSession(with: [dragItem], event: event, source: self)
        mouseDownPoint = nil
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }
}

// MARK: - Section Drop Strip (Visible / Hidden / Always Hidden) with Live Insertion Bar

@MainActor
private final class MenuBarSectionStripView: NSView {
    let section: MenuBarSection.Name
    /// Callback passes (draggedWindowID, targetSection, insertionIndexInSection).
    var onDropItem: ((CGWindowID, MenuBarSection.Name, Int) -> Void)?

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

        emptyHintLabel.stringValue = L("拖拽图标到此区域", "Drag icons here")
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

        registerForDraggedTypes([.menuBarWindowID])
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
            chipsStack.addArrangedSubview(MenuBarLayoutChipView(item: item, image: img))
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
        guard let raw = sender.draggingPasteboard.string(forType: .menuBarWindowID),
              let winID = UInt32(raw) else { return false }
        onDropItem?(CGWindowID(winID), section, index)
        return true
    }
}

// MARK: - Main MenuBarManagerView (Finder X Native AppKit Style)

@MainActor
final class MenuBarManagerView: NSView {
    private let scrollView = NSScrollView()
    private let documentView = FlippedMenuBarDocumentView()
    private let mainStack = NSStackView()

    // Hero controls
    private let masterSwitch = NSSwitch()
    private let toggleHiddenBtn = SpacePillButton(title: L("展开/收起隐藏区", "Toggle Hidden"), symbol: "eye.slash", tone: .subtle)
    private let toggleAlwaysHiddenBtn = SpacePillButton(title: L("切换始终隐藏", "Toggle Always Hidden"), symbol: "eye.slash.fill", tone: .subtle)
    private let toggleIceBarBtn = SpacePillButton(title: L("切换悬浮栏", "Toggle Floating Bar"), symbol: "menubar.rectangle", tone: .accent)
    private let refreshBtn = SpacePillButton(title: L("刷新图标", "Refresh"), symbol: "arrow.clockwise", tone: .subtle)

    // Conditional container (visible when enabled)
    private let activeContentStack = NSStackView()

    // Layout strips
    private let issueBanner = NSStackView()
    private let issueLabel = NSTextField(wrappingLabelWithString: "")
    private let issueActionBtn = SpacePillButton(title: L("打开设置", "Open Settings"), symbol: "lock.open", tone: .accent)
    private var currentIssueAction: IssueAction = .refresh
    private let moveStatusLabel = NSTextField(labelWithString: "")
    private let visibleStrip = MenuBarSectionStripView(section: .visible, title: L("始终显示", "Visible"), accentColor: .systemGreen)
    private let hiddenStrip = MenuBarSectionStripView(section: .hidden, title: L("隐藏区", "Hidden"), accentColor: .systemOrange)
    private let alwaysHiddenStrip = MenuBarSectionStripView(section: .alwaysHidden, title: L("始终隐藏区", "Always Hidden"), accentColor: .systemRed)

    // Settings controls
    private let hoverSwitch = NSSwitch()
    private let clickSwitch = NSSwitch()
    private let scrollSwitch = NSSwitch()
    private let hoverDelaySlider = NSSlider(value: 0.2, minValue: 0.0, maxValue: 2.0, target: nil, action: nil)
    private let hoverDelayValue = NSTextField(labelWithString: "0.2s")

    private let autoRehideSwitch = NSSwitch()
    private let strategySegmented = NSSegmentedControl()
    private let rehideDelaySlider = NSSlider(value: 15, minValue: 1, maxValue: 30, target: nil, action: nil)
    private let rehideDelayValue = NSTextField(labelWithString: "15s")

    private let useIceBarSwitch = NSSwitch()
    private let showIceIconSwitch = NSSwitch()
    private let enableAlwaysHiddenSwitch = NSSwitch()
    private let showDividersSwitch = NSSwitch()
    private let optionClickSwitch = NSSwitch()
    private let hideAppMenusSwitch = NSSwitch()

    // Item list
    private let itemsListStack = NSStackView()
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
        rebuildItemsList()
    }

    // MARK: - UI Setup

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
        mainStack.spacing = 14
        mainStack.edgeInsets = NSEdgeInsets(top: 4, left: 0, bottom: 16, right: 0)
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
        activeContentStack.spacing = 14
        mainStack.addArrangedSubview(activeContentStack)
        activeContentStack.widthAnchor.constraint(equalTo: mainStack.widthAnchor).isActive = true

        let layoutCard = buildLayoutCard()
        activeContentStack.addArrangedSubview(layoutCard)
        layoutCard.widthAnchor.constraint(equalTo: activeContentStack.widthAnchor).isActive = true

        let triggersCard = buildTriggersCard()
        let rehideCard = buildRehideCard()
        let settingsGrid = NSStackView(views: [triggersCard, rehideCard])
        settingsGrid.orientation = .horizontal
        settingsGrid.alignment = .top
        settingsGrid.distribution = .fillEqually
        settingsGrid.spacing = 12
        activeContentStack.addArrangedSubview(settingsGrid)
        settingsGrid.widthAnchor.constraint(equalTo: activeContentStack.widthAnchor).isActive = true

        let advancedCard = buildAdvancedCard()
        activeContentStack.addArrangedSubview(advancedCard)
        advancedCard.widthAnchor.constraint(equalTo: activeContentStack.widthAnchor).isActive = true

        let itemsCard = buildItemsListCard()
        activeContentStack.addArrangedSubview(itemsCard)
        itemsCard.widthAnchor.constraint(equalTo: activeContentStack.widthAnchor).isActive = true
    }

    private func buildHeroCard() -> NSView {
        let card = SpaceRoundedCardView(cornerRadius: 12, showsBorder: true)

        let icon = NSImageView()
        let cfg = NSImage.SymbolConfiguration(pointSize: 24, weight: .semibold)
        icon.image = NSImage(systemSymbolName: "menubar.rectangle", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        icon.contentTintColor = .controlAccentColor

        let title = NSTextField(labelWithString: L("菜单栏管理", "Menu Bar Manager"))
        title.font = .systemFont(ofSize: 15, weight: .bold)

        let subtitle = NSTextField(labelWithString: L(
            "折叠整理拥挤的顶部菜单栏图标，支持悬停/点击/滚轮展开、玻璃悬浮栏与精准拖拽排序",
            "Organize crowded menu bar icons with hover/click/scroll triggers, Liquid Glass floating bar, and drag-and-drop sorting"
        ))
        subtitle.font = .systemFont(ofSize: 11.5)
        subtitle.textColor = .secondaryLabelColor
        subtitle.lineBreakMode = .byTruncatingTail

        let titleCol = NSStackView(views: [title, subtitle])
        titleCol.orientation = .vertical
        titleCol.alignment = .leading
        titleCol.spacing = 2

        masterSwitch.target = self
        masterSwitch.action = #selector(masterSwitchChanged)

        let topRow = NSStackView(views: [icon, titleCol, NSView(), masterSwitch])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 12

        toggleHiddenBtn.target = self
        toggleHiddenBtn.action = #selector(toggleHiddenClicked)
        toggleAlwaysHiddenBtn.target = self
        toggleAlwaysHiddenBtn.action = #selector(toggleAlwaysHiddenClicked)
        toggleIceBarBtn.target = self
        toggleIceBarBtn.action = #selector(toggleIceBarClicked)
        refreshBtn.target = self
        refreshBtn.action = #selector(refreshClicked)

        let actionsRow = NSStackView(views: [toggleHiddenBtn, toggleAlwaysHiddenBtn, toggleIceBarBtn, NSView(), refreshBtn])
        actionsRow.orientation = .horizontal
        actionsRow.alignment = .centerY
        actionsRow.spacing = 8

        let stack = NSStackView(views: [topRow, actionsRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        topRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        actionsRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16)
        ])
        return card
    }

    private func buildLayoutCard() -> NSView {
        let card = SpaceRoundedCardView(cornerRadius: 12, showsBorder: true)

        let title = NSTextField(labelWithString: L("可视化分区布局（支持同分区重排与跨分区精准拖拽）", "Visual Layout (Drag to Reorder Within or Across Sections)"))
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

        let dropHandler: (CGWindowID, MenuBarSection.Name, Int) -> Void = { [weak self] winID, destSection, insertIdx in
            self?.handleDrop(windowID: winID, into: destSection, at: insertIdx)
        }
        visibleStrip.onDropItem = dropHandler
        hiddenStrip.onDropItem = dropHandler
        alwaysHiddenStrip.onDropItem = dropHandler

        let hint = NSTextField(labelWithString: L(
            "提示：拖动图标可看到蓝色插入指示线；未开启「屏幕录制」权限时自动降级显示应用图标，仍可正常拖拽排序。",
            "Tip: A blue insertion line shows the exact drop slot; without Screen Recording permission, app icons are shown and drag-and-drop still works."
        ))
        hint.font = .systemFont(ofSize: 10.5)
        hint.textColor = .tertiaryLabelColor

        let stack = NSStackView(views: [headerRow, issueBanner, visibleStrip, hiddenStrip, alwaysHiddenStrip, hint])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        for v in [headerRow, issueBanner, visibleStrip, hiddenStrip, alwaysHiddenStrip] {
            v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16)
        ])
        return card
    }

    private func buildTriggersCard() -> NSView {
        hoverSwitch.target = self; hoverSwitch.action = #selector(triggerChanged)
        clickSwitch.target = self; clickSwitch.action = #selector(triggerChanged)
        scrollSwitch.target = self; scrollSwitch.action = #selector(triggerChanged)
        hoverDelaySlider.isContinuous = true
        hoverDelaySlider.target = self; hoverDelaySlider.action = #selector(hoverDelayChanged)
        hoverDelaySlider.widthAnchor.constraint(equalToConstant: 110).isActive = true
        hoverDelayValue.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        hoverDelayValue.textColor = .secondaryLabelColor
        hoverDelayValue.widthAnchor.constraint(equalToConstant: 36).isActive = true
        hoverDelayValue.alignment = .right
        let delayStack = NSStackView(views: [hoverDelaySlider, hoverDelayValue])
        delayStack.orientation = .horizontal
        delayStack.alignment = .centerY
        delayStack.spacing = 6

        return makeSettingsCard(
            title: L("展开触发方式", "Show Triggers"),
            rows: [
                makeSettingRow(L("悬停在菜单栏空白处展开", "Show on Hover"), control: hoverSwitch),
                makeSettingRow(L("点击菜单栏空白处展开", "Show on Click"), control: clickSwitch),
                makeSettingRow(L("在菜单栏滚动滚轮展开", "Show on Scroll"), control: scrollSwitch),
                makeSettingRow(L("悬停触发延迟", "Hover Delay"), control: delayStack)
            ]
        )
    }

    private func buildRehideCard() -> NSView {
        autoRehideSwitch.target = self; autoRehideSwitch.action = #selector(rehideChanged)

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
        let delayStack = NSStackView(views: [rehideDelaySlider, rehideDelayValue])
        delayStack.orientation = .horizontal
        delayStack.alignment = .centerY
        delayStack.spacing = 6

        return makeSettingsCard(
            title: L("自动重新隐藏", "Auto Rehide"),
            rows: [
                makeSettingRow(L("展开后自动重新隐藏", "Auto-Rehide After Showing"), control: autoRehideSwitch),
                makeSettingRow(L("隐藏策略", "Rehide Strategy"), control: strategySegmented),
                makeSettingRow(L("定时隐藏延迟", "Timed Delay"), control: delayStack)
            ]
        )
    }

    private func buildAdvancedCard() -> NSView {
        useIceBarSwitch.target = self; useIceBarSwitch.action = #selector(advancedChanged)
        showIceIconSwitch.target = self; showIceIconSwitch.action = #selector(advancedChanged)
        enableAlwaysHiddenSwitch.target = self; enableAlwaysHiddenSwitch.action = #selector(advancedChanged)
        showDividersSwitch.target = self; showDividersSwitch.action = #selector(advancedChanged)
        optionClickSwitch.target = self; optionClickSwitch.action = #selector(advancedChanged)
        hideAppMenusSwitch.target = self; hideAppMenusSwitch.action = #selector(advancedChanged)

        return makeSettingsCard(
            title: L("高级与外观选项", "Advanced & Appearance"),
            rows: [
                makeSettingRow(L("使用液态玻璃悬浮栏显示隐藏项", "Use Liquid Glass Floating Bar for Hidden Items"), control: useIceBarSwitch),
                makeSettingRow(L("在菜单栏显示主控图标", "Show Menu Bar Control Icon"), control: showIceIconSwitch),
                makeSettingRow(L("启用第三分区「始终隐藏」", "Enable “Always Hidden” Third Section"), control: enableAlwaysHiddenSwitch),
                makeSettingRow(L("展开时显示分区竖线分隔符", "Show Section Divider Lines"), control: showDividersSwitch),
                makeSettingRow(L("按住 ⌥ 点击主控图标切换「始终隐藏」区", "Option+Click Icon to Toggle Always Hidden"), control: optionClickSwitch),
                makeSettingRow(L("展开图标过多时自动避让应用菜单", "Hide Overlapping Application Menus"), control: hideAppMenusSwitch)
            ]
        )
    }

    private func buildItemsListCard() -> NSView {
        let card = SpaceRoundedCardView(cornerRadius: 12, showsBorder: true)
        let title = NSTextField(labelWithString: L("已识别菜单栏项目列表", "Detected Menu Bar Items"))
        title.font = .systemFont(ofSize: 13, weight: .semibold)

        itemsListStack.orientation = .vertical
        itemsListStack.alignment = .leading
        itemsListStack.spacing = 4

        let stack = NSStackView(views: [title, itemsListStack])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        itemsListStack.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16)
        ])
        return card
    }

    private func makeSettingsCard(title: String, rows: [NSView]) -> NSView {
        let card = SpaceRoundedCardView(cornerRadius: 12, showsBorder: true)
        let titleLbl = NSTextField(labelWithString: title)
        titleLbl.font = .systemFont(ofSize: 13, weight: .semibold)

        let stack = NSStackView(views: [titleLbl])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false

        for row in rows {
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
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

    // MARK: - State Sync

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
        toggleAlwaysHiddenBtn.isHidden = !enabled || !MenuBarSettings.enableAlwaysHidden
        toggleIceBarBtn.isHidden = !enabled
        refreshBtn.isHidden = !enabled

        if !enabled { return }

        hoverSwitch.state = MenuBarSettings.showOnHover ? .on : .off
        clickSwitch.state = MenuBarSettings.showOnClick ? .on : .off
        scrollSwitch.state = MenuBarSettings.showOnScroll ? .on : .off
        hoverDelaySlider.doubleValue = MenuBarSettings.showOnHoverDelay
        hoverDelaySlider.isEnabled = MenuBarSettings.showOnHover
        hoverDelayValue.stringValue = String(format: "%.1fs", MenuBarSettings.showOnHoverDelay)

        autoRehideSwitch.state = MenuBarSettings.autoRehide ? .on : .off
        strategySegmented.selectedSegment = MenuBarSettings.rehideStrategy.rawValue
        strategySegmented.isEnabled = MenuBarSettings.autoRehide
        rehideDelaySlider.doubleValue = MenuBarSettings.rehideDelay
        rehideDelaySlider.isEnabled = MenuBarSettings.autoRehide && MenuBarSettings.rehideStrategy == .timed
        rehideDelayValue.stringValue = String(format: "%.0fs", MenuBarSettings.rehideDelay)

        useIceBarSwitch.state = MenuBarSettings.useIceBar ? .on : .off
        showIceIconSwitch.state = MenuBarSettings.showIceIcon ? .on : .off
        enableAlwaysHiddenSwitch.state = MenuBarSettings.enableAlwaysHidden ? .on : .off
        showDividersSwitch.state = MenuBarSettings.showSectionDividers ? .on : .off
        optionClickSwitch.state = MenuBarSettings.canToggleAlwaysHidden ? .on : .off
        hideAppMenusSwitch.state = MenuBarSettings.hideApplicationMenus ? .on : .off

        // Issue banner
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
        } else if cache.cacheFailed && !layout.allItems.isEmpty {
            issueBanner.isHidden = false
            issueLabel.stringValue = L("已读到菜单栏项，但未开启「屏幕录制」权限，当前使用应用图标代替。", "Items detected; Screen Recording permission needed for live snapshots.")
            currentIssueAction = .screenRecording
            issueActionBtn.title = L("打开屏幕录制设置", "Open Screen Recording")
        } else {
            issueBanner.isHidden = true
        }

        visibleStrip.update(items: layout.items(in: .visible), imageCache: cache)
        hiddenStrip.update(items: layout.items(in: .hidden), imageCache: cache)
        alwaysHiddenStrip.isHidden = !MenuBarSettings.enableAlwaysHidden
        if MenuBarSettings.enableAlwaysHidden {
            alwaysHiddenStrip.update(items: layout.items(in: .alwaysHidden), imageCache: cache)
        }

        rebuildItemsList()
    }

    private func rebuildItemsList() {
        for v in itemsListStack.arrangedSubviews {
            itemsListStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }

        let layout = MenuBarController.shared.layoutModel
        let cache = MenuBarItemImageCache.shared
        let all = layout.allItems.filter { item in
            searchFilter.isEmpty || item.displayName.localizedCaseInsensitiveContains(searchFilter)
        }

        if all.isEmpty {
            let empty = NSTextField(labelWithString: L("暂无可显示的菜单栏项，点击上方「刷新图标」重试。", "No menu bar items detected. Click Refresh to retry."))
            empty.font = .systemFont(ofSize: 12)
            empty.textColor = .secondaryLabelColor
            itemsListStack.addArrangedSubview(empty)
            return
        }

        let sectionsToShow: [(MenuBarSection.Name, String, NSColor)] = [
            (.visible, L("始终显示", "Visible"), .systemGreen),
            (.hidden, L("隐藏区", "Hidden"), .systemOrange),
            (.alwaysHidden, L("始终隐藏", "Always Hidden"), .systemRed)
        ]

        for (sec, secTitle, color) in sectionsToShow {
            if sec == .alwaysHidden && !MenuBarSettings.enableAlwaysHidden { continue }
            let secItems = layout.items(in: sec).filter { item in
                searchFilter.isEmpty || item.displayName.localizedCaseInsensitiveContains(searchFilter)
            }
            if secItems.isEmpty { continue }

            let header = NSTextField(labelWithString: "\(secTitle) (\(secItems.count))")
            header.font = .systemFont(ofSize: 11, weight: .bold)
            header.textColor = color
            itemsListStack.addArrangedSubview(header)

            for item in secItems {
                let row = buildItemRow(item: item, currentSection: sec, imageCache: cache)
                itemsListStack.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: itemsListStack.widthAnchor).isActive = true
            }
        }
    }

    private func buildItemRow(item: MenuBarItem, currentSection: MenuBarSection.Name, imageCache: MenuBarItemImageCache) -> NSView {
        let icon = NSImageView()
        icon.imageScaling = .scaleProportionallyDown
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 20).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 20).isActive = true
        if let nsImg = imageCache.nsImage(for: item) {
            icon.image = nsImg
        } else if let fallback = MenuBarItemNaming.fallbackIcon(for: item) {
            let copy = (fallback.copy() as? NSImage) ?? fallback
            copy.size = NSSize(width: 18, height: 18)
            icon.image = copy
        } else {
            icon.image = NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil)
        }

        let nameLbl = NSTextField(labelWithString: item.displayName)
        nameLbl.font = .systemFont(ofSize: 12, weight: .medium)
        nameLbl.lineBreakMode = .byTruncatingTail

        var views: [NSView] = [icon, nameLbl, NSView()]
        if !item.isMovable {
            let locked = NSTextField(labelWithString: L("系统固定", "Fixed"))
            locked.font = .systemFont(ofSize: 10.5)
            locked.textColor = .systemOrange
            views.append(locked)
        } else {
            let moveBtn = NSButton(title: currentSection == .visible ? L("移到隐藏", "Move to Hidden") : L("移到显示", "Move to Visible"), target: self, action: #selector(quickMoveClicked(_:)))
            moveBtn.bezelStyle = .inline
            moveBtn.controlSize = .small
            moveBtn.tag = Int(item.windowID)
            moveBtn.identifier = NSUserInterfaceItemIdentifier(currentSection == .visible ? "hidden" : "visible")
            views.append(moveBtn)
        }

        let row = NSStackView(views: views)
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.edgeInsets = NSEdgeInsets(top: 3, left: 4, bottom: 3, right: 4)
        return row
    }

    // MARK: - Actions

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
        MenuBarController.shared.toggleSection(.hidden)
    }

    @objc private func toggleAlwaysHiddenClicked() {
        MenuBarController.shared.toggleSection(.alwaysHidden)
    }

    @objc private func toggleIceBarClicked() {
        MenuBarController.shared.toggleIceBar()
    }

    @objc private func refreshClicked() {
        Task { @MainActor in
            await MenuBarController.shared.refreshMenuBarAssets(force: true)
            syncFromState()
        }
    }

    @objc private func issueActionClicked() {
        switch currentIssueAction {
        case .refresh:
            refreshClicked()
        case .accessibility:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        case .screenRecording:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    @objc private func triggerChanged() {
        MenuBarSettings.showOnHover = (hoverSwitch.state == .on)
        MenuBarSettings.showOnClick = (clickSwitch.state == .on)
        MenuBarSettings.showOnScroll = (scrollSwitch.state == .on)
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
        let newIceBar = (useIceBarSwitch.state == .on)
        if newIceBar != MenuBarSettings.useIceBar {
            MenuBarSettings.useIceBar = newIceBar
            controller.hideIceBar()
        }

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
        MenuBarSettings.canToggleAlwaysHidden = (optionClickSwitch.state == .on)
        MenuBarSettings.hideApplicationMenus = (hideAppMenusSwitch.state == .on)

        controller.refreshControlItems()
        syncFromState()
    }

    @objc private func quickMoveClicked(_ sender: NSButton) {
        let winID = CGWindowID(sender.tag)
        let dest: MenuBarSection.Name = (sender.identifier?.rawValue == "hidden") ? .hidden : .visible
        handleDrop(windowID: winID, into: dest, at: nil)
    }

    private func showMoveStatus(_ text: String, isError: Bool = false) {
        moveFeedbackTask?.cancel()
        moveStatusLabel.stringValue = text
        moveStatusLabel.textColor = isError ? .systemRed : .secondaryLabelColor
        moveStatusLabel.isHidden = false
        moveFeedbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(isError ? 4.0 : 2.2))
            guard !Task.isCancelled else { return }
            self?.moveStatusLabel.isHidden = true
        }
    }

    private func handleDrop(windowID: CGWindowID, into targetSection: MenuBarSection.Name, at insertionIndex: Int?) {
        guard !MenuBarItemManager.shared.isMovingItem else { return }
        let layout = MenuBarController.shared.layoutModel
        guard let item = layout.allItems.first(where: { $0.windowID == windowID }), item.isMovable else { return }

        let targetItems = layout.items(in: targetSection)
        let currentSection = layout.section(containing: item)

        // Check for no-op drop inside the same section onto the exact same slot.
        if let idx = insertionIndex, currentSection == targetSection,
           let oldIdx = targetItems.firstIndex(where: { $0.windowID == windowID }),
           (idx == oldIdx || idx == oldIdx + 1)
        {
            return
        }

        // Resolve precise MoveDestination: prefer exact neighbor chip when dropping into a populated strip,
        // otherwise fall back to the section's divider item.
        let destination: MoveDestination?
        if let idx = insertionIndex, !targetItems.isEmpty {
            let clamped = max(0, min(idx, targetItems.count))
            if clamped < targetItems.count, targetItems[clamped].windowID != windowID {
                destination = .leftOfItem(targetItems[clamped])
            } else if clamped > 0, targetItems[clamped - 1].windowID != windowID {
                destination = .rightOfItem(targetItems[clamped - 1])
            } else {
                destination = nil
            }
        } else {
            switch targetSection {
            case .visible:
                destination = layout.controlItem(for: .hidden).map { .rightOfItem($0) }
            case .hidden:
                destination = layout.controlItem(for: .hidden).map { .leftOfItem($0) }
            case .alwaysHidden:
                if let alwaysDivider = layout.controlItem(for: .alwaysHidden) {
                    destination = .leftOfItem(alwaysDivider)
                } else {
                    destination = layout.controlItem(for: .hidden).map { .leftOfItem($0) }
                }
            }
        }

        guard let destination else {
            showMoveStatus(L("分隔项尚未就绪，请先点击「刷新图标」", "Divider not ready yet. Click Refresh first."), isError: true)
            return
        }

        showMoveStatus(L("正在移动「\(item.displayName)」...", "Moving “\(item.displayName)”..."))

        Task { @MainActor in
            do {
                try await MenuBarItemManager.shared.move(item: item, to: destination)
                try? await Task.sleep(for: .milliseconds(120))
                await MenuBarController.shared.refreshMenuBarAssets()
                syncFromState()
                showMoveStatus(L("已移动到\(targetSection.displayString)", "Moved to \(targetSection.displayString)"))
            } catch {
                MenuBarLogger.controller.error("Move menu bar item failed: \(error.localizedDescription, privacy: .public)")
                showMoveStatus(error.localizedDescription, isError: true)
            }
        }
    }
}

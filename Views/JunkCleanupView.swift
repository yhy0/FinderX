import AppKit
import Foundation

// MARK: - Junk Cleanup TableView with Right-Click Context Menu

private final class JunkDetailTableView: NSTableView {
    var menuProvider: ((Int) -> NSMenu?)?

    override func menu(for event: NSEvent) -> NSMenu? {
        window?.makeFirstResponder(self)
        let row = row(at: convert(event.locationInWindow, from: nil))
        if row >= 0, !selectedRowIndexes.contains(row) {
            selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        return menuProvider?(row)
    }
}

// MARK: - Mole-Inspired Junk Cleanup View (Active Scan Trigger + Category/Detail Split)

@MainActor
final class JunkCleanupView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    var onOpenInNewTab: ((URL, [URL]) -> Void)?
    var onCleanupCompleted: ((String) -> Void)?
    var onStateChanged: (() -> Void)?

    // Idle / Scanning landing card
    private let landingCard = SpaceRoundedCardView(cornerRadius: 12, showsBorder: true)
    private let landingIcon = NSImageView()
    private let landingTitle = NSTextField(labelWithString: "")
    private let landingSubtitle = NSTextField(wrappingLabelWithString: "")
    private let landingPillsStack = NSStackView()
    private let landingSpinner = NSProgressIndicator()
    private let landingProgressLabel = NSTextField(labelWithString: "")
    private let startScanButton = SpacePillButton(title: L("开始扫描垃圾", "Start Junk Scan"), symbol: "sparkles", tone: .accent)
    private let cancelScanButton = SpacePillButton(title: L("取消扫描", "Cancel"), symbol: "xmark", tone: .subtle)

    // Results layout
    private let resultsContainer = NSView()
    private let actionBar = SpaceRoundedCardView(cornerRadius: 10, showsBorder: true)
    private let summaryLabel = NSTextField(labelWithString: "")
    private let selectSafeBtn = SpacePillButton(title: L("勾选安全项", "Select Safe"), symbol: "checkmark.shield", tone: .accent)
    private let clearChecksBtn = SpacePillButton(title: L("清空勾选", "Clear"), symbol: "xmark.circle", tone: .subtle)
    private let rescanBtn = SpacePillButton(title: L("重新扫描", "Rescan"), symbol: "arrow.clockwise", tone: .subtle)
    private let cleanSelectedBtn = SpacePillButton(title: L("清理所选", "Clean Selected"), symbol: "trash", tone: .destructive)

    private let splitView = NSSplitView()
    private let leftCard = SpaceRoundedCardView(cornerRadius: 10, showsBorder: true)
    private let leftScroll = NSScrollView()
    private let categoryTable = NSTableView()

    private let rightCard = SpaceRoundedCardView(cornerRadius: 10, showsBorder: true)
    private let rightTitleLabel = NSTextField(labelWithString: "")
    private let rightSubtitleLabel = NSTextField(labelWithString: "")
    private let rightSeparator = NSBox()
    private let rightScroll = NSScrollView()
    private let itemsTable = JunkDetailTableView()
    private let rightEmptyLabel = NSTextField(wrappingLabelWithString: "")

    private(set) var report: JunkScanReport?
    private var categories: [JunkCategorySummary] = []
    private var selectedCategory: JunkCategory = .appCaches
    private var visibleItems: [JunkItem] = []
    private var checkedItemIDs: Set<String> = []
    private var userTouchedIDs: Set<String> = []
    private var scanningCategoryTitle: String = ""
    private var filterText = ""
    private var scanControl: FileOperationCancellation?

    var isScanning: Bool { scanControl != nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setupUI()
        refreshStateVisibility()
    }

    required init?(coder: NSCoder) { nil }

    func startScan() {
        scanControl?.cancel()
        let control = FileOperationCancellation()
        scanControl = control
        userTouchedIDs.removeAll()
        checkedItemIDs.removeAll()
        scanningCategoryTitle = JunkCategory.appCaches.title
        // Immediately show the live two-pane results UI with all categories instead of blocking on a spinner card!
        let initialEmpty = JunkScanReport(
            categories: JunkCategory.allCases.map { JunkCategorySummary(category: $0, items: []) },
            skippedRunningApps: [],
            scannedAt: Date()
        )
        self.report = initialEmpty
        self.categories = initialEmpty.categories
        self.selectedCategory = .appCaches
        self.rebuildVisibleItems()
        self.categoryTable.reloadData()
        self.categoryTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        self.refreshStateVisibility()
        self.updateSummaryBar()
        self.onStateChanged?()

        JunkCleanupScanner.startScan(control: control, progress: { [weak self] cat, liveReport in
            guard let self, self.scanControl === control else { return }
            self.scanningCategoryTitle = cat.title
            self.applyLiveReport(liveReport, isFinal: false)
        }, completion: { [weak self] finalReport in
            guard let self, self.scanControl === control else { return }
            self.scanControl = nil
            self.scanningCategoryTitle = ""
            self.applyLiveReport(finalReport, isFinal: true)
            self.refreshStateVisibility()
            self.onStateChanged?()
        })
    }

    private func applyLiveReport(_ liveReport: JunkScanReport, isFinal: Bool) {
        self.report = liveReport
        self.categories = liveReport.categories
        for item in liveReport.categories.flatMap(\.items) {
            if item.defaultSelected && !userTouchedIDs.contains(item.id) {
                checkedItemIDs.insert(item.id)
            }
        }
        if !isFinal,
           (categories.first(where: { $0.category == selectedCategory })?.items.isEmpty ?? true),
           let firstNonEmpty = categories.first(where: { !$0.items.isEmpty }) {
            selectedCategory = firstNonEmpty.category
        }
        rebuildVisibleItems()
        categoryTable.reloadData()
        if let row = categories.firstIndex(where: { $0.category == selectedCategory }) {
            categoryTable.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        updateSummaryBar()
    }

    func stopScan() {
        guard let control = scanControl else { return }
        control.cancel()
        scanControl = nil
        scanningCategoryTitle = ""
        refreshStateVisibility()
        updateSummaryBar()
        onStateChanged?()
    }

    func applySearchFilter(_ text: String) {
        filterText = text
        rebuildVisibleItems()
        itemsTable.reloadData()
    }

    func syncRowHeight() {
        categoryTable.rowHeight = max(44, AppSettings.shared.listRowHeight + 16)
        itemsTable.rowHeight = max(30, AppSettings.shared.listRowHeight + 4)
    }

    // MARK: - UI Construction

    private func setupUI() {
        setupLandingCard()
        setupResultsContainer()

        for v in [landingCard, resultsContainer] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
            NSLayoutConstraint.activate([
                v.topAnchor.constraint(equalTo: topAnchor),
                v.bottomAnchor.constraint(equalTo: bottomAnchor),
                v.leadingAnchor.constraint(equalTo: leadingAnchor),
                v.trailingAnchor.constraint(equalTo: trailingAnchor)
            ])
        }
    }

    private func setupLandingCard() {
        let cfg = NSImage.SymbolConfiguration(pointSize: 34, weight: .regular)
        landingIcon.image = NSImage(systemSymbolName: "sparkles.rectangle.stack", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        landingIcon.contentTintColor = .controlAccentColor

        landingTitle.stringValue = L("主动垃圾扫描与安全清理", "On-Demand Junk Scan & Safe Cleanup")
        landingTitle.font = .systemFont(ofSize: 18, weight: .semibold)
        landingTitle.alignment = .center

        landingSubtitle.stringValue = L(
            "参考 Mole 安全边界，按已知规则定向检测应用缓存、浏览器缓存、系统日志、开发者工具与 AI 工具缓存。\n所有受保护的系统与凭证路径自动跳过，普通项目默认移入废纸篓可随时还原。",
            "Rule-based targeted scan for app caches, browser caches, logs, developer & AI tool caches.\nSystem & credential paths are protected; items move to Trash safely by default."
        )
        landingSubtitle.font = .systemFont(ofSize: 12.5)
        landingSubtitle.textColor = .secondaryLabelColor
        landingSubtitle.alignment = .center
        landingSubtitle.maximumNumberOfLines = 3

        landingPillsStack.orientation = .horizontal
        landingPillsStack.alignment = .centerY
        landingPillsStack.spacing = 8
        for cat in JunkCategory.allCases {
            let pill = makeCategoryPreviewPill(cat)
            landingPillsStack.addArrangedSubview(pill)
        }

        landingSpinner.style = .spinning
        landingSpinner.controlSize = .regular
        landingSpinner.isDisplayedWhenStopped = false

        landingProgressLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        landingProgressLabel.textColor = .secondaryLabelColor
        landingProgressLabel.alignment = .center

        startScanButton.target = self
        startScanButton.action = #selector(startScanClicked)
        cancelScanButton.target = self
        cancelScanButton.action = #selector(cancelScanClicked)

        let buttonRow = NSStackView(views: [startScanButton, cancelScanButton])
        buttonRow.orientation = .horizontal
        buttonRow.alignment = .centerY
        buttonRow.spacing = 10

        let centerStack = NSStackView(views: [
            landingIcon,
            landingTitle,
            landingSubtitle,
            landingPillsStack,
            landingSpinner,
            landingProgressLabel,
            buttonRow
        ])
        centerStack.orientation = .vertical
        centerStack.alignment = .centerX
        centerStack.spacing = 12
        centerStack.setCustomSpacing(6, after: landingTitle)
        centerStack.setCustomSpacing(16, after: landingSubtitle)
        centerStack.setCustomSpacing(16, after: landingPillsStack)
        centerStack.translatesAutoresizingMaskIntoConstraints = false

        landingCard.addSubview(centerStack)
        NSLayoutConstraint.activate([
            centerStack.centerXAnchor.constraint(equalTo: landingCard.centerXAnchor),
            centerStack.centerYAnchor.constraint(equalTo: landingCard.centerYAnchor),
            centerStack.leadingAnchor.constraint(greaterThanOrEqualTo: landingCard.leadingAnchor, constant: 32),
            centerStack.trailingAnchor.constraint(lessThanOrEqualTo: landingCard.trailingAnchor, constant: -32),
            landingSubtitle.widthAnchor.constraint(lessThanOrEqualToConstant: 560)
        ])
    }

    private func makeCategoryPreviewPill(_ cat: JunkCategory) -> NSView {
        let pill = SpaceRoundedCardView(cornerRadius: 7, showsBorder: true)
        let icon = NSImageView()
        let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
        icon.image = NSImage(systemSymbolName: cat.symbolName, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        icon.contentTintColor = .secondaryLabelColor

        let lbl = NSTextField(labelWithString: cat.title)
        lbl.font = .systemFont(ofSize: 11, weight: .medium)
        lbl.textColor = .secondaryLabelColor

        let h = NSStackView(views: [icon, lbl])
        h.orientation = .horizontal
        h.alignment = .centerY
        h.spacing = 5
        h.translatesAutoresizingMaskIntoConstraints = false
        pill.addSubview(h)
        NSLayoutConstraint.activate([
            h.topAnchor.constraint(equalTo: pill.topAnchor, constant: 5),
            h.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -5),
            h.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 8),
            h.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -8)
        ])
        return pill
    }

    private func setupResultsContainer() {
        // Action bar
        summaryLabel.font = .systemFont(ofSize: 12, weight: .medium)
        summaryLabel.textColor = .secondaryLabelColor
        summaryLabel.lineBreakMode = .byTruncatingTail
        summaryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        selectSafeBtn.target = self
        selectSafeBtn.action = #selector(selectSafeItems)
        clearChecksBtn.target = self
        clearChecksBtn.action = #selector(clearAllChecks)
        rescanBtn.target = self
        rescanBtn.action = #selector(startScanClicked)
        cleanSelectedBtn.target = self
        cleanSelectedBtn.action = #selector(cleanSelectedItems)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let barStack = NSStackView(views: [summaryLabel, spacer, selectSafeBtn, clearChecksBtn, rescanBtn, cleanSelectedBtn])
        barStack.orientation = .horizontal
        barStack.alignment = .centerY
        barStack.spacing = 6
        barStack.translatesAutoresizingMaskIntoConstraints = false
        actionBar.addSubview(barStack)
        NSLayoutConstraint.activate([
            barStack.leadingAnchor.constraint(equalTo: actionBar.leadingAnchor, constant: 10),
            barStack.trailingAnchor.constraint(equalTo: actionBar.trailingAnchor, constant: -10),
            barStack.centerYAnchor.constraint(equalTo: actionBar.centerYAnchor)
        ])

        // Left categories table
        let catCheckCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("catCheck"))
        catCheckCol.title = ""
        catCheckCol.width = 28
        catCheckCol.minWidth = 28
        catCheckCol.maxWidth = 28

        let catNameCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("catName"))
        catNameCol.title = L("清理分类", "Categories")
        catNameCol.minWidth = 150
        catNameCol.width = 210
        catNameCol.resizingMask = [.autoresizingMask, .userResizingMask]

        let catSizeCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("catSize"))
        catSizeCol.title = L("可释放", "Reclaimable")
        catSizeCol.minWidth = 80
        catSizeCol.width = 96
        catSizeCol.resizingMask = .userResizingMask

        categoryTable.addTableColumn(catCheckCol)
        categoryTable.addTableColumn(catNameCol)
        categoryTable.addTableColumn(catSizeCol)
        categoryTable.allowsColumnResizing = true
        categoryTable.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        categoryTable.style = .plain
        categoryTable.rowHeight = max(44, AppSettings.shared.listRowHeight + 16)
        categoryTable.backgroundColor = .clear
        categoryTable.cornerView = NSView()
        categoryTable.dataSource = self
        categoryTable.delegate = self

        leftScroll.documentView = categoryTable
        leftScroll.drawsBackground = false
        leftScroll.hasVerticalScroller = true
        leftScroll.autohidesScrollers = true
        leftScroll.borderType = .noBorder
        leftScroll.translatesAutoresizingMaskIntoConstraints = false
        leftCard.addSubview(leftScroll)
        NSLayoutConstraint.activate([
            leftScroll.topAnchor.constraint(equalTo: leftCard.topAnchor),
            leftScroll.bottomAnchor.constraint(equalTo: leftCard.bottomAnchor),
            leftScroll.leadingAnchor.constraint(equalTo: leftCard.leadingAnchor),
            leftScroll.trailingAnchor.constraint(equalTo: leftCard.trailingAnchor)
        ])

        // Right detail table
        rightTitleLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        rightSubtitleLabel.font = .systemFont(ofSize: 11)
        rightSubtitleLabel.textColor = .secondaryLabelColor
        rightSubtitleLabel.lineBreakMode = .byTruncatingTail

        let rightHeader = NSStackView(views: [rightTitleLabel, rightSubtitleLabel])
        rightHeader.orientation = .vertical
        rightHeader.alignment = .leading
        rightHeader.spacing = 2
        rightHeader.translatesAutoresizingMaskIntoConstraints = false

        rightSeparator.boxType = .separator
        rightSeparator.translatesAutoresizingMaskIntoConstraints = false

        let itemCheckCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("itemCheck"))
        itemCheckCol.title = ""
        itemCheckCol.width = 28
        itemCheckCol.minWidth = 28
        itemCheckCol.maxWidth = 28

        let itemNameCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("itemName"))
        itemNameCol.title = L("具体项目与路径", "Item & Path")
        itemNameCol.minWidth = 200
        itemNameCol.width = 300
        itemNameCol.resizingMask = [.autoresizingMask, .userResizingMask]

        let itemSafetyCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("itemSafety"))
        itemSafetyCol.title = L("级别", "Safety")
        itemSafetyCol.minWidth = 78
        itemSafetyCol.width = 86
        itemSafetyCol.resizingMask = .userResizingMask

        let itemSizeCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("itemSize"))
        itemSizeCol.title = L("占用大小", "Size")
        itemSizeCol.minWidth = 84
        itemSizeCol.width = 96
        itemSizeCol.resizingMask = .userResizingMask

        itemsTable.addTableColumn(itemCheckCol)
        itemsTable.addTableColumn(itemNameCol)
        itemsTable.addTableColumn(itemSafetyCol)
        itemsTable.addTableColumn(itemSizeCol)
        itemsTable.allowsColumnResizing = true
        itemsTable.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        itemsTable.style = .plain
        itemsTable.rowHeight = max(30, AppSettings.shared.listRowHeight + 4)
        itemsTable.backgroundColor = .clear
        itemsTable.cornerView = NSView()
        itemsTable.dataSource = self
        itemsTable.delegate = self
        itemsTable.target = self
        itemsTable.doubleAction = #selector(itemDoubleClicked)
        itemsTable.menuProvider = { [weak self] row in
            guard let self, self.visibleItems.indices.contains(row) else { return nil }
            return self.buildItemContextMenu(for: self.visibleItems[row])
        }

        rightScroll.documentView = itemsTable
        rightScroll.drawsBackground = false
        rightScroll.hasVerticalScroller = true
        rightScroll.autohidesScrollers = true
        rightScroll.borderType = .noBorder
        rightScroll.translatesAutoresizingMaskIntoConstraints = false

        rightEmptyLabel.font = .systemFont(ofSize: 12)
        rightEmptyLabel.textColor = .secondaryLabelColor
        rightEmptyLabel.alignment = .center
        rightEmptyLabel.translatesAutoresizingMaskIntoConstraints = false

        rightCard.addSubview(rightHeader)
        rightCard.addSubview(rightSeparator)
        rightCard.addSubview(rightScroll)
        rightCard.addSubview(rightEmptyLabel)
        NSLayoutConstraint.activate([
            rightHeader.topAnchor.constraint(equalTo: rightCard.topAnchor, constant: 10),
            rightHeader.leadingAnchor.constraint(equalTo: rightCard.leadingAnchor, constant: 12),
            rightHeader.trailingAnchor.constraint(equalTo: rightCard.trailingAnchor, constant: -12),

            rightSeparator.topAnchor.constraint(equalTo: rightHeader.bottomAnchor, constant: 8),
            rightSeparator.leadingAnchor.constraint(equalTo: rightCard.leadingAnchor),
            rightSeparator.trailingAnchor.constraint(equalTo: rightCard.trailingAnchor),
            rightSeparator.heightAnchor.constraint(equalToConstant: 1),

            rightScroll.topAnchor.constraint(equalTo: rightSeparator.bottomAnchor),
            rightScroll.leadingAnchor.constraint(equalTo: rightCard.leadingAnchor),
            rightScroll.trailingAnchor.constraint(equalTo: rightCard.trailingAnchor),
            rightScroll.bottomAnchor.constraint(equalTo: rightCard.bottomAnchor),

            rightEmptyLabel.centerXAnchor.constraint(equalTo: rightCard.centerXAnchor),
            rightEmptyLabel.centerYAnchor.constraint(equalTo: rightCard.centerYAnchor),
            rightEmptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: rightCard.leadingAnchor, constant: 24),
            rightEmptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: rightCard.trailingAnchor, constant: -24)
        ])

        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.addArrangedSubview(leftCard)
        splitView.addArrangedSubview(rightCard)
        splitView.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        splitView.setHoldingPriority(.defaultLow, forSubviewAt: 1)

        for v in [actionBar, splitView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            resultsContainer.addSubview(v)
        }
        NSLayoutConstraint.activate([
            actionBar.topAnchor.constraint(equalTo: resultsContainer.topAnchor),
            actionBar.leadingAnchor.constraint(equalTo: resultsContainer.leadingAnchor),
            actionBar.trailingAnchor.constraint(equalTo: resultsContainer.trailingAnchor),
            actionBar.heightAnchor.constraint(equalToConstant: 38),

            splitView.topAnchor.constraint(equalTo: actionBar.bottomAnchor, constant: 8),
            splitView.leadingAnchor.constraint(equalTo: resultsContainer.leadingAnchor),
            splitView.trailingAnchor.constraint(equalTo: resultsContainer.trailingAnchor),
            splitView.bottomAnchor.constraint(equalTo: resultsContainer.bottomAnchor)
        ])
    }

    override func layout() {
        super.layout()
        let w = splitView.bounds.width
        if w > 300 && (leftCard.frame.width < 200 || leftCard.frame.width > w - 260) {
            splitView.setPosition(round(w * 0.36), ofDividerAt: 0)
        }
    }

    private func refreshStateVisibility() {
        let hasReport = (report != nil)
        landingCard.isHidden = hasReport
        resultsContainer.isHidden = !hasReport

        landingSpinner.isHidden = true
        landingProgressLabel.isHidden = true
        startScanButton.isHidden = false
        cancelScanButton.isHidden = true

        if isScanning {
            rescanBtn.title = L("取消扫描", "Cancel")
            rescanBtn.setSymbol("xmark")
        } else {
            rescanBtn.title = L("重新扫描", "Rescan")
            rescanBtn.setSymbol("arrow.clockwise")
        }
    }

    private func rebuildVisibleItems() {
        let summary = categories.first(where: { $0.category == selectedCategory })
        let raw = summary?.items ?? []
        if filterText.isEmpty {
            visibleItems = raw
        } else {
            visibleItems = raw.filter {
                $0.name.localizedCaseInsensitiveContains(filterText)
                    || $0.url.path.localizedCaseInsensitiveContains(filterText)
                    || $0.detail.localizedCaseInsensitiveContains(filterText)
            }
        }
        rightTitleLabel.stringValue = "\(selectedCategory.title)  ·  \(FileItem.formattedSize(summary?.totalBytes ?? 0))"
        rightSubtitleLabel.stringValue = selectedCategory.subtitle
        if visibleItems.isEmpty {
            if isScanning {
                rightEmptyLabel.stringValue = L("正在检测此分类缓存与日志…", "Scanning items in this category…")
            } else {
                rightEmptyLabel.stringValue = raw.isEmpty
                    ? L("此分类下未发现可清理项目，非常干净", "No cleanable items found in this category")
                    : L("没有匹配筛选条件的项目", "No items match your filter")
            }
            rightEmptyLabel.isHidden = false
            rightScroll.isHidden = true
        } else {
            rightEmptyLabel.isHidden = true
            rightScroll.isHidden = false
        }
        itemsTable.reloadData()
    }

    private func updateSummaryBar() {
        let allItems = categories.flatMap(\.items)
        let checked = allItems.filter { checkedItemIDs.contains($0.id) }
        let checkedBytes = checked.reduce(Int64(0)) { $0 + $1.bytes }
        let totalBytes = allItems.reduce(Int64(0)) { $0 + $1.bytes }

        let skippedApps = report?.skippedRunningApps ?? []
        let skippedSuffix: String
        if skippedApps.isEmpty {
            skippedSuffix = ""
        } else {
            let preview = skippedApps.prefix(4).joined(separator: ", ")
            let more = skippedApps.count > 4 ? " +\(skippedApps.count - 4)" : ""
            skippedSuffix = L(" · 已保护运行中：\(preview)\(more)", " · Protected running: \(preview)\(more)")
        }

        if isScanning {
            summaryLabel.stringValue = L(
                "正在扫描：\(scanningCategoryTitle) · 已发现 \(allItems.count) 项（\(FileItem.formattedSize(totalBytes))）\(skippedSuffix)",
                "Scanning: \(scanningCategoryTitle) · Found \(allItems.count) items (\(FileItem.formattedSize(totalBytes)))\(skippedSuffix)"
            )
        } else if checked.isEmpty {
            summaryLabel.stringValue = L(
                "共发现 \(allItems.count) 项（\(FileItem.formattedSize(totalBytes))）· 请勾选要清理的项目\(skippedSuffix)",
                "Found \(allItems.count) items (\(FileItem.formattedSize(totalBytes))) · Check items to clean\(skippedSuffix)"
            )
        } else {
            summaryLabel.stringValue = L(
                "已勾选 \(checked.count) 项 · 预计释放 \(FileItem.formattedSize(checkedBytes))（总发现 \(FileItem.formattedSize(totalBytes))）\(skippedSuffix)",
                "\(checked.count) selected · ~\(FileItem.formattedSize(checkedBytes)) to free (of \(FileItem.formattedSize(totalBytes)))\(skippedSuffix)"
            )
        }
        clearChecksBtn.isHidden = checked.isEmpty || isScanning
        selectSafeBtn.isEnabled = !isScanning
        cleanSelectedBtn.isEnabled = !checked.isEmpty && !isScanning
        cleanSelectedBtn.title = checked.isEmpty
            ? L("清理所选", "Clean Selected")
            : L("清理所选 (\(checked.count) · \(FileItem.formattedSize(checkedBytes)))", "Clean (\(checked.count) · \(FileItem.formattedSize(checkedBytes)))")
    }

    // MARK: - Actions

    @objc private func startScanClicked() {
        if isScanning {
            stopScan()
        } else {
            startScan()
        }
    }

    @objc private func cancelScanClicked() {
        stopScan()
    }

    @objc private func selectSafeItems() {
        checkedItemIDs = Set(
            categories.flatMap(\.items).filter { $0.safety == .safe }.map(\.id)
        )
        categoryTable.reloadData()
        itemsTable.reloadData()
        updateSummaryBar()
    }

    @objc private func clearAllChecks() {
        checkedItemIDs.removeAll()
        categoryTable.reloadData()
        itemsTable.reloadData()
        updateSummaryBar()
    }

    @objc private func categoryCheckToggled(_ sender: NSButton) {
        let row = categoryTable.row(for: sender)
        guard categories.indices.contains(row) else { return }
        let items = categories[row].items
        if sender.state == .on {
            for item in items {
                userTouchedIDs.insert(item.id)
                checkedItemIDs.insert(item.id)
            }
        } else {
            for item in items {
                userTouchedIDs.insert(item.id)
                checkedItemIDs.remove(item.id)
            }
        }
        itemsTable.reloadData()
        updateSummaryBar()
    }

    @objc private func itemCheckToggled(_ sender: NSButton) {
        let row = itemsTable.row(for: sender)
        guard visibleItems.indices.contains(row) else { return }
        let id = visibleItems[row].id
        userTouchedIDs.insert(id)
        if sender.state == .on {
            checkedItemIDs.insert(id)
        } else {
            checkedItemIDs.remove(id)
        }
        categoryTable.reloadData()
        updateSummaryBar()
    }

    @objc private func itemDoubleClicked() {
        let row = itemsTable.clickedRow
        guard visibleItems.indices.contains(row) else { return }
        let url = visibleItems[row].url
        onOpenInNewTab?(url.deletingLastPathComponent(), [url])
    }

    private func buildItemContextMenu(for item: JunkItem) -> NSMenu {
        let menu = NSMenu()
        let reveal = NSMenuItem(title: L("在新标签页中定位", "Reveal in New Tab"), action: #selector(contextReveal(_:)), keyEquivalent: "")
        reveal.target = self
        reveal.representedObject = item
        menu.addItem(reveal)

        let copyPath = NSMenuItem(title: L("复制路径", "Copy Path"), action: #selector(contextCopyPath(_:)), keyEquivalent: "")
        copyPath.target = self
        copyPath.representedObject = item
        menu.addItem(copyPath)

        menu.addItem(.separator())
        let ignore = NSMenuItem(title: L("加入白名单（不再扫描）", "Add to Whitelist (Ignore)"), action: #selector(contextIgnore(_:)), keyEquivalent: "")
        ignore.target = self
        ignore.representedObject = item
        menu.addItem(ignore)
        return menu
    }

    @objc private func contextReveal(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? JunkItem else { return }
        onOpenInNewTab?(item.url.deletingLastPathComponent(), [item.url])
    }

    @objc private func contextCopyPath(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? JunkItem else { return }
        FileOperations.copyPathsToPasteboard([item.url], namesOnly: false)
    }

    @objc private func contextIgnore(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? JunkItem else { return }
        AppSettings.shared.addIgnoredJunkPath(item.url.path)
        checkedItemIDs.remove(item.id)
        for i in categories.indices {
            categories[i].items.removeAll { $0.id == item.id }
        }
        rebuildVisibleItems()
        categoryTable.reloadData()
        updateSummaryBar()
    }

    @objc private func cleanSelectedItems() {
        let targets = categories.flatMap(\.items).filter { checkedItemIDs.contains($0.id) }
        guard !targets.isEmpty else { return }

        let totalBytes = targets.reduce(Int64(0)) { $0 + $1.bytes }
        let hasDirectEmpty = targets.contains { $0.emptiesContentsDirectly }
        let trashTargets = targets.filter { !$0.emptiesContentsDirectly }
        let directEmptyTargets = targets.filter { $0.emptiesContentsDirectly }

        let messageText = L(
            "确定要清理所选的 \(targets.count) 项垃圾吗？",
            "Clean \(targets.count) selected junk item(s)?"
        )
        let informativeText: String
        if hasDirectEmpty && !trashTargets.isEmpty {
            informativeText = L(
                "预计释放约 \(FileItem.formattedSize(totalBytes))。普通缓存与日志将移入废纸篓（可还原），系统废纸篓将被永久清空。",
                "About \(FileItem.formattedSize(totalBytes)) will be freed. Caches & logs move to Trash; Trash contents will be permanently emptied."
            )
        } else if hasDirectEmpty {
            informativeText = L(
                "预计释放约 \(FileItem.formattedSize(totalBytes))。系统废纸篓中的文件将被永久清空，无法撤销。",
                "About \(FileItem.formattedSize(totalBytes)) will be freed. Files in Trash will be permanently deleted."
            )
        } else {
            informativeText = L(
                "预计释放约 \(FileItem.formattedSize(totalBytes))。所选项目将安全移入系统废纸篓，可随时在废纸篓中还原。",
                "About \(FileItem.formattedSize(totalBytes)) will be moved to Trash and can be restored anytime."
            )
        }

        AlertPresenter.confirmTrash(
            messageText: messageText,
            informativeText: informativeText,
            in: window,
            alwaysConfirm: hasDirectEmpty
        ) { [weak self] in
            guard let self else { return }
            var removedIDs = Set<String>()
            var freedBytes: Int64 = 0

            if !trashTargets.isEmpty {
                let batch = trashTargets.map { AlertPresenter.TrashBatchItem(id: $0.id, url: $0.url, bytes: $0.bytes) }
                let outcome = AlertPresenter.moveBatchToTrash(batch, in: self.window)
                removedIDs.formUnion(outcome.removedIDs)
                freedBytes += outcome.removedBytes
            }

            for item in directEmptyTargets {
                if Self.emptyDirectoryContents(at: item.url) {
                    removedIDs.insert(item.id)
                    freedBytes += item.bytes
                }
            }

            if !removedIDs.isEmpty {
                self.checkedItemIDs.subtract(removedIDs)
                for i in self.categories.indices {
                    self.categories[i].items.removeAll { removedIDs.contains($0.id) }
                }
                self.rebuildVisibleItems()
                self.categoryTable.reloadData()
                self.updateSummaryBar()
                let msg = L(
                    "垃圾清理完成：已处理 \(removedIDs.count) 项（约 \(FileItem.formattedSize(freedBytes))）",
                    "Cleanup complete: processed \(removedIDs.count) item(s) (~\(FileItem.formattedSize(freedBytes)))"
                )
                self.onCleanupCompleted?(msg)
            }
        }
    }

    private static func emptyDirectoryContents(at directoryURL: URL) -> Bool {
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: nil,
            options: []
        ) else {
            return false
        }
        var succeededAny = children.isEmpty
        for child in children {
            if (try? FileManager.default.removeItem(at: child)) != nil {
                succeededAny = true
            }
        }
        return succeededAny
    }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        if tableView === categoryTable { return categories.count }
        return visibleItems.count
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard let tv = notification.object as? NSTableView, tv === categoryTable else { return }
        let row = categoryTable.selectedRow
        guard categories.indices.contains(row) else { return }
        selectedCategory = categories[row].category
        rebuildVisibleItems()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier else { return nil }

        if tableView === categoryTable {
            guard categories.indices.contains(row) else { return nil }
            let summary = categories[row]
            switch id.rawValue {
            case "catCheck":
                let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                    let v = NSTableCellView()
                    v.identifier = id
                    let cb = NSButton(checkboxWithTitle: "", target: self, action: #selector(categoryCheckToggled(_:)))
                    cb.allowsMixedState = true
                    cb.translatesAutoresizingMaskIntoConstraints = false
                    v.addSubview(cb)
                    NSLayoutConstraint.activate([
                        cb.centerXAnchor.constraint(equalTo: v.centerXAnchor),
                        cb.centerYAnchor.constraint(equalTo: v.centerYAnchor)
                    ])
                    return v
                }()
                if let cb = cell.subviews.first as? NSButton {
                    let total = summary.items.count
                    let checkedCount = summary.items.filter { checkedItemIDs.contains($0.id) }.count
                    cb.isEnabled = total > 0
                    if total == 0 || checkedCount == 0 {
                        cb.state = .off
                    } else if checkedCount == total {
                        cb.state = .on
                    } else {
                        cb.state = .mixed
                    }
                }
                return cell

            case "catName":
                let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                    let v = NSTableCellView()
                    v.identifier = id
                    let iv = NSImageView()
                    iv.translatesAutoresizingMaskIntoConstraints = false
                    let titleLbl = NSTextField(labelWithString: "")
                    titleLbl.font = .systemFont(ofSize: 12.5, weight: .medium)
                    titleLbl.lineBreakMode = .byTruncatingTail
                    let subLbl = NSTextField(labelWithString: "")
                    subLbl.font = .systemFont(ofSize: 10.5)
                    subLbl.textColor = .secondaryLabelColor
                    subLbl.lineBreakMode = .byTruncatingTail
                    subLbl.tag = 202
                    let textStack = NSStackView(views: [titleLbl, subLbl])
                    textStack.orientation = .vertical
                    textStack.alignment = .leading
                    textStack.spacing = 1
                    textStack.translatesAutoresizingMaskIntoConstraints = false
                    v.addSubview(iv)
                    v.addSubview(textStack)
                    v.imageView = iv
                    v.textField = titleLbl
                    NSLayoutConstraint.activate([
                        iv.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 4),
                        iv.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                        iv.widthAnchor.constraint(equalToConstant: 18),
                        iv.heightAnchor.constraint(equalToConstant: 18),
                        textStack.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 8),
                        textStack.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -4),
                        textStack.centerYAnchor.constraint(equalTo: v.centerYAnchor)
                    ])
                    return v
                }()
                let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
                cell.imageView?.image = NSImage(systemSymbolName: summary.category.symbolName, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
                cell.imageView?.contentTintColor = summary.items.isEmpty ? .tertiaryLabelColor : .controlAccentColor
                cell.textField?.stringValue = summary.category.title
                if let subLbl = cell.viewWithTag(202) as? NSTextField {
                    subLbl.stringValue = summary.items.isEmpty
                        ? L("无残留项", "Clean")
                        : L("\(summary.items.count) 项 · \(summary.totalFiles) 个文件", "\(summary.items.count) items · \(summary.totalFiles) files")
                }
                return cell

            case "catSize":
                let tf = (tableView.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
                tf.identifier = id
                tf.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
                tf.alignment = .right
                tf.textColor = summary.totalBytes > 0 ? .labelColor : .tertiaryLabelColor
                tf.stringValue = summary.totalBytes > 0 ? FileItem.formattedSize(summary.totalBytes) : "0 B"
                return tf

            default:
                return nil
            }
        }

        // Detail items table
        guard visibleItems.indices.contains(row) else { return nil }
        let item = visibleItems[row]
        switch id.rawValue {
        case "itemCheck":
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                let v = NSTableCellView()
                v.identifier = id
                let cb = NSButton(checkboxWithTitle: "", target: self, action: #selector(itemCheckToggled(_:)))
                cb.translatesAutoresizingMaskIntoConstraints = false
                v.addSubview(cb)
                NSLayoutConstraint.activate([
                    cb.centerXAnchor.constraint(equalTo: v.centerXAnchor),
                    cb.centerYAnchor.constraint(equalTo: v.centerYAnchor)
                ])
                return v
            }()
            if let cb = cell.subviews.first as? NSButton {
                cb.state = checkedItemIDs.contains(item.id) ? .on : .off
            }
            return cell

        case "itemName":
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                let v = NSTableCellView()
                v.identifier = id
                let iv = NSImageView()
                iv.translatesAutoresizingMaskIntoConstraints = false
                let tf = NSTextField(labelWithString: "")
                tf.font = .systemFont(ofSize: 12, weight: .medium)
                tf.lineBreakMode = .byTruncatingMiddle
                tf.translatesAutoresizingMaskIntoConstraints = false
                v.addSubview(iv)
                v.addSubview(tf)
                v.imageView = iv
                v.textField = tf
                NSLayoutConstraint.activate([
                    iv.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 4),
                    iv.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                    iv.widthAnchor.constraint(equalToConstant: 16),
                    iv.heightAnchor.constraint(equalToConstant: 16),
                    tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 6),
                    tf.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -4),
                    tf.centerYAnchor.constraint(equalTo: v.centerYAnchor)
                ])
                return v
            }()
            cell.imageView?.image = NSWorkspace.shared.icon(forFile: item.url.path)
            cell.textField?.stringValue = "\(item.name)  ·  \(item.detail)"
            cell.toolTip = item.url.path
            return cell

        case "itemSafety":
            let badgeID = NSUserInterfaceItemIdentifier("itemSafetyBadge")
            let badge = (tableView.makeView(withIdentifier: badgeID, owner: self) as? SpaceStatusBadgeCell) ?? SpaceStatusBadgeCell()
            badge.identifier = badgeID
            let color: NSColor = (item.safety == .safe) ? .systemGreen : .systemOrange
            badge.configure(text: item.safety.badgeText, color: color, tooltip: item.detail)
            return badge

        case "itemSize":
            let tf = (tableView.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
            tf.identifier = id
            tf.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
            tf.alignment = .right
            tf.textColor = .labelColor
            tf.stringValue = FileItem.formattedSize(item.bytes)
            tf.toolTip = L("\(item.fileCount) 个文件", "\(item.fileCount) files")
            return tf

        default:
            return nil
        }
    }
}

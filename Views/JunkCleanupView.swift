import AppKit
import Foundation

// MARK: - Cleanup History Line/Area Chart (Native AppKit)

@MainActor
private final class JunkCleanupTrendChartView: NSView {
    var records: [JunkCleanupRecord] = [] {
        didSet {
            hoveredIndex = nil
            needsDisplay = true
        }
    }

    private var hoveredIndex: Int? {
        didSet { if oldValue != hoveredIndex { needsDisplay = true } }
    }
    private var pointCoords: [NSPoint] = []
    private var trackingRef: NSTrackingArea?

    private static let shortDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MM/dd"
        return df
    }()

    private static let detailDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        return df
    }()

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingRef { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingRef = area
    }

    override func mouseMoved(with event: NSEvent) {
        guard !pointCoords.isEmpty else {
            hoveredIndex = nil
            return
        }
        let loc = convert(event.locationInWindow, from: nil)
        var bestIdx: Int?
        var bestDist: CGFloat = 28
        for (idx, pt) in pointCoords.enumerated() {
            let d = hypot(loc.x - pt.x, loc.y - pt.y)
            if d < bestDist {
                bestDist = d
                bestIdx = idx
            }
        }
        hoveredIndex = bestIdx
    }

    override func mouseExited(with event: NSEvent) {
        hoveredIndex = nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        pointCoords = []
        let displayRecords = Array(records.suffix(20))
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        let leftInset: CGFloat = 56
        let rightInset: CGFloat = 14
        let topInset: CGFloat = 14
        let bottomInset: CGFloat = 22
        let plotRect = NSRect(
            x: bounds.minX + leftInset,
            y: bounds.minY + bottomInset,
            width: max(40, bounds.width - leftInset - rightInset),
            height: max(30, bounds.height - topInset - bottomInset)
        )

        let gridColor = NSColor.separatorColor.withAlphaComponent(isDark ? 0.34 : 0.28)
        let axisTextAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor
        ]

        // Empty state
        if displayRecords.isEmpty {
            let dashed = NSBezierPath()
            dashed.move(to: NSPoint(x: plotRect.minX, y: plotRect.midY))
            dashed.line(to: NSPoint(x: plotRect.maxX, y: plotRect.midY))
            dashed.setLineDash([4, 4], count: 2, phase: 0)
            dashed.lineWidth = 1
            gridColor.setStroke()
            dashed.stroke()

            let placeholder = L("完成首次清理后，将在这里自动绘制每次释放空间的趋势折线图", "Your cleanup trend chart will appear here after your first cleanup")
            let phAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .regular),
                .foregroundColor: NSColor.tertiaryLabelColor
            ]
            let sz = (placeholder as NSString).size(withAttributes: phAttrs)
            let pt = NSPoint(x: bounds.midX - sz.width / 2, y: bounds.midY - sz.height / 2)
            (placeholder as NSString).draw(at: pt, withAttributes: phAttrs)
            return
        }

        let maxBytes = max(displayRecords.map(\.freedBytes).max() ?? 1, 1024 * 1024)
        let ceiling = Double(maxBytes) * 1.15

        // Horizontal guide lines (0%, 50%, 100%)
        for frac in [0.0, 0.5, 1.0] {
            let y = plotRect.minY + CGFloat(frac) * plotRect.height
            let line = NSBezierPath()
            line.move(to: NSPoint(x: plotRect.minX, y: y))
            line.line(to: NSPoint(x: plotRect.maxX, y: y))
            line.lineWidth = 0.75
            gridColor.setStroke()
            line.stroke()

            let valBytes = Int64(ceiling * frac)
            let labelStr = frac == 0 ? "0" : FileItem.formattedSize(valBytes)
            let sz = (labelStr as NSString).size(withAttributes: axisTextAttrs)
            (labelStr as NSString).draw(
                at: NSPoint(x: plotRect.minX - sz.width - 8, y: y - sz.height / 2),
                withAttributes: axisTextAttrs
            )
        }

        // Compute point coordinates
        var pts: [NSPoint] = []
        if displayRecords.count == 1 {
            let norm = min(1.0, max(0.0, Double(displayRecords[0].freedBytes) / ceiling))
            pts.append(NSPoint(x: plotRect.midX, y: plotRect.minY + CGFloat(norm) * plotRect.height))
        } else {
            let stepX = plotRect.width / CGFloat(displayRecords.count - 1)
            for (idx, rec) in displayRecords.enumerated() {
                let x = plotRect.minX + CGFloat(idx) * stepX
                let norm = min(1.0, max(0.0, Double(rec.freedBytes) / ceiling))
                let y = plotRect.minY + CGFloat(norm) * plotRect.height
                pts.append(NSPoint(x: x, y: y))
            }
        }
        pointCoords = pts

        let accent = NSColor.controlAccentColor

        if pts.count >= 2 {
            let linePath = NSBezierPath()
            let fillPath = NSBezierPath()
            linePath.move(to: pts[0])
            fillPath.move(to: NSPoint(x: pts[0].x, y: plotRect.minY))
            fillPath.line(to: pts[0])

            for i in 1..<pts.count {
                let prev = pts[i - 1]
                let curr = pts[i]
                let midX = (prev.x + curr.x) / 2
                let cp1 = NSPoint(x: midX, y: prev.y)
                let cp2 = NSPoint(x: midX, y: curr.y)
                linePath.curve(to: curr, controlPoint1: cp1, controlPoint2: cp2)
                fillPath.curve(to: curr, controlPoint1: cp1, controlPoint2: cp2)
            }
            fillPath.line(to: NSPoint(x: pts.last!.x, y: plotRect.minY))
            fillPath.close()

            let grad = NSGradient(
                starting: accent.withAlphaComponent(isDark ? 0.34 : 0.24),
                ending: accent.withAlphaComponent(0.02)
            )
            grad?.draw(in: fillPath, angle: 270)

            accent.withAlphaComponent(0.95).setStroke()
            linePath.lineWidth = 2.0
            linePath.lineCapStyle = .round
            linePath.lineJoinStyle = .round
            linePath.stroke()
        } else if let single = pts.first {
            // Single record subtle vertical stem
            let stem = NSBezierPath()
            stem.move(to: NSPoint(x: single.x, y: plotRect.minY))
            stem.line(to: single)
            stem.lineWidth = 2.0
            accent.withAlphaComponent(0.45).setStroke()
            stem.stroke()
        }

        // Data point dots
        for (idx, pt) in pts.enumerated() {
            let isHovered = (hoveredIndex == idx)
            let radius: CGFloat = isHovered ? 5.0 : 3.2
            if isHovered {
                accent.withAlphaComponent(0.22).setFill()
                NSBezierPath(ovalIn: NSRect(x: pt.x - 9, y: pt.y - 9, width: 18, height: 18)).fill()
            }
            let dotRect = NSRect(x: pt.x - radius, y: pt.y - radius, width: radius * 2, height: radius * 2)
            accent.setFill()
            NSBezierPath(ovalIn: dotRect).fill()

            (isDark ? NSColor.windowBackgroundColor : NSColor.white).setStroke()
            let ring = NSBezierPath(ovalIn: dotRect)
            ring.lineWidth = 1.2
            ring.stroke()
        }

        // X-axis date labels (first, middle, last)
        let labelIndices: [Int]
        if displayRecords.count <= 3 {
            labelIndices = Array(displayRecords.indices)
        } else {
            labelIndices = [0, displayRecords.count / 2, displayRecords.count - 1]
        }
        for idx in labelIndices {
            let dateStr = Self.shortDateFormatter.string(from: displayRecords[idx].timestamp)
            let sz = (dateStr as NSString).size(withAttributes: axisTextAttrs)
            let x = min(max(plotRect.minX, pts[idx].x - sz.width / 2), plotRect.maxX - sz.width)
            (dateStr as NSString).draw(at: NSPoint(x: x, y: bounds.minY + 4), withAttributes: axisTextAttrs)
        }

        // Hover tooltip pill
        if let hIdx = hoveredIndex, displayRecords.indices.contains(hIdx) {
            let rec = displayRecords[hIdx]
            let pt = pts[hIdx]
            let tipText = "\(Self.detailDateFormatter.string(from: rec.timestamp)) · \(FileItem.formattedSize(rec.freedBytes)) (\(rec.itemCount)\(L("项", " items")))"
            let tipAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium),
                .foregroundColor: NSColor.labelColor
            ]
            let textSize = (tipText as NSString).size(withAttributes: tipAttrs)
            let padX: CGFloat = 8
            let padY: CGFloat = 4
            let boxW = textSize.width + padX * 2
            let boxH = textSize.height + padY * 2
            var boxX = pt.x - boxW / 2
            boxX = min(max(bounds.minX + 6, boxX), bounds.maxX - boxW - 6)
            var boxY = pt.y + 10
            if boxY + boxH > bounds.maxY - 2 {
                boxY = max(plotRect.minY + 4, pt.y - boxH - 10)
            }
            let tipRect = NSRect(x: boxX, y: boxY, width: boxW, height: boxH)
            let bg = (isDark ? NSColor.controlBackgroundColor : NSColor.windowBackgroundColor).withAlphaComponent(0.95)
            bg.setFill()
            NSBezierPath(roundedRect: tipRect, xRadius: 6, yRadius: 6).fill()
            NSColor.separatorColor.withAlphaComponent(0.75).setStroke()
            let border = NSBezierPath(roundedRect: tipRect, xRadius: 6, yRadius: 6)
            border.lineWidth = 0.8
            border.stroke()
            (tipText as NSString).draw(at: NSPoint(x: tipRect.minX + padX, y: tipRect.minY + padY), withAttributes: tipAttrs)
        }
    }
}

// MARK: - Junk Cleanup View (Active Scan Trigger + History Chart + Category/Detail Split)

@MainActor
final class JunkCleanupView: NSView, NSTableViewDataSource, NSTableViewDelegate, NSSplitViewDelegate {
    var onOpenInNewTab: ((URL, [URL]) -> Void)?
    var onCleanupCompleted: ((String) -> Void)?
    var onStateChanged: (() -> Void)?

    // Idle / Overview landing card
    private let landingCard = SpaceRoundedCardView(cornerRadius: 12, showsBorder: true)
    private let landingIcon = NSImageView()
    private let landingTitle = NSTextField(labelWithString: "")
    private let landingSubtitle = NSTextField(wrappingLabelWithString: "")
    private let landingPillsGrid = NSStackView()
    private let startScanButton = SpacePillButton(title: L("开始扫描垃圾", "Start Junk Scan"), symbol: "sparkles", tone: .accent)

    // History & Trend Stats Card inside Landing View
    private let historyCard = SpaceRoundedCardView(cornerRadius: 10, showsBorder: true)
    private let totalFreedValueLabel = NSTextField(labelWithString: "0 B")
    private let totalCleanupsValueLabel = NSTextField(labelWithString: "0")
    private let lastCleanupValueLabel = NSTextField(labelWithString: "—")
    private let insightBadge = SpaceStatusBadgeCell()
    private let insightMessageLabel = NSTextField(wrappingLabelWithString: "")
    private let trendChartView = JunkCleanupTrendChartView()

    // Results layout
    private let resultsContainer = NSView()
    private let actionBar = SpaceRoundedCardView(cornerRadius: 10, showsBorder: true)
    private let summaryLabel = NSTextField(labelWithString: "")
    private let backToOverviewBtn = SpacePillButton(title: L("清理趋势", "Overview"), symbol: "chart.xyaxis.line", tone: .subtle)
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
    private let itemsTable = ContextMenuTableView()
    private let rightEmptyLabel = NSTextField(wrappingLabelWithString: "")
    private let pathFooterBar = SpacePathFooterBar()

    private(set) var report: JunkScanReport?
    private var categories: [JunkCategorySummary] = []
    private var selectedCategory: JunkCategory = .appCaches
    private var visibleItems: [JunkItem] = []
    private var checkedItemIDs: Set<String> = []
    private var userTouchedIDs: Set<String> = []
    private var scanningCategoryTitle: String = ""
    private var filterText = ""
    private var scanControl: FileOperationCancellation?
    private var cleanControl: FileOperationCancellation?
    private var showingOverviewOverride = false

    // Live cleaning progress overlay
    private let cleaningBackdrop = NSView()
    private let cleaningCard = SpaceRoundedCardView(cornerRadius: 14, showsBorder: true)
    private let cleaningSpinner = NSProgressIndicator()
    private let cleaningDoneIcon = NSImageView()
    private let cleaningTitleLabel = NSTextField(labelWithString: "")
    private let cleaningProgressBar = NSProgressIndicator()
    private let cleaningStatsLabel = NSTextField(labelWithString: "")
    private let cleaningCurrentLabel = NSTextField(labelWithString: "")
    private let cleaningCancelBtn = SpacePillButton(title: L("取消清理", "Cancel"), symbol: "xmark", tone: .subtle)

    var isScanning: Bool { scanControl != nil }
    var isCleaning: Bool { cleanControl != nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setupUI()
        refreshHistoryDashboard()
        refreshStateVisibility()
    }

    required init?(coder: NSCoder) { nil }

    func startScan() {
        scanControl?.cancel()
        let control = FileOperationCancellation()
        scanControl = control
        showingOverviewOverride = false
        userTouchedIDs.removeAll()
        checkedItemIDs.removeAll()
        scanningCategoryTitle = JunkCategory.appCaches.title
        // Immediately show the live two-pane results UI with all categories instead of blocking on a spinner card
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
        NotificationCenter.default.post(name: .finderXPetSkillScanningStarted, object: nil)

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
            let foundBytes = finalReport.categories.reduce(Int64(0)) { $0 + $1.totalBytes }
            NotificationCenter.default.post(name: .finderXPetSkillScanningFinished, object: nil, userInfo: ["foundBytes": foundBytes])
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
        NotificationCenter.default.post(name: .finderXPetSkillScanningFinished, object: nil)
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
        let cfg = NSImage.SymbolConfiguration(pointSize: 28, weight: .regular)
        landingIcon.image = NSImage(systemSymbolName: "sparkles.rectangle.stack", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        landingIcon.contentTintColor = .controlAccentColor

        landingTitle.stringValue = L("主动垃圾扫描与安全清理", "On-Demand Junk Scan & Safe Cleanup")
        landingTitle.font = .systemFont(ofSize: 17, weight: .semibold)
        landingTitle.alignment = .center

        landingSubtitle.stringValue = L(
            "融合安全缓存清理与项目构建产物扫描，默认仅勾选安全可重建缓存；构建产物、大模型与废纸篓由你自主核对勾选。",
            "Combines safe cache cleanup and project build artifact scanning. Only rebuildable safe caches are checked by default."
        )
        landingSubtitle.font = .systemFont(ofSize: 12)
        landingSubtitle.textColor = .secondaryLabelColor
        landingSubtitle.alignment = .center
        landingSubtitle.maximumNumberOfLines = 2

        // 2 balanced rows of 4 pills so all 8 categories stay neatly centered without horizontal overflow
        landingPillsGrid.orientation = .vertical
        landingPillsGrid.alignment = .centerX
        landingPillsGrid.spacing = 6
        let allCats = JunkCategory.allCases
        let splitIdx = (allCats.count + 1) / 2
        let row1 = NSStackView(views: allCats.prefix(splitIdx).map { makeCategoryPreviewPill($0) })
        row1.orientation = .horizontal
        row1.alignment = .centerY
        row1.spacing = 7
        let row2 = NSStackView(views: allCats.dropFirst(splitIdx).map { makeCategoryPreviewPill($0) })
        row2.orientation = .horizontal
        row2.alignment = .centerY
        row2.spacing = 7
        landingPillsGrid.addArrangedSubview(row1)
        landingPillsGrid.addArrangedSubview(row2)

        startScanButton.target = self
        startScanButton.action = #selector(startScanClicked)

        setupHistoryCard()

        let mainStack = NSStackView(views: [
            landingIcon,
            landingTitle,
            landingSubtitle,
            landingPillsGrid,
            startScanButton,
            historyCard
        ])
        mainStack.orientation = .vertical
        mainStack.alignment = .centerX
        mainStack.spacing = 10
        mainStack.setCustomSpacing(4, after: landingTitle)
        mainStack.setCustomSpacing(12, after: landingSubtitle)
        mainStack.setCustomSpacing(12, after: landingPillsGrid)
        mainStack.setCustomSpacing(16, after: startScanButton)
        mainStack.translatesAutoresizingMaskIntoConstraints = false

        let preferredHistoryWidth = historyCard.widthAnchor.constraint(equalTo: landingCard.widthAnchor, multiplier: 0.86)
        preferredHistoryWidth.priority = NSLayoutConstraint.Priority(450)
        let minHistoryWidth = historyCard.widthAnchor.constraint(greaterThanOrEqualToConstant: 440)
        minHistoryWidth.priority = NSLayoutConstraint.Priority(460)

        landingCard.addSubview(mainStack)
        NSLayoutConstraint.activate([
            mainStack.centerXAnchor.constraint(equalTo: landingCard.centerXAnchor),
            mainStack.centerYAnchor.constraint(equalTo: landingCard.centerYAnchor),
            mainStack.leadingAnchor.constraint(greaterThanOrEqualTo: landingCard.leadingAnchor, constant: 24),
            mainStack.trailingAnchor.constraint(lessThanOrEqualTo: landingCard.trailingAnchor, constant: -24),
            landingSubtitle.widthAnchor.constraint(lessThanOrEqualToConstant: 580),
            preferredHistoryWidth,
            historyCard.widthAnchor.constraint(lessThanOrEqualToConstant: 760),
            minHistoryWidth
        ])
    }

    private func setupHistoryCard() {
        historyCard.translatesAutoresizingMaskIntoConstraints = false

        let headerTitle = NSTextField(labelWithString: L("清理战绩与趋势", "Cleanup Stats & Trend"))
        headerTitle.font = .systemFont(ofSize: 12.5, weight: .semibold)
        headerTitle.textColor = .labelColor

        let kpi1 = makeKPIColumn(title: L("累计释放空间", "Total Reclaimed"), valueLabel: totalFreedValueLabel)
        let kpi2 = makeKPIColumn(title: L("累计清理", "Cleanups"), valueLabel: totalCleanupsValueLabel)
        let kpi3 = makeKPIColumn(title: L("最近一次", "Last Cleanup"), valueLabel: lastCleanupValueLabel)

        let kpiRow = NSStackView(views: [kpi1, kpi2, kpi3])
        kpiRow.orientation = .horizontal
        kpiRow.distribution = .fillEqually
        kpiRow.alignment = .centerY
        kpiRow.spacing = 12

        insightMessageLabel.font = .systemFont(ofSize: 11.5)
        insightMessageLabel.textColor = .secondaryLabelColor
        insightMessageLabel.maximumNumberOfLines = 2
        insightMessageLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let insightRow = NSStackView(views: [insightBadge, insightMessageLabel])
        insightRow.orientation = .horizontal
        insightRow.alignment = .centerY
        insightRow.spacing = 8

        trendChartView.translatesAutoresizingMaskIntoConstraints = false

        let sep = NSBox()
        sep.boxType = .separator

        let vStack = NSStackView(views: [headerTitle, kpiRow, insightRow, sep, trendChartView])
        vStack.orientation = .vertical
        vStack.alignment = .leading
        vStack.spacing = 8
        vStack.translatesAutoresizingMaskIntoConstraints = false

        historyCard.addSubview(vStack)
        NSLayoutConstraint.activate([
            vStack.topAnchor.constraint(equalTo: historyCard.topAnchor, constant: 12),
            vStack.bottomAnchor.constraint(equalTo: historyCard.bottomAnchor, constant: -12),
            vStack.leadingAnchor.constraint(equalTo: historyCard.leadingAnchor, constant: 14),
            vStack.trailingAnchor.constraint(equalTo: historyCard.trailingAnchor, constant: -14),

            kpiRow.widthAnchor.constraint(equalTo: vStack.widthAnchor),
            insightRow.widthAnchor.constraint(equalTo: vStack.widthAnchor),
            sep.widthAnchor.constraint(equalTo: vStack.widthAnchor),
            trendChartView.widthAnchor.constraint(equalTo: vStack.widthAnchor),
            trendChartView.heightAnchor.constraint(equalToConstant: 112)
        ])
    }

    private func makeKPIColumn(title: String, valueLabel: NSTextField) -> NSView {
        let titleLbl = NSTextField(labelWithString: title)
        titleLbl.font = .systemFont(ofSize: 10.5, weight: .medium)
        titleLbl.textColor = .secondaryLabelColor

        valueLabel.font = .monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
        valueLabel.textColor = .labelColor
        valueLabel.lineBreakMode = .byTruncatingTail

        let s = NSStackView(views: [titleLbl, valueLabel])
        s.orientation = .vertical
        s.alignment = .leading
        s.spacing = 2
        return s
    }

    func refreshHistoryDashboard() {
        let records = JunkCleanupHistoryStore.shared.loadRecords()
        let totalBytes = records.reduce(Int64(0)) { $0 + $1.freedBytes }
        let totalItems = records.reduce(0) { $0 + $1.itemCount }

        totalFreedValueLabel.stringValue = totalBytes > 0 ? FileItem.formattedSize(totalBytes) : "0 B"
        totalCleanupsValueLabel.stringValue = records.isEmpty
            ? L("0 次", "0")
            : L("\(records.count) 次 · \(totalItems) 项", "\(records.count) runs · \(totalItems) items")

        if let last = records.last {
            let rel = RelativeDateTimeFormatter()
            rel.unitsStyle = .short
            let whenText = rel.localizedString(for: last.timestamp, relativeTo: Date())
            lastCleanupValueLabel.stringValue = "\(FileItem.formattedSize(last.freedBytes)) · \(whenText)"
        } else {
            lastCleanupValueLabel.stringValue = "—"
        }

        let insight = JunkCleanupHistoryStore.insight(for: records)
        insightBadge.configure(text: insight.badgeTitle, color: insight.accentColor, tooltip: nil)
        insightMessageLabel.stringValue = insight.message
        trendChartView.records = records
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
            h.topAnchor.constraint(equalTo: pill.topAnchor, constant: 4),
            h.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -4),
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

        backToOverviewBtn.target = self
        backToOverviewBtn.action = #selector(backToOverviewClicked)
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
        let barStack = NSStackView(views: [summaryLabel, spacer, backToOverviewBtn, selectSafeBtn, clearChecksBtn, rescanBtn, cleanSelectedBtn])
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
        catSizeCol.title = L("扫描大小", "Scanned")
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
        rightCard.addSubview(pathFooterBar)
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
            rightScroll.bottomAnchor.constraint(equalTo: pathFooterBar.topAnchor),

            pathFooterBar.leadingAnchor.constraint(equalTo: rightCard.leadingAnchor),
            pathFooterBar.trailingAnchor.constraint(equalTo: rightCard.trailingAnchor),
            pathFooterBar.bottomAnchor.constraint(equalTo: rightCard.bottomAnchor),

            rightEmptyLabel.centerXAnchor.constraint(equalTo: rightCard.centerXAnchor),
            rightEmptyLabel.centerYAnchor.constraint(equalTo: rightCard.centerYAnchor),
            rightEmptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: rightCard.leadingAnchor, constant: 24),
            rightEmptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: rightCard.trailingAnchor, constant: -24)
        ])

        leftCard.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        rightCard.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.delegate = self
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

        setupCleaningOverlay()
    }

    private func setupCleaningOverlay() {
        cleaningBackdrop.wantsLayer = true
        cleaningBackdrop.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.52).cgColor
        cleaningBackdrop.isHidden = true
        cleaningBackdrop.alphaValue = 0
        cleaningBackdrop.translatesAutoresizingMaskIntoConstraints = false

        cleaningCard.translatesAutoresizingMaskIntoConstraints = false
        cleaningCard.wantsLayer = true
        cleaningCard.shadow = {
            let s = NSShadow()
            s.shadowBlurRadius = 20
            s.shadowOffset = NSSize(width: 0, height: -4)
            s.shadowColor = NSColor.black.withAlphaComponent(0.2)
            return s
        }()

        cleaningSpinner.style = .spinning
        cleaningSpinner.controlSize = .regular
        cleaningSpinner.isDisplayedWhenStopped = false
        cleaningSpinner.translatesAutoresizingMaskIntoConstraints = false

        let doneCfg = NSImage.SymbolConfiguration(pointSize: 22, weight: .semibold)
        cleaningDoneIcon.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)?.withSymbolConfiguration(doneCfg)
        cleaningDoneIcon.contentTintColor = .systemGreen
        cleaningDoneIcon.isHidden = true
        cleaningDoneIcon.translatesAutoresizingMaskIntoConstraints = false

        cleaningTitleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        cleaningTitleLabel.textColor = .labelColor
        cleaningTitleLabel.alignment = .center

        cleaningProgressBar.style = .bar
        cleaningProgressBar.isIndeterminate = false
        cleaningProgressBar.minValue = 0
        cleaningProgressBar.maxValue = 100
        cleaningProgressBar.doubleValue = 0
        cleaningProgressBar.translatesAutoresizingMaskIntoConstraints = false

        cleaningStatsLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        cleaningStatsLabel.textColor = .secondaryLabelColor
        cleaningStatsLabel.alignment = .center

        cleaningCurrentLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        cleaningCurrentLabel.textColor = .tertiaryLabelColor
        cleaningCurrentLabel.alignment = .center
        cleaningCurrentLabel.lineBreakMode = .byTruncatingMiddle
        cleaningCurrentLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        cleaningCancelBtn.target = self
        cleaningCancelBtn.action = #selector(cancelCleaningClicked)

        let iconBox = NSView()
        iconBox.translatesAutoresizingMaskIntoConstraints = false
        iconBox.addSubview(cleaningSpinner)
        iconBox.addSubview(cleaningDoneIcon)
        NSLayoutConstraint.activate([
            iconBox.widthAnchor.constraint(equalToConstant: 32),
            iconBox.heightAnchor.constraint(equalToConstant: 32),
            cleaningSpinner.centerXAnchor.constraint(equalTo: iconBox.centerXAnchor),
            cleaningSpinner.centerYAnchor.constraint(equalTo: iconBox.centerYAnchor),
            cleaningDoneIcon.centerXAnchor.constraint(equalTo: iconBox.centerXAnchor),
            cleaningDoneIcon.centerYAnchor.constraint(equalTo: iconBox.centerYAnchor)
        ])

        let stack = NSStackView(views: [
            iconBox,
            cleaningTitleLabel,
            cleaningProgressBar,
            cleaningStatsLabel,
            cleaningCurrentLabel,
            cleaningCancelBtn
        ])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.setCustomSpacing(12, after: cleaningTitleLabel)
        stack.setCustomSpacing(12, after: cleaningCurrentLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false

        cleaningCard.addSubview(stack)
        cleaningBackdrop.addSubview(cleaningCard)
        resultsContainer.addSubview(cleaningBackdrop)

        NSLayoutConstraint.activate([
            cleaningBackdrop.topAnchor.constraint(equalTo: resultsContainer.topAnchor),
            cleaningBackdrop.bottomAnchor.constraint(equalTo: resultsContainer.bottomAnchor),
            cleaningBackdrop.leadingAnchor.constraint(equalTo: resultsContainer.leadingAnchor),
            cleaningBackdrop.trailingAnchor.constraint(equalTo: resultsContainer.trailingAnchor),

            cleaningCard.centerXAnchor.constraint(equalTo: cleaningBackdrop.centerXAnchor),
            cleaningCard.centerYAnchor.constraint(equalTo: cleaningBackdrop.centerYAnchor),
            cleaningCard.widthAnchor.constraint(equalToConstant: 420),

            stack.topAnchor.constraint(equalTo: cleaningCard.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: cleaningCard.bottomAnchor, constant: -18),
            stack.leadingAnchor.constraint(equalTo: cleaningCard.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: cleaningCard.trailingAnchor, constant: -22),

            cleaningProgressBar.widthAnchor.constraint(equalTo: stack.widthAnchor),
            cleaningCurrentLabel.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
    }

    override func layout() {
        super.layout()
        let w = splitView.bounds.width
        if w > 300 && (leftCard.isHidden || splitView.isSubviewCollapsed(leftCard) || leftCard.frame.width < 200 || leftCard.frame.width > w - 260) {
            leftCard.isHidden = false
            splitView.setPosition(round(w * 0.36), ofDividerAt: 0)
        }
    }

    func splitView(_ splitView: NSSplitView, canCollapseSubview subview: NSView) -> Bool {
        false
    }

    nonisolated func splitView(_ splitView: NSSplitView, shouldCollapseSubview subview: NSView, forDoubleClickOnDividerAt dividerIndex: Int) -> Bool {
        false
    }

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        200
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        max(220, splitView.bounds.width - 300)
    }

    private func refreshStateVisibility() {
        let showResults = (report != nil) && !showingOverviewOverride
        landingCard.isHidden = showResults
        resultsContainer.isHidden = !showResults

        if !showResults {
            refreshHistoryDashboard()
        }

        if isScanning {
            rescanBtn.title = L("取消扫描", "Cancel")
            rescanBtn.setSymbol("xmark")
            backToOverviewBtn.isEnabled = false
        } else {
            rescanBtn.title = L("重新扫描", "Rescan")
            rescanBtn.setSymbol("arrow.clockwise")
            backToOverviewBtn.isEnabled = true
        }
    }

    private func updateRightHeader() {
        let summary = categories.first(where: { $0.category == selectedCategory })
        let checkedInCat = (summary?.items ?? []).filter { checkedItemIDs.contains($0.id) }
        let checkedBytes = checkedInCat.reduce(Int64(0)) { $0 + $1.bytes }
        if checkedInCat.isEmpty {
            rightTitleLabel.stringValue = "\(selectedCategory.title)  ·  \(L("未勾选", "None Selected"))"
        } else {
            rightTitleLabel.stringValue = "\(selectedCategory.title)  ·  \(L("已选", "Selected")) \(FileItem.formattedSize(checkedBytes))"
        }
        rightSubtitleLabel.stringValue = selectedCategory.subtitle
    }

    private func updatePathFooter() {
        let row = itemsTable.selectedRow
        if visibleItems.indices.contains(row) {
            pathFooterBar.setURL(visibleItems[row].url)
        } else {
            pathFooterBar.setPath(nil)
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
        updateRightHeader()
        if visibleItems.isEmpty {
            if isScanning {
                rightEmptyLabel.stringValue = L("正在检测此分类缓存与产物…", "Scanning items in this category…")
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
        updatePathFooter()
    }

    private func updateSummaryBar() {
        let allItems = categories.flatMap(\.items)
        let checked = allItems.filter { checkedItemIDs.contains($0.id) }
        let checkedBytes = checked.reduce(Int64(0)) { $0 + $1.bytes }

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
                "正在扫描：\(scanningCategoryTitle) · 已发现 \(allItems.count) 项 · 已勾选 \(checked.count) 项（\(FileItem.formattedSize(checkedBytes))）\(skippedSuffix)",
                "Scanning: \(scanningCategoryTitle) · Found \(allItems.count) · \(checked.count) selected (\(FileItem.formattedSize(checkedBytes)))\(skippedSuffix)"
            )
        } else if checked.isEmpty {
            summaryLabel.stringValue = L(
                "未勾选（共发现 \(allItems.count) 项）· 请勾选要清理的项目\(skippedSuffix)",
                "0 selected (\(allItems.count) found) · Check items to clean\(skippedSuffix)"
            )
        } else {
            summaryLabel.stringValue = L(
                "已勾选 \(checked.count) 项 · 预计释放 \(FileItem.formattedSize(checkedBytes))\(skippedSuffix)",
                "\(checked.count) selected · ~\(FileItem.formattedSize(checkedBytes)) to free\(skippedSuffix)"
            )
        }
        let busy = isScanning || isCleaning
        clearChecksBtn.isHidden = checked.isEmpty || busy
        selectSafeBtn.isEnabled = !busy
        rescanBtn.isEnabled = !isCleaning
        backToOverviewBtn.isEnabled = !busy
        cleanSelectedBtn.isEnabled = !checked.isEmpty && !busy
        cleanSelectedBtn.title = isCleaning
            ? L("清理中…", "Cleaning…")
            : (checked.isEmpty
                ? L("清理所选", "Clean Selected")
                : L("清理所选 (\(checked.count) · \(FileItem.formattedSize(checkedBytes)))", "Clean (\(checked.count) · \(FileItem.formattedSize(checkedBytes)))"))
    }

    // MARK: - Actions

    @objc private func startScanClicked() {
        if isScanning {
            stopScan()
        } else {
            startScan()
        }
    }

    @objc private func backToOverviewClicked() {
        guard !isScanning else { return }
        showingOverviewOverride = true
        refreshStateVisibility()
    }

    @objc private func selectSafeItems() {
        checkedItemIDs = Set(
            categories.flatMap(\.items).filter { $0.safety == .safe }.map(\.id)
        )
        categoryTable.reloadData()
        itemsTable.reloadData()
        updateRightHeader()
        updateSummaryBar()
    }

    @objc private func clearAllChecks() {
        checkedItemIDs.removeAll()
        categoryTable.reloadData()
        itemsTable.reloadData()
        updateRightHeader()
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
        categoryTable.reloadData()
        itemsTable.reloadData()
        updateRightHeader()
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
        updateRightHeader()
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

    @objc private func cancelCleaningClicked() {
        cleanControl?.cancel()
        cleaningCancelBtn.isEnabled = false
        cleaningTitleLabel.stringValue = L("正在停止清理…", "Stopping Cleanup…")
    }

    private func showCleaningOverlay(totalCount: Int, totalBytes: Int64) {
        cleaningDoneIcon.isHidden = true
        cleaningSpinner.isHidden = false
        cleaningSpinner.startAnimation(nil)
        cleaningTitleLabel.stringValue = L("正在清理垃圾…", "Cleaning Selected Junk…")
        cleaningProgressBar.isIndeterminate = false
        cleaningProgressBar.doubleValue = 0
        cleaningStatsLabel.stringValue = L(
            "0 / \(totalCount) 项 · 已释放 0 B / \(FileItem.formattedSize(totalBytes))",
            "0 / \(totalCount) items · 0 B / \(FileItem.formattedSize(totalBytes)) freed"
        )
        cleaningCurrentLabel.stringValue = L("正在准备清理任务…", "Preparing cleanup…")
        cleaningCancelBtn.isHidden = false
        cleaningCancelBtn.isEnabled = true

        cleaningBackdrop.isHidden = false
        cleaningBackdrop.alphaValue = 0
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            cleaningBackdrop.animator().alphaValue = 1
        }
    }

    private func updateCleaningOverlay(doneCount: Int, totalCount: Int, freedBytes: Int64, totalBytes: Int64, currentName: String) {
        let pct = totalCount > 0 ? (Double(doneCount) / Double(totalCount)) * 100.0 : 0
        cleaningProgressBar.doubleValue = min(100, max(0, pct))
        cleaningStatsLabel.stringValue = L(
            "\(doneCount) / \(totalCount) 项 · 已释放 \(FileItem.formattedSize(freedBytes)) / \(FileItem.formattedSize(totalBytes))",
            "\(doneCount) / \(totalCount) items · \(FileItem.formattedSize(freedBytes)) / \(FileItem.formattedSize(totalBytes)) freed"
        )
        cleaningCurrentLabel.stringValue = L("正在处理：\(currentName)", "Cleaning: \(currentName)")
        summaryLabel.stringValue = L(
            "正在清理 (\(doneCount)/\(totalCount)) · 已释放 \(FileItem.formattedSize(freedBytes))…",
            "Cleaning (\(doneCount)/\(totalCount)) · \(FileItem.formattedSize(freedBytes)) freed…"
        )
    }

    private func finishCleaningOverlay(freedBytes: Int64, removedCount: Int, cancelled: Bool, completion: @escaping () -> Void) {
        cleaningSpinner.stopAnimation(nil)
        cleaningSpinner.isHidden = true
        cleaningDoneIcon.isHidden = false
        cleaningCancelBtn.isHidden = true
        cleaningProgressBar.doubleValue = 100
        cleaningTitleLabel.stringValue = cancelled
            ? L("已取消清理", "Cleanup Cancelled")
            : L("清理完成", "Cleanup Complete")
        cleaningStatsLabel.stringValue = L(
            "已处理 \(removedCount) 项 · 释放 \(FileItem.formattedSize(freedBytes))",
            "Processed \(removedCount) item(s) · Freed \(FileItem.formattedSize(freedBytes))"
        )
        cleaningCurrentLabel.stringValue = ""

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { [weak self] in
            guard let self else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                self.cleaningBackdrop.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.cleaningBackdrop.isHidden = true
                    completion()
                }
            })
        }
    }

    @objc private func cleanSelectedItems() {
        guard !isCleaning && !isScanning else { return }
        let targets = categories.flatMap(\.items).filter { checkedItemIDs.contains($0.id) }
        guard !targets.isEmpty else { return }

        let totalBytes = targets.reduce(Int64(0)) { $0 + $1.bytes }
        let hasDirectEmpty = targets.contains { $0.emptiesContentsDirectly }
        let hasTrashTargets = targets.contains { !$0.emptiesContentsDirectly }

        let messageText = L(
            "确定要清理所选的 \(targets.count) 项垃圾吗？",
            "Clean \(targets.count) selected junk item(s)?"
        )
        let informativeText: String
        if hasDirectEmpty && hasTrashTargets {
            informativeText = L(
                "预计释放约 \(FileItem.formattedSize(totalBytes))。普通缓存与构建产物将移入废纸篓（可还原），系统废纸篓将被永久清空。",
                "About \(FileItem.formattedSize(totalBytes)) will be freed. Caches & artifacts move to Trash; Trash contents will be permanently emptied."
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
            self.runAsyncCleanup(targets: targets, totalBytes: totalBytes)
        }
    }

    private func runAsyncCleanup(targets: [JunkItem], totalBytes: Int64) {
        let control = FileOperationCancellation()
        cleanControl = control
        updateSummaryBar()
        showCleaningOverlay(totalCount: targets.count, totalBytes: totalBytes)
        let startedAt = Date()
        let startMemMB = DebugLog.isEnabled ? DebugLog.currentFootprintMB() : 0
        DebugLog.info("JunkClean", "Starting async cleanup: items=\(targets.count), totalBytes=\(totalBytes)")

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let fm = FileManager()
            var removedIDs = Set<String>()
            var partialUpdates: [String: (remainingBytes: Int64, remainingFiles: Int)] = [:]
            var categoryFreed: [JunkCategory: Int64] = [:]
            var freedBytes: Int64 = 0
            var errors: [String] = []
            var affectedDirs = Set<URL>()
            let totalCount = targets.count

            for (idx, item) in targets.enumerated() {
                if control.isCancelled { break }
                let currentName = item.name
                let doneBefore = idx
                let freedBefore = freedBytes
                DispatchQueue.main.async { [weak self] in
                    self?.updateCleaningOverlay(
                        doneCount: doneBefore,
                        totalCount: totalCount,
                        freedBytes: freedBefore,
                        totalBytes: totalBytes,
                        currentName: currentName
                    )
                }

                if item.emptiesContentsDirectly {
                    let res = Self.emptyDirectoryContents(at: item.url, fm: fm, control: control)
                    if res.failedCount == 0 && !control.isCancelled && (res.deletedCount > 0 || res.wasEmpty) {
                        removedIDs.insert(item.id)
                        let freed = max(0, item.bytes)
                        freedBytes += freed
                        categoryFreed[item.category, default: 0] += freed
                        affectedDirs.insert(item.url)
                    } else if res.deletedCount > 0 {
                        let actualFreed = min(max(0, item.bytes), res.freedBytes)
                        freedBytes += actualFreed
                        categoryFreed[item.category, default: 0] += actualFreed
                        partialUpdates[item.id] = (
                            remainingBytes: max(0, item.bytes - actualFreed),
                            remainingFiles: max(1, res.failedCount)
                        )
                        affectedDirs.insert(item.url)
                        if res.failedCount > 0 && !control.isCancelled {
                            errors.append("\(item.name): \(L("已删除 \(res.deletedCount) 项，仍有 \(res.failedCount) 项无法删除", "Deleted \(res.deletedCount), \(res.failedCount) item(s) couldn’t be removed"))")
                        }
                    } else if !control.isCancelled {
                        errors.append("\(item.name): \(L("无法清空目录内容", "Couldn’t empty folder"))")
                    }
                } else {
                    do {
                        try fm.trashItem(at: item.url, resultingItemURL: nil)
                        removedIDs.insert(item.id)
                        let freed = max(0, item.bytes)
                        freedBytes += freed
                        categoryFreed[item.category, default: 0] += freed
                        affectedDirs.insert(item.url.deletingLastPathComponent())
                    } catch {
                        errors.append("\(item.url.lastPathComponent): \(error.localizedDescription)")
                    }
                }

                let doneAfter = idx + 1
                let freedAfter = freedBytes
                DispatchQueue.main.async { [weak self] in
                    self?.updateCleaningOverlay(
                        doneCount: doneAfter,
                        totalCount: totalCount,
                        freedBytes: freedAfter,
                        totalBytes: totalBytes,
                        currentName: currentName
                    )
                }
            }

            let wasCancelled = control.isCancelled
            let elapsedMs = Int(Date().timeIntervalSince(startedAt) * 1000)
            if DebugLog.isEnabled {
                let endMemMB = DebugLog.currentFootprintMB()
                DebugLog.info("JunkClean", "Finished async cleanup: removed=\(removedIDs.count)/\(totalCount), partial=\(partialUpdates.count), freedBytes=\(freedBytes), errors=\(errors.count), cancelled=\(wasCancelled), elapsed=\(elapsedMs)ms, mem=\(DebugLog.formatMemDelta(startMB: startMemMB, endMB: endMemMB))")
            }

            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.cleanControl = nil
                for dir in affectedDirs {
                    FileOperations.notifyChange(in: dir)
                }

                let processedCount = removedIDs.count + partialUpdates.count
                if processedCount > 0 {
                    JunkCleanupHistoryStore.shared.recordCleanup(
                        freedBytes: freedBytes,
                        itemCount: processedCount,
                        categoryBreakdown: categoryFreed
                    )
                    self.refreshHistoryDashboard()

                    self.checkedItemIDs.subtract(removedIDs)
                    for i in self.categories.indices {
                        self.categories[i].items.removeAll { removedIDs.contains($0.id) }
                        for j in self.categories[i].items.indices {
                            let existing = self.categories[i].items[j]
                            if let upd = partialUpdates[existing.id] {
                                self.categories[i].items[j] = JunkItem(
                                    id: existing.id,
                                    category: existing.category,
                                    name: existing.name,
                                    detail: existing.detail,
                                    url: existing.url,
                                    bytes: upd.remainingBytes,
                                    fileCount: upd.remainingFiles,
                                    safety: existing.safety,
                                    defaultSelected: existing.defaultSelected,
                                    emptiesContentsDirectly: existing.emptiesContentsDirectly,
                                    modified: existing.modified
                                )
                            }
                        }
                    }
                    self.rebuildVisibleItems()
                    self.categoryTable.reloadData()
                    self.updateSummaryBar()
                    let msg = L(
                        "垃圾清理完成：已处理 \(processedCount) 项（约 \(FileItem.formattedSize(freedBytes))）",
                        "Cleanup complete: processed \(processedCount) item(s) (~\(FileItem.formattedSize(freedBytes)))"
                    )
                    NotificationCenter.default.post(
                        name: .finderXPetSkillCleaningExecuted,
                        object: nil,
                        userInfo: ["freedBytes": freedBytes, "itemCount": processedCount]
                    )
                    self.onCleanupCompleted?(msg)
                } else {
                    self.updateSummaryBar()
                }

                self.finishCleaningOverlay(freedBytes: freedBytes, removedCount: processedCount, cancelled: wasCancelled) { [weak self] in
                    guard let self, !errors.isEmpty else { return }
                    AlertPresenter.showWarning(
                        title: L("部分项目无法完全清理", "Some Items Couldn’t Be Fully Cleaned"),
                        message: errors.prefix(5).joined(separator: "\n"),
                        in: self.window
                    )
                }
            }
        }
    }

    private struct EmptyDirectoryResult {
        let deletedCount: Int
        let failedCount: Int
        let freedBytes: Int64
        let wasEmpty: Bool
    }

    nonisolated private static func emptyDirectoryContents(at directoryURL: URL, fm: FileManager, control: FileOperationCancellation) -> EmptyDirectoryResult {
        guard let children = try? fm.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileSizeKey, .isDirectoryKey],
            options: []
        ) else {
            return EmptyDirectoryResult(deletedCount: 0, failedCount: 1, freedBytes: 0, wasEmpty: false)
        }
        if children.isEmpty {
            return EmptyDirectoryResult(deletedCount: 0, failedCount: 0, freedBytes: 0, wasEmpty: true)
        }
        var deletedCount = 0
        var failedCount = 0
        var freedBytes: Int64 = 0
        for child in children {
            if control.isCancelled { break }
            let childBytes = approximateByteSize(of: child, fm: fm)
            do {
                try fm.removeItem(at: child)
                deletedCount += 1
                freedBytes += childBytes
            } catch {
                failedCount += 1
            }
        }
        return EmptyDirectoryResult(
            deletedCount: deletedCount,
            failedCount: failedCount,
            freedBytes: freedBytes,
            wasEmpty: false
        )
    }

    nonisolated private static func approximateByteSize(of url: URL, fm: FileManager) -> Int64 {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileSizeKey]
        guard let vals = try? url.resourceValues(forKeys: keys) else { return 0 }
        if vals.isSymbolicLink == true || vals.isDirectory != true {
            return Int64(vals.totalFileAllocatedSize ?? vals.fileSize ?? 0)
        }
        var total: Int64 = 0
        if let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: []) {
            for case let fileURL as URL in enumerator {
                if let fVals = try? fileURL.resourceValues(forKeys: keys), fVals.isDirectory != true {
                    total += Int64(fVals.totalFileAllocatedSize ?? fVals.fileSize ?? 0)
                }
            }
        }
        return total
    }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        if tableView === categoryTable { return categories.count }
        return visibleItems.count
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard let tv = notification.object as? NSTableView else { return }
        if tv === categoryTable {
            let row = categoryTable.selectedRow
            guard categories.indices.contains(row) else { return }
            selectedCategory = categories[row].category
            rebuildVisibleItems()
        } else if tv === itemsTable {
            updatePathFooter()
        }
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
                let checkedInCat = summary.items.filter { checkedItemIDs.contains($0.id) }
                let checkedFiles = checkedInCat.reduce(0) { $0 + $1.fileCount }
                cell.imageView?.contentTintColor = checkedInCat.isEmpty ? .tertiaryLabelColor : .controlAccentColor
                cell.textField?.stringValue = summary.category.title
                if let subLbl = cell.viewWithTag(202) as? NSTextField {
                    if summary.items.isEmpty {
                        subLbl.stringValue = L("无残留项", "Clean")
                    } else if checkedInCat.isEmpty {
                        subLbl.stringValue = L("未勾选（共 \(summary.items.count) 项）", "0/\(summary.items.count) selected")
                    } else {
                        subLbl.stringValue = L("已勾选 \(checkedInCat.count)/\(summary.items.count) 项 · \(checkedFiles) 个文件", "\(checkedInCat.count)/\(summary.items.count) selected · \(checkedFiles) files")
                    }
                }
                return cell

            case "catSize":
                let scannedBytes = summary.totalBytes
                let tf = (tableView.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
                tf.identifier = id
                tf.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
                tf.alignment = .right
                tf.textColor = scannedBytes > 0 ? .labelColor : .tertiaryLabelColor
                tf.stringValue = scannedBytes > 0 ? FileItem.formattedSize(scannedBytes) : "0 B"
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
            cell.toolTip = nil
            return cell

        case "itemSafety":
            let badgeID = NSUserInterfaceItemIdentifier("itemSafetyBadge")
            let badge = (tableView.makeView(withIdentifier: badgeID, owner: self) as? SpaceStatusBadgeCell) ?? SpaceStatusBadgeCell()
            badge.identifier = badgeID
            let color: NSColor = (item.safety == .safe) ? .systemGreen : .systemOrange
            badge.configure(text: item.safety.badgeText, color: color, tooltip: nil)
            return badge

        case "itemSize":
            let tf = (tableView.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
            tf.identifier = id
            tf.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
            tf.alignment = .right
            tf.textColor = .labelColor
            tf.stringValue = FileItem.formattedSize(item.bytes)
            tf.toolTip = nil
            return tf

        default:
            return nil
        }
    }
}

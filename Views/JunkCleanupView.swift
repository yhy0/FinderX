import AppKit
import Foundation

/// Target-level cleanup outcome. Byte totals are estimates of processed allocation,
/// never a claim of physical disk space reclaimed (especially for Trash moves).
struct JunkCleanupPresentationResult {
    let total: Int
    let completed: Int
    let partial: Int
    let skipped: Int
    let failed: Int
    let interrupted: Int
    let noChange: Int
    let verificationLimited: Int
    let attempted: Int
    let cancelled: Bool
    let trashedBytes: Int64
    let removedBytes: Int64
    let cliCompleted: Int
    let beforeAvailable: Int64?
    let afterAvailable: Int64?

    var allSucceeded: Bool {
        !cancelled && total > 0 && completed == total && partial == 0 && skipped == 0 && failed == 0 && interrupted == 0 && noChange == 0 && verificationLimited == 0
    }
    var observedDelta: Int64? {
        guard let beforeAvailable, let afterAvailable else { return nil }
        return afterAvailable - beforeAvailable
    }
    var unattempted: Int { max(0, total - attempted) }
    /// Only task-level feedback belongs on the canvas. Detailed counts and
    /// observed volume measurements are diagnostics, not a user-facing report.
    var nothingToClean: Bool {
        !cancelled && total > 0 && noChange == total
    }
    var title: String {
        if cancelled { return L("已取消清理", "Cleanup cancelled") }
        if nothingToClean { return L("无需清理", "Nothing to clean") }
        if allSucceeded { return L("清理完成", "Cleanup complete") }
        return L("清理结束", "Cleanup finished")
    }
    var feedbackDetail: String {
        if nothingToClean { return "" }
        if cancelled {
            return completed > 0 ? L("已完成 \(completed) 项", "\(completed) completed") : ""
        }
        if allSucceeded { return L("已处理 \(completed) 项", "\(completed) processed") }
        if verificationLimited > 0 && partial == verificationLimited && skipped == 0 && failed == 0 && interrupted == 0 && unattempted == 0 {
            return L("部分共享文件无法确认", "Some shared files could not be verified")
        }
        let needsReview = partial + skipped + failed + interrupted + unattempted
        if needsReview > 0 {
            return L("\(needsReview) 项需检查", "\(needsReview) need review")
        }
        if noChange > 0 { return L("已处理 \(completed) 项", "\(completed) processed") }
        return L("请检查清理结果", "Review cleanup results")
    }
    var feedbackText: String {
        [title, feedbackDetail].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    var estimatedProcessedText: String {
        let knownBytes = trashedBytes + removedBytes
        return knownBytes == 0 && cliCompleted > 0 ? "—" : FileItem.formattedSize(knownBytes)
    }
    var estimatedProcessedCaption: String {
        if trashedBytes + removedBytes == 0 && cliCompleted > 0 {
            return L("处理量未测量", "Processed size unknown")
        }
        return L("处理量（估算）", "Processed size (est.)")
    }
    /// Raw target counters and bytes are intentionally stable across locales.
    /// Available-capacity delta is observed, not attributed to cleanup.
    var diagnosticSummary: String {
        func value(_ n: Int64?) -> String { n.map { String($0) } ?? "unknown" }
        return "total=\(total) completed=\(completed) partial=\(partial) skipped=\(skipped) failed=\(failed) interrupted=\(interrupted) noChange=\(noChange) verificationLimited=\(verificationLimited) attempted=\(attempted) unattempted=\(unattempted) cancelled=\(cancelled)"
            + " trashedEstimatedBytes=\(trashedBytes) permanentlyRemovedEstimatedBytes=\(removedBytes) cliCompleted=\(cliCompleted)"
            + " homeVolumeAvailableBefore=\(value(beforeAvailable)) homeVolumeAvailableAfter=\(value(afterAvailable)) observedDelta=\(value(observedDelta)) (not attributable to cleanup)"
    }
}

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

    private static func formatShortDate(_ date: Date) -> String { DisplayFormatters.monthDay(date) }
    private static func formatDetailDate(_ date: Date) -> String { DisplayFormatters.dateTimeMinutes(date) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        refreshTrackingArea(&trackingRef, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect])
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
        let isDark = isDarkAppearance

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
            .font: NSFont.monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular),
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

            let placeholder = L("完成首次清理后，将在这里自动绘制每次处理量的趋势折线图", "Your cleanup trend chart will appear here after your first cleanup")
            let phAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular),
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

        let accent = isDark
            ? LiquidGlassTokens.cyanAccent
            : NSColor.systemBlue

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
                starting: accent.withAlphaComponent(isDark ? 0.36 : 0.24),
                ending: accent.withAlphaComponent(0.0)
            )
            grad?.draw(in: fillPath, angle: 270)

            // Soft under-stroke glow
            accent.withAlphaComponent(isDark ? 0.22 : 0.14).setStroke()
            linePath.lineWidth = 6.0
            linePath.lineCapStyle = .round
            linePath.lineJoinStyle = .round
            linePath.stroke()

            accent.withAlphaComponent(0.96).setStroke()
            linePath.lineWidth = 2.2
            linePath.stroke()
        } else if let single = pts.first {
            // Single record subtle vertical stem
            let stem = NSBezierPath()
            stem.move(to: NSPoint(x: single.x, y: plotRect.minY))
            stem.line(to: single)
            stem.lineWidth = 2.0
            accent.withAlphaComponent(0.50).setStroke()
            stem.stroke()
        }

        // Data point dots
        for (idx, pt) in pts.enumerated() {
            let isHovered = (hoveredIndex == idx)
            let radius: CGFloat = isHovered ? 5.0 : 3.2
            if isHovered {
                accent.withAlphaComponent(0.26).setFill()
                NSBezierPath(ovalIn: NSRect(x: pt.x - 10, y: pt.y - 10, width: 20, height: 20)).fill()
            }
            let dotRect = NSRect(x: pt.x - radius, y: pt.y - radius, width: radius * 2, height: radius * 2)
            accent.setFill()
            NSBezierPath(ovalIn: dotRect).fill()

            (isDark ? NSColor(srgbRed: 0.08, green: 0.11, blue: 0.17, alpha: 1.0) : NSColor.white).setStroke()
            let ring = NSBezierPath(ovalIn: dotRect)
            ring.lineWidth = 1.4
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
            let dateStr = Self.formatShortDate( displayRecords[idx].timestamp)
            let sz = (dateStr as NSString).size(withAttributes: axisTextAttrs)
            let x = min(max(plotRect.minX, pts[idx].x - sz.width / 2), plotRect.maxX - sz.width)
            (dateStr as NSString).draw(at: NSPoint(x: x, y: bounds.minY + 4), withAttributes: axisTextAttrs)
        }

        // Hover tooltip pill (Liquid Glass dark-navy capsule)
        if let hIdx = hoveredIndex, displayRecords.indices.contains(hIdx) {
            let rec = displayRecords[hIdx]
            let pt = pts[hIdx]
            let tipText = "\(Self.formatDetailDate( rec.timestamp)) · \(FileItem.formattedSize(rec.freedBytes)) (\(rec.itemCount)\(L("项", " items")))"
            let tipAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold),
                .foregroundColor: isDark ? NSColor.white : NSColor.labelColor
            ]
            let textSize = (tipText as NSString).size(withAttributes: tipAttrs)
            let padX: CGFloat = 9
            let padY: CGFloat = 4.5
            let boxW = textSize.width + padX * 2
            let boxH = textSize.height + padY * 2
            var boxX = pt.x - boxW / 2
            boxX = min(max(bounds.minX + 6, boxX), bounds.maxX - boxW - 6)
            var boxY = pt.y + 10
            if boxY + boxH > bounds.maxY - 2 {
                boxY = max(plotRect.minY + 4, pt.y - boxH - 10)
            }
            let tipRect = NSRect(x: boxX, y: boxY, width: boxW, height: boxH)
            let bg = isDark
                ? NSColor(srgbRed: 0.09, green: 0.12, blue: 0.19, alpha: 0.94)
                : NSColor.windowBackgroundColor.withAlphaComponent(0.96)
            bg.setFill()
            NSBezierPath(roundedRect: tipRect, xRadius: 7, yRadius: 7).fill()
            (isDark ? accent.withAlphaComponent(0.45) : NSColor.separatorColor.withAlphaComponent(0.75)).setStroke()
            let border = NSBezierPath(roundedRect: tipRect, xRadius: 7, yRadius: 7)
            border.lineWidth = 0.9
            border.stroke()
            (tipText as NSString).draw(at: NSPoint(x: tipRect.minX + padX, y: tipRect.minY + padY), withAttributes: tipAttrs)
        }
    }
}

// MARK: - Outline Tree Node (In-Place Drill-Down)

@MainActor
private final class JunkTreeNode: NSObject {
    var item: JunkItem
    weak var parent: JunkTreeNode?
    var children: [JunkTreeNode]
    var isLoaded: Bool
    var isLoading: Bool
    let isPlaceholder: Bool

    init(item: JunkItem, parent: JunkTreeNode? = nil, isPlaceholder: Bool = false) {
        self.item = item
        self.parent = parent
        self.isPlaceholder = isPlaceholder
        self.isLoading = false
        self.children = []
        self.isLoaded = !item.children.isEmpty || !item.isExpandable || isPlaceholder
        super.init()
        if !item.children.isEmpty {
            self.children = item.children.map { JunkTreeNode(item: $0, parent: self) }
        }
    }

    static func loadingPlaceholder(parent: JunkTreeNode) -> JunkTreeNode {
        let placeholderItem = JunkItem(
            id: "__loading__::\(parent.item.id)",
            category: parent.item.category,
            name: L("正在读取子项…", "Loading items…"),
            detail: "",
            url: parent.item.url,
            bytes: 0,
            fileCount: 0,
            safety: parent.item.safety,
            defaultSelected: false,
            emptiesContentsDirectly: false,
            modified: nil
        )
        return JunkTreeNode(item: placeholderItem, parent: parent, isPlaceholder: true)
    }
}

@MainActor
private final class JunkCenteredTextCellView: NSTableCellView {
    let label = NSTextField(labelWithString: "")
    private var normalColor: NSColor = .labelColor

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { updateColor() }
    }

    init(alignment: NSTextAlignment = .right, font: NSFont = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)) {
        super.init(frame: .zero)
        label.font = font
        label.alignment = alignment
        label.maximumNumberOfLines = 1
        label.usesSingleLineMode = true
        label.cell?.wraps = false
        label.cell?.isScrollable = false
        label.cell?.truncatesLastVisibleLine = true
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }

    func configure(text: String, color: NSColor) {
        normalColor = color
        label.stringValue = text
        updateColor()
    }

    private func updateColor() {
        label.textColor = (backgroundStyle == .emphasized) ? .white : normalColor
    }
}

@MainActor
private final class JunkCategoryNameCellView: NSTableCellView {
    let subtitleLabel = NSTextField(labelWithString: "")
    private let iconBadge = NSView()
    private var textLeading: NSLayoutConstraint?
    private var normalIconTint: NSColor = .secondaryLabelColor
    private var normalSubtitleColor: NSColor = .secondaryLabelColor

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { updateColors() }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        iconBadge.translatesAutoresizingMaskIntoConstraints = false

        let iv = NSImageView()
        iv.translatesAutoresizingMaskIntoConstraints = false
        iconBadge.addSubview(iv)

        let titleLbl = NSTextField(labelWithString: "")
        titleLbl.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .semibold)
        titleLbl.maximumNumberOfLines = 1
        titleLbl.usesSingleLineMode = true
        titleLbl.cell?.wraps = false
        titleLbl.cell?.isScrollable = false
        titleLbl.cell?.truncatesLastVisibleLine = true
        titleLbl.lineBreakMode = .byTruncatingTail
        titleLbl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        subtitleLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        subtitleLabel.maximumNumberOfLines = 1
        subtitleLabel.usesSingleLineMode = true
        subtitleLabel.cell?.wraps = false
        subtitleLabel.cell?.isScrollable = false
        subtitleLabel.cell?.truncatesLastVisibleLine = true
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let textStack = NSStackView(views: [titleLbl, subtitleLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2.5
        textStack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(iconBadge)
        addSubview(textStack)
        imageView = iv
        textField = titleLbl

        let leading = textStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24)
        textLeading = leading
        NSLayoutConstraint.activate([
            leading,
            iconBadge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            iconBadge.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconBadge.widthAnchor.constraint(equalToConstant: 16),
            iconBadge.heightAnchor.constraint(equalToConstant: 16),
            iv.centerXAnchor.constraint(equalTo: iconBadge.centerXAnchor),
            iv.centerYAnchor.constraint(equalTo: iconBadge.centerYAnchor),
            iv.widthAnchor.constraint(equalToConstant: 15),
            iv.heightAnchor.constraint(equalToConstant: 15),
            textStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            textStack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        let compact = bounds.width < 120
        iconBadge.isHidden = compact
        let inset: CGFloat = compact ? 2 : 24
        if textLeading?.constant != inset { textLeading?.constant = inset }
        super.layout()
    }

    func configure(icon: NSImage?, iconTint: NSColor, title: String, subtitle: String, subtitleColor: NSColor) {
        normalIconTint = iconTint
        normalSubtitleColor = subtitleColor
        imageView?.image = icon
        textField?.stringValue = title
        subtitleLabel.stringValue = subtitle
        toolTip = [title,subtitle].filter{!$0.isEmpty}.joined(separator:"\n")
        updateColors()
    }

    private func updateColors() {
        let isEmphasized = (backgroundStyle == .emphasized)
        imageView?.contentTintColor = isEmphasized ? .white : normalIconTint
        textField?.textColor = isEmphasized ? .white : .labelColor
        subtitleLabel.textColor = isEmphasized ? NSColor.white.withAlphaComponent(0.84) : normalSubtitleColor

    }
}

@MainActor
private final class JunkItemNameCellView: NSTableCellView {
    let tagBadge = SpaceStatusBadgeCell()
    private var primaryName: String = ""
    private var detailText: String = ""
    private var isPlaceholderRow: Bool = false

    private static let singleLineParagraph: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        p.alignment = .left
        return p
    }()

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            tagBadge.backgroundStyle = backgroundStyle
            applyAttributedTitle()
        }
    }

    func configureText(name: String, detail: String, isPlaceholder: Bool) {
        primaryName = name
        detailText = detail
        isPlaceholderRow = isPlaceholder
        applyAttributedTitle()
    }

    private func applyAttributedTitle() {
        let isEmphasized = (backgroundStyle == .emphasized)
        if isPlaceholderRow {
            textField?.attributedStringValue = NSAttributedString(
                string: primaryName,
                attributes: [
                    .font: NSFont.systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular),
                    .foregroundColor: isEmphasized ? NSColor.white.withAlphaComponent(0.8) : NSColor.tertiaryLabelColor,
                    .paragraphStyle: Self.singleLineParagraph
                ]
            )
            return
        }
        let titleAttr = NSMutableAttributedString(
            string: primaryName,
            attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: isEmphasized ? NSColor.white : NSColor.labelColor,
                .paragraphStyle: Self.singleLineParagraph
            ]
        )
        if !detailText.isEmpty {
            titleAttr.append(NSAttributedString(
                string: "  ·  \(detailText)",
                attributes: [
                    .font: NSFont.systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular),
                    .foregroundColor: isEmphasized ? NSColor.white.withAlphaComponent(0.8) : NSColor.secondaryLabelColor,
                    .paragraphStyle: Self.singleLineParagraph
                ]
            ))
        }
        textField?.attributedStringValue = titleAttr
    }
}

// MARK: - Circular Liquid Glass Orb (Matches Prototype .orb-wrap / .orb-ring / .orb-spinner)

@MainActor
private final class JunkGlassOrbView: NSView {
    private let orbSize: CGFloat
    private let ringLayer = CAGradientLayer()
    private let borderLayer = CAShapeLayer()
    private let spinnerLayer = CAShapeLayer()
    private let iconView = NSImageView()
    private var primaryTint: NSColor = .controlAccentColor
    private var secondaryTint: NSColor = .secondaryLabelColor
    private var spinning = false

    init(size: CGFloat, symbol: String, primaryTint: NSColor = .controlAccentColor, secondaryTint: NSColor = .secondaryLabelColor) {
        self.orbSize = size
        self.primaryTint = primaryTint
        self.secondaryTint = secondaryTint
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        wantsLayer = true
        layer?.masksToBounds = false
        translatesAutoresizingMaskIntoConstraints = false

        ringLayer.type = .radial
        ringLayer.startPoint = CGPoint(x: 0.35, y: 0.30)
        ringLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        ringLayer.cornerRadius = size / 2
        layer?.addSublayer(ringLayer)

        borderLayer.fillColor = NSColor.clear.cgColor
        borderLayer.lineWidth = 1.5
        layer?.addSublayer(borderLayer)

        spinnerLayer.fillColor = NSColor.clear.cgColor
        spinnerLayer.lineWidth = 2.6
        spinnerLayer.lineCap = .round
        spinnerLayer.strokeStart = 0.0
        spinnerLayer.strokeEnd = 0.38
        spinnerLayer.isHidden = true
        layer?.addSublayer(spinnerLayer)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size),
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        configure(symbol: symbol, primaryTint: primaryTint, secondaryTint: secondaryTint, isSpinning: false)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let rect = bounds
        ringLayer.frame = rect
        ringLayer.cornerRadius = min(rect.width, rect.height) / 2

        borderLayer.frame = rect
        borderLayer.path = CGPath(ellipseIn: rect.insetBy(dx: 0.75, dy: 0.75), transform: nil)

        let spinRect = rect.insetBy(dx: -5, dy: -5)
        spinnerLayer.frame = spinRect
        spinnerLayer.path = CGPath(ellipseIn: CGRect(origin: .zero, size: spinRect.size).insetBy(dx: 1.5, dy: 1.5), transform: nil)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    func configure(symbol: String, primaryTint: NSColor, secondaryTint: NSColor, isSpinning: Bool) {
        self.primaryTint = primaryTint
        self.secondaryTint = secondaryTint
        let ptSize = max(24, orbSize * 0.34)
        let cfg = NSImage.SymbolConfiguration(pointSize: ptSize, weight: .semibold)
        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        iconView.contentTintColor = primaryTint
        applyColors()
        setSpinning(isSpinning)
    }

    private func applyColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            ringLayer.colors = [
                primaryTint.withAlphaComponent(0.14).cgColor,
                secondaryTint.withAlphaComponent(0.05).cgColor,
                NSColor.clear.cgColor
            ]
            ringLayer.locations = [0.0, 0.62, 1.0]
            borderLayer.strokeColor = primaryTint.withAlphaComponent(0.24).cgColor
            spinnerLayer.strokeColor = primaryTint.cgColor
            layer?.shadowColor = primaryTint.withAlphaComponent(0.14).cgColor
            layer?.shadowRadius = 14
            layer?.shadowOpacity = 1.0
            layer?.shadowOffset = .zero
        }
    }

    func setSpinning(_ active: Bool) {
        guard active != spinning else { return }
        spinning = active
        spinnerLayer.isHidden = !active
        if active && !FinderMotion.shouldReduceMotion {
            let anim = CABasicAnimation(keyPath: "transform.rotation.z")
            anim.fromValue = 0
            anim.toValue = CGFloat.pi * 2
            anim.duration = 1.3
            anim.repeatCount = .infinity
            anim.isRemovedOnCompletion = false
            spinnerLayer.add(anim, forKey: "orbSpin")
        } else {
            spinnerLayer.removeAnimation(forKey: "orbSpin")
        }
    }
}

// MARK: - Width-adaptive cleanup controls

/// A local flow host whose children retain their natural AppKit sizes without
/// exporting a single long row's compression constraints to the main window.
/// It repositions the same controls; targets, state, focus and accessibility
/// objects never change across a resize.
@MainActor
private final class JunkResponsiveFlowView: NSView {
    enum Arrangement: Equatable { case categoryPills, actionBar }
    private let arrangement: Arrangement
    private var leadingItems: [NSView] = []
    private var trailingItems: [NSView] = []
    private weak var flexibleSummary: NSTextField?
    private var placements: [(NSView, CGRect)] = []
    private(set) var requiredHeight: CGFloat = 26
    private(set) var rowCount = 0

    init(arrangement: Arrangement) {
        self.arrangement = arrangement
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: requiredHeight)
    }

    func configure(leading: [NSView], trailing: [NSView] = [], summary: NSTextField? = nil) {
        leadingItems = leading
        trailingItems = trailing
        flexibleSummary = summary
        for view in leading + trailing + (summary.map { [$0 as NSView] } ?? []) {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
    }

    private func measure(_ view: NSView, limit: CGFloat) -> CGSize {
        let intrinsic = view.intrinsicContentSize
        let fitting = intrinsic.width >= 0 && intrinsic.height >= 0 ? intrinsic : view.fittingSize
        let width = intrinsic.width >= 0 ? intrinsic.width : fitting.width
        let height = intrinsic.height >= 0 ? intrinsic.height : fitting.height
        return CGSize(width: min(limit, max(1, ceil(width))), height: max(1, ceil(height)))
    }

    /// Returns true only when the vertical allocation changes.
    @discardableResult
    func updateLayout(for width: CGFloat) -> Bool {
        guard width > 0 else { return false }
        let gap = LiquidGlassTokens.Spacing.control
        let rowGap = LiquidGlassTokens.Spacing.control
        typealias Item = (view: NSView, size: CGSize)
        let leading: [Item] = leadingItems.filter { !$0.isHidden }.map { ($0, measure($0, limit: width)) }
        let trailing: [Item] = trailingItems.filter { !$0.isHidden }.map { ($0, measure($0, limit: width)) }

        func lineWidth(_ items: [Item]) -> CGFloat {
            items.reduce(CGFloat(0)) { $0 + $1.size.width } + gap * CGFloat(max(0, items.count - 1))
        }

        func packedRows(_ items: [Item], maxItems: Int) -> [[Item]] {
            var result: [[Item]] = []
            var line: [Item] = []
            for item in items {
                if !line.isEmpty && (line.count >= maxItems || lineWidth(line) + gap + item.size.width > width + 0.01) {
                    result.append(line)
                    line = []
                }
                line.append(item)
            }
            if !line.isEmpty { result.append(line) }
            return result
        }

        placements.removeAll(keepingCapacity: true)
        var y: CGFloat = 0
        rowCount = 0

        func placeRow(_ items: [Item], x: CGFloat, at rowY: CGFloat, rowHeight: CGFloat) {
            var cursor = x
            for item in items {
                placements.append((item.view, CGRect(x: cursor, y: rowY + (rowHeight - item.size.height) / 2,
                                                      width: item.size.width, height: item.size.height)))
                cursor += item.size.width + gap
            }
        }

        func appendRow(_ items: [Item], alignment: NSTextAlignment) {
            guard !items.isEmpty else { return }
            if rowCount > 0 { y += rowGap }
            let h = max(arrangement == .actionBar ? 26 : 0, items.map { $0.size.height }.max() ?? 0)
            let free = max(0, width - lineWidth(items))
            let x = alignment == .center ? free / 2 : (alignment == .right ? free : 0)
            placeRow(items, x: x, at: y, rowHeight: h)
            y += h
            rowCount += 1
        }

        switch arrangement {
        case .categoryPills:
            // Retain the original balanced two rows at normal widths. At
            // narrow widths wrap by the actual localized pill measurements.
            for row in packedRows(leading, maxItems: max(1, (leading.count + 1) / 2)) {
                appendRow(row, alignment: .center)
            }
        case .actionBar:
            let summary: Item? = flexibleSummary.flatMap { label in
                guard !label.isHidden, !label.stringValue.isEmpty else { return nil }
                return (label, measure(label, limit: width))
            }
            let leftW = lineWidth(leading)
            let rightW = lineWidth(trailing)
            let crossGap = (!leading.isEmpty && !trailing.isEmpty) ? gap * 2 : 0
            // Preserve the wide one-line layout only when the two independent
            // control groups and a useful summary can coexist.
            let summaryMin = summary.map { min($0.size.width, 90) + gap } ?? 0
            if leftW + rightW + crossGap + summaryMin <= width {
                let h = max(26, (leading + trailing).map { $0.size.height }.max() ?? 0, summary?.size.height ?? 0)
                placeRow(leading, x: 0, at: 0, rowHeight: h)
                placeRow(trailing, x: width - rightW, at: 0, rowHeight: h)
                if let summary {
                    let x = leftW + (leading.isEmpty ? 0 : gap)
                    let end = width - rightW - (trailing.isEmpty ? 0 : gap)
                    placements.append((summary.view, CGRect(x: x, y: (h - summary.size.height) / 2,
                                                             width: max(0, end - x), height: summary.size.height)))
                }
                rowCount = 1
                y = h
            } else {
                var rows = packedRows(leading, maxItems: Int.max)
                if let summary {
                    if let last = rows.last {
                        let remaining = width - lineWidth(last) - gap
                        if remaining >= min(summary.size.width, 90) {
                            rows[rows.count - 1].append((summary.view, CGSize(width: min(summary.size.width, remaining),
                                                                            height: summary.size.height)))
                        } else {
                            rows.append([summary])
                        }
                    } else {
                        rows.append([summary])
                    }
                }
                for row in rows { appendRow(row, alignment: .left) }
                // Buttons retain their text and target, including Cancel
                // during scanning and the destructive Clean action.
                for row in packedRows(trailing, maxItems: Int.max) {
                    appendRow(row, alignment: .right)
                }
            }
        }
        if let summary = flexibleSummary, !placements.contains(where: { $0.0 === summary }) {
            summary.frame = .zero
        }
        let height = max(1, ceil(y))
        let changed = requiredHeight != height
        if changed {
            requiredHeight = height
            invalidateIntrinsicContentSize()
        }
        for (view, rect) in placements where view.frame != rect { view.frame = rect }
        return changed
    }

    override func layout() {
        super.layout()
        _ = updateLayout(for: bounds.width)
    }
}

/// The clip view can finish tiling after the owner's Auto Layout pass,
/// especially when changing appearance and window size together. Notify the
/// landing page from the actual viewport instead of waiting for another
/// owner layout that might never be scheduled.
@MainActor
private final class JunkLandingScrollView: GlassScrollView {
    var onViewportChange: (() -> Void)?
    private var lastViewport = NSSize.zero

    override func tile() {
        super.tile()
        let viewport = contentView.bounds.size
        guard viewport.width > 0, viewport.height > 0, viewport != lastViewport else { return }
        lastViewport = viewport
        onViewportChange?()
    }
}

@MainActor
private final class JunkLandingDocumentView: NSView {
    override var isFlipped: Bool { true }
}

// MARK: - Junk Cleanup View (Prototype Bento KPI Grid + Category/Detail Tree Split + Floating Action Dock)

@MainActor
final class JunkCleanupView: NSView, NSTableViewDataSource, NSTableViewDelegate, NSOutlineViewDataSource, NSOutlineViewDelegate, NSSplitViewDelegate {
    var onOpenInNewTab: ((URL, [URL]) -> Void)?
    var onCleanupCompleted: (() -> Void)?
    private(set) var lastCompletionFeedback: String?
    var onStateChanged: (() -> Void)?

    // Idle / Overview landing card
    private let landingCard = NSView()
    private let landingOrb = JunkGlassOrbView(size: 104, symbol: "sparkles", primaryTint: .controlAccentColor, secondaryTint: .secondaryLabelColor)
    private let landingTitle = NSTextField(labelWithString: "")
    private let landingSubtitle = NSTextField(wrappingLabelWithString: "")
    private let landingPillsGrid = JunkResponsiveFlowView(arrangement: .categoryPills)
    private let landingScroll = JunkLandingScrollView()
    private let landingDocument = JunkLandingDocumentView(frame: NSRect(x: 0, y: 0, width: 620, height: 650))
    private var landingStack: NSStackView?
    private var updatingLandingGeometry = false
    private var landingPins: [NSLayoutConstraint] = []
    private var resultPins: [NSLayoutConstraint] = []
    private let startScanButton = SpacePillButton(title: L("开始智能扫描", "Start Smart Scan"), symbol: "sparkles", tone: .accent)
    private let landingMaintenanceBtn = SpacePillButton(title: L("系统维护工具箱", "Maintenance"), symbol: "wrench.and.screwdriver", tone: .subtle)

    // History & Trend Stats Card inside Landing View
    private let historyCard = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true)
    private let totalFreedValueLabel = RollingNumberLabel(
        initialText: "0 B",
        font: RollingNumberLabel.makeRoundedTabularFont(size: 18, weight: .bold),
        textColor: .labelColor
    )
    private let totalCleanupsValueLabel = NSTextField(labelWithString: "0")
    private let lastCleanupValueLabel = NSTextField(labelWithString: "—")
    private let insightBadge = SpaceStatusBadgeCell()
    private let insightMessageLabel = NSTextField(wrappingLabelWithString: "")
    private let trendChartView = JunkCleanupTrendChartView()

    // Results layout (Top 3 Bento KPI Cards + Action Bar + Master-Detail Split)
    private let resultsContainer = NSView()
    private let junkKPIRow = NSStackView()
    private var kpiSelectedCard: SpaceRoundedCardView?
    private var kpiFreeCard: SpaceRoundedCardView?
    private var kpiScanCard: SpaceRoundedCardView?
    private let kpiSelectedValueLabel = RollingNumberLabel(
        initialText: "0 B",
        font: RollingNumberLabel.makeRoundedTabularFont(size: 26, weight: .semibold),
        textColor: .labelColor
    )
    private let kpiSelectedFootLabel = NSTextField(labelWithString: "")
    private let kpiAfterFreeValueLabel = RollingNumberLabel(
        initialText: "—",
        font: RollingNumberLabel.makeRoundedTabularFont(size: 18, weight: .medium),
        textColor: .labelColor
    )
    private let kpiAfterFreeFootLabel = NSTextField(labelWithString: "")
    private let kpiScanValueLabel = RollingNumberLabel(
        initialText: "0.0 秒",
        font: RollingNumberLabel.makeRoundedTabularFont(size: 18, weight: .medium),
        textColor: .labelColor
    )
    private let kpiScanFootLabel = NSTextField(labelWithString: "")

    // Cleanup Action Bar (positioned directly under the KPI strip)
    private let actionBar = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true, castsShadow: true)
    private let actionFlow = JunkResponsiveFlowView(arrangement: .actionBar)
    private var actionBarHeight: NSLayoutConstraint?
    private let scanSpinner = NSProgressIndicator()
    private let scanStatusPill = SemanticScanStatusPillView()
    private let dockPrefixLabel = NSTextField(labelWithString: L("已选处理量（估算）", "Selected (est.)"))
    private let heroSizeLabel = RollingNumberLabel(
        initialText: "0 B",
        font: RollingNumberLabel.makeRoundedTabularFont(size: 15, weight: .bold),
        textColor: .labelColor
    )
    private let summaryLabel = NSTextField(labelWithString: "")
    private let scanProgressBar = CrystalProgressBarView()
    private let scanAuraView = SemanticAuraView()
    private let backToOverviewBtn = SpacePillButton(title: L("清理趋势", "Overview"), symbol: "chart.xyaxis.line", tone: .subtle)
    private let maintenanceBtn = SpacePillButton(title: L("系统维护", "Maintenance"), symbol: "wrench.and.screwdriver", tone: .subtle)
    private let selectSafeBtn = SpacePillButton(title: L("勾选安全项", "Select Safe"), symbol: "checkmark.shield", tone: .subtle)
    private let clearChecksBtn = SpacePillButton(title: L("清空勾选", "Clear"), symbol: "xmark.circle", tone: .subtle)
    private let rescanBtn = SpacePillButton(title: L("重新扫描", "Rescan"), symbol: "arrow.clockwise", tone: .subtle)
    private let cleanSelectedBtn = SpacePillButton(title: L("立即安全清理", "Clean Safely"), symbol: "trash", tone: .destructive)

    private let splitView = NSSplitView()
    private let leftCard = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true)
    private let leftScroll = ColumnFittingScrollView()
    private let categoryTable = NSTableView()

    private let rightCard = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true)
    private let rightCategoryBadge = TintedIconBadgeView(size: 28, cornerRadius: LiquidGlassTokens.Radius.small, symbolPointSize: LiquidGlassTokens.FontSize.body, fillAlpha: 0.16, borderAlpha: 0.36)
    private let rightTitleLabel = NSTextField(labelWithString: "")
    private let rightSubtitleLabel = NSTextField(labelWithString: "")
    private let managePurgePathsBtn = SpacePillButton(title: L("扫描路径", "Scan Paths"), symbol: "folder.badge.plus", tone: .subtle)
    private let rightSeparator = SoftSeparatorView(axis: .horizontal)
    private let rightScroll = ColumnFittingScrollView()
    private let itemsOutline = ContextMenuOutlineView()
    private let rightEmptyStack = NSStackView()
    private let rightScanOrb = DotMatrixScanOrbView(size: 36)
    private let rightEmptyLabel = NSTextField(wrappingLabelWithString: "")
    private let rightScanBar = CrystalProgressBarView()
    private let pathFooterBar = SpacePathFooterBar()

    private(set) var report: JunkScanReport?
    private var categories: [JunkCategorySummary] = []
    private var categoryNodes: [JunkCategory: [JunkTreeNode]] = [:]
    private var selectedCategory: JunkCategory = .appCaches
    private var visibleRootNodes: [JunkTreeNode] = []
    private var filteredChildrenByNodeID: [String: [JunkTreeNode]] = [:]
    /// Effective selected target IDs. Invariant: an ancestor and its descendant are never both in `checkedItemIDs`.
    private var checkedItemIDs: Set<String> = []
    private var userTouchedIDs: Set<String> = []
    private var childLoadControls: [String: FileOperationCancellation] = [:]
    private var scanningCategoryTitle: String = ""
    private var activeScanningCategory: JunkCategory?
    private var visitedCategories: Set<JunkCategory> = []
    private var scanFraction: Double = 0
    private var scanStartDate: Date?
    private var lastScanDurationSeconds: Double = 0
    private var preCleanFreeBytes: Int64?
    private var scanProgressFadeWorkItem: DispatchWorkItem?
    private var presentationActive = true
    private var scanRefreshWorkItem: DispatchWorkItem?
    private var pendingLiveReport: JunkScanReport?

    func setPresentationActive(_ active: Bool) {
        guard presentationActive != active else { return }
        presentationActive = active
        if !active {
            scanRefreshWorkItem?.cancel(); scanRefreshWorkItem = nil
            scanProgressFadeWorkItem?.cancel(); scanProgressFadeWorkItem = nil
            scanSpinner.stopAnimation(nil)
            scanStatusPill.stopScanning()
            rightScanOrb.isAnimating = false
            scanProgressBar.isIndeterminate = false; rightScanBar.isIndeterminate = false
            scanAuraView.setState(.idle)
            return
        }
        if isScanning { beginScanProgressVisuals() }
        flushScanUI()
        rebuildVisibleNodes()
        refreshStateVisibility()
    }

    /// Scanner fraction and result snapshots arrive independently. Render the newest
    /// coherent state at most 5Hz rather than scheduling two redundant reload streams.
    private func scheduleScanUI() {
        guard presentationActive, scanRefreshWorkItem == nil else { return }
        let work = DispatchWorkItem { [weak self] in self?.flushScanUI() }
        scanRefreshWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now()+0.20, execute: work)
    }

    private func flushScanUI() {
        scanRefreshWorkItem?.cancel(); scanRefreshWorkItem = nil
        guard presentationActive else { return }
        if isScanning {
            scanProgressBar.isIndeterminate = false; scanProgressBar.fraction = scanFraction
            if !rightScanBar.isHidden { rightScanBar.isIndeterminate = false; rightScanBar.fraction = scanFraction }
        }
        if let report = pendingLiveReport {
            pendingLiveReport = nil
            applyLiveReport(report, isFinal: !isScanning)
        } else if isScanning {
            categoryTable.reloadData()
            if let row = categories.firstIndex(where: { $0.category == selectedCategory }) {
                categoryTable.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            }
            updateSummaryBar()
        }
    }
    private var filterText = ""
    private var scanControl: FileOperationCancellation?
    private var cleanControl: FileOperationCancellation?
    private var showingOverviewOverride = false
    private var hasAppliedInitialSplitRatio = false

    // Live cleaning progress & celebration overlay (Prototype .orb-wrap + .orb-spinner / Done state)
    private let cleaningBackdrop = NSView()
    private let cleaningCard = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true, castsShadow: true)
    private let cleaningOrb = JunkGlassOrbView(size: 88, symbol: "sparkles", primaryTint: .controlAccentColor, secondaryTint: .secondaryLabelColor)
    private let cleaningTitleLabel = NSTextField(labelWithString: "")
    private let cleaningFreedRollingLabel = RollingNumberLabel(
        initialText: "0 B",
        font: RollingNumberLabel.makeRoundedTabularFont(size: 26, weight: .bold),
        textColor: .systemGreen
    )
    private let cleaningProgressBar = CrystalProgressBarView()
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
        lastCompletionFeedback = nil
        scanControl?.cancel()
        scanRefreshWorkItem?.cancel(); scanRefreshWorkItem = nil; pendingLiveReport = nil
        cancelAllChildLoads()
        scanProgressFadeWorkItem?.cancel()
        scanProgressFadeWorkItem = nil
        let control = FileOperationCancellation()
        scanControl = control
        scanStartDate = Date()
        lastScanDurationSeconds = 0
        showingOverviewOverride = false
        userTouchedIDs.removeAll()
        checkedItemIDs.removeAll()
        categoryNodes.removeAll()
        visitedCategories.removeAll()
        activeScanningCategory = .appCaches
        scanFraction = 0
        scanningCategoryTitle = JunkCategory.appCaches.title

        let initialEmpty = JunkScanReport(
            categories: JunkCategory.allCases.map { JunkCategorySummary(category: $0, items: []) },
            skippedRunningApps: [],
            scannedAt: Date()
        )
        self.report = initialEmpty
        self.categories = initialEmpty.categories
        self.selectedCategory = .appCaches
        self.beginScanProgressVisuals()
        self.rebuildVisibleNodes()
        self.categoryTable.reloadData()
        self.categoryTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        self.refreshStateVisibility()
        self.updateSummaryBar()
        self.onStateChanged?()
        NotificationCenter.default.post(name: .finderXPetSkillScanningStarted, object: nil)

        JunkCleanupScanner.startScan(control: control, progress: { [weak self] cat, liveReport in
            guard let self, self.scanControl === control else { return }
            self.activeScanningCategory = cat
            self.visitedCategories.insert(cat)
            self.scanningCategoryTitle = cat.title
            self.pendingLiveReport = liveReport
            self.scheduleScanUI()
        }, progressFraction: { [weak self] fraction, cat in
            guard let self, self.scanControl === control else { return }
            self.scanFraction = fraction
            if let cat {
                self.activeScanningCategory = cat
                self.visitedCategories.insert(cat)
                self.scanningCategoryTitle = cat.title
            }
            self.scheduleScanUI()
        }, completion: { [weak self] finalReport in
            guard let self, self.scanControl === control else { return }
            if let started = self.scanStartDate {
                self.lastScanDurationSeconds = max(0.1, Date().timeIntervalSince(started))
            }
            self.scanControl = nil
            self.scanningCategoryTitle = ""
            self.activeScanningCategory = nil
            self.scanFraction = 1.0
            self.scanRefreshWorkItem?.cancel(); self.scanRefreshWorkItem = nil
            self.pendingLiveReport = finalReport
            if self.presentationActive {
                self.finishScanProgressVisuals(completed: true)
                self.flushScanUI()
                self.refreshStateVisibility()
            } else {
                self.finishScanProgressVisuals(completed: false)
            }
            self.onStateChanged?()
            let foundBytes = finalReport.categories.reduce(Int64(0)) { $0 + $1.totalBytes }
            NotificationCenter.default.post(name: .finderXPetSkillScanningFinished, object: nil, userInfo: ["foundBytes": foundBytes])
        })
    }

    private func cancelAllChildLoads() {
        for (_, ctrl) in childLoadControls {
            ctrl.cancel()
        }
        childLoadControls.removeAll()
        func reset(_ node: JunkTreeNode) {
            if node.isLoading { node.isLoading = false; node.children.removeAll { $0.isPlaceholder } }
            node.children.forEach(reset)
        }
        for roots in categoryNodes.values { roots.forEach(reset) }
    }

    private func beginScanProgressVisuals() {
        scanProgressFadeWorkItem?.cancel()
        scanProgressFadeWorkItem = nil
        scanSpinner.stopAnimation(nil)
        scanSpinner.isHidden = true
        let status = scanningCategoryTitle.isEmpty
            ? L("正在准备扫描…", "Preparing scan…")
            : L("正在扫描：\(scanningCategoryTitle)…", "Scanning: \(scanningCategoryTitle)…")
        scanStatusPill.startScanning(text: status, tintColor: .controlAccentColor)
        scanProgressBar.tintColor = .controlAccentColor
        scanProgressBar.isHidden = false
        scanProgressBar.alphaValue = 1.0
        scanProgressBar.fraction = 0
        scanProgressBar.isIndeterminate = true
        scanAuraView.setState(.running)
    }

    private func finishScanProgressVisuals(completed: Bool) {
        scanProgressFadeWorkItem?.cancel()
        scanProgressFadeWorkItem = nil
        scanSpinner.stopAnimation(nil)
        scanSpinner.isHidden = true
        scanStatusPill.stopScanning()
        rightScanOrb.isAnimating = false
        rightScanOrb.isHidden = true

        if completed {
            scanAuraView.setState(.completed)
            scanProgressBar.isIndeterminate = false
            scanProgressBar.fraction = 1.0
            scanProgressBar.wake()
            if FinderMotion.shouldReduceMotion {
                scanProgressBar.isHidden = true
                scanProgressBar.alphaValue = 0
            } else {
                let work = DispatchWorkItem { [weak self] in
                    guard let self, !self.isScanning else { return }
                    NSAnimationContext.runAnimationGroup({ ctx in
                        ctx.duration = 0.28
                        self.scanProgressBar.animator().alphaValue = 0
                    }, completionHandler: { [weak self] in
                        Task { @MainActor [weak self] in
                            guard let self, !self.isScanning else { return }
                            self.scanProgressBar.isHidden = true
                        }
                    })
                }
                scanProgressFadeWorkItem = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: work)
            }
        } else {
            scanAuraView.setState(.idle)
            scanProgressBar.isIndeterminate = false
            scanProgressBar.isHidden = true
            scanProgressBar.alphaValue = 0
        }
    }

    private func applyLiveReport(_ liveReport: JunkScanReport, isFinal: Bool) {
        self.report = liveReport
        self.categories = liveReport.categories

        for summary in liveReport.categories {
            var existingByID: [String: JunkTreeNode] = [:]
            for existing in categoryNodes[summary.category] ?? [] {
                existingByID[existing.item.id] = existing
            }
            var updatedNodes: [JunkTreeNode] = []
            for item in summary.items {
                if item.isCleanupSelectable && item.defaultSelected && !userTouchedIDs.contains(item.id) {
                    checkedItemIDs.insert(item.id)
                }
                if !item.isCleanupSelectable { checkedItemIDs.remove(item.id) }
                if let existing = existingByID[item.id] {
                    existing.item = item
                    if item.isPreviewOnly {
                        existing.children = []
                        existing.isLoaded = true
                    } else if item.cliPreview != nil {
                        existing.children = item.children.map { JunkTreeNode(item: $0, parent: existing) }
                        existing.isLoaded = true
                    } else if !item.children.isEmpty && existing.children.isEmpty {
                        existing.children = item.children.map { JunkTreeNode(item: $0, parent: existing) }
                        existing.isLoaded = true
                    }
                    updatedNodes.append(existing)
                } else {
                    updatedNodes.append(JunkTreeNode(item: item, parent: nil))
                }
            }
            categoryNodes[summary.category] = updatedNodes
        }

        if !isFinal,
           (categories.first(where: { $0.category == selectedCategory })?.items.isEmpty ?? true),
           let firstNonEmpty = categories.first(where: { !$0.items.isEmpty }) {
            selectedCategory = firstNonEmpty.category
        }
        rebuildVisibleNodes()
        categoryTable.reloadData()
        if let row = categories.firstIndex(where: { $0.category == selectedCategory }) {
            categoryTable.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        updateSummaryBar()
    }

    func stopScan() {
        cancelAllChildLoads()
        scanRefreshWorkItem?.cancel(); scanRefreshWorkItem = nil
        guard let control = scanControl else { return }
        control.cancel()
        scanControl = nil
        scanningCategoryTitle = ""
        activeScanningCategory = nil
        scanFraction = 0
        finishScanProgressVisuals(completed: false)
        flushScanUI()
        if presentationActive {
            rebuildVisibleNodes()
            categoryTable.reloadData()
            refreshStateVisibility()
            updateSummaryBar()
        }
        onStateChanged?()
        NotificationCenter.default.post(name: .finderXPetSkillScanningFinished, object: nil)
    }

    func applySearchFilter(_ text: String) {
        filterText = text
        if presentationActive { rebuildVisibleNodes() }
    }

    func syncRowHeight() {
        categoryTable.rowHeight = max(46, AppSettings.shared.listRowHeight + 18)
        itemsOutline.rowHeight = max(32, AppSettings.shared.listRowHeight + 6)
    }

    // MARK: - Tri-State Tree Selection Helpers

    private func isNodeEffectivelyChecked(_ node: JunkTreeNode) -> Bool {
        if node.isPlaceholder || !node.item.isCleanupSelectable { return false }
        var cur: JunkTreeNode? = node
        while let n = cur {
            if checkedItemIDs.contains(n.item.id) { return true }
            cur = n.parent
        }
        return false
    }

    private func hasAnyCheckedDescendant(_ node: JunkTreeNode) -> Bool {
        for child in node.children where !child.isPlaceholder {
            if checkedItemIDs.contains(child.item.id) || hasAnyCheckedDescendant(child) {
                return true
            }
        }
        return false
    }

    private func checkState(for node: JunkTreeNode) -> NSControl.StateValue {
        if node.isPlaceholder || !node.item.isCleanupSelectable { return .off }
        if isNodeEffectivelyChecked(node) { return .on }
        if hasAnyCheckedDescendant(node) { return .mixed }
        return .off
    }

    private func removeDescendantChecks(under node: JunkTreeNode) {
        for child in node.children where !child.isPlaceholder {
            checkedItemIDs.remove(child.item.id)
            removeDescendantChecks(under: child)
        }
    }

    private func promoteAncestorsIfComplete(from node: JunkTreeNode?) {
        var cur = node
        while let parent = cur {
            let realChildren = parent.children.filter { !$0.isPlaceholder && $0.item.isCleanupSelectable }
            if parent.isLoaded && !realChildren.isEmpty && realChildren.allSatisfy({ checkedItemIDs.contains($0.item.id) }) {
                for child in realChildren {
                    checkedItemIDs.remove(child.item.id)
                }
                checkedItemIDs.insert(parent.item.id)
                cur = parent.parent
            } else {
                break
            }
        }
    }

    private func setNode(_ node: JunkTreeNode, checked: Bool) {
        guard !node.isPlaceholder, node.item.isCleanupSelectable else { return }
        userTouchedIDs.insert(node.item.id)
        if checked {
            removeDescendantChecks(under: node)
            checkedItemIDs.insert(node.item.id)
            promoteAncestorsIfComplete(from: node.parent)
        } else {
            if checkedItemIDs.contains(node.item.id) {
                checkedItemIDs.remove(node.item.id)
                removeDescendantChecks(under: node)
            } else if isNodeEffectivelyChecked(node) {
                // Split down from the checked ancestor so all sibling branches remain checked except `node`.
                var chain: [JunkTreeNode] = [node]
                var cur = node.parent
                while let p = cur {
                    chain.append(p)
                    if checkedItemIDs.contains(p.item.id) { break }
                    cur = p.parent
                }
                if let checkedAncestor = chain.last, checkedItemIDs.contains(checkedAncestor.item.id) {
                    checkedItemIDs.remove(checkedAncestor.item.id)
                    // Walk top-down from checkedAncestor to node's parent
                    for i in stride(from: chain.count - 1, through: 1, by: -1) {
                        let parentNode = chain[i]
                        let excludedChild = chain[i - 1]
                        for sibling in parentNode.children where !sibling.isPlaceholder && sibling.item.isCleanupSelectable && sibling !== excludedChild {
                            checkedItemIDs.insert(sibling.item.id)
                        }
                    }
                }
            } else {
                // Was `.mixed` -> uncheck all descendants
                removeDescendantChecks(under: node)
            }
        }
    }

    private func collectCheckedNodes(in nodes: [JunkTreeNode]) -> [JunkTreeNode] {
        var result: [JunkTreeNode] = []
        func walk(_ list: [JunkTreeNode]) {
            for node in list where !node.isPlaceholder && node.item.isCleanupSelectable {
                if checkedItemIDs.contains(node.item.id) {
                    result.append(node)
                } else if !node.children.isEmpty {
                    walk(node.children)
                }
            }
        }
        walk(nodes)
        return result
    }

    private func selectedEffectiveNodes(for category: JunkCategory? = nil) -> [JunkTreeNode] {
        if let category {
            return collectCheckedNodes(in: categoryNodes[category] ?? [])
        }
        var all: [JunkTreeNode] = []
        for cat in JunkCategory.allCases {
            all.append(contentsOf: collectCheckedNodes(in: categoryNodes[cat] ?? []))
        }
        return all
    }

    #if DEBUG
    func installCLIPreviewFixture(_ items: [JunkItem], category: JunkCategory = .developerCaches) {
        showingOverviewOverride = false
        selectedCategory = category
        let report = JunkScanReport(categories: [.init(category: category, items: items)],
                                    skippedRunningApps: [], scannedAt: Date())
        applyLiveReport(report, isFinal: true)
        refreshStateVisibility()
    }
    var testCLIOutline: NSOutlineView { itemsOutline }
    var testCLISelectedIDs: Set<String> { Set(selectedEffectiveNodes().map(\.item.id)) }
    var testCLICleanEnabled: Bool { cleanSelectedBtn.isEnabled }
    var testScopedOwnerSnapshot: JunkCleanupScanner.RunningAppSnapshot?
    var testVolumeCapacityValue: String { kpiAfterFreeValueLabel.stringValue }
    var testVolumeCapacityFootnote: String { kpiAfterFreeFootLabel.stringValue }
    var testKPICards: [SpaceRoundedCardView] { [kpiSelectedCard, kpiFreeCard, kpiScanCard].compactMap { $0 } }
    var testKPIRowView: NSView { junkKPIRow }
    func testCLIRowID(_ row: Int) -> String? { (itemsOutline.item(atRow: row) as? JunkTreeNode)?.item.id }
    var testResponsiveLandingScroll: NSScrollView { landingScroll }
    var testResponsiveLandingStack: NSView? { landingStack }
    var testResponsiveCategoryRows: Int { landingPillsGrid.rowCount }
    var testResponsivePills: [NSView] { landingPillsGrid.subviews }
    var testResponsiveActionRows: Int { actionFlow.rowCount }
    var testResponsiveActionBounds: CGRect { actionFlow.bounds }
    var testResponsiveActionButtons: [NSButton] { actionFlow.subviews.compactMap { $0 as? NSButton }.filter { !$0.isHidden } }
    var testResponsiveScanButton: NSButton { rescanBtn }
    var testResponsiveOverviewButton: NSButton { backToOverviewBtn }
    var testResponsiveCleanButton: NSButton { cleanSelectedBtn }
    var testResponsiveDetailWidth: CGFloat { rightCard.bounds.width }
    var testResponsiveDetailClipWidth: CGFloat { rightScroll.contentView.bounds.width }
    var testResponsiveCategoryClipWidth: CGFloat { leftScroll.contentView.bounds.width }
    var testResponsiveCategoryTable: NSTableView { categoryTable }

    /// Drive only the real controls and cancellation state with an existing
    /// synthetic report; no filesystem scan is ever started by the fixture.
    func testBeginScanningLayoutFixture() {
        precondition(report != nil && scanControl == nil)
        scanControl = FileOperationCancellation()
        scanningCategoryTitle = L("开发工具缓存", "Developer Tool Caches")
        activeScanningCategory = .developerCaches
        scanFraction = 0.21
        beginScanProgressVisuals()
        refreshStateVisibility()
        updateSummaryBar()
    }
    #endif

    // MARK: - UI Construction

    private func setupUI() {
        setupLandingCard()
        setupResultsContainer()

        for v in [landingCard, resultsContainer] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
            let pins = [
                v.topAnchor.constraint(equalTo: topAnchor),
                v.bottomAnchor.constraint(equalTo: bottomAnchor),
                v.leadingAnchor.constraint(equalTo: leadingAnchor),
                v.trailingAnchor.constraint(equalTo: trailingAnchor)
            ]
            if v === landingCard { landingPins = pins } else { resultPins = pins }
        }
        // Hidden siblings must not contribute width to the active page.
        NSLayoutConstraint.activate(landingPins)
        resultsContainer.isHidden = true
    }

    private func setupLandingCard() {
        landingTitle.stringValue = L("准备好深度清理 Mac 了吗？", "Ready for a Deep Mac Cleanup?")
        landingTitle.font = RollingNumberLabel.makeRoundedTabularFont(size: 22, weight: .bold)
        landingTitle.alignment = .center

        landingSubtitle.stringValue = L(
            "融合安全缓存清理、项目构建产物扫描与本地 AI 模型分类；支持在右侧直接展开下钻，按模型或子目录精准勾选。",
            "Combines safe cache cleanup, project build artifact scanning, and local AI model classification with in-place drill-down."
        )
        landingSubtitle.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body)
        landingSubtitle.textColor = .secondaryLabelColor
        landingSubtitle.alignment = .center
        landingSubtitle.maximumNumberOfLines = 0
        landingSubtitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        landingTitle.lineBreakMode = .byTruncatingTail
        landingTitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        landingTitle.toolTip = landingTitle.stringValue

        landingPillsGrid.configure(leading: JunkCategory.allCases.map { makeCategoryPreviewPill($0) })

        startScanButton.target = self
        startScanButton.action = #selector(startScanClicked)
        landingMaintenanceBtn.target = self
        landingMaintenanceBtn.action = #selector(openMaintenanceClicked)

        let landingActionsRow = NSStackView(views: [startScanButton, landingMaintenanceBtn])
        landingActionsRow.orientation = .horizontal
        landingActionsRow.alignment = .centerY
        landingActionsRow.spacing = 10

        setupHistoryCard()

        let mainStack = NSStackView(views: [
            landingOrb,
            landingTitle,
            landingSubtitle,
            landingPillsGrid,
            landingActionsRow,
            historyCard
        ])
        mainStack.orientation = .vertical
        mainStack.alignment = .centerX
        mainStack.spacing = 10
        mainStack.setCustomSpacing(10, after: landingOrb)
        mainStack.setCustomSpacing(5, after: landingTitle)
        mainStack.setCustomSpacing(14, after: landingSubtitle)
        mainStack.setCustomSpacing(14, after: landingPillsGrid)
        mainStack.setCustomSpacing(18, after: landingActionsRow)
        mainStack.translatesAutoresizingMaskIntoConstraints = false

        let preferredHistoryWidth = historyCard.widthAnchor.constraint(equalTo: landingDocument.widthAnchor, multiplier: 0.88)
        preferredHistoryWidth.priority = NSLayoutConstraint.Priority(450)
        let minHistoryWidth = historyCard.widthAnchor.constraint(greaterThanOrEqualToConstant: 460)
        minHistoryWidth.priority = NSLayoutConstraint.Priority(460)

        // Keep the landing centered on generous windows; on shorter
        // windows the same content can scroll vertically instead of
        // clipping scan controls or forcing the host taller/wider.
        landingScroll.translatesAutoresizingMaskIntoConstraints = false
        landingScroll.drawsBackground = false
        landingScroll.hasVerticalScroller = true
        landingScroll.hasHorizontalScroller = false
        landingScroll.autohidesScrollers = true
        landingScroll.borderType = .noBorder
        landingScroll.documentView = landingDocument
        landingCard.addSubview(landingScroll)
        landingDocument.addSubview(mainStack)
        landingStack = mainStack
        landingScroll.onViewportChange = { [weak self] in self?.updateLandingGeometry() }

        let side = LiquidGlassTokens.Spacing.section
        NSLayoutConstraint.activate([
            landingScroll.topAnchor.constraint(equalTo: landingCard.topAnchor),
            landingScroll.bottomAnchor.constraint(equalTo: landingCard.bottomAnchor),
            landingScroll.leadingAnchor.constraint(equalTo: landingCard.leadingAnchor),
            landingScroll.trailingAnchor.constraint(equalTo: landingCard.trailingAnchor),
            mainStack.centerXAnchor.constraint(equalTo: landingDocument.centerXAnchor),
            mainStack.centerYAnchor.constraint(equalTo: landingDocument.centerYAnchor),
            mainStack.leadingAnchor.constraint(greaterThanOrEqualTo: landingDocument.leadingAnchor, constant: side),
            mainStack.trailingAnchor.constraint(lessThanOrEqualTo: landingDocument.trailingAnchor, constant: -side),
            landingPillsGrid.widthAnchor.constraint(equalTo: landingDocument.widthAnchor, constant: -side * 2),
            landingSubtitle.widthAnchor.constraint(lessThanOrEqualToConstant: 580),
            landingSubtitle.widthAnchor.constraint(lessThanOrEqualTo: landingDocument.widthAnchor, constant: -side * 2),
            preferredHistoryWidth,
            historyCard.widthAnchor.constraint(lessThanOrEqualToConstant: 780),
            historyCard.widthAnchor.constraint(lessThanOrEqualTo: landingDocument.widthAnchor, constant: -side * 2),
            minHistoryWidth
        ])
    }

    private func setupHistoryCard() {
        historyCard.translatesAutoresizingMaskIntoConstraints = false

        let headerTitle = NSTextField(labelWithString: L("清理战绩与趋势", "Cleanup Stats & Trend"))
        headerTitle.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .semibold)
        headerTitle.textColor = .labelColor

        totalCleanupsValueLabel.font = RollingNumberLabel.makeRoundedTabularFont(size: 15, weight: .bold)
        totalCleanupsValueLabel.textColor = .labelColor
        totalCleanupsValueLabel.lineBreakMode = .byTruncatingTail

        lastCleanupValueLabel.font = RollingNumberLabel.makeRoundedTabularFont(size: 14, weight: .semibold)
        lastCleanupValueLabel.textColor = .labelColor
        lastCleanupValueLabel.lineBreakMode = .byTruncatingTail

        totalFreedValueLabel.font = RollingNumberLabel.makeRoundedTabularFont(size: 26, weight: .semibold)
        let kpi1 = SpaceRoundedCardView.makeKPICard(
            title: L("累计处理量（估算）", "Processed (est.)"),
            symbol: "arrow.down.circle.fill",
            valueView: totalFreedValueLabel,
            grouped: true
        )
        let kpi2 = SpaceRoundedCardView.makeKPICard(
            title: L("累计清理", "Cleanups"),
            symbol: "sparkles",
            valueView: totalCleanupsValueLabel,
            grouped: true
        )
        let kpi3 = SpaceRoundedCardView.makeKPICard(
            title: L("最近一次", "Last Cleanup"),
            symbol: "clock.arrow.circlepath",
            valueView: lastCleanupValueLabel,
            grouped: true
        )

        for card in [kpi1, kpi2, kpi3] { makeKPITextResponsive(card) }
        let kpiRow = GroupedMetricStrip(ownSurface: false)
        kpiRow.setMetrics([kpi1, kpi2, kpi3], primaryWeight: 1.25)

        insightMessageLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        insightMessageLabel.textColor = .secondaryLabelColor
        insightMessageLabel.maximumNumberOfLines = 2
        insightMessageLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let insightRow = NSStackView(views: [insightBadge, insightMessageLabel])
        insightRow.orientation = .horizontal
        insightRow.alignment = .centerY
        insightRow.spacing = 8

        trendChartView.translatesAutoresizingMaskIntoConstraints = false

        let sep = SoftSeparatorView(axis: .horizontal)

        let vStack = NSStackView(views: [headerTitle, kpiRow, insightRow, sep, trendChartView])
        vStack.orientation = .vertical
        vStack.alignment = .leading
        vStack.spacing = 10
        vStack.translatesAutoresizingMaskIntoConstraints = false

        historyCard.addSubview(vStack)
        NSLayoutConstraint.activate([
            vStack.topAnchor.constraint(equalTo: historyCard.topAnchor, constant: 14),
            vStack.bottomAnchor.constraint(equalTo: historyCard.bottomAnchor, constant: -14),
            vStack.leadingAnchor.constraint(equalTo: historyCard.leadingAnchor, constant: 16),
            vStack.trailingAnchor.constraint(equalTo: historyCard.trailingAnchor, constant: -16),

            kpiRow.widthAnchor.constraint(equalTo: vStack.widthAnchor),
            insightRow.widthAnchor.constraint(equalTo: vStack.widthAnchor),
            sep.widthAnchor.constraint(equalTo: vStack.widthAnchor),
            trendChartView.widthAnchor.constraint(equalTo: vStack.widthAnchor),
            trendChartView.heightAnchor.constraint(equalToConstant: 112)
        ])
    }


    /// Title labels and secondary values may wrap/truncate locally instead
    /// of setting an accidental minimum width for all three equal columns.
    private func makeKPITextResponsive(_ view: NSView) {
        if let field = view as? NSTextField, !field.isEditable {
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            if !field.stringValue.isEmpty { field.toolTip = field.stringValue }
        }
        for child in view.subviews { makeKPITextResponsive(child) }
    }

    func refreshHistoryDashboard() {
        let records = JunkCleanupHistoryStore.shared.loadRecords()
        let totalBytes = records.reduce(Int64(0)) { $0 + $1.freedBytes }
        let totalItems = records.reduce(0) { $0 + $1.itemCount }

        totalFreedValueLabel.setText(totalBytes > 0 ? FileItem.formattedSize(totalBytes) : "0 B", animated: true)
        totalCleanupsValueLabel.stringValue = records.isEmpty
            ? L("0 次", "0")
            : L("\(records.count) 次 · \(totalItems) 项", "\(records.count) runs · \(totalItems) items")

        if let last = records.last {
            let whenText = DisplayFormatters.shortRelative(last.timestamp)
            lastCleanupValueLabel.stringValue = "\(FileItem.formattedSize(last.freedBytes)) · \(whenText)"
        } else {
            lastCleanupValueLabel.stringValue = "—"
        }

        totalCleanupsValueLabel.toolTip = totalCleanupsValueLabel.stringValue
        totalFreedValueLabel.toolTip = totalFreedValueLabel.stringValue
        lastCleanupValueLabel.toolTip = lastCleanupValueLabel.stringValue
        let insight = JunkCleanupHistoryStore.insight(for: records)
        insightBadge.configure(text: insight.badgeTitle, color: insight.accentColor, tooltip: nil)
        insightMessageLabel.stringValue = insight.message
        trendChartView.records = records
    }

    private func makeCategoryPreviewPill(_ cat: JunkCategory) -> NSView {
        let pill = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true)
        let icon = NSImageView()
        let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        icon.image = NSImage(systemSymbolName: cat.symbolName, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        icon.contentTintColor = .secondaryLabelColor

        let lbl = NSTextField(labelWithString: cat.title)
        lbl.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        lbl.textColor = .labelColor

        let h = NSStackView(views: [icon, lbl])
        h.orientation = .horizontal
        h.alignment = .centerY
        h.spacing = 6
        h.translatesAutoresizingMaskIntoConstraints = false
        pill.addSubview(h)
        NSLayoutConstraint.activate([
            h.topAnchor.constraint(equalTo: pill.topAnchor, constant: 5),
            h.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -5),
            h.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 10),
            h.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -10)
        ])
        return pill
    }


    /// Diagnostic before/after values use physical free blocks, not the
    /// reclaimable-space estimate displayed in the dashboard.
    private static func currentPhysicalVolumeFreeBytes() -> Int64? {
        // Same physical-available metric on the volume containing Home before and after.
        let url = FileManager.default.homeDirectoryForCurrentUser
        if let vals = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]),
           let cap = vals.volumeAvailableCapacity, cap >= 0 { return Int64(cap) }
        return nil
    }

    /// Both the maintenance toolbar and this dashboard receive the same
    /// home-volume reading. Selection and scan-progress updates do no I/O.
    func updateVolumeCapacity(_ info: VolumeCapacityInfo?) {
        kpiAfterFreeValueLabel.setText(info.map { FileItem.formattedSize($0.availableBytes) } ?? "—", animated: true)
        kpiAfterFreeFootLabel.stringValue = info?.immediateFreeText.map {
            L("主目录卷", "Home volume") + " · " + $0
        } ?? L("主目录卷 · 即时空闲未知", "Home volume · immediate free unknown")
        let tooltip = [info?.summaryText, L("移入废纸篓不会保证释放空间", "Moving to Trash does not guarantee more free space")].compactMap { $0 }.joined(separator: "\n")
        kpiAfterFreeFootLabel.toolTip = tooltip
        kpiAfterFreeValueLabel.toolTip = tooltip
        if let info, info.totalBytes > 0 {
            let freeRatio = Double(info.availableBytes) / Double(info.totalBytes)
            if freeRatio < 0.10 {
                kpiFreeCard?.setAmbientTint(.systemRed, intensity: 0.80)
            } else if freeRatio < 0.20 {
                kpiFreeCard?.setAmbientTint(.systemOrange, intensity: 0.65)
            } else {
                kpiFreeCard?.setAmbientTint(nil)
            }
        } else {
            kpiFreeCard?.setAmbientTint(nil)
        }
    }

    private func setupResultsContainer() {
        // Top 3-Card Interactive Bento KPI Grid (matches System Status dashboard cards & motion)
        let kpiCard1 = SpaceRoundedCardView.makeKPICard(
            title: L("已选项目占用（估算）", "Selected Size (est.)"),
            symbol: "sparkles",
            tint: .controlAccentColor,
            valueView: kpiSelectedValueLabel,
            footLabel: kpiSelectedFootLabel,
            grouped: false
        )
        let kpiCard2 = SpaceRoundedCardView.makeKPICard(
            title: L("当前卷可用空间", "Current Volume Free"),
            symbol: "arrow.up.right",
            valueView: kpiAfterFreeValueLabel,
            footLabel: kpiAfterFreeFootLabel,
            grouped: false
        )
        let kpiCard3 = SpaceRoundedCardView.makeKPICard(
            title: L("扫描耗时", "Scan Time"),
            symbol: "bolt.fill",
            valueView: kpiScanValueLabel,
            footLabel: kpiScanFootLabel,
            grouped: false
        )
        kpiSelectedCard = kpiCard1
        kpiFreeCard = kpiCard2
        kpiScanCard = kpiCard3
        updateVolumeCapacity(nil)

        junkKPIRow.orientation = .horizontal
        junkKPIRow.alignment = .top
        junkKPIRow.distribution = .fill
        junkKPIRow.spacing = LiquidGlassTokens.Spacing.related
        let cards = [kpiCard1, kpiCard2, kpiCard3]
        for (idx, card) in cards.enumerated() {
            makeKPITextResponsive(card)
            card.translatesAutoresizingMaskIntoConstraints = false
            card.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            junkKPIRow.addArrangedSubview(card)
            card.heightAnchor.constraint(equalTo: junkKPIRow.heightAnchor).isActive = true
            if idx > 0 {
                card.widthAnchor.constraint(equalTo: kpiCard1.widthAnchor, multiplier: 1.0 / 1.25).isActive = true
            }
        }

        // Cleanup Action Bar
        actionBar.shadow = {
            let s = NSShadow()
            s.shadowBlurRadius = 22
            s.shadowOffset = NSSize(width: 0, height: -4)
            s.shadowColor = NSColor.black.withAlphaComponent(0.24)
            return s
        }()

        scanSpinner.style = .spinning
        scanSpinner.controlSize = .small
        scanSpinner.isDisplayedWhenStopped = false
        scanSpinner.isHidden = true
        scanSpinner.translatesAutoresizingMaskIntoConstraints = false

        dockPrefixLabel.font = .systemFont(ofSize: 12, weight: .medium)
        dockPrefixLabel.textColor = .secondaryLabelColor
        dockPrefixLabel.setContentHuggingPriority(.required, for: .horizontal)

        summaryLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular)
        summaryLabel.textColor = .tertiaryLabelColor
        summaryLabel.lineBreakMode = .byTruncatingTail
        summaryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        scanProgressBar.tintColor = .controlAccentColor
        scanProgressBar.isHidden = true
        scanProgressBar.alphaValue = 0
        scanProgressBar.translatesAutoresizingMaskIntoConstraints = false

        backToOverviewBtn.target = self
        backToOverviewBtn.action = #selector(backToOverviewClicked)
        maintenanceBtn.target = self
        maintenanceBtn.action = #selector(openMaintenanceClicked)
        selectSafeBtn.target = self
        selectSafeBtn.action = #selector(selectSafeItems)
        clearChecksBtn.target = self
        clearChecksBtn.action = #selector(clearAllChecks)
        rescanBtn.target = self
        rescanBtn.action = #selector(startScanClicked)
        cleanSelectedBtn.target = self
        cleanSelectedBtn.action = #selector(cleanSelectedItems)

        actionFlow.configure(leading: [scanStatusPill, dockPrefixLabel, heroSizeLabel, selectSafeBtn, clearChecksBtn],
                             trailing: [maintenanceBtn, backToOverviewBtn, rescanBtn, cleanSelectedBtn],
                             summary: summaryLabel)
        actionBar.addSubview(actionFlow)
        actionBar.addSubview(scanProgressBar)
        NSLayoutConstraint.activate([
            actionFlow.leadingAnchor.constraint(equalTo: actionBar.leadingAnchor, constant: 14),
            actionFlow.trailingAnchor.constraint(equalTo: actionBar.trailingAnchor, constant: -14),
            actionFlow.centerYAnchor.constraint(equalTo: actionBar.centerYAnchor),

            scanProgressBar.leadingAnchor.constraint(equalTo: actionBar.leadingAnchor, constant: 14),
            scanProgressBar.trailingAnchor.constraint(equalTo: actionBar.trailingAnchor, constant: -14),
            scanProgressBar.bottomAnchor.constraint(equalTo: actionBar.bottomAnchor, constant: -1),
            scanProgressBar.heightAnchor.constraint(equalToConstant: 3)
        ])

        // Left categories table
        let catCheckCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("catCheck"))
        catCheckCol.title = ""
        catCheckCol.width = 28
        catCheckCol.minWidth = 28
        catCheckCol.maxWidth = 28
        catCheckCol.resizingMask = []

        let catNameCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("catName"))
        catNameCol.title = L("清理分类", "Categories")
        catNameCol.minWidth = 140
        catNameCol.width = 220
        catNameCol.resizingMask = [.autoresizingMask, .userResizingMask]

        let catSizeCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("catSize"))
        catSizeCol.title = L("扫描大小", "Scanned")
        catSizeCol.minWidth = 84
        catSizeCol.width = 96
        catSizeCol.resizingMask = .userResizingMask

        categoryTable.addTableColumn(catCheckCol)
        categoryTable.addTableColumn(catNameCol)
        categoryTable.addTableColumn(catSizeCol)
        categoryTable.allowsColumnResizing = false
        categoryTable.columnAutoresizingStyle = .noColumnAutoresizing
        categoryTable.intercellSpacing = NSSize(width: 6, height: 2)
        categoryTable.style = .plain
        categoryTable.rowHeight = max(46, AppSettings.shared.listRowHeight + 18)
        categoryTable.backgroundColor = .clear
        categoryTable.cornerView = NSView()
        categoryTable.dataSource = self
        categoryTable.delegate = self

        leftScroll.documentView = categoryTable
        leftScroll.onViewportWidthChange = { [weak self] in self?.adjustCategoryColumnWidths() }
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

        // Right detail header (with adaptive tinted Liquid Glass category badge)

        rightTitleLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .semibold)
        rightTitleLabel.lineBreakMode = .byTruncatingTail
        rightTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        rightSubtitleLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        rightSubtitleLabel.textColor = .secondaryLabelColor
        rightSubtitleLabel.lineBreakMode = .byTruncatingTail
        rightSubtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let rightHeaderTitles = NSStackView(views: [rightTitleLabel, rightSubtitleLabel])
        rightHeaderTitles.orientation = .vertical
        rightHeaderTitles.alignment = .leading
        rightHeaderTitles.spacing = 2
        rightHeaderTitles.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        managePurgePathsBtn.target = self
        managePurgePathsBtn.action = #selector(managePurgePathsClicked(_:))
        managePurgePathsBtn.isHidden = true
        managePurgePathsBtn.setContentHuggingPriority(.required, for: .horizontal)
        managePurgePathsBtn.setContentCompressionResistancePriority(.required, for: .horizontal)

        let headerSpacer = NSView()
        headerSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let rightHeader = NSStackView(views: [rightCategoryBadge, rightHeaderTitles, headerSpacer, managePurgePathsBtn])
        rightHeader.orientation = .horizontal
        rightHeader.alignment = .centerY
        rightHeader.spacing = 10
        rightHeader.translatesAutoresizingMaskIntoConstraints = false

        rightSeparator.translatesAutoresizingMaskIntoConstraints = false

        // Right detail outline view (in-place expandable tree)
        let itemCheckCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("itemCheck"))
        itemCheckCol.title = ""
        itemCheckCol.width = 28
        itemCheckCol.minWidth = 28
        itemCheckCol.maxWidth = 28
        itemCheckCol.resizingMask = []

        let itemNameCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("itemName"))
        itemNameCol.title = L("具体项目与路径（双击展开，⌘+双击新标签打开）", "Item & Path (Double-click to expand, ⌘+Double-click for new tab)")
        itemNameCol.minWidth = 200
        itemNameCol.width = 440
        itemNameCol.resizingMask = [.autoresizingMask, .userResizingMask]

        let itemSafetyCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("itemSafety"))
        itemSafetyCol.title = L("级别", "Safety")
        itemSafetyCol.minWidth = 76
        itemSafetyCol.width = 82
        itemSafetyCol.maxWidth = 96
        itemSafetyCol.resizingMask = .userResizingMask

        let itemSizeCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("itemSize"))
        itemSizeCol.title = L("占用大小", "Size")
        itemSizeCol.minWidth = 96
        itemSizeCol.width = 104
        itemSizeCol.maxWidth = 136
        itemSizeCol.headerCell.alignment = .right
        itemSizeCol.resizingMask = .userResizingMask

        itemsOutline.addTableColumn(itemCheckCol)
        itemsOutline.addTableColumn(itemNameCol)
        itemsOutline.addTableColumn(itemSafetyCol)
        itemsOutline.addTableColumn(itemSizeCol)
        itemsOutline.outlineTableColumn = itemNameCol
        itemsOutline.indentationPerLevel = 16
        itemsOutline.autoresizesOutlineColumn = true
        itemsOutline.allowsColumnResizing = false
        itemsOutline.columnAutoresizingStyle = .noColumnAutoresizing
        itemsOutline.intercellSpacing = NSSize(width: 6, height: 2)
        itemsOutline.style = .plain
        itemsOutline.rowHeight = max(32, AppSettings.shared.listRowHeight + 6)
        itemsOutline.backgroundColor = .clear
        itemsOutline.cornerView = NSView()
        itemsOutline.dataSource = self
        itemsOutline.delegate = self
        itemsOutline.target = self
        itemsOutline.doubleAction = #selector(itemDoubleClicked)
        itemsOutline.menuProvider = { [weak self] row in
            guard let self, let node = self.itemsOutline.item(atRow: row) as? JunkTreeNode, !node.isPlaceholder else { return nil }
            return self.buildItemContextMenu(for: node)
        }

        rightScroll.documentView = itemsOutline
        rightScroll.onViewportWidthChange = { [weak self] in self?.adjustOutlineColumnWidths() }
        rightScroll.drawsBackground = false
        rightScroll.hasVerticalScroller = true
        rightScroll.hasHorizontalScroller = false
        rightScroll.autohidesScrollers = true
        rightScroll.borderType = .noBorder
        rightScroll.translatesAutoresizingMaskIntoConstraints = false

        rightScanOrb.tintColor = .controlAccentColor
        rightScanOrb.isHidden = true
        rightScanOrb.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            rightScanOrb.widthAnchor.constraint(equalToConstant: 36),
            rightScanOrb.heightAnchor.constraint(equalToConstant: 36),
        ])

        rightEmptyLabel.font = .systemFont(ofSize: 12)
        rightEmptyLabel.textColor = .secondaryLabelColor
        rightEmptyLabel.alignment = .center
        rightEmptyLabel.translatesAutoresizingMaskIntoConstraints = false

        rightScanBar.tintColor = .controlAccentColor
        rightScanBar.isHidden = true
        rightScanBar.translatesAutoresizingMaskIntoConstraints = false

        rightEmptyStack.orientation = .vertical
        rightEmptyStack.alignment = .centerX
        rightEmptyStack.spacing = 10
        rightEmptyStack.addArrangedSubview(rightScanOrb)
        rightEmptyStack.addArrangedSubview(rightEmptyLabel)
        rightEmptyStack.addArrangedSubview(rightScanBar)
        rightEmptyStack.translatesAutoresizingMaskIntoConstraints = false

        rightCard.addSubview(rightHeader)
        rightCard.addSubview(rightSeparator)
        rightCard.addSubview(rightScroll)
        rightCard.addSubview(rightEmptyStack)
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

            rightEmptyStack.centerXAnchor.constraint(equalTo: rightCard.centerXAnchor),
            rightEmptyStack.centerYAnchor.constraint(equalTo: rightCard.centerYAnchor),
            rightEmptyStack.leadingAnchor.constraint(greaterThanOrEqualTo: rightCard.leadingAnchor, constant: 24),
            rightEmptyStack.trailingAnchor.constraint(lessThanOrEqualTo: rightCard.trailingAnchor, constant: -24),
            rightScanBar.widthAnchor.constraint(equalToConstant: 180),
            rightScanBar.heightAnchor.constraint(equalToConstant: 4)
        ])

        leftCard.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        rightCard.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.delegate = self
        splitView.addArrangedSubview(leftCard)
        splitView.addArrangedSubview(rightCard)
        splitView.setHoldingPriority(.defaultHigh, forSubviewAt: 0)
        splitView.setHoldingPriority(.defaultLow, forSubviewAt: 1)

        for v in [junkKPIRow, actionBar, splitView, scanAuraView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            resultsContainer.addSubview(v)
        }
        let barHeight = actionBar.heightAnchor.constraint(equalToConstant: 48)
        actionBarHeight = barHeight
        let kpiRowPreferredHeight = junkKPIRow.heightAnchor.constraint(equalToConstant: 108)
        kpiRowPreferredHeight.priority = .defaultHigh
        NSLayoutConstraint.activate([
            junkKPIRow.topAnchor.constraint(equalTo: resultsContainer.topAnchor),
            junkKPIRow.leadingAnchor.constraint(equalTo: resultsContainer.leadingAnchor),
            junkKPIRow.trailingAnchor.constraint(equalTo: resultsContainer.trailingAnchor),
            junkKPIRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 108),
            kpiRowPreferredHeight,

            actionBar.topAnchor.constraint(equalTo: junkKPIRow.bottomAnchor, constant: LiquidGlassTokens.Spacing.related),
            actionBar.leadingAnchor.constraint(equalTo: resultsContainer.leadingAnchor),
            actionBar.trailingAnchor.constraint(equalTo: resultsContainer.trailingAnchor),
            barHeight,

            splitView.topAnchor.constraint(equalTo: actionBar.bottomAnchor, constant: LiquidGlassTokens.Spacing.related),
            splitView.leadingAnchor.constraint(equalTo: resultsContainer.leadingAnchor),
            splitView.trailingAnchor.constraint(equalTo: resultsContainer.trailingAnchor),
            splitView.bottomAnchor.constraint(equalTo: resultsContainer.bottomAnchor),

            scanAuraView.leadingAnchor.constraint(equalTo: resultsContainer.leadingAnchor),
            scanAuraView.trailingAnchor.constraint(equalTo: resultsContainer.trailingAnchor),
            scanAuraView.bottomAnchor.constraint(equalTo: resultsContainer.bottomAnchor),
            scanAuraView.heightAnchor.constraint(equalToConstant: 44)
        ])

        setupCleaningOverlay()
    }

    private func setupCleaningOverlay() {
        cleaningBackdrop.wantsLayer = true
        cleaningBackdrop.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.50).cgColor
        cleaningBackdrop.isHidden = true
        cleaningBackdrop.alphaValue = 0
        cleaningBackdrop.translatesAutoresizingMaskIntoConstraints = false

        cleaningCard.translatesAutoresizingMaskIntoConstraints = false
        cleaningCard.wantsLayer = true
        cleaningCard.shadow = {
            let s = NSShadow()
            s.shadowBlurRadius = 30
            s.shadowOffset = NSSize(width: 0, height: -6)
            s.shadowColor = NSColor.black.withAlphaComponent(0.36)
            return s
        }()

        cleaningTitleLabel.font = RollingNumberLabel.makeRoundedTabularFont(size: 18, weight: .bold)
        cleaningTitleLabel.textColor = .labelColor
        cleaningTitleLabel.alignment = .center

        cleaningProgressBar.tintColor = .controlAccentColor
        cleaningProgressBar.isIndeterminate = false
        cleaningProgressBar.fraction = 0
        cleaningProgressBar.translatesAutoresizingMaskIntoConstraints = false

        cleaningStatsLabel.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .medium)
        cleaningStatsLabel.textColor = .secondaryLabelColor
        cleaningStatsLabel.alignment = .center

        cleaningCurrentLabel.font = .monospacedSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular)
        cleaningCurrentLabel.textColor = .tertiaryLabelColor
        cleaningCurrentLabel.alignment = .center
        cleaningCurrentLabel.lineBreakMode = .byTruncatingMiddle
        cleaningCurrentLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        cleaningCancelBtn.target = self
        cleaningCancelBtn.action = #selector(cancelCleaningClicked)

        let stack = NSStackView(views: [
            cleaningOrb,
            cleaningTitleLabel,
            cleaningFreedRollingLabel,
            cleaningProgressBar,
            cleaningStatsLabel,
            cleaningCurrentLabel,
            cleaningCancelBtn
        ])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
        stack.setCustomSpacing(14, after: cleaningOrb)
        stack.setCustomSpacing(6, after: cleaningTitleLabel)
        stack.setCustomSpacing(12, after: cleaningFreedRollingLabel)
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
            cleaningProgressBar.heightAnchor.constraint(equalToConstant: 7),
            cleaningCurrentLabel.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
    }

    override func layout() {
        super.layout()
        updateResponsiveLayout()
        applyInitialSplitRatioIfNeeded()
        adjustCategoryColumnWidths()
        adjustOutlineColumnWidths()
    }

    private func updateResponsiveLayout() {
        if !landingCard.isHidden {
            updateLandingGeometry()
        } else if !resultsContainer.isHidden {
            _ = actionFlow.updateLayout(for: max(1, bounds.width - 28))
            let targetHeight = max(48, actionFlow.requiredHeight + 22)
            if actionBarHeight?.constant != targetHeight {
                actionBarHeight?.constant = targetHeight
                needsLayout = true
            }
        }
    }

    private func updateLandingGeometry() {
        guard !landingCard.isHidden, let stack = landingStack, !updatingLandingGeometry else { return }
        let viewport = landingScroll.contentView.bounds.size
        guard viewport.width > 0, viewport.height > 0 else { return }
        updatingLandingGeometry = true
        defer { updatingLandingGeometry = false }
        let available = max(1, viewport.width - 2 * LiquidGlassTokens.Spacing.section)
        _ = landingPillsGrid.updateLayout(for: available)
        let labelWidth = min(580, available)
        if landingSubtitle.preferredMaxLayoutWidth != labelWidth {
            landingSubtitle.preferredMaxLayoutWidth = labelWidth
        }
        if landingDocument.frame.width != viewport.width {
            landingDocument.setFrameSize(NSSize(width: viewport.width, height: max(1, landingDocument.frame.height)))
        }
        let documentHeight = max(viewport.height, ceil(stack.fittingSize.height) + 24)
        let size = NSSize(width: viewport.width, height: documentHeight)
        if landingDocument.frame.size != size {
            landingDocument.setFrameSize(size)
        }
        landingDocument.layoutSubtreeIfNeeded()
    }

    private func applyInitialSplitRatioIfNeeded(force: Bool = false) {
        guard !resultsContainer.isHidden else { return }
        let w = splitView.bounds.width
        guard w > 360 else { return }
        let compact = w < 700
        let minLeft: CGFloat = compact ? 220 : 240
        let targetLeft = min(max(minLeft, round(w * 0.30)), max(minLeft, w - 420))
        let needsReset = force
            || !hasAppliedInitialSplitRatio
            || leftCard.isHidden
            || splitView.isSubviewCollapsed(leftCard)
            || leftCard.frame.width < 220
            || leftCard.frame.width > w - 380
        if needsReset {
            hasAppliedInitialSplitRatio = true
            leftCard.isHidden = false
            splitView.setPosition(targetLeft, ofDividerAt: 0)
        }
    }

    private func adjustCategoryColumnWidths() {
        MaintenanceTableColumnFit.apply(to: categoryTable, viewport: leftScroll.contentView.bounds.width,
            primaryID: "catName", primaryMinimum: 70,
            fixed: [.init(id:"catCheck",preferred:28,minimum:28),
                    .init(id:"catSize",preferred:96,minimum:84)])
    }

    private func adjustOutlineColumnWidths() {
        MaintenanceTableColumnFit.apply(to: itemsOutline, viewport: rightScroll.contentView.bounds.width,
            primaryID: "itemName", primaryMinimum: 80,
            fixed: [.init(id:"itemSafety",preferred:82,minimum:64),
                    .init(id:"itemCheck",preferred:28,minimum:28),
                    .init(id:"itemSize",preferred:104,minimum:96)])
    }

    func splitViewDidResizeSubviews(_ notification: Notification) {
        adjustCategoryColumnWidths()
        adjustOutlineColumnWidths()
    }

    func splitView(_ splitView: NSSplitView, canCollapseSubview subview: NSView) -> Bool {
        false
    }

    nonisolated func splitView(_ splitView: NSSplitView, shouldCollapseSubview subview: NSView, forDoubleClickOnDividerAt dividerIndex: Int) -> Bool {
        false
    }

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        220
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        let width = splitView.bounds.width
        if width < 700 {
            // At the declared main-window minimum reserve a readable detail
            // pane rather than letting the old divider target pinch it.
            return max(220, min(round(width * 0.45), width - 381))
        }
        return min(round(width * 0.45), max(260, width - 420))
    }

    private func refreshStateVisibility() {
        let wasShowingResults = !resultsContainer.isHidden
        let showResults = (report != nil) && !showingOverviewOverride
        if showResults != wasShowingResults {
            NSLayoutConstraint.deactivate(showResults ? landingPins : resultPins)
            landingCard.isHidden = showResults
            resultsContainer.isHidden = !showResults
            NSLayoutConstraint.activate(showResults ? resultPins : landingPins)
            needsLayout = true
        }

        if showResults && !wasShowingResults {
            hasAppliedInitialSplitRatio = false
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.resultsContainer.layoutSubtreeIfNeeded()
                self.applyInitialSplitRatioIfNeeded(force: true)
                self.adjustCategoryColumnWidths()
                self.adjustOutlineColumnWidths()
            }
        }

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
        rightCategoryBadge.configure(symbol: selectedCategory.symbolName, tint: nil, pointSize: 13.5, weight: .semibold)

        let checkedInCat = selectedEffectiveNodes(for: selectedCategory)
        let checkedBytes = checkedInCat.reduce(Int64(0)) { $0 + $1.item.bytes }
        let hasUnmeasured = checkedInCat.contains { $0.item.cliPreview?.hasUnknownReclaim == true }
        let guestBytes = checkedInCat.reduce(Int64(0)) { $0 + ($1.item.cliPreview?.guestEstimatedBytes ?? 0) }
        if checkedInCat.isEmpty {
            rightTitleLabel.stringValue = "\(selectedCategory.title)  ·  \(L("未勾选", "None Selected"))"
        } else {
            rightTitleLabel.stringValue = "\(selectedCategory.title)  ·  \(L("已选", "Selected")) " + (checkedBytes == 0 && (hasUnmeasured || guestBytes > 0) ? L("\(checkedInCat.count) 项", "\(checkedInCat.count) items") : FileItem.formattedSize(checkedBytes)) + (guestBytes > 0 ? " · VM ≈" + FileItem.formattedSize(guestBytes) : "") + (hasUnmeasured ? L(" · 含未知", " · unknown included") : "")
        }
        rightTitleLabel.toolTip = rightTitleLabel.stringValue
        rightSubtitleLabel.stringValue = selectedCategory.subtitle
        rightSubtitleLabel.toolTip = rightSubtitleLabel.stringValue
        managePurgePathsBtn.isHidden = (selectedCategory != .projectArtifacts)
    }

    private func updatePathFooter() {
        let row = itemsOutline.selectedRow
        if let node = itemsOutline.item(atRow: row) as? JunkTreeNode, !node.isPlaceholder, node.item.cliPreview == nil, (!node.item.isPreviewOnly || node.parent == nil) {
            pathFooterBar.setURL(node.item.url)
        } else {
            pathFooterBar.setPath(nil)
        }
    }

    private func nodeMatchesFilter(_ item: JunkItem, query: String) -> Bool {
        if item.name.localizedCaseInsensitiveContains(query) { return true }
        if item.url.path.localizedCaseInsensitiveContains(query) { return true }
        if item.detail.localizedCaseInsensitiveContains(query) { return true }
        if let tag = item.tagText, tag.localizedCaseInsensitiveContains(query) { return true }
        return false
    }

    private func rebuildVisibleNodes() {
        let rawRoots = categoryNodes[selectedCategory] ?? []
        filteredChildrenByNodeID.removeAll()
        var nodesToAutoExpand: [JunkTreeNode] = []

        if filterText.isEmpty {
            visibleRootNodes = rawRoots
        } else {
            let query = filterText
            var matchedRoots: [JunkTreeNode] = []
            for root in rawRoots {
                let rootMatches = nodeMatchesFilter(root.item, query: query)
                let matchingChildren = root.children.filter { !$0.isPlaceholder && nodeMatchesFilter($0.item, query: query) }
                if rootMatches {
                    matchedRoots.append(root)
                } else if !matchingChildren.isEmpty {
                    matchedRoots.append(root)
                    filteredChildrenByNodeID[root.item.id] = matchingChildren
                    nodesToAutoExpand.append(root)
                }
            }
            visibleRootNodes = matchedRoots
        }

        updateRightHeader()
        if visibleRootNodes.isEmpty {
            if isScanning {
                rightEmptyLabel.stringValue = L("正在检测此分类缓存与产物…", "Scanning items in this category…")
                rightScanOrb.isHidden = false
                rightScanOrb.isAnimating = presentationActive
                rightScanBar.isHidden = false
                if scanFraction > 0.001 {
                    rightScanBar.isIndeterminate = false
                    rightScanBar.fraction = scanFraction
                } else {
                    rightScanBar.isIndeterminate = true
                }
            } else {
                rightEmptyLabel.stringValue = rawRoots.isEmpty
                    ? L("此分类下未发现可清理项目，非常干净", "No cleanable items found in this category")
                    : L("没有匹配筛选条件的项目", "No items match your filter")
                rightScanOrb.isAnimating = false
                rightScanOrb.isHidden = true
                rightScanBar.isIndeterminate = false
                rightScanBar.isHidden = true
            }
            rightEmptyStack.isHidden = false
            rightScroll.isHidden = true
        } else {
            rightScanOrb.isAnimating = false
            rightScanOrb.isHidden = true
            rightScanBar.isIndeterminate = false
            rightScanBar.isHidden = true
            rightEmptyStack.isHidden = true
            rightScroll.isHidden = false
        }

        itemsOutline.reloadData()
        for node in nodesToAutoExpand {
            itemsOutline.expandItem(node)
        }
        updatePathFooter()
    }

    private func updateSummaryBar() {
        let allRootCount = categories.reduce(0) { $0 + $1.items.count }
        let checkedNodes = selectedEffectiveNodes()
        let checkedBytes = checkedNodes.reduce(Int64(0)) { $0 + $1.item.bytes }
        let unmeasured = checkedNodes.filter { $0.item.cliPreview?.hasUnknownReclaim == true }.count
        let guestBytes = checkedNodes.reduce(Int64(0)) { $0 + ($1.item.cliPreview?.guestEstimatedBytes ?? 0) }
        let hasNonHostEstimate = unmeasured > 0 || guestBytes > 0
        let guestSuffix = guestBytes > 0 ? L(" · 虚拟机≈", " · VM ≈") + FileItem.formattedSize(guestBytes) : ""
        let unknownSuffix = (unmeasured > 0 ? L(" · \(unmeasured) 项回收量未知", " · \(unmeasured) reclaim unknown") : "") + guestSuffix

        let skippedApps = report?.skippedRunningApps ?? []
        let skippedSuffix: String = skippedApps.isEmpty
            ? ""
            : L(" · 已保护 \(skippedApps.count) 个运行中应用", " · \(skippedApps.count) running app(s) protected")

        let snapshots = report?.localSnapshots ?? []
        let snapshotSuffix: String = snapshots.isEmpty
            ? ""
            : L(" · \(snapshots.count) 个 APFS 快照", " · \(snapshots.count) APFS snapshot(s)")

        var tooltipLines: [String] = []
        if !skippedApps.isEmpty {
            tooltipLines.append(L("已自动保护运行中的应用：", "Protected running apps: ") + skippedApps.joined(separator: ", "))
        }
        if !snapshots.isEmpty {
            tooltipLines.append(L("检测到 \(snapshots.count) 个 Time Machine APFS 本地快照（只读提示，不会自动删除）：\n", "Detected \(snapshots.count) local Time Machine APFS snapshot(s) (read-only):\n") + snapshots.prefix(6).joined(separator: "\n"))
        }
        summaryLabel.toolTip = tooltipLines.isEmpty ? nil : tooltipLines.joined(separator: "\n\n")

        let totalScannedBytes = categories.reduce(Int64(0)) { $0 + $1.totalBytes }
        let checkedCatCount = categories.filter { !selectedEffectiveNodes(for: $0.category).isEmpty }.count
        let nonEmptyCatCount = max(1, categories.filter { !$0.items.isEmpty }.count)
        // Card 1: 已选项目占用（估算）
        kpiSelectedValueLabel.textColor = checkedBytes > 0 ? .controlAccentColor : .secondaryLabelColor
        kpiSelectedValueLabel.setText(checkedBytes > 0 ? FileItem.formattedSize(checkedBytes) + (unmeasured > 0 ? "+" : "") : (hasNonHostEstimate ? "—" : "0 B"), animated: true)
        kpiSelectedCard?.setAmbientTint(checkedBytes > 0 ? .controlAccentColor : nil, intensity: 0.72)
        kpiSelectedFootLabel.stringValue = L(
            "已勾选 \(checkedCatCount) / \(nonEmptyCatCount) 个分类 · \(checkedNodes.count) 项",
            "\(checkedCatCount) / \(nonEmptyCatCount) categories · \(checkedNodes.count) items"
        ) + unknownSuffix

        // Card 3: 扫描耗时 / 实时进度
        if isScanning {
            let pct = Int(round(min(1.0, max(0.0, scanFraction)) * 100))
            kpiScanValueLabel.textColor = .controlAccentColor
            kpiScanValueLabel.setText("\(pct)%", animated: true)
            kpiScanCard?.setAmbientTint(.controlAccentColor, intensity: 0.72)
            kpiScanFootLabel.stringValue = L("正在扫描：\(scanningCategoryTitle)", "Scanning: \(scanningCategoryTitle)")
        } else {
            kpiScanValueLabel.textColor = .labelColor
            let durText = lastScanDurationSeconds > 0
                ? String(format: L("%.1f 秒", "%.1fs"), lastScanDurationSeconds)
                : L("已完成", "Done")
            kpiScanValueLabel.setText(durText, animated: true)
            kpiScanCard?.setAmbientTint(nil)
            kpiScanFootLabel.stringValue = L("共发现 \(allRootCount) 个项目\(snapshotSuffix)", "\(allRootCount) items found\(snapshotSuffix)")
        }

        // Cleanup Action Bar
        if isScanning {
            dockPrefixLabel.stringValue = L("正在发现", "Found")
            heroSizeLabel.textColor = .controlAccentColor
            heroSizeLabel.setText(FileItem.formattedSize(max(checkedBytes, totalScannedBytes)), animated: true)
            summaryLabel.stringValue = L("扫描 \(scanningCategoryTitle)…\(skippedSuffix)", "Scanning \(scanningCategoryTitle)…\(skippedSuffix)")
            let pillText = scanningCategoryTitle.isEmpty
                ? L("正在扫描…", "Scanning…")
                : L("正在扫描：\(scanningCategoryTitle)…", "Scanning: \(scanningCategoryTitle)…")
            if scanStatusPill.isScanning {
                scanStatusPill.updateStatus(pillText)
            } else if presentationActive {
                scanStatusPill.startScanning(text: pillText, tintColor: .controlAccentColor)
            }
        } else if checkedNodes.isEmpty {
            dockPrefixLabel.stringValue = L("已选处理量（估算）", "Selected (est.)")
            heroSizeLabel.textColor = .secondaryLabelColor
            heroSizeLabel.setText("0 B", animated: true)
            summaryLabel.stringValue = L("请勾选左侧分类或右侧目录项\(skippedSuffix)", "Select categories or items to clean\(skippedSuffix)")
        } else {
            dockPrefixLabel.stringValue = L("已选处理量（估算）", "Selected (est.)")
            heroSizeLabel.textColor = .controlAccentColor
            heroSizeLabel.setText(checkedBytes == 0 && hasNonHostEstimate ? "—" : FileItem.formattedSize(checkedBytes) + (unmeasured > 0 ? "+" : ""), animated: true)
            summaryLabel.stringValue = "\(unknownSuffix)\(skippedSuffix)\(snapshotSuffix)".trimmingCharacters(in: CharacterSet(charactersIn: " ·"))
        }
        let busy = isScanning || isCleaning
        dockPrefixLabel.isHidden = !busy
        heroSizeLabel.isHidden = !busy
        clearChecksBtn.isHidden = checkedNodes.isEmpty || busy
        selectSafeBtn.isEnabled = !busy
        rescanBtn.isEnabled = !isCleaning
        backToOverviewBtn.isEnabled = !busy
        cleanSelectedBtn.isEnabled = !checkedNodes.isEmpty && !busy
        cleanSelectedBtn.title = isCleaning
            ? L("清理中…", "Cleaning…")
            : (checkedNodes.isEmpty
                ? L("立即安全清理", "Clean Safely")
                : (hasNonHostEstimate && checkedBytes == 0
                   ? L("清理所选 \(checkedNodes.count) 项", "Clean \(checkedNodes.count) selected")
                   : L("立即安全清理 (\(FileItem.formattedSize(checkedBytes))\(unmeasured > 0 ? "+" : ""))", "Clean Safely (\(FileItem.formattedSize(checkedBytes))\(unmeasured > 0 ? "+" : ""))")))
        let existingTooltip = summaryLabel.toolTip
        if !summaryLabel.stringValue.isEmpty {
            summaryLabel.toolTip = ([summaryLabel.stringValue] + (existingTooltip.map { [$0] } ?? [])).joined(separator: "\n\n")
        }
        needsLayout = true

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

    @objc private func openMaintenanceClicked() {
        SystemMaintenanceSheetController.present(from: window)
    }

    @objc private func selectSafeItems() {
        checkedItemIDs.removeAll()
        for cat in JunkCategory.allCases {
            for node in categoryNodes[cat] ?? [] where node.item.isCleanupSelectable && node.item.safety == .safe && node.item.defaultSelected {
                checkedItemIDs.insert(node.item.id)
            }
        }
        categoryTable.reloadData()
        itemsOutline.reloadData()
        updateRightHeader()
        updateSummaryBar()
    }

    @objc private func clearAllChecks() {
        checkedItemIDs.removeAll()
        categoryTable.reloadData()
        itemsOutline.reloadData()
        updateRightHeader()
        updateSummaryBar()
    }

    @objc private func categoryCheckToggled(_ sender: NSButton) {
        let row = categoryTable.row(for: sender)
        guard categories.indices.contains(row) else { return }
        let cat = categories[row].category
        let roots = categoryNodes[cat] ?? []
        let shouldCheck = (sender.state == .on)
        for root in roots {
            setNode(root, checked: shouldCheck)
        }
        categoryTable.reloadData()
        itemsOutline.reloadData()
        updateRightHeader()
        updateSummaryBar()
    }

    @objc private func itemCheckToggled(_ sender: NSButton) {
        let row = itemsOutline.row(for: sender)
        guard let node = itemsOutline.item(atRow: row) as? JunkTreeNode, !node.isPlaceholder else { return }
        let currentState = checkState(for: node)
        let nextChecked = (currentState != .on)
        setNode(node, checked: nextChecked)
        itemsOutline.reloadData()
        categoryTable.reloadData()
        updateRightHeader()
        updateSummaryBar()
    }

    @objc private func itemDoubleClicked() {
        let row = itemsOutline.clickedRow
        guard let node = itemsOutline.item(atRow: row) as? JunkTreeNode, !node.isPlaceholder else { return }
        if (node.item.isPreviewOnly && node.parent != nil) || (node.item.cliPreview != nil && !node.item.isExpandable) {
            presentCLIPreview(node)
            return
        }
        let openInTabRequested = NSEvent.modifierFlags.contains(.command) && node.item.cliPreview == nil
        if openInTabRequested || !node.item.isExpandable {
            onOpenInNewTab?(node.item.url.deletingLastPathComponent(), [node.item.url])
            return
        }
        if itemsOutline.isItemExpanded(node) {
            itemsOutline.collapseItem(node)
        } else {
            itemsOutline.expandItem(node)
        }
    }

    @objc private func managePurgePathsClicked(_ sender: NSButton) {
        let menu = NSMenu()
        let effectiveRoots = JunkCleanupScanner.discoverPurgeSearchRoots()
        let infoHeader = NSMenuItem(
            title: L("当前已扫描 \(effectiveRoots.count) 个项目根目录（自动发现 + 自定义）", "Scanning \(effectiveRoots.count) project roots (auto + custom)"),
            action: nil,
            keyEquivalent: ""
        )
        infoHeader.isEnabled = false
        menu.addItem(infoHeader)

        let addItem = NSMenuItem(
            title: L("添加自定义项目目录…", "Add Custom Project Folder…"),
            action: #selector(addCustomPurgePathAction),
            keyEquivalent: ""
        )
        addItem.target = self
        menu.addItem(addItem)

        let customPaths = AppSettings.shared.customPurgePaths
        if !customPaths.isEmpty {
            menu.addItem(.separator())
            let customHeader = NSMenuItem(
                title: L("自定义目录（点击移除）", "Custom Folders (Click to Remove)"),
                action: nil,
                keyEquivalent: ""
            )
            customHeader.isEnabled = false
            menu.addItem(customHeader)
            for path in customPaths {
                let shortPath = (path as NSString).abbreviatingWithTildeInPath
                let item = NSMenuItem(
                    title: "✕  \(shortPath)",
                    action: #selector(removeCustomPurgePathAction(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = path
                menu.addItem(item)
            }
        }

        if !effectiveRoots.isEmpty {
            menu.addItem(.separator())
            let previewHeader = NSMenuItem(
                title: L("已生效的根目录预览", "Active Root Preview"),
                action: nil,
                keyEquivalent: ""
            )
            previewHeader.isEnabled = false
            menu.addItem(previewHeader)
            for root in effectiveRoots.prefix(10) {
                let shortRoot = (root as NSString).abbreviatingWithTildeInPath
                let rItem = NSMenuItem(title: "  \(shortRoot)", action: nil, keyEquivalent: "")
                rItem.isEnabled = false
                menu.addItem(rItem)
            }
        }

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func addCustomPurgePathAction() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = L("添加扫描目录", "Add Scan Folder")
        panel.message = L("选择包含代码仓库的目录，用于扫描可清理的项目构建产物", "Choose folders containing code repositories to scan for build artifacts")
        let handler: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard let self, resp == .OK else { return }
            for url in panel.urls {
                AppSettings.shared.addCustomPurgePath(url.path)
            }
            if !self.isScanning && !self.isCleaning {
                self.startScan()
            }
        }
        if let win = window {
            panel.beginSheetModal(for: win, completionHandler: handler)
        } else {
            handler(panel.runModal())
        }
    }

    @objc private func removeCustomPurgePathAction(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        AppSettings.shared.removeCustomPurgePath(path)
        if !isScanning && !isCleaning {
            startScan()
        }
    }

    private func buildItemContextMenu(for node: JunkTreeNode) -> NSMenu {
        let menu = NSMenu()
        if node.item.cliPreview != nil || (node.item.isPreviewOnly && node.parent != nil) {
            let preview = NSMenuItem(title: L("查看清理预览", "View Cleanup Preview"), action: #selector(contextCLIPreview(_:)), keyEquivalent: "")
            preview.target = self
            preview.representedObject = node
            menu.addItem(preview)
            return menu
        }
        if node.item.isExpandable {
            let expanded = itemsOutline.isItemExpanded(node)
            let toggle = NSMenuItem(
                title: expanded ? L("折叠子项", "Collapse") : L("展开子项", "Expand"),
                action: #selector(contextToggleExpand(_:)),
                keyEquivalent: ""
            )
            toggle.target = self
            toggle.representedObject = node
            menu.addItem(toggle)
            menu.addItem(.separator())
        }

        let reveal = NSMenuItem(title: L("在新标签页中定位", "Reveal in New Tab"), action: #selector(contextReveal(_:)), keyEquivalent: "")
        reveal.target = self
        reveal.representedObject = node
        menu.addItem(reveal)

        let copyPath = NSMenuItem(title: L("复制路径", "Copy Path"), action: #selector(contextCopyPath(_:)), keyEquivalent: "")
        copyPath.target = self
        copyPath.representedObject = node
        menu.addItem(copyPath)

        if node.parent == nil {
            menu.addItem(.separator())
            let ignore = NSMenuItem(title: L("加入白名单（不再扫描）", "Add to Whitelist (Ignore)"), action: #selector(contextIgnore(_:)), keyEquivalent: "")
            ignore.target = self
            ignore.representedObject = node
            menu.addItem(ignore)
        }
        return menu
    }

    @objc private func contextCLIPreview(_ sender: NSMenuItem) {
        guard let node = sender.representedObject as? JunkTreeNode else { return }
        presentCLIPreview(node)
    }

    private func presentCLIPreview(_ node: JunkTreeNode) {
        let target = node.item.isPreviewOnly ? node.parent : node
        guard let item = target?.item, let preview = item.cliPreview else { return }
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = item.name + " · " + preview.summaryText
        alert.informativeText = preview.statusText + "\n" + preview.explanation
        if !preview.entries.isEmpty {
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 500, height: min(240, max(80, preview.entries.count * 18))))
            scroll.hasVerticalScroller = true
            scroll.borderType = .bezelBorder
            let text = NSTextView(frame: scroll.bounds)
            text.isEditable = false
            text.isSelectable = true
            text.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
            text.textColor = .labelColor
            text.textContainerInset = NSSize(width: 8, height: 8)
            text.isVerticallyResizable = true
            text.autoresizingMask = [.width]
            text.string = preview.entries.map { entry in
                (entry.bytes.map { FileItem.formattedSize($0) } ?? "—") + "  " + entry.label
            }.joined(separator: "\n")
            scroll.documentView = text
            alert.accessoryView = scroll
        }
        alert.addButton(withTitle: L("关闭", "Close"))
        if let window { alert.beginSheetModal(for: window) }
        else { alert.runModal() }
    }

    @objc private func contextToggleExpand(_ sender: NSMenuItem) {
        guard let node = sender.representedObject as? JunkTreeNode else { return }
        if itemsOutline.isItemExpanded(node) {
            itemsOutline.collapseItem(node)
        } else {
            itemsOutline.expandItem(node)
        }
    }

    @objc private func contextReveal(_ sender: NSMenuItem) {
        guard let node = sender.representedObject as? JunkTreeNode else { return }
        onOpenInNewTab?(node.item.url.deletingLastPathComponent(), [node.item.url])
    }

    @objc private func contextCopyPath(_ sender: NSMenuItem) {
        guard let node = sender.representedObject as? JunkTreeNode else { return }
        FileOperations.copyPathsToPasteboard([node.item.url], namesOnly: false)
    }

    @objc private func contextIgnore(_ sender: NSMenuItem) {
        guard let node = sender.representedObject as? JunkTreeNode else { return }
        let item = node.item
        AppSettings.shared.addIgnoredJunkPath(item.url.path)
        setNode(node, checked: false)
        for i in categories.indices {
            categories[i].items.removeAll { $0.id == item.id }
        }
        categoryNodes[item.category]?.removeAll { $0.item.id == item.id }
        rebuildVisibleNodes()
        categoryTable.reloadData()
        updateSummaryBar()
    }

    @objc private func cancelCleaningClicked() {
        cleanControl?.cancel()
        cleaningCancelBtn.isEnabled = false
        cleaningTitleLabel.stringValue = L("正在停止清理…", "Stopping Cleanup…")
    }

    private func showCleaningOverlay(totalCount: Int, totalBytes: Int64) {
        preCleanFreeBytes = Self.currentPhysicalVolumeFreeBytes()
        cleaningOrb.configure(symbol: "sparkles", primaryTint: .controlAccentColor, secondaryTint: .secondaryLabelColor, isSpinning: true)
        cleaningTitleLabel.textColor = .labelColor
        cleaningTitleLabel.stringValue = L("正在处理所选项目（处理量估算）…", "Processing selected items (estimated size)…")
        cleaningFreedRollingLabel.textColor = .controlAccentColor
        cleaningFreedRollingLabel.setText("0 B", animated: false)
        cleaningProgressBar.isIndeterminate = false
        cleaningProgressBar.fraction = 0
        scanAuraView.setState(.running)
        cleaningStatsLabel.stringValue = L(
            "0 / \(totalCount) 项 · 选定占用估算 \(FileItem.formattedSize(totalBytes))",
            "0 / \(totalCount) items · Selected estimate \(FileItem.formattedSize(totalBytes))"
        )
        cleaningCurrentLabel.stringValue = L("正在准备清理任务…", "Preparing cleanup…")
        cleaningCurrentLabel.toolTip = nil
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
        let frac = totalCount > 0 ? Double(doneCount) / Double(totalCount) : 0
        cleaningProgressBar.fraction = min(1.0, max(0.0, frac))
        cleaningFreedRollingLabel.textColor = .controlAccentColor
        cleaningFreedRollingLabel.setText(FileItem.formattedSize(freedBytes), animated: true)
        cleaningStatsLabel.stringValue = L(
            "\(doneCount) / \(totalCount) 项 · 选定占用估算 \(FileItem.formattedSize(totalBytes))",
            "\(doneCount) / \(totalCount) items · Selected estimate \(FileItem.formattedSize(totalBytes))"
        )
        cleaningCurrentLabel.stringValue = L("正在处理：\(currentName)", "Cleaning: \(currentName)")
        heroSizeLabel.setText(FileItem.formattedSize(freedBytes), animated: true)
        summaryLabel.stringValue = L(
            "正在清理 (\(doneCount)/\(totalCount))…",
            "Cleaning (\(doneCount)/\(totalCount))…"
        )
    }

    private func finishCleaningOverlay(result: JunkCleanupPresentationResult, completion: @escaping () -> Void) {
        let normalCompletion = result.allSucceeded || result.nothingToClean
        let doneTint: NSColor = result.allSucceeded ? .systemGreen : (result.nothingToClean ? .secondaryLabelColor : .systemOrange)
        cleaningOrb.configure(symbol: normalCompletion ? "checkmark.circle.fill" : "exclamationmark.circle.fill",
                              primaryTint: doneTint, secondaryTint: normalCompletion ? .systemTeal : .systemYellow,
                              isSpinning: false)
        cleaningCancelBtn.isHidden = true
        cleaningProgressBar.fraction = result.total > 0 ? Double(result.attempted) / Double(result.total) : 0
        cleaningProgressBar.wake()
        cleaningTitleLabel.textColor = doneTint
        cleaningTitleLabel.stringValue = result.title
        cleaningFreedRollingLabel.textColor = doneTint
        cleaningFreedRollingLabel.setText(result.estimatedProcessedText, animated: true)
        scanAuraView.setState(result.allSucceeded ? .completed : .idle)
        cleaningStatsLabel.stringValue = result.feedbackDetail
        cleaningCurrentLabel.stringValue = result.estimatedProcessedCaption
        cleaningCurrentLabel.toolTip = nil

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
        let targetNodes = selectedEffectiveNodes()
        let targets = targetNodes.map(\.item)
        guard !targets.isEmpty else { return }

        let liveOwners: JunkCleanupScanner.RunningAppSnapshot
        #if DEBUG
        liveOwners = testScopedOwnerSnapshot ?? JunkCleanupScanner.RunningAppSnapshot.capture()
        #else
        liveOwners = JunkCleanupScanner.RunningAppSnapshot.capture()
        #endif
        let activeOwners = JunkCleanupScanner.activeScopedCacheOwners(in: targets, runningApps: liveOwners)
        if !activeOwners.isEmpty {
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = L("请先退出相关应用", "Quit related apps first")
            alert.informativeText = L("下列应用仍在运行：\(activeOwners.joined(separator: "、"))。已勾选项目保持不变，退出这些应用后再次点击清理（不会自动关闭应用）。",
                "Still running: \(activeOwners.joined(separator: ", ")). Your selection is retained; quit these apps and click Clean again. Apps will not be closed automatically.")
            alert.addButton(withTitle: L("好的", "OK"))
            if let window { alert.beginSheetModal(for: window) }
            else { alert.runModal() }
            return
        }

        let cacheNotice = targets.contains(where: \.isScopedCacheLeaf)
            ? L("\n清理前会重新检测应用、后台进程、缓存占用与路径；无法确认时跳过。", "\nApp, background process, cache use and path are checked again before cleanup; unverified items are skipped.")
            : ""
        let totalBytes = targets.reduce(Int64(0)) { $0 + $1.bytes }
        let hasDirectEmpty = targets.contains { $0.cleanupStrategy == .emptyDirectoryContents }
        let hasCLICleanup = targets.contains {
            if case .runCLICleanup = $0.cleanupStrategy { return true }
            return false
        }
        let hasSharedBlobReclaim = targets.contains {
            switch $0.cleanupStrategy {
            case .ollamaManifest, .huggingFaceRepo, .huggingFaceOrphanBlobs: return true
            default: return false
            }
        }
        let hasTrashTargets = targets.contains {
            switch $0.cleanupStrategy {
            case .trashURL, .trashOldFiles, .trashFileList: return true
            default: return false
            }
        }

        let messageText = L(
            "确定要清理所选的 \(targets.count) 项垃圾吗？",
            "Clean \(targets.count) selected junk item(s)?"
        )
        let cliLabels = targets.compactMap { item -> String? in
            guard let preview = item.cliPreview else { return nil }
            return "• " + item.name + " · " + preview.summaryText + " (" + preview.statusText + ")"
        }
        let cliNotice = hasCLICleanup
            ? L("以下所选 CLI 操作将由各工具直接执行，无法通过废纸篓还原；占用上限不是释放承诺。", "Selected owner-tool commands run directly and cannot be restored from Trash; allocation bounds are not a reclamation promise.") + "\n" + cliLabels.joined(separator: "\n")
            : ""
        let informativeText: String
        if hasDirectEmpty && (hasTrashTargets || hasSharedBlobReclaim) {
            informativeText = L(
                "选定占用估算约 \(FileItem.formattedSize(totalBytes))。普通缓存、构建产物与模型（含未被引用的共享权重块）将移入废纸篓（可还原），系统废纸篓将被永久清空。\(cliNotice)",
                "Selected allocation estimate: \(FileItem.formattedSize(totalBytes)); actual capacity change is unknown. Caches, artifacts & models move to Trash; Trash contents will be permanently emptied. \(cliNotice)"
            )
        } else if hasDirectEmpty {
            informativeText = L(
                "选定占用估算约 \(FileItem.formattedSize(totalBytes))。系统废纸篓中的文件将被永久清空，无法撤销。\(cliNotice)",
                "Selected allocation estimate: \(FileItem.formattedSize(totalBytes)); actual capacity change is unknown. Files in Trash will be permanently deleted. \(cliNotice)"
            )
        } else if hasCLICleanup && !hasTrashTargets && !hasSharedBlobReclaim {
            informativeText = cliNotice
        } else if hasSharedBlobReclaim {
            informativeText = L(
                "选定占用估算约 \(FileItem.formattedSize(totalBytes))。所选模型及其不再被其他模型引用的共享权重块将安全移入废纸篓，不影响其他共用权重的模型。\(cliNotice)",
                "Selected allocation estimate: \(FileItem.formattedSize(totalBytes)); actual capacity change is unknown. Selected models and their unreferenced shared blobs move to Trash safely. \(cliNotice)"
            )
        } else {
            informativeText = L(
                "选定占用估算约 \(FileItem.formattedSize(totalBytes))。所选项目将安全移入系统废纸篓，可随时在废纸篓中还原。\(cliNotice)",
                "An estimated \(FileItem.formattedSize(totalBytes)) is selected to move to Trash; available capacity may not increase. Files can be restored. \(cliNotice)"
            )
        }

        AlertPresenter.confirmTrash(
            messageText: messageText,
            informativeText: informativeText + cacheNotice,
            in: window,
            alwaysConfirm: hasDirectEmpty || hasCLICleanup
        ) { [weak self] in
            guard let self else { return }
            self.runAsyncCleanup(targets: targets, totalBytes: totalBytes)
        }
    }

    private func runAsyncCleanup(targets: [JunkItem], totalBytes: Int64) {
        let control = FileOperationCancellation()
        cleanControl = control
        lastCompletionFeedback = nil
        updateSummaryBar()
        onStateChanged?()
        showCleaningOverlay(totalCount: targets.count, totalBytes: totalBytes)
        let liveRunningApps = JunkCleanupScanner.RunningAppSnapshot.capture()
        let startedAt = Date()
        let startMemMB = DebugLog.isEnabled ? DebugLog.currentFootprintMB() : 0
        DebugLog.info("JunkClean", "Starting async cleanup: items=\(targets.count), totalBytes=\(totalBytes)")

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let fm = FileManager()
            let activeProcessCommands = JunkCleanupScanner.captureActiveProcessCommands()
            var removedIDs = Set<String>()
            var partialUpdates: [String: (remainingBytes: Int64, remainingFiles: Int)] = [:]
            var categoryFreed: [JunkCategory: Int64] = [:]
            var freedBytes: Int64 = 0
            var trashedBytes: Int64 = 0, removedBytes: Int64 = 0
            var cliCompleted = 0, noChange = 0, verificationLimited = 0, attempted = 0, failedTargets = 0, interruptedTargets = 0
            var errors: [String] = []
            var skippedMessages: [String] = []
            var affectedDirs = Set<URL>()
            let totalCount = targets.count

            for (idx, item) in targets.enumerated() {
                if control.isCancelled { break }
                attempted += 1
                let bytesBeforeTarget = freedBytes
                let errorsBeforeTarget = errors.count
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

                // P0 Pre-Delete Re-Validation: dev/ino, symlink, protected path, cloud root, live running apps, lsof
                let currentCommands: [String]
                let currentApps: JunkCleanupScanner.RunningAppSnapshot
                if case .runCLICleanup = item.cleanupStrategy {
                    currentCommands = JunkCleanupScanner.captureActiveProcessCommands()
                    currentApps = JunkCleanupScanner.RunningAppSnapshot.capture()
                } else if item.isScopedCacheLeaf {
                    currentCommands = JunkCleanupScanner.captureActiveProcessCommands()
                    currentApps = JunkCleanupScanner.RunningAppSnapshot.capture()
                } else {
                    currentCommands = activeProcessCommands
                    currentApps = liveRunningApps
                }
                if case .skipped(let reason) = JunkCleanupScanner.validateBeforeCleanup(
                    item: item,
                    runningApps: currentApps,
                    activeProcessCommands: currentCommands,
                    control: control
                ) {
                    DebugLog.warn("JunkClean", "Skipped [\(item.category.rawValue)] reason=\(reason) path=\(item.url.path)")
                    skippedMessages.append("\(item.name): \(reason)")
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
                    continue
                }

                switch item.cleanupStrategy {
                case .emptyDirectoryContents:
                    let res = Self.emptyDirectoryContents(at: item.url, fm: fm, control: control)
                    if res.failedCount == 0 && !control.isCancelled && (res.deletedCount > 0 || res.wasEmpty) {
                        removedIDs.insert(item.id)
                        let freed = max(0, res.freedBytes)
                        if res.deletedCount == 0 { noChange += 1 }
                        freedBytes += freed
                        categoryFreed[item.category, default: 0] += freed
                        affectedDirs.insert(item.url)
                        DebugLog.info("JunkClean", "Cleaned [\(item.category.rawValue)] strategy=emptyDir bytes=\(freed) path=\(item.url.path)")
                    } else if res.deletedCount > 0 {
                        let actualFreed = min(max(0, item.bytes), res.freedBytes)
                        freedBytes += actualFreed
                        categoryFreed[item.category, default: 0] += actualFreed
                        partialUpdates[item.id] = (
                            remainingBytes: max(0, item.bytes - actualFreed),
                            remainingFiles: max(1, res.failedCount)
                        )
                        affectedDirs.insert(item.url)
                        DebugLog.warn("JunkClean", "Partial [\(item.category.rawValue)] strategy=emptyDir bytes=\(actualFreed) deleted=\(res.deletedCount) failed=\(res.failedCount) path=\(item.url.path)")
                        if res.failedCount > 0 && !control.isCancelled {
                            errors.append("\(item.name): \(L("已删除 \(res.deletedCount) 项，仍有 \(res.failedCount) 项无法删除", "Deleted \(res.deletedCount), \(res.failedCount) item(s) couldn’t be removed"))")
                        }
                    } else if !control.isCancelled {
                        DebugLog.warn("JunkClean", "Failed [\(item.category.rawValue)] strategy=emptyDir path=\(item.url.path)")
                        errors.append("\(item.name): \(L("无法清空目录内容", "Couldn’t empty folder"))")
                    }

                case .trashOldFiles(let olderThanDays):
                    let res = JunkCleanupScanner.cleanOldFiles(
                        in: item.url,
                        olderThanDays: olderThanDays,
                        fm: fm,
                        control: control
                    )
                    if res.failedCount == 0 && !control.isCancelled {
                        removedIDs.insert(item.id)
                        let freed = max(0, res.freedBytes)
                        if res.deletedCount == 0 { noChange += 1 }
                        freedBytes += freed
                        categoryFreed[item.category, default: 0] += freed
                        if res.deletedCount > 0 { affectedDirs.insert(item.url) }
                        DebugLog.info("JunkClean", "Cleaned [\(item.category.rawValue)] strategy=trashOldFiles(\(olderThanDays)d) deleted=\(res.deletedCount) bytes=\(freed) path=\(item.url.path)")
                    } else if res.deletedCount > 0 {
                        let actualFreed = min(max(0, item.bytes), res.freedBytes)
                        freedBytes += actualFreed
                        categoryFreed[item.category, default: 0] += actualFreed
                        partialUpdates[item.id] = (
                            remainingBytes: max(0, item.bytes - actualFreed),
                            remainingFiles: max(1, res.failedCount)
                        )
                        affectedDirs.insert(item.url)
                        DebugLog.warn("JunkClean", "Partial [\(item.category.rawValue)] strategy=trashOldFiles(\(olderThanDays)d) deleted=\(res.deletedCount) failed=\(res.failedCount) path=\(item.url.path)")
                        if res.failedCount > 0 && !control.isCancelled {
                            errors.append("\(item.name): \(L("已移入废纸篓 \(res.deletedCount) 个旧文件，仍有 \(res.failedCount) 个无法移除", "Trashed \(res.deletedCount) old file(s), \(res.failedCount) failed"))")
                        }
                    } else if !control.isCancelled {
                        DebugLog.warn("JunkClean", "Failed [\(item.category.rawValue)] strategy=trashOldFiles(\(olderThanDays)d) failed=\(res.failedCount) path=\(item.url.path)")
                        errors.append("\(item.name): \(L("无法移入废纸篓（\(res.failedCount) 个文件清理失败）", "Couldn't trash \(res.failedCount) old file(s)"))")
                    }

                case .trashFileList(let urls):
                    let res = JunkCleanupScanner.cleanFileList(urls, fm: fm, control: control)
                    if res.failedCount == 0 && !control.isCancelled {
                        removedIDs.insert(item.id)
                        let freed = max(0, res.freedBytes)
                        if res.deletedCount == 0 { noChange += 1 }
                        freedBytes += freed
                        categoryFreed[item.category, default: 0] += freed
                        if res.deletedCount > 0 { affectedDirs.insert(item.url) }
                        DebugLog.info("JunkClean", "Cleaned [\(item.category.rawValue)] strategy=trashFileList deleted=\(res.deletedCount) bytes=\(freed) path=\(item.url.path)")
                    } else if res.deletedCount > 0 {
                        let actualFreed = min(max(0, item.bytes), res.freedBytes)
                        freedBytes += actualFreed
                        categoryFreed[item.category, default: 0] += actualFreed
                        partialUpdates[item.id] = (
                            remainingBytes: max(0, item.bytes - actualFreed),
                            remainingFiles: max(1, res.failedCount)
                        )
                        affectedDirs.insert(item.url)
                        DebugLog.warn("JunkClean", "Partial [\(item.category.rawValue)] strategy=trashFileList deleted=\(res.deletedCount) failed=\(res.failedCount) path=\(item.url.path)")
                        if res.failedCount > 0 && !control.isCancelled {
                            errors.append("\(item.name): \(L("已清理 \(res.deletedCount) 个文件，仍有 \(res.failedCount) 个无法移除", "Cleaned \(res.deletedCount) file(s), \(res.failedCount) failed"))")
                        }
                    } else if !control.isCancelled {
                        DebugLog.warn("JunkClean", "Failed [\(item.category.rawValue)] strategy=trashFileList failed=\(res.failedCount) path=\(item.url.path)")
                        errors.append("\(item.name): \(L("无法移入废纸篓（\(res.failedCount) 个文件清理失败）", "Couldn't trash \(res.failedCount) file(s)"))")
                    }

                case .runCLICleanup(let tool):
                    let res = JunkCleanupScanner.runCLICleanupTool(tool, expected: item.cliPreview,
                                                                   binary: item.url.path, control: control)
                    if res.success {
                        removedIDs.insert(item.id)
                        cliCompleted += 1
                        let reported = max(0, res.reportedBytes ?? 0)
                        freedBytes += reported
                        categoryFreed[item.category, default: 0] += reported
                        DebugLog.info("JunkClean", "Cleaned [\(item.category.rawValue)] strategy=cli(\(tool.rawValue)) toolReportedBytes=\(res.reportedBytes.map(String.init) ?? "unknown")")
                    } else if !res.cancelled {
                        DebugLog.warn("JunkClean", "Failed [\(item.category.rawValue)] strategy=cli(\(tool.rawValue))")
                        errors.append("\(item.name): \(res.summary)")
                    }

                case .ollamaManifest(let manifestURL, let modelsRootURL):
                    do {
                        let reclaimed = try JunkCleanupScanner.cleanOllamaModel(
                            manifestURL: manifestURL,
                            modelsRootURL: modelsRootURL,
                            fm: fm
                        )
                        removedIDs.insert(item.id)
                        let freed = max(0, reclaimed)
                        verificationLimited += 1
                        freedBytes += freed
                        categoryFreed[item.category, default: 0] += freed
                        affectedDirs.insert(modelsRootURL)
                        DebugLog.info("JunkClean", "Cleaned [\(item.category.rawValue)] strategy=ollamaModel bytes=\(freed) path=\(manifestURL.path)")
                    } catch {
                        DebugLog.warn("JunkClean", "Failed [\(item.category.rawValue)] strategy=ollamaModel path=\(manifestURL.path) error=\(error.localizedDescription)")
                        errors.append("\(item.name): \(error.localizedDescription)")
                    }

                case .huggingFaceRepo(let repoURL, let hubRootURL):
                    do {
                        let reclaimed = try JunkCleanupScanner.cleanHuggingFaceRepo(
                            repoURL: repoURL,
                            hubRootURL: hubRootURL,
                            fm: fm
                        )
                        removedIDs.insert(item.id)
                        let freed = max(0, reclaimed)
                        verificationLimited += 1
                        freedBytes += freed
                        categoryFreed[item.category, default: 0] += freed
                        affectedDirs.insert(hubRootURL)
                        DebugLog.info("JunkClean", "Cleaned [\(item.category.rawValue)] strategy=hfRepo bytes=\(freed) path=\(repoURL.path)")
                    } catch {
                        DebugLog.warn("JunkClean", "Failed [\(item.category.rawValue)] strategy=hfRepo path=\(repoURL.path) error=\(error.localizedDescription)")
                        errors.append("\(item.name): \(error.localizedDescription)")
                    }

                case .huggingFaceOrphanBlobs(let hubRootURL):
                    do {
                        let reclaimed = try JunkCleanupScanner.cleanHuggingFaceOrphanBlobs(
                            hubRootURL: hubRootURL,
                            fm: fm
                        )
                        removedIDs.insert(item.id)
                        let freed = max(0, reclaimed)
                        verificationLimited += 1
                        freedBytes += freed
                        categoryFreed[item.category, default: 0] += freed
                        affectedDirs.insert(hubRootURL)
                        DebugLog.info("JunkClean", "Cleaned [\(item.category.rawValue)] strategy=hfOrphanBlobs bytes=\(freed) path=\(hubRootURL.path)")
                    } catch {
                        DebugLog.warn("JunkClean", "Failed [\(item.category.rawValue)] strategy=hfOrphanBlobs path=\(hubRootURL.path) error=\(error.localizedDescription)")
                        errors.append("\(item.name): \(error.localizedDescription)")
                    }

                case .trashURL:
                    do {
                        try fm.trashItem(at: item.url, resultingItemURL: nil)
                        removedIDs.insert(item.id)
                        let freed = max(0, item.bytes)
                        freedBytes += freed
                        categoryFreed[item.category, default: 0] += freed
                        affectedDirs.insert(item.url.deletingLastPathComponent())
                        DebugLog.info("JunkClean", "Cleaned [\(item.category.rawValue)] strategy=trash bytes=\(freed) path=\(item.url.path)")
                    } catch {
                        DebugLog.warn("JunkClean", "Failed [\(item.category.rawValue)] strategy=trash path=\(item.url.path) error=\(error.localizedDescription)")
                        errors.append("\(item.url.lastPathComponent): \(error.localizedDescription)")
                    }
                }

                if !removedIDs.contains(item.id), partialUpdates[item.id] == nil {
                    if control.isCancelled && errors.count == errorsBeforeTarget { interruptedTargets += 1 }
                    else { failedTargets += 1 }
                }
                let byteDelta = max(0, freedBytes - bytesBeforeTarget)
                switch item.cleanupStrategy {
                case .emptyDirectoryContents, .runCLICleanup: removedBytes += byteDelta
                default: trashedBytes += byteDelta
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
                DebugLog.info("JunkClean", "Finished async cleanup: removed=\(removedIDs.count)/\(totalCount), partial=\(partialUpdates.count), skipped=\(skippedMessages.count), freedBytes=\(freedBytes), errors=\(errors.count), cancelled=\(wasCancelled), elapsed=\(elapsedMs)ms, mem=\(DebugLog.formatMemDelta(startMB: startMemMB, endMB: endMemMB))")
            }

            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.cleanControl = nil
                for dir in affectedDirs {
                    FileOperations.notifyChange(in: dir)
                }

                let processedCount = max(0, removedIDs.count + partialUpdates.count - noChange)
                let outcome = JunkCleanupPresentationResult(total: totalCount,
                    completed: max(0, removedIDs.count - noChange - verificationLimited),
                    partial: partialUpdates.count + verificationLimited, skipped: skippedMessages.count,
                    failed: failedTargets,
                    interrupted: interruptedTargets,
                    noChange: noChange, verificationLimited: verificationLimited, attempted: attempted,
                    cancelled: wasCancelled, trashedBytes: trashedBytes, removedBytes: removedBytes,
                    cliCompleted: cliCompleted, beforeAvailable: self.preCleanFreeBytes, afterAvailable: Self.currentPhysicalVolumeFreeBytes())
                if DebugLog.isEnabled {
                    if outcome.allSucceeded || outcome.nothingToClean || outcome.cancelled {
                        DebugLog.info("JunkClean", "Outcome: \(outcome.diagnosticSummary)")
                    } else {
                        DebugLog.warn("JunkClean", "Outcome: \(outcome.diagnosticSummary)")
                    }
                }
                if processedCount > 0 {
                    JunkCleanupHistoryStore.shared.recordCleanup(
                        freedBytes: freedBytes,
                        itemCount: processedCount,
                        categoryBreakdown: categoryFreed
                    )
                    self.refreshHistoryDashboard()
                    self.applyCleanupResultsToTree(removedIDs: removedIDs, partialUpdates: partialUpdates)

                    self.rebuildVisibleNodes()
                    self.categoryTable.reloadData()
                    self.updateSummaryBar()
                    // Pet celebration is not a physical capacity measurement; only celebrate
                    // an entirely successful operation and do not pass guessed reclaimed bytes.
                    if outcome.allSucceeded {
                        NotificationCenter.default.post(name: .finderXPetSkillCleaningExecuted, object: nil,
                                                        userInfo: ["freedBytes": Int64(0), "itemCount": processedCount])
                    }
                } else {
                    if !removedIDs.isEmpty { self.applyCleanupResultsToTree(removedIDs: removedIDs, partialUpdates: partialUpdates); self.rebuildVisibleNodes(); self.categoryTable.reloadData() }
                    self.updateSummaryBar()
                }

                self.lastCompletionFeedback = outcome.feedbackText
                self.onCleanupCompleted?()
                let allNotices = skippedMessages + errors
                self.finishCleaningOverlay(result: outcome) { [weak self] in
                    guard let self else { return }
                    // Only interrupt with a compact warning when items actually failed or were skipped;
                    // normal successful cleanups are already summarized by the overlay & dashboard.
                    if !allNotices.isEmpty {
                        let alert = NSAlert()
                        alert.alertStyle = .warning
                        alert.messageText = outcome.title
                        alert.informativeText = allNotices.prefix(8).joined(separator: "\n")
                        alert.addButton(withTitle: L("好的", "OK"))
                        if let window = self.window {
                            alert.beginSheetModal(for: window)
                        } else {
                            alert.runModal()
                        }
                        return
                    }
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        CleanupSupportSheetController.presentIfEligible(
                            in: self.window,
                            latestFreedBytes: freedBytes,
                            allSucceeded: outcome.allSucceeded
                        )
                    }
                }
            }
        }
    }

    private func applyCleanupResultsToTree(
        removedIDs: Set<String>,
        partialUpdates: [String: (remainingBytes: Int64, remainingFiles: Int)]
    ) {
        checkedItemIDs.subtract(removedIDs)

        func prune(_ nodes: inout [JunkTreeNode]) -> (removedBytes: Int64, removedFiles: Int) {
            var deltaBytes: Int64 = 0
            var deltaFiles = 0
            var kept: [JunkTreeNode] = []

            for node in nodes {
                if removedIDs.contains(node.item.id) {
                    deltaBytes += max(0, node.item.bytes)
                    deltaFiles += max(0, node.item.fileCount)
                    continue
                }
                if let upd = partialUpdates[node.item.id] {
                    let oldB = node.item.bytes
                    let oldF = node.item.fileCount
                    node.item = JunkItem(
                        id: node.item.id,
                        category: node.item.category,
                        name: node.item.name,
                        detail: node.item.detail,
                        url: node.item.url,
                        bytes: upd.remainingBytes,
                        fileCount: upd.remainingFiles,
                        safety: node.item.safety,
                        defaultSelected: node.item.defaultSelected,
                        emptiesContentsDirectly: node.item.emptiesContentsDirectly,
                        modified: node.item.modified,
                        tagText: node.item.tagText,
                        tagStyle: node.item.tagStyle,
                        isDirectory: node.item.isDirectory,
                        isExpandable: node.item.isExpandable,
                        children: node.item.children,
                        cleanupStrategy: node.item.cleanupStrategy,
                        fileIdentity: node.item.fileIdentity,
                        runningGuardTokens: node.item.runningGuardTokens,
                        isScopedCacheLeaf: node.item.isScopedCacheLeaf
                    )
                    deltaBytes += max(0, oldB - upd.remainingBytes)
                    deltaFiles += max(0, oldF - upd.remainingFiles)
                }
                if !node.children.isEmpty {
                    let childDelta = prune(&node.children)
                    if childDelta.removedBytes > 0 || childDelta.removedFiles > 0 {
                        let newBytes = max(0, node.item.bytes - childDelta.removedBytes)
                        let newFiles = max(0, node.item.fileCount - childDelta.removedFiles)
                        node.item = JunkItem(
                            id: node.item.id,
                            category: node.item.category,
                            name: node.item.name,
                            detail: node.item.detail,
                            url: node.item.url,
                            bytes: newBytes,
                            fileCount: newFiles,
                            safety: node.item.safety,
                            defaultSelected: node.item.defaultSelected,
                            emptiesContentsDirectly: node.item.emptiesContentsDirectly,
                            modified: node.item.modified,
                            tagText: node.item.tagText,
                            tagStyle: node.item.tagStyle,
                            isDirectory: node.item.isDirectory,
                            isExpandable: node.item.isExpandable && (!node.isLoaded || !node.children.isEmpty),
                            children: node.children.map(\.item),
                            cleanupStrategy: node.item.cleanupStrategy,
                            fileIdentity: node.item.fileIdentity,
                            runningGuardTokens: node.item.runningGuardTokens,
                            isScopedCacheLeaf: node.item.isScopedCacheLeaf
                        )
                        deltaBytes += childDelta.removedBytes
                        deltaFiles += childDelta.removedFiles
                        if node.isLoaded && node.children.isEmpty && newBytes == 0 {
                            checkedItemIDs.remove(node.item.id)
                            continue
                        }
                    }
                }
                kept.append(node)
            }
            nodes = kept
            return (deltaBytes, deltaFiles)
        }

        for i in categories.indices {
            let cat = categories[i].category
            var roots = categoryNodes[cat] ?? []
            _ = prune(&roots)
            categoryNodes[cat] = roots
            categories[i].items = roots.map(\.item)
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

    // MARK: - Left Category NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        if tableView === categoryTable { return categories.count }
        return 0
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        tableView.reusableRowView(GlassListRowView())
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard let tv = notification.object as? NSTableView, tv === categoryTable else { return }
        let row = categoryTable.selectedRow
        guard categories.indices.contains(row) else { return }
        selectedCategory = categories[row].category
        rebuildVisibleNodes()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard tableView === categoryTable, let id = tableColumn?.identifier, categories.indices.contains(row) else {
            return nil
        }
        let summary = categories[row]
        let roots = categoryNodes[summary.category] ?? []
        let checkedInCat = selectedEffectiveNodes(for: summary.category)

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
                let selectableRoots = roots.filter { $0.item.isCleanupSelectable }
                let total = selectableRoots.count
                cb.isEnabled = total > 0
                if total == 0 || checkedInCat.isEmpty {
                    cb.state = .off
                } else if selectableRoots.allSatisfy({ checkState(for: $0) == .on }) {
                    cb.state = .on
                } else {
                    cb.state = .mixed
                }
            }
            return cell

        case "catName":
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? JunkCategoryNameCellView) ?? {
                let v = JunkCategoryNameCellView()
                v.identifier = id
                return v
            }()
            let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            let icon = NSImage(systemSymbolName: summary.category.symbolName, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
            let checkedBytes = checkedInCat.reduce(Int64(0)) { $0 + $1.item.bytes }
            let isActiveScanCat = isScanning && (summary.category == activeScanningCategory)
            let isQueuedScanCat = isScanning && summary.items.isEmpty && !visitedCategories.contains(summary.category) && !isActiveScanCat
            let iconTint: NSColor = isActiveScanCat
                ? .controlAccentColor
                : (!checkedInCat.isEmpty ? .labelColor : (summary.items.isEmpty ? .tertiaryLabelColor : .secondaryLabelColor))

            let subtitleText: String
            let subtitleColor: NSColor
            if isActiveScanCat {
                subtitleColor = .controlAccentColor
                subtitleText = summary.items.isEmpty
                    ? L("正在扫描…", "Scanning…")
                    : L("正在扫描 · 已发现 \(summary.items.count) 项", "Scanning · \(summary.items.count) found")
            } else if isQueuedScanCat {
                subtitleColor = .tertiaryLabelColor
                subtitleText = L("等待扫描…", "Queued…")
            } else {
                subtitleColor = .secondaryLabelColor
                if summary.items.isEmpty {
                    subtitleText = L("无残留项", "Clean")
                } else if checkedInCat.isEmpty {
                    subtitleText = L("未勾选（共 \(summary.items.count) 项）", "0/\(summary.items.count) selected")
                } else {
                    subtitleText = L("已勾选 \(checkedInCat.count) 项 · \(FileItem.formattedSize(checkedBytes))", "\(checkedInCat.count) selected · \(FileItem.formattedSize(checkedBytes))")
                }
            }
            cell.configure(
                icon: icon,
                iconTint: iconTint,
                title: summary.category.title,
                subtitle: subtitleText,
                subtitleColor: subtitleColor
            )
            return cell

        case "catSize":
            let scannedBytes = summary.totalBytes
            let guestBytes = summary.items.reduce(Int64(0)) { $0 + ($1.cliPreview?.guestEstimatedBytes ?? 0) }
            let isActiveScanCat = isScanning && (summary.category == activeScanningCategory)
            let isQueuedScanCat = isScanning && summary.items.isEmpty && !visitedCategories.contains(summary.category) && !isActiveScanCat
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? JunkCenteredTextCellView) ?? {
                let v = JunkCenteredTextCellView(
                    alignment: .right,
                    font: .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
                )
                v.identifier = id
                return v
            }()
            let occupancyRows = summary.items.filter(\.isPreviewOnly)
            let knownOccupancy = occupancyRows.compactMap(\.previewSpecificBytes).reduce(Int64(0), +)
            var notes: [String] = []
            if guestBytes > 0 { notes.append(L("虚拟机内图层估算：", "VM layer estimate: ") + FileItem.formattedSize(guestBytes)) }
            if !occupancyRows.isEmpty {
                notes.append(L("另有只读占用（可能重叠；不计入清理量）：", "Read-only allocation (may overlap; excluded from cleanup): ") +
                    (knownOccupancy > 0 ? FileItem.formattedSize(knownOccupancy) : L("未知", "Unknown")))
            }
            cell.toolTip = notes.isEmpty ? nil : notes.joined(separator: "\n")
            if scannedBytes > 0 {
                cell.configure(text: FileItem.formattedSize(scannedBytes) + (guestBytes > 0 ? " +" : ""), color: .labelColor)
            } else if guestBytes > 0 {
                cell.configure(text: "VM ≈" + FileItem.formattedSize(guestBytes), color: .secondaryLabelColor)
            } else if !occupancyRows.isEmpty {
                cell.configure(text: L("仅占用", "Allocation"), color: .secondaryLabelColor)
            } else if isActiveScanCat {
                cell.configure(text: L("扫描中…", "Scanning…"), color: .controlAccentColor)
            } else if isQueuedScanCat {
                cell.configure(text: "—", color: .tertiaryLabelColor)
            } else {
                cell.configure(text: "0 B", color: .tertiaryLabelColor)
            }
            return cell

        default:
            return nil
        }
    }

    // MARK: - Right Detail NSOutlineViewDataSource & Delegate

    private func displayedChildren(of node: JunkTreeNode) -> [JunkTreeNode] {
        if let filtered = filteredChildrenByNodeID[node.item.id] {
            return filtered
        }
        return node.children
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard outlineView === itemsOutline else { return 0 }
        guard let node = item as? JunkTreeNode else {
            return visibleRootNodes.count
        }
        return displayedChildren(of: node).count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let node = item as? JunkTreeNode else {
            return visibleRootNodes[index]
        }
        return displayedChildren(of: node)[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let node = item as? JunkTreeNode, !node.isPlaceholder else { return false }
        if let filtered = filteredChildrenByNodeID[node.item.id] {
            return !filtered.isEmpty
        }
        if node.isLoaded {
            return !node.children.isEmpty
        }
        return node.item.isExpandable
    }

    func outlineViewItemWillExpand(_ notification: Notification) {
        guard let node = notification.userInfo?["NSObject"] as? JunkTreeNode else { return }
        guard !node.isPlaceholder, !node.isLoaded, !node.isLoading, node.item.isExpandable else { return }

        node.isLoading = true
        node.children = [JunkTreeNode.loadingPlaceholder(parent: node)]
        let loadControl = FileOperationCancellation()
        childLoadControls[node.item.id]?.cancel()
        childLoadControls[node.item.id] = loadControl

        let targetItem = node.item
        JunkCleanupScanner.loadChildren(for: targetItem, control: loadControl) { [weak self, weak node] loadedItems in
            guard let self, let node, self.childLoadControls[targetItem.id] === loadControl else { return }
            self.childLoadControls.removeValue(forKey: targetItem.id)
            node.isLoading = false
            node.isLoaded = true
            node.children = loadedItems.map { JunkTreeNode(item: $0, parent: node) }
            node.item.children = loadedItems
            guard self.presentationActive else { return }
            self.itemsOutline.reloadItem(node, reloadChildren: true)
            self.categoryTable.reloadData()
            self.updateRightHeader()
            self.updateSummaryBar()
        }
    }

    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        outlineView.reusableRowView(GlassListRowView())
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        updatePathFooter()
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard outlineView === itemsOutline,
              let id = tableColumn?.identifier,
              let node = item as? JunkTreeNode else {
            return nil
        }

        let junkItem = node.item

        switch id.rawValue {
        case "itemCheck":
            let cell = (outlineView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                let v = NSTableCellView()
                v.identifier = id
                let cb = NSButton(checkboxWithTitle: "", target: self, action: #selector(itemCheckToggled(_:)))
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
                cb.isHidden = node.isPlaceholder || junkItem.isPreviewOnly
                cb.isEnabled = junkItem.isCleanupSelectable
                cb.toolTip = junkItem.cliPreview?.explanation
                cb.state = checkState(for: node)
            }
            return cell

        case "itemName":
            let cell = (outlineView.makeView(withIdentifier: id, owner: self) as? JunkItemNameCellView) ?? {
                let v = JunkItemNameCellView()
                v.identifier = id
                let iv = NSImageView()
                iv.translatesAutoresizingMaskIntoConstraints = false
                iv.setContentHuggingPriority(.required, for: .horizontal)
                iv.setContentCompressionResistancePriority(.required, for: .horizontal)

                let tagBadge = v.tagBadge
                tagBadge.setContentHuggingPriority(.required, for: .horizontal)
                tagBadge.setContentCompressionResistancePriority(.required, for: .horizontal)

                let tf = NSTextField(labelWithString: "")
                tf.font = .systemFont(ofSize: 12, weight: .medium)
                tf.alignment = .left
                tf.maximumNumberOfLines = 1
                tf.usesSingleLineMode = true
                tf.cell?.wraps = false
                tf.cell?.isScrollable = false
                tf.cell?.truncatesLastVisibleLine = true
                tf.lineBreakMode = .byTruncatingTail
                tf.setContentHuggingPriority(.defaultLow, for: .horizontal)
                tf.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                tf.translatesAutoresizingMaskIntoConstraints = false

                let hStack = NSStackView(views: [iv, tagBadge, tf])
                hStack.orientation = .horizontal
                hStack.alignment = .centerY
                hStack.spacing = 6
                hStack.translatesAutoresizingMaskIntoConstraints = false
                v.addSubview(hStack)
                v.imageView = iv
                v.textField = tf
                NSLayoutConstraint.activate([
                    iv.widthAnchor.constraint(equalToConstant: 16),
                    iv.heightAnchor.constraint(equalToConstant: 16),
                    hStack.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 2),
                    hStack.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -6),
                    hStack.centerYAnchor.constraint(equalTo: v.centerYAnchor)
                ])
                return v
            }()

            let tagBadge = cell.tagBadge
            if node.isPlaceholder {
                let cfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)
                cell.imageView?.image = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
                cell.imageView?.contentTintColor = NSColor.tertiaryLabelColor
                tagBadge.isHidden = true
                cell.configureText(name: junkItem.name, detail: "", isPlaceholder: true)
                return cell
            }

            let symCfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            if junkItem.isPreviewOnly {
                cell.imageView?.image = NSImage(systemSymbolName: "doc.text.magnifyingglass", accessibilityDescription: nil)?.withSymbolConfiguration(symCfg)
                cell.imageView?.contentTintColor = .secondaryLabelColor
            } else { switch junkItem.cleanupStrategy {
            case .ollamaManifest:
                cell.imageView?.image = NSImage(systemSymbolName: "cube.box", accessibilityDescription: nil)?.withSymbolConfiguration(symCfg)
                cell.imageView?.contentTintColor = junkItem.tagStyle?.color ?? NSColor.secondaryLabelColor
            case .runCLICleanup:
                cell.imageView?.image = NSImage(systemSymbolName: "terminal", accessibilityDescription: nil)?.withSymbolConfiguration(symCfg)
                cell.imageView?.contentTintColor = junkItem.tagStyle?.color ?? NSColor.secondaryLabelColor
            case .trashFileList:
                cell.imageView?.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)?.withSymbolConfiguration(symCfg)
                cell.imageView?.contentTintColor = NSColor.systemBlue
            default:
                cell.imageView?.contentTintColor = nil
                cell.imageView?.image = FileIconCache.shared.asyncIcon(forPath: junkItem.url.path, pointSize: 16) { [weak self] in
                    self?.scheduleVisibleIconReload()
                }
            } }

            if let tagText = junkItem.tagText, !tagText.isEmpty {
                tagBadge.isHidden = false
                tagBadge.configure(text: tagText, color: junkItem.tagStyle?.color ?? NSColor.secondaryLabelColor, tooltip: nil)
            } else {
                tagBadge.isHidden = true
            }

            cell.configureText(name: junkItem.name, detail: junkItem.detail, isPlaceholder: false)
            cell.toolTip = [cell.textField?.stringValue ?? junkItem.name,junkItem.url.path,junkItem.cliPreview?.explanation ?? ""].filter{!$0.isEmpty}.joined(separator:"\n")
            return cell

        case "itemSafety":
            let badgeID = NSUserInterfaceItemIdentifier("itemSafetyBadge")
            let badge = (outlineView.makeView(withIdentifier: badgeID, owner: self) as? SpaceStatusBadgeCell) ?? SpaceStatusBadgeCell()
            badge.identifier = badgeID
            if node.isPlaceholder {
                badge.isHidden = true
            } else {
                badge.isHidden = false
                if junkItem.isPreviewOnly {
                    badge.configure(text: node.parent == nil ? L("仅占用", "Allocation") : L("明细", "Detail"), color: .secondaryLabelColor, tooltip: junkItem.detail)
                } else if let preview = junkItem.cliPreview, !preview.canExecute {
                    badge.configure(text: preview.kind == .readOnly ? L("仅预览", "Preview only") :
                        (preview.kind == .empty ? L("无需清理", "No cleanup") : L("不可执行", "Unavailable")), color: .secondaryLabelColor, tooltip: preview.explanation)
                } else {
                    let color: NSColor = (junkItem.safety == .safe) ? .systemGreen : .systemOrange
                    badge.configure(text: junkItem.safety.badgeText, color: color, tooltip: nil)
                }
            }
            return badge

        case "itemSize":
            let cell = (outlineView.makeView(withIdentifier: id, owner: self) as? JunkCenteredTextCellView) ?? {
                let v = JunkCenteredTextCellView(
                    alignment: .right,
                    font: .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
                )
                v.identifier = id
                return v
            }()
            if node.isPlaceholder {
                cell.configure(text: "", color: .tertiaryLabelColor)
                cell.toolTip = nil
            } else if let preview = junkItem.cliPreview {
                cell.configure(text: preview.summaryText, color: preview.canExecute ? .labelColor : .secondaryLabelColor)
                cell.toolTip = preview.statusText + "\n" + preview.explanation
            } else if junkItem.isPreviewOnly {
                let amount = junkItem.previewSpecificBytes.map { FileItem.formattedSize($0) }
                cell.configure(text: node.parent == nil
                    ? (amount.map { L("占用 ", "Size ") + $0 } ?? L("占用未知", "Size unknown"))
                    : (amount ?? "—"), color: .secondaryLabelColor)
                cell.toolTip = node.parent == nil
                    ? junkItem.detail + "\n" + L("只显示占用，不计入可清理总量；可定位到原目录", "Allocation only, excluded from cleanable totals; reveal in original folder")
                    : L("只读明细，不能直接删除", "Read-only detail; not a deletion target")
            } else {
                cell.configure(text: FileItem.formattedSize(junkItem.bytes), color: .labelColor)
                cell.toolTip = FileItem.formattedSize(junkItem.bytes)
            }
            return cell

        default:
            return nil
        }
    }

    private var iconReloadScheduled = false

    private func scheduleVisibleIconReload() {
        guard !iconReloadScheduled else { return }
        iconReloadScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in
            guard let self else { return }
            self.iconReloadScheduled = false
            let visible = self.itemsOutline.rows(in: self.itemsOutline.visibleRect)
            guard visible.length > 0 else { return }
            let rows = IndexSet(integersIn: visible.location..<(visible.location + visible.length))
            self.itemsOutline.reloadData(forRowIndexes: rows, columnIndexes: IndexSet(integer: 1))
        }
    }
}

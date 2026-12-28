import AppKit

// MARK: - Compact Agent Hub Health Strip (affectUI Observability Stack + Progressive Expand)

@MainActor
final class AgentHubHealthStripView: NSView {
    var onReviewBrokenLinks: (() -> Void)?
    var onExpandChanged: ((Bool) -> Void)?

    private(set) var isExpanded = false
    private var currentReport: AgentHubHealthReport?

    private let cardView = SpaceRoundedCardView(cornerRadius: 10, showsBorder: true)
    private let rootStack = NSStackView()
    private let headerRow = NSView()
    private let statusDot = NSView()
    private let summaryLabel = NSTextField(labelWithString: "")
    private let overviewMeter = SegmentedMeterBarView(barHeight: 5, showsLegend: false)
    private let issueBadge = NSTextField(labelWithString: "")
    private let reviewButton = NSButton()
    private let chevronButton = NSButton()

    private let detailSeparator = SoftSeparatorView(axis: .horizontal)
    private let detailStack = NSStackView()

    init() {
        super.init(frame: .zero)
        setupUI()
    }

    required init?(coder: NSCoder) { nil }

    private func setupUI() {
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        cardView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(cardView)

        rootStack.orientation = .vertical
        rootStack.alignment = .leading
        rootStack.spacing = 0
        rootStack.detachesHiddenViews = true
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(rootStack)

        NSLayoutConstraint.activate([
            cardView.topAnchor.constraint(equalTo: topAnchor),
            cardView.bottomAnchor.constraint(equalTo: bottomAnchor),
            cardView.leadingAnchor.constraint(equalTo: leadingAnchor),
            cardView.trailingAnchor.constraint(equalTo: trailingAnchor),
            rootStack.topAnchor.constraint(equalTo: cardView.topAnchor),
            rootStack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor),
            rootStack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor)
        ])

        // Compact header (~26pt)
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        headerRow.heightAnchor.constraint(equalToConstant: 32).isActive = true

        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 3.5
        statusDot.layer?.backgroundColor = NSColor.secondaryLabelColor.cgColor
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            statusDot.widthAnchor.constraint(equalToConstant: 7),
            statusDot.heightAnchor.constraint(equalToConstant: 7)
        ])

        summaryLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        summaryLabel.textColor = .labelColor
        summaryLabel.lineBreakMode = .byTruncatingTail
        summaryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        summaryLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        summaryLabel.stringValue = L("Agent 配置概览 · 等待检测", "Agent Config Overview · Ready")
        summaryLabel.translatesAutoresizingMaskIntoConstraints = false

        overviewMeter.translatesAutoresizingMaskIntoConstraints = false
        overviewMeter.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let meterPrefW = overviewMeter.widthAnchor.constraint(equalToConstant: 116)
        meterPrefW.priority = NSLayoutConstraint.Priority(750)
        NSLayoutConstraint.activate([
            meterPrefW,
            overviewMeter.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
            overviewMeter.widthAnchor.constraint(lessThanOrEqualToConstant: 140)
        ])

        issueBadge.font = .monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        issueBadge.alignment = .center
        issueBadge.wantsLayer = true
        issueBadge.layer?.cornerRadius = 7
        issueBadge.layer?.cornerCurve = .continuous
        issueBadge.isHidden = true
        issueBadge.setContentHuggingPriority(.required, for: .horizontal)
        issueBadge.setContentCompressionResistancePriority(.required, for: .horizontal)
        issueBadge.translatesAutoresizingMaskIntoConstraints = false

        reviewButton.isBordered = true
        reviewButton.bezelStyle = .rounded
        reviewButton.controlSize = .small
        reviewButton.font = .systemFont(ofSize: 11, weight: .semibold)
        reviewButton.title = " \(L("查看", "Review")) "
        reviewButton.isHidden = true
        reviewButton.target = self
        reviewButton.action = #selector(reviewClicked)
        reviewButton.setContentHuggingPriority(.required, for: .horizontal)
        reviewButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        reviewButton.translatesAutoresizingMaskIntoConstraints = false
        reviewButton.heightAnchor.constraint(equalToConstant: 24).isActive = true

        chevronButton.isBordered = false
        chevronButton.title = ""
        chevronButton.imagePosition = .imageOnly
        chevronButton.contentTintColor = .secondaryLabelColor
        chevronButton.target = self
        chevronButton.action = #selector(toggleExpanded)
        chevronButton.toolTip = L("展开 / 收起各 Agent 覆盖详情", "Expand / collapse per-agent coverage")
        chevronButton.setAccessibilityLabel(chevronButton.toolTip)
        chevronButton.setContentHuggingPriority(.required, for: .horizontal)
        chevronButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        chevronButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            chevronButton.widthAnchor.constraint(equalToConstant: 24),
            chevronButton.heightAnchor.constraint(equalToConstant: 24)
        ])
        updateChevronIcon()

        let headerStack = NSStackView(views: [statusDot, summaryLabel, overviewMeter, issueBadge, reviewButton, chevronButton])
        headerStack.orientation = .horizontal
        headerStack.alignment = .centerY
        headerStack.spacing = 8
        headerStack.detachesHiddenViews = true
        headerStack.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(headerStack)

        NSLayoutConstraint.activate([
            headerStack.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor, constant: 10),
            headerStack.trailingAnchor.constraint(equalTo: headerRow.trailingAnchor, constant: -8),
            headerStack.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor)
        ])


        // Expanded details
        detailSeparator.isHidden = true
        detailSeparator.translatesAutoresizingMaskIntoConstraints = false
        detailSeparator.heightAnchor.constraint(equalToConstant: 1).isActive = true

        detailStack.orientation = .vertical
        detailStack.alignment = .leading
        detailStack.spacing = 5
        detailStack.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 8, right: 10)
        detailStack.isHidden = true
        detailStack.translatesAutoresizingMaskIntoConstraints = false

        rootStack.addArrangedSubview(headerRow)
        rootStack.addArrangedSubview(detailSeparator)
        rootStack.addArrangedSubview(detailStack)

        NSLayoutConstraint.activate([
            headerRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            detailSeparator.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            detailStack.widthAnchor.constraint(equalTo: rootStack.widthAnchor)
        ])
    }

    func update(report: AgentHubHealthReport) {
        currentReport = report
        effectiveAppearance.performAsCurrentDrawingAppearance { updateContent(report: report) }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if let currentReport { update(report: currentReport) }
    }

    private func updateContent(report: AgentHubHealthReport) {
        let pct = Int((report.overallCoverage * 100).rounded())
        let tracked = report.totalTracked
        let linked = report.totalLinked
        let brokenCount = report.brokenSymlinks.count
        let ununifiedCount = report.totalUnunified

        if tracked == 0 && brokenCount == 0 {
            summaryLabel.stringValue = L("Agent 配置概览 · 暂未发现本地配置", "Agent Config Overview · No local configs yet")
            statusDot.layer?.backgroundColor = NSColor.secondaryLabelColor.cgColor
        } else {
            summaryLabel.stringValue = L(
                "Agent 配置概览 · \(pct)% 已统一 (\(linked)/\(tracked))",
                "Agent Config Overview · \(pct)% Unified (\(linked)/\(tracked))"
            )
            if brokenCount > 0 {
                statusDot.layer?.backgroundColor = NSColor.systemRed.cgColor
            } else if ununifiedCount > 0 {
                statusDot.layer?.backgroundColor = NSColor.secondaryLabelColor.cgColor
            } else {
                statusDot.layer?.backgroundColor = NSColor.systemGreen.cgColor
            }
        }
        summaryLabel.toolTip = summaryLabel.stringValue

        // Segmented bar by agent (linked count colored by product + unlinked remainder in muted orange/red)
        var segments: [SegmentedMeterBarView.Segment] = report.products.compactMap { item in
            guard item.totalLinked > 0 else { return nil }
            return SegmentedMeterBarView.Segment(
                id: item.product.rawValue,
                label: item.product.shortBadge,
                value: Double(item.totalLinked),
                formattedValue: "\(item.totalLinked)/\(item.totalTracked)",
                color: item.product.tintColor
            )
        }
        if ununifiedCount > 0 {
            segments.append(SegmentedMeterBarView.Segment(
                id: "ununified",
                label: L("独立配置", "Independent"),
                value: Double(ununifiedCount),
                formattedValue: "\(ununifiedCount)",
                color: NSColor.secondaryLabelColor.withAlphaComponent(0.38)
            ))
        }
        if brokenCount > 0 {
            segments.append(SegmentedMeterBarView.Segment(
                id: "broken",
                label: L("失效软链", "Broken"),
                value: Double(brokenCount),
                formattedValue: "\(brokenCount)",
                color: .systemRed
            ))
        }
        overviewMeter.update(
            segments: segments,
            totalCapacity: Double(max(1, tracked + brokenCount)),
            emptyText: "",
            animated: true
        )

        if brokenCount > 0 {
            issueBadge.stringValue = L(" \(brokenCount) 失效软链 ", " \(brokenCount) unavailable ")
            issueBadge.textColor = .systemRed
            issueBadge.layer?.backgroundColor = NSColor.systemRed.withAlphaComponent(0.11).cgColor
            issueBadge.isHidden = false
            reviewButton.isHidden = false
        } else {
            issueBadge.isHidden = true
            reviewButton.isHidden = true
        }
        reviewButton.title = " \(L("查看", "Review")) "
        reviewButton.toolTip = L("逐项查看失效软链，不自动修改文件", "Review individual unavailable links; no automatic changes")
        rebuildDetailRows(report: report)
    }

    func setExpanded(_ expanded: Bool) {
        guard isExpanded != expanded else { return }
        isExpanded = expanded
        detailSeparator.isHidden = !expanded
        detailStack.isHidden = !expanded
        updateChevronIcon()
        onExpandChanged?(expanded)
    }

    private func rebuildDetailRows(report: AgentHubHealthReport) {
        for view in detailStack.arrangedSubviews {
            detailStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        for item in report.products {
            let row = NSStackView()
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8
            row.translatesAutoresizingMaskIntoConstraints = false

            let badge = NSTextField(labelWithString: item.product.shortBadge)
            badge.font = .systemFont(ofSize: 10.5, weight: .semibold)
            badge.textColor = item.product.tintColor
            badge.lineBreakMode = .byTruncatingTail
            badge.translatesAutoresizingMaskIntoConstraints = false
            badge.widthAnchor.constraint(equalToConstant: 72).isActive = true

            let metrics = NSTextField(labelWithString:
                "Skills \(item.skillsLinked)/\(item.skillsTotal)  ·  Rules \(item.rulesLinked)/\(item.rulesTotal)  ·  MCP \(item.mcpLinked)/\(item.mcpTotal)"
            )
            metrics.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
            metrics.textColor = .secondaryLabelColor
            metrics.lineBreakMode = .byTruncatingTail
            metrics.toolTip = metrics.stringValue
            metrics.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            metrics.setContentHuggingPriority(.defaultLow, for: .horizontal)

            let miniBar = SegmentedMeterBarView(barHeight: 4, showsLegend: false)
            miniBar.translatesAutoresizingMaskIntoConstraints = false
            let barW = miniBar.widthAnchor.constraint(equalToConstant: 72)
            barW.priority = NSLayoutConstraint.Priority(750)
            NSLayoutConstraint.activate([
                barW,
                miniBar.widthAnchor.constraint(greaterThanOrEqualToConstant: 36)
            ])
            var segs: [SegmentedMeterBarView.Segment] = []
            if item.totalLinked > 0 {
                segs.append(.init(id: "linked", label: L("已统一", "Linked"), value: Double(item.totalLinked), formattedValue: "\(item.totalLinked)", color: item.product.tintColor))
            }
            if item.ununifiedCount > 0 {
                segs.append(.init(id: "unlinked", label: L("独立配置", "Independent"), value: Double(item.ununifiedCount), formattedValue: "\(item.ununifiedCount)", color: NSColor.secondaryLabelColor.withAlphaComponent(0.38)))
            }
            if !item.brokenSymlinks.isEmpty {
                segs.append(.init(id: "broken", label: L("失效", "Broken"), value: Double(item.brokenSymlinks.count), formattedValue: "\(item.brokenSymlinks.count)", color: .systemRed))
            }
            miniBar.update(segments: segs, totalCapacity: Double(max(1, item.totalTracked + item.brokenSymlinks.count)), emptyText: "", animated: false)

            let status = NSTextField(labelWithString: "")
            status.font = .systemFont(ofSize: 10.5, weight: .medium)
            status.alignment = .right
            status.setContentHuggingPriority(.required, for: .horizontal)
            status.setContentCompressionResistancePriority(.required, for: .horizontal)
            if !item.brokenSymlinks.isEmpty {
                status.stringValue = L("\(item.brokenSymlinks.count) 失效软链", "\(item.brokenSymlinks.count) broken")
                status.textColor = .systemRed
            } else if item.ununifiedCount > 0 {
                status.stringValue = L("\(item.ununifiedCount) 独立", "\(item.ununifiedCount) independent")
                status.textColor = .secondaryLabelColor
            } else if item.totalTracked == 0 {
                status.stringValue = L("未配置", "Empty")
                status.textColor = .tertiaryLabelColor
            } else {
                status.stringValue = L("健康", "Healthy")
                status.textColor = .systemGreen
            }

            row.addArrangedSubview(badge)
            row.addArrangedSubview(metrics)
            row.addArrangedSubview(miniBar)
            row.addArrangedSubview(status)
            detailStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: detailStack.widthAnchor, constant: -20).isActive = true
        }

        if !report.brokenSymlinks.isEmpty {
            let previewPaths = report.brokenSymlinks.prefix(2).map { $0.path.lastPathComponent }.joined(separator: ", ")
            let more = report.brokenSymlinks.count > 2 ? " +\(report.brokenSymlinks.count - 2)" : ""
            let warn = NSTextField(labelWithString: L("失效软链：", "Broken symlinks: ") + previewPaths + more)
            warn.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
            warn.textColor = .systemRed
            warn.lineBreakMode = .byTruncatingMiddle
            warn.toolTip = report.brokenSymlinks.map { $0.path.path }.joined(separator: "\n")
            warn.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            detailStack.addArrangedSubview(warn)
            warn.widthAnchor.constraint(lessThanOrEqualTo: detailStack.widthAnchor, constant: -20).isActive = true
        }
    }

    private func updateChevronIcon() {
        let cfg = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        chevronButton.image = NSImage(
            systemSymbolName: isExpanded ? "chevron.up" : "chevron.down",
            accessibilityDescription: nil
        )?.withSymbolConfiguration(cfg)
    }

    @objc private func toggleExpanded() {
        FinderHaptics.tap()
        setExpanded(!isExpanded)
    }

    @objc private func reviewClicked() {
        FinderHaptics.tap()
        onReviewBrokenLinks?()
    }
}

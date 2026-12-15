import AppKit
import Foundation

// MARK: - Pixel-Art Keyboard & Mouse Heatmap Studio

@MainActor
final class PixelInputHeatmapView: NSView {
    private enum TimeRange: Int, CaseIterable {
        case today = 0
        case sevenDays = 1
        case thirtyDays = 2
        case allTime = 3

        var title: String {
            switch self {
            case .today: return L("今日", "Today")
            case .sevenDays: return L("近 7 天", "Last 7 Days")
            case .thirtyDays: return L("近 30 天", "Last 30 Days")
            case .allTime: return L("全部", "All Time")
            }
        }
    }

    private var timeRange: TimeRange = .today
    private var snapshot: InputStatsSnapshot = GlobalInputStatsService.shared.currentSnapshot()
    private var snapshotToken: UUID?
    private var pulseToken: UUID?
    private var isActive = false

    private let scrollView = NSScrollView()
    private let documentView = FlippedDocumentView()
    private let rootStack = NSStackView()

    // Toolbar
    private let rangeTabBar = SpaceCategoryPillBar(titles: TimeRange.allCases.map(\.title))
    private let permissionBadge = NSTextField(labelWithString: "")
    private let permissionButton = SpacePillButton(title: L("开启键鼠监听权限", "Enable Input Permission"), symbol: "lock.open", tone: .accent)
    private let resetTodayButton = SpacePillButton(title: L("重置今日", "Reset Today"), symbol: "arrow.counterclockwise", tone: .subtle)

    // Secure Input lock warning banner
    private let secureInputBanner = SecureInputWarningBanner()

    // Summary cards
    private let keystrokesCard = InputMetricCard(title: L("按键总次数", "Keystrokes"))
    private let clicksCard = InputMetricCard(title: L("鼠标点击", "Mouse Clicks"))
    private let scrollCard = InputMetricCard(title: L("滚轮滚动", "Scroll Events"))
    private let distanceCard = InputMetricCard(title: L("鼠标移动距离", "Cursor Distance"))

    // Pixel hardware showcase
    private let keyboardView = PixelKeyboardCanvasView()
    private let mouseView = PixelMouseCanvasView()
    private let hoverDetailLabel = NSTextField(labelWithString: "")

    // Bottom ranking card
    private let topKeysStack = NSStackView()
    private let peakHintLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
        renderSnapshot()
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        if let token = snapshotToken {
            Task { @MainActor in GlobalInputStatsService.shared.unsubscribeSnapshots(token) }
        }
        if let token = pulseToken {
            Task { @MainActor in GlobalInputStatsService.shared.unsubscribeLivePulse(token) }
        }
    }

    func setActive(_ active: Bool) {
        guard isActive != active else { return }
        isActive = active
        if active {
            if snapshotToken == nil {
                snapshotToken = GlobalInputStatsService.shared.subscribeSnapshots { [weak self] snap in
                    self?.snapshot = snap
                    self?.renderSnapshot()
                }
            }
            if pulseToken == nil {
                pulseToken = GlobalInputStatsService.shared.subscribeLivePulse { [weak self] pulse in
                    self?.handleLivePulse(pulse)
                }
            }
            snapshot = GlobalInputStatsService.shared.currentSnapshot()
            renderSnapshot()
        } else {
            if let token = snapshotToken {
                GlobalInputStatsService.shared.unsubscribeSnapshots(token)
                snapshotToken = nil
            }
            if let token = pulseToken {
                GlobalInputStatsService.shared.unsubscribeLivePulse(token)
                pulseToken = nil
            }
        }
    }

    // MARK: - UI Setup

    private func setupUI() {
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        documentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentView

        rootStack.orientation = .vertical
        rootStack.alignment = .leading
        rootStack.spacing = 12
        rootStack.detachesHiddenViews = true
        rootStack.edgeInsets = NSEdgeInsets(top: 4, left: 0, bottom: 20, right: 4)
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(rootStack)

        addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),

            documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            rootStack.topAnchor.constraint(equalTo: documentView.topAnchor),
            rootStack.bottomAnchor.constraint(equalTo: documentView.bottomAnchor),
            rootStack.leadingAnchor.constraint(equalTo: documentView.leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: documentView.trailingAnchor)
        ])

        // 1. Top Control Strip
        let toolbar = buildToolbar()
        rootStack.addArrangedSubview(toolbar)
        toolbar.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        // 1b. Secure Input Warning Banner (visible only when macOS Secure Input is locked)
        secureInputBanner.isHidden = true
        secureInputBanner.onRecheck = { [weak self] in
            self?.recheckSecureInputClicked()
        }
        rootStack.addArrangedSubview(secureInputBanner)
        secureInputBanner.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        // 2. 4 Summary Metric Cards
        let metricsRow = NSStackView(views: [keystrokesCard, clicksCard, scrollCard, distanceCard])
        metricsRow.orientation = .horizontal
        metricsRow.distribution = .fillEqually
        metricsRow.spacing = 10
        rootStack.addArrangedSubview(metricsRow)
        metricsRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        // 3. Main Pixel Keyboard & Pixel Mouse Desk Card
        let deskCard = buildPixelDeskCard()
        rootStack.addArrangedSubview(deskCard)
        deskCard.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        // 4. Full-Width Top Keys Ranking Card
        let topKeysCard = buildTopKeysCard()
        rootStack.addArrangedSubview(topKeysCard)
        topKeysCard.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true
    }

    private func buildToolbar() -> NSView {
        rangeTabBar.onSelect = { [weak self] idx in
            guard let self, let range = TimeRange(rawValue: idx) else { return }
            self.timeRange = range
            self.renderSnapshot()
        }

        permissionBadge.font = .systemFont(ofSize: 11, weight: .medium)
        permissionBadge.textColor = .systemOrange

        permissionButton.target = self
        permissionButton.action = #selector(requestPermissionClicked)

        resetTodayButton.target = self
        resetTodayButton.action = #selector(resetTodayClicked)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let row = NSStackView(views: [rangeTabBar, permissionBadge, spacer, permissionButton, resetTodayButton])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        return row
    }

    private func buildPixelDeskCard() -> NSView {
        let card = SpaceRoundedCardView(cornerRadius: 12, showsBorder: true)

        let titleRow = NSStackView()
        titleRow.orientation = .horizontal
        titleRow.alignment = .centerY
        titleRow.spacing = 8

        let titleLbl = NSTextField(labelWithString: L("像素键鼠热力图", "Pixel Keyboard & Mouse Heatmap"))
        titleLbl.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLbl.textColor = .labelColor

        let hintLbl = NSTextField(labelWithString: L("仅本地计数，绝不记录输入内容", "Counts only · Never logs typed text"))
        hintLbl.font = .systemFont(ofSize: 11)
        hintLbl.textColor = .secondaryLabelColor

        let titleSpacer = NSView()
        titleSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        titleRow.addArrangedSubview(titleLbl)
        titleRow.addArrangedSubview(titleSpacer)
        titleRow.addArrangedSubview(hintLbl)

        keyboardView.translatesAutoresizingMaskIntoConstraints = false
        keyboardView.heightAnchor.constraint(equalToConstant: 292).isActive = true
        keyboardView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        keyboardView.onHoverKey = { [weak self] spec, count, total in
            self?.updateHoverDetail(spec: spec, count: count, total: total)
        }

        mouseView.translatesAutoresizingMaskIntoConstraints = false
        mouseView.widthAnchor.constraint(equalToConstant: 204).isActive = true
        mouseView.heightAnchor.constraint(equalToConstant: 292).isActive = true

        let hardwareRow = NSStackView(views: [keyboardView, mouseView])
        hardwareRow.orientation = .horizontal
        hardwareRow.alignment = .centerY
        hardwareRow.spacing = 12

        hoverDetailLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        hoverDetailLabel.textColor = .secondaryLabelColor
        hoverDetailLabel.lineBreakMode = .byTruncatingTail
        hoverDetailLabel.stringValue = L("悬停任意像素按键查看次数详情 · 实时敲击会点亮对应键帽", "Hover any pixel key for details · Live typing lights up keys")

        let legend = buildHeatLegend()
        let footerSpacer = NSView()
        footerSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let footerRow = NSStackView(views: [hoverDetailLabel, footerSpacer, legend])
        footerRow.orientation = .horizontal
        footerRow.alignment = .centerY
        footerRow.spacing = 10

        let stack = NSStackView(views: [titleRow, hardwareRow, footerRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        titleRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        hardwareRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        footerRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14)
        ])
        return card
    }

    private func buildHeatLegend() -> NSView {
        let lowLbl = NSTextField(labelWithString: L("少", "Low"))
        lowLbl.font = .systemFont(ofSize: 10.5)
        lowLbl.textColor = .secondaryLabelColor

        let highLbl = NSTextField(labelWithString: L("多", "High"))
        highLbl.font = .systemFont(ofSize: 10.5)
        highLbl.textColor = .secondaryLabelColor

        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 4
        row.addArrangedSubview(lowLbl)

        for level in 0...4 {
            let swatch = NSView()
            swatch.wantsLayer = true
            swatch.layer?.backgroundColor = PixelHeatPalette.fillColor(forLevel: level, isDark: true).cgColor
            swatch.layer?.borderWidth = 1
            swatch.layer?.borderColor = NSColor.black.withAlphaComponent(0.35).cgColor
            swatch.translatesAutoresizingMaskIntoConstraints = false
            swatch.widthAnchor.constraint(equalToConstant: 12).isActive = true
            swatch.heightAnchor.constraint(equalToConstant: 12).isActive = true
            row.addArrangedSubview(swatch)
        }
        row.addArrangedSubview(highLbl)
        return row
    }

    private func buildTopKeysCard() -> NSView {
        let topCard = SpaceRoundedCardView(cornerRadius: 12, showsBorder: true)
        let topHeader = NSTextField(labelWithString: L("高频按键排行 (Top 10)", "Top Pressed Keys (Top 10)"))
        topHeader.font = .systemFont(ofSize: 12.5, weight: .semibold)

        peakHintLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        peakHintLabel.textColor = .secondaryLabelColor
        peakHintLabel.alignment = .right

        let headerSpacer = NSView()
        headerSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let headerRow = NSStackView(views: [topHeader, headerSpacer, peakHintLabel])
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 8

        topKeysStack.orientation = .vertical
        topKeysStack.alignment = .leading
        topKeysStack.spacing = 7

        let topOuter = NSStackView(views: [headerRow, topKeysStack])
        topOuter.orientation = .vertical
        topOuter.alignment = .leading
        topOuter.spacing = 10
        topOuter.translatesAutoresizingMaskIntoConstraints = false
        headerRow.widthAnchor.constraint(equalTo: topOuter.widthAnchor).isActive = true
        topKeysStack.widthAnchor.constraint(equalTo: topOuter.widthAnchor).isActive = true
        topCard.addSubview(topOuter)
        NSLayoutConstraint.activate([
            topOuter.topAnchor.constraint(equalTo: topCard.topAnchor, constant: 12),
            topOuter.bottomAnchor.constraint(equalTo: topCard.bottomAnchor, constant: -12),
            topOuter.leadingAnchor.constraint(equalTo: topCard.leadingAnchor, constant: 14),
            topOuter.trailingAnchor.constraint(equalTo: topCard.trailingAnchor, constant: -14)
        ])
        return topCard
    }

    // MARK: - Data Aggregation & Rendering

    private struct AggregatedStats {
        let keystrokes: Int
        let leftClicks: Int
        let rightClicks: Int
        let scrollEvents: Int
        let mouseDistanceMeters: Double
        let keyCodeCounts: [UInt16: Int]
        let hourlyKeystrokes: [Int]
    }

    private func currentAggregatedStats() -> AggregatedStats {
        let records: [DailyInputRecord]
        switch timeRange {
        case .today:
            records = [snapshot.today]
        case .sevenDays:
            records = snapshot.recentDays
        case .thirtyDays:
            records = snapshot.recent30Days
        case .allTime:
            records = snapshot.allRecords
        }
        var keys = 0
        var left = 0
        var right = 0
        var scroll = 0
        var meters = 0.0
        var codeMap: [UInt16: Int] = [:]
        var hourly = Array(repeating: 0, count: 24)

        for rec in records {
            keys += rec.keystrokes
            left += rec.leftClicks
            right += rec.rightClicks
            scroll += rec.scrollEvents
            meters += rec.mouseDistanceMeters
            for (kStr, cnt) in rec.keyCodeCounts {
                if let code = UInt16(kStr), cnt > 0 {
                    codeMap[code, default: 0] += cnt
                }
            }
            for h in 0..<min(24, rec.hourlyKeystrokes.count) {
                hourly[h] += rec.hourlyKeystrokes[h]
            }
        }
        return AggregatedStats(
            keystrokes: keys,
            leftClicks: left,
            rightClicks: right,
            scrollEvents: scroll,
            mouseDistanceMeters: meters,
            keyCodeCounts: codeMap,
            hourlyKeystrokes: hourly
        )
    }

    private func renderSnapshot() {
        let agg = currentAggregatedStats()

        // Permission banner state
        let needsPerm = !snapshot.hasPermission
        permissionBadge.isHidden = !needsPerm
        permissionButton.isHidden = !needsPerm
        if needsPerm {
            permissionBadge.stringValue = L("需要辅助功能 / 输入监控权限以统计全局按键", "Grant Accessibility / Input Monitoring for global keystrokes")
        }

        // Secure Input lock warning banner
        if let lock = snapshot.secureInputLock {
            secureInputBanner.update(lock: lock)
            secureInputBanner.isHidden = false
        } else {
            secureInputBanner.isHidden = true
        }

        // Top Key info
        let sortedKeys = agg.keyCodeCounts.sorted { $0.value > $1.value }
        let topKeySummary: String
        if let first = sortedKeys.first {
            let name = PixelKeyboardLayout.displayName(for: first.key)
            topKeySummary = L("最常按：\(name) (\(Self.formatCount(first.value)) 次)", "Top: \(name) (\(Self.formatCount(first.value)))")
        } else {
            topKeySummary = L("开始打字后实时点亮键帽", "Start typing to light up keys")
        }

        // 4 Summary Cards
        keystrokesCard.update(
            value: Self.formatCount(agg.keystrokes),
            subtitle: snapshot.keysPerMinute > 0
                ? L("实时 \(snapshot.keysPerMinute) 键/分", "\(snapshot.keysPerMinute) keys/min live")
                : topKeySummary
        )
        let totalClicks = agg.leftClicks + agg.rightClicks
        clicksCard.update(
            value: Self.formatCount(totalClicks),
            subtitle: L("左键 \(Self.formatCount(agg.leftClicks)) · 右键 \(Self.formatCount(agg.rightClicks))", "L \(Self.formatCount(agg.leftClicks)) · R \(Self.formatCount(agg.rightClicks))")
        )
        let scrollSubtitle: String
        switch timeRange {
        case .today:
            scrollSubtitle = L("今日滚轮触发次数", "Scroll ticks today")
        case .sevenDays:
            scrollSubtitle = L("近 7 天累计滚轮次数", "7-day scroll ticks")
        case .thirtyDays:
            scrollSubtitle = L("近 30 天累计滚轮次数", "30-day scroll ticks")
        case .allTime:
            scrollSubtitle = L("历史累计滚轮次数", "All-time scroll ticks")
        }
        scrollCard.update(
            value: Self.formatCount(agg.scrollEvents),
            subtitle: scrollSubtitle
        )
        distanceCard.update(
            value: Self.formatDistance(agg.mouseDistanceMeters),
            subtitle: Self.distanceMilestoneDescription(meters: agg.mouseDistanceMeters)
        )

        // Update Pixel Keyboard & Pixel Mouse
        keyboardView.updateCounts(agg.keyCodeCounts, totalKeystrokes: agg.keystrokes)
        mouseView.updateStats(
            leftClicks: agg.leftClicks,
            rightClicks: agg.rightClicks,
            scrollEvents: agg.scrollEvents,
            distanceMeters: agg.mouseDistanceMeters
        )

        // Rebuild Top 10 Keys Ranking
        rebuildTopKeysList(sortedKeys: Array(sortedKeys.prefix(10)), totalKeystrokes: max(agg.keystrokes, 1))

        // Concise peak-activity hint in the ranking card header
        switch timeRange {
        case .today:
            if let peak = agg.hourlyKeystrokes.enumerated().max(by: { $0.element < $1.element }), peak.element > 0 {
                peakHintLabel.stringValue = L(
                    String(format: "最活跃时段 %02d:00 · %@ 次", peak.offset, Self.formatCount(peak.element)),
                    String(format: "Peak %02d:00 · %@", peak.offset, Self.formatCount(peak.element))
                )
            } else {
                peakHintLabel.stringValue = ""
            }
        case .sevenDays:
            let activeDays = snapshot.recentDays.filter { $0.keystrokes > 0 || $0.totalClicks > 0 }.count
            peakHintLabel.stringValue = activeDays > 0
                ? L("近 7 天活跃 \(activeDays) 天", "\(activeDays) active days (7d)")
                : ""
        case .thirtyDays:
            let activeDays = snapshot.recent30Days.filter { $0.keystrokes > 0 || $0.totalClicks > 0 }.count
            peakHintLabel.stringValue = activeDays > 0
                ? L("近 30 天活跃 \(activeDays) 天", "\(activeDays) active days (30d)")
                : ""
        case .allTime:
            let activeDays = snapshot.allRecords.filter { $0.keystrokes > 0 || $0.totalClicks > 0 }.count
            let totalDays = snapshot.allRecords.count
            peakHintLabel.stringValue = activeDays > 0
                ? L("累计记录 \(totalDays) 天 · 活跃 \(activeDays) 天", "\(totalDays) recorded · \(activeDays) active days")
                : ""
        }
    }

    private func handleLivePulse(_ pulse: InputPulseEvent) {
        switch pulse.kind {
        case .keyDown(let keyCode, _):
            keyboardView.flashKey(keyCode)
        case .mouseClick(let isRight):
            mouseView.flash(button: isRight ? .right : .left)
        case .scroll:
            mouseView.flash(button: .scroll)
        }
    }

    private func updateHoverDetail(spec: PixelKeySpec?, count: Int, total: Int) {
        guard let spec else {
            hoverDetailLabel.stringValue = L("悬停任意像素按键查看次数详情 · 实时敲击会点亮对应键帽", "Hover any pixel key for details · Live typing lights up keys")
            return
        }
        let pct = total > 0 ? (Double(count) / Double(total) * 100.0) : 0.0
        let pctStr = pct >= 0.1 ? String(format: "%.1f%%", pct) : (count > 0 ? "<0.1%" : "0%")
        hoverDetailLabel.stringValue = L(
            "按键 \(spec.fullName) · \(Self.formatCount(count)) 次 · 占比 \(pctStr)",
            "Key \(spec.fullName) · \(Self.formatCount(count)) presses · \(pctStr)"
        )
    }

    private func rebuildTopKeysList(sortedKeys: [(key: UInt16, value: Int)], totalKeystrokes: Int) {
        for v in topKeysStack.arrangedSubviews {
            topKeysStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        if sortedKeys.isEmpty {
            let empty = NSTextField(labelWithString: L("暂无按键记录，敲击键盘后将自动统计排行", "No keystrokes recorded yet — start typing to populate rankings"))
            empty.font = .systemFont(ofSize: 11.5)
            empty.textColor = .secondaryLabelColor
            topKeysStack.addArrangedSubview(empty)
            return
        }

        let maxCount = max(sortedKeys.first?.value ?? 1, 1)
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        // Full-width 2 columns x 5 rows with generous spacing
        for rowIdx in 0..<5 {
            let leftIdx = rowIdx
            let rightIdx = rowIdx + 5
            let rowStack = NSStackView()
            rowStack.orientation = .horizontal
            rowStack.distribution = .fillEqually
            rowStack.spacing = 24

            if leftIdx < sortedKeys.count {
                rowStack.addArrangedSubview(makeTopKeyRowItem(
                    rank: leftIdx + 1,
                    keyCode: sortedKeys[leftIdx].key,
                    count: sortedKeys[leftIdx].value,
                    maxCount: maxCount,
                    total: totalKeystrokes,
                    isDark: isDark
                ))
            } else {
                rowStack.addArrangedSubview(NSView())
            }

            if rightIdx < sortedKeys.count {
                rowStack.addArrangedSubview(makeTopKeyRowItem(
                    rank: rightIdx + 1,
                    keyCode: sortedKeys[rightIdx].key,
                    count: sortedKeys[rightIdx].value,
                    maxCount: maxCount,
                    total: totalKeystrokes,
                    isDark: isDark
                ))
            } else {
                rowStack.addArrangedSubview(NSView())
            }

            topKeysStack.addArrangedSubview(rowStack)
            rowStack.widthAnchor.constraint(equalTo: topKeysStack.widthAnchor).isActive = true
        }
    }

    private func makeTopKeyRowItem(rank: Int, keyCode: UInt16, count: Int, maxCount: Int, total: Int, isDark: Bool) -> NSView {
        let level = PixelHeatPalette.level(count: count, maxCount: maxCount)
        let fillColor = PixelHeatPalette.fillColor(forLevel: level, isDark: isDark)

        let rankLbl = NSTextField(labelWithString: "\(rank).")
        rankLbl.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        rankLbl.textColor = .tertiaryLabelColor
        rankLbl.alignment = .right
        rankLbl.widthAnchor.constraint(equalToConstant: 18).isActive = true

        let badge = NSTextField(labelWithString: PixelKeyboardLayout.shortLabel(for: keyCode))
        badge.font = .monospacedSystemFont(ofSize: 10.5, weight: .bold)
        badge.alignment = .center
        badge.textColor = .white
        badge.wantsLayer = true
        badge.layer?.backgroundColor = fillColor.cgColor
        badge.layer?.cornerRadius = 3
        badge.layer?.borderWidth = 1
        badge.layer?.borderColor = NSColor.black.withAlphaComponent(0.35).cgColor
        badge.widthAnchor.constraint(equalToConstant: 44).isActive = true

        let barContainer = NSView()
        barContainer.wantsLayer = true
        barContainer.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.22).cgColor
        barContainer.translatesAutoresizingMaskIntoConstraints = false
        barContainer.heightAnchor.constraint(equalToConstant: 8).isActive = true

        let barFill = NSView()
        barFill.wantsLayer = true
        barFill.layer?.backgroundColor = fillColor.cgColor
        barFill.translatesAutoresizingMaskIntoConstraints = false
        barContainer.addSubview(barFill)
        let frac = max(0.06, min(1.0, CGFloat(count) / CGFloat(maxCount)))
        NSLayoutConstraint.activate([
            barFill.leadingAnchor.constraint(equalTo: barContainer.leadingAnchor),
            barFill.topAnchor.constraint(equalTo: barContainer.topAnchor),
            barFill.bottomAnchor.constraint(equalTo: barContainer.bottomAnchor),
            barFill.widthAnchor.constraint(equalTo: barContainer.widthAnchor, multiplier: frac)
        ])

        let pct = Double(count) / Double(max(total, 1)) * 100.0
        let countLbl = NSTextField(labelWithString: "\(Self.formatCount(count)) (\(String(format: "%.0f%%", pct)))")
        countLbl.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        countLbl.textColor = .secondaryLabelColor
        countLbl.alignment = .right
        countLbl.setContentHuggingPriority(.required, for: .horizontal)

        let row = NSStackView(views: [rankLbl, badge, barContainer, countLbl])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        return row
    }

    // MARK: - Actions & Formatting

    @objc private func requestPermissionClicked() {
        GlobalInputStatsService.shared.requestPermissionAndStart()
    }

    @objc private func resetTodayClicked() {
        GlobalInputStatsService.shared.resetTodayStats()
    }

    private func recheckSecureInputClicked() {
        GlobalInputStatsService.shared.refreshStatus()
    }

    static func formatCount(_ count: Int) -> String {
        if count >= 10_000 {
            return String(format: "%.1fk", Double(count) / 1000.0)
        }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: count)) ?? "\(count)"
    }

    static func formatCompactKeyCount(_ count: Int) -> String {
        if count >= 10_000 {
            return String(format: "%.0fk", Double(count) / 1000.0)
        } else if count >= 1_000 {
            return String(format: "%.1fk", Double(count) / 1000.0)
        }
        return "\(count)"
    }

    static func formatDistance(_ meters: Double) -> String {
        let km = meters / 1000.0
        if km >= 100_000_000.0 {
            return L(
                String(format: "%.2f 亿 km", km / 100_000_000.0),
                String(format: "%.2fM km", km / 1_000_000.0)
            )
        } else if km >= 10_000.0 {
            let zh = km >= 10_000_000.0
                ? String(format: "%.0f 万 km", km / 10_000.0)
                : String(format: "%.2f 万 km", km / 10_000.0)
            let en = km >= 1_000_000.0
                ? String(format: "%.2fM km", km / 1_000_000.0)
                : String(format: "%.1fK km", km / 1_000.0)
            return L(zh, en)
        } else if km >= 1_000.0 {
            return String(format: "%.1f km", km)
        } else if meters >= 1_000.0 {
            return String(format: "%.2f km", km)
        }
        return String(format: "%.1f m", meters)
    }

    static func distanceMilestoneDescription(meters: Double) -> String {
        guard meters >= 0.1 else {
            return L("移动鼠标开启旅程", "Move mouse to start journey")
        }

        let basketballCourtMeters = 28.0
        let trackLapMeters = 400.0
        let halfMarathonMeters = 21_097.5
        let fullMarathonMeters = 42_195.0
        let greatWallMeters = 21_196_000.0
        let equatorMeters = 40_075_000.0
        let moonDistanceMeters = 384_400_000.0
        let marsDistanceMeters = 54_600_000_000.0
        let sunDistanceMeters = 149_600_000_000.0

        func formatMultiple(_ value: Double) -> String {
            if value >= 100 {
                return String(format: "%.0f", value)
            } else if value >= 10 {
                return String(format: "%.1f", value)
            }
            return String(format: "%.2f", value)
        }

        switch meters {
        case ..<basketballCourtMeters:
            return L("热身起步 · 游走桌面", "Warming up across the desk")
        case ..<trackLapMeters:
            let courts = max(1, Int((meters / basketballCourtMeters).rounded()))
            return L("约 \(courts) 个标准篮球场", "~\(courts) basketball courts")
        case ..<5_000.0:
            let laps = formatMultiple(meters / trackLapMeters)
            return L("约 \(laps) 圈 400m 跑道", "~\(laps) track laps (400m)")
        case ..<halfMarathonMeters:
            let pct = Int((meters / halfMarathonMeters * 100.0).rounded())
            return L("迷你马拉松 · 半马进度 \(pct)%", "Mini run · \(pct)% to Half Marathon")
        case ..<fullMarathonMeters:
            let pct = Int((meters / fullMarathonMeters * 100.0).rounded())
            return L("达成半马！全马进度 \(pct)%", "Half Marathon! \(pct)% to Full")
        case ..<100_000.0:
            let count = formatMultiple(meters / fullMarathonMeters)
            return L("达成全马 · 约 \(count) 场全马", "Full Marathon · \(count)× 42.2km")
        case ..<1_000_000.0:
            let count = formatMultiple(meters / fullMarathonMeters)
            return L("超级马拉松 · 约 \(count) 场全马", "Ultra runner · \(count)× Marathons")
        case ..<greatWallMeters:
            let pct = String(format: "%.1f%%", meters / equatorMeters * 100.0)
            return L("跨越山海 · 绕地球赤道 \(pct)", "Cross-country · \(pct) of Equator")
        case ..<equatorMeters:
            let pct = Int((meters / equatorMeters * 100.0).rounded())
            return L("跨越万里长城 · 赤道进度 \(pct)%", "Past Great Wall · \(pct)% of Equator")
        case ..<moonDistanceMeters:
            let laps = formatMultiple(meters / equatorMeters)
            return L("绕地球赤道 \(laps) 圈 · 奔向月球", "\(laps)× around Equator · to Moon")
        case ..<marsDistanceMeters:
            let trips = formatMultiple(meters / moonDistanceMeters)
            return L("跨越地月 \(trips) 趟 · 奔向火星", "\(trips)× Earth–Moon · to Mars")
        case ..<sunDistanceMeters:
            let trips = formatMultiple(meters / marsDistanceMeters)
            return L("抵达火星 \(trips) 趟 · 奔向太阳", "\(trips)× Earth–Mars · to Sun")
        default:
            let au = formatMultiple(meters / sunDistanceMeters)
            return L("直抵太阳 · \(au) 个日地距离", "Reached the Sun · \(au) AU")
        }
    }
}

// MARK: - Secure Input Warning Banner

@MainActor
private final class SecureInputWarningBanner: NSView {
    var onRecheck: (() -> Void)?

    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(wrappingLabelWithString: "")
    private let recheckButton = SpacePillButton(title: L("重新检测", "Re-check"), symbol: "arrow.clockwise", tone: .subtle)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.borderWidth = 1

        if let img = NSImage(systemSymbolName: "lock.shield.fill", accessibilityDescription: nil) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
            iconView.image = img.withSymbolConfiguration(cfg)
            iconView.contentTintColor = .systemOrange
        }
        iconView.setContentHuggingPriority(.required, for: .horizontal)
        iconView.setContentCompressionResistancePriority(.required, for: .horizontal)

        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail

        detailLabel.font = .systemFont(ofSize: 11)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.maximumNumberOfLines = 3

        let textStack = NSStackView(views: [titleLabel, detailLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 3
        textStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        recheckButton.target = self
        recheckButton.action = #selector(recheckTapped)
        recheckButton.setContentHuggingPriority(.required, for: .horizontal)
        recheckButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        let row = NSStackView(views: [iconView, textStack, recheckButton])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12)
        ])
        updateColors()
    }

    required init?(coder: NSCoder) { nil }

    func update(lock: SecureInputLockInfo) {
        if lock.isLoginWindow {
            titleLabel.stringValue = L(
                "系统安全输入已锁定（loginwindow）· 普通按键暂不可统计",
                "macOS Secure Input Locked (loginwindow) · Normal Keystrokes Paused"
            )
            detailLabel.stringValue = L(
                "macOS 锁屏/解锁后 loginwindow 未释放安全输入锁，系统会拦截所有普通按键（修饰键与鼠标不受影响）。按 ⌃⌘Q 锁屏再解锁一次即可恢复。",
                "macOS loginwindow did not release Secure Input after unlock, blocking normal keyDown events (modifiers & mouse still work). Press ⌃⌘Q to lock and unlock once to recover."
            )
        } else {
            let procLabel: String
            if let pid = lock.pid {
                procLabel = "\(lock.displayProcessName), PID \(pid)"
            } else {
                procLabel = lock.displayProcessName
            }
            titleLabel.stringValue = L(
                "系统安全输入已锁定（\(procLabel)）· 普通按键暂不可统计",
                "macOS Secure Input Locked (\(procLabel)) · Normal Keystrokes Paused"
            )
            detailLabel.stringValue = L(
                "该进程开启了系统级「安全键盘输入」，macOS 会阻止普通按键被统计。请退出密码输入框、关闭该应用的「安全键盘输入」选项，或重启该应用后恢复。",
                "This process enabled macOS Secure Keyboard Entry, blocking normal keystroke counting. Leave the password field, disable Secure Keyboard Entry in that app, or relaunch it to recover."
            )
        }
    }

    @objc private func recheckTapped() {
        onRecheck?()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(isDark ? 0.14 : 0.10).cgColor
            layer?.borderColor = NSColor.systemOrange.withAlphaComponent(isDark ? 0.45 : 0.40).cgColor
        }
    }
}

// MARK: - Compact Metric Card

private final class InputMetricCard: NSView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let valueLabel = NSTextField(labelWithString: "0")
    private let subtitleLabel = NSTextField(labelWithString: "")

    init(title: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.borderWidth = 1

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 11, weight: .medium)
        titleLabel.textColor = .secondaryLabelColor

        valueLabel.font = .monospacedDigitSystemFont(ofSize: 18, weight: .bold)
        valueLabel.textColor = .labelColor

        subtitleLabel.font = .systemFont(ofSize: 10.5)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.lineBreakMode = .byTruncatingTail

        let stack = NSStackView(views: [titleLabel, valueLabel, subtitleLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 3
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12)
        ])
        updateColors()
    }

    required init?(coder: NSCoder) { nil }

    func update(value: String, subtitle: String) {
        valueLabel.stringValue = value
        subtitleLabel.stringValue = subtitle
        subtitleLabel.toolTip = subtitle
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(isDark ? 0.42 : 0.65).cgColor
            layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.6).cgColor
        }
    }
}

// MARK: - Pixel Heatmap Color Palette

private enum PixelHeatPalette {
    static func level(count: Int, maxCount: Int) -> Int {
        guard count > 0, maxCount > 0 else { return 0 }
        let ratio = sqrt(Double(count) / Double(maxCount))
        if ratio <= 0.28 { return 1 }
        if ratio <= 0.54 { return 2 }
        if ratio <= 0.80 { return 3 }
        return 4
    }

    static func fillColor(forLevel level: Int, isDark: Bool) -> NSColor {
        switch level {
        case 0:
            return isDark
                ? NSColor(calibratedRed: 0.19, green: 0.21, blue: 0.26, alpha: 1)
                : NSColor(calibratedRed: 0.84, green: 0.86, blue: 0.90, alpha: 1)
        case 1:
            return NSColor(calibratedRed: 0.16, green: 0.58, blue: 0.44, alpha: 1) // Mint Jade
        case 2:
            return NSColor(calibratedRed: 0.85, green: 0.63, blue: 0.14, alpha: 1) // Pixel Gold
        case 3:
            return NSColor(calibratedRed: 0.91, green: 0.40, blue: 0.17, alpha: 1) // Warm Tangerine
        default:
            return NSColor(calibratedRed: 0.88, green: 0.20, blue: 0.34, alpha: 1) // Vivid Crimson
        }
    }

    static func highlightColor(forLevel level: Int, isDark: Bool) -> NSColor {
        switch level {
        case 0:
            return isDark
                ? NSColor(calibratedRed: 0.28, green: 0.31, blue: 0.38, alpha: 1)
                : NSColor(calibratedRed: 0.94, green: 0.95, blue: 0.98, alpha: 1)
        case 1:
            return NSColor(calibratedRed: 0.30, green: 0.78, blue: 0.60, alpha: 1)
        case 2:
            return NSColor(calibratedRed: 0.98, green: 0.80, blue: 0.34, alpha: 1)
        case 3:
            return NSColor(calibratedRed: 0.99, green: 0.58, blue: 0.34, alpha: 1)
        default:
            return NSColor(calibratedRed: 0.99, green: 0.42, blue: 0.52, alpha: 1)
        }
    }

    static func shadowColor(forLevel level: Int, isDark: Bool) -> NSColor {
        switch level {
        case 0:
            return isDark
                ? NSColor(calibratedRed: 0.10, green: 0.11, blue: 0.15, alpha: 1)
                : NSColor(calibratedRed: 0.64, green: 0.67, blue: 0.73, alpha: 1)
        case 1:
            return NSColor(calibratedRed: 0.08, green: 0.36, blue: 0.26, alpha: 1)
        case 2:
            return NSColor(calibratedRed: 0.56, green: 0.39, blue: 0.06, alpha: 1)
        case 3:
            return NSColor(calibratedRed: 0.60, green: 0.22, blue: 0.08, alpha: 1)
        default:
            return NSColor(calibratedRed: 0.56, green: 0.09, blue: 0.18, alpha: 1)
        }
    }

    static let liveFlashRim = NSColor(calibratedRed: 0.22, green: 0.94, blue: 1.00, alpha: 1)
    static let liveFlashFill = NSColor(calibratedRed: 0.16, green: 0.74, blue: 0.92, alpha: 1)
}

// MARK: - macOS Pixel Keyboard Layout Model (Exact 15.0u per Row)

struct PixelKeySpec {
    let keyCode: UInt16
    let label: String
    let fullName: String
    let row: Int
    let xUnits: CGFloat
    let widthUnits: CGFloat
    let yOffsetFraction: CGFloat   // 0.0 for full key, 0.0 / 0.5 for stacked arrows
    let heightFraction: CGFloat    // 1.0 for full key, 0.5 for stacked arrows

    init(
        _ keyCode: UInt16,
        _ label: String,
        fullName: String? = nil,
        row: Int,
        x: CGFloat,
        w: CGFloat = 1.0,
        yFrac: CGFloat = 0.0,
        hFrac: CGFloat = 1.0
    ) {
        self.keyCode = keyCode
        self.label = label
        self.fullName = fullName ?? label
        self.row = row
        self.xUnits = x
        self.widthUnits = w
        self.yOffsetFraction = yFrac
        self.heightFraction = hFrac
    }
}

private enum PixelKeyboardLayout {
    static let totalUnitsX: CGFloat = 15.0
    static let totalRows: Int = 6

    static let allKeys: [PixelKeySpec] = {
        var list: [PixelKeySpec] = []

        // Row 0: Function Row (14 keys spanning 15.0u)
        let fnKeys: [(UInt16, String, String)] = [
            (53, "Esc", "Esc"), (122, "F1", "F1"), (120, "F2", "F2"), (99, "F3", "F3"),
            (118, "F4", "F4"), (96, "F5", "F5"), (97, "F6", "F6"), (98, "F7", "F7"),
            (100, "F8", "F8"), (101, "F9", "F9"), (109, "F10", "F10"), (103, "F11", "F11"),
            (111, "F12", "F12"), (117, "Del", L("向前删除 (Del)", "Forward Delete"))
        ]
        let fnW: CGFloat = totalUnitsX / CGFloat(fnKeys.count)
        for (i, item) in fnKeys.enumerated() {
            list.append(PixelKeySpec(item.0, item.1, fullName: item.2, row: 0, x: CGFloat(i) * fnW, w: fnW))
        }

        // Row 1: Number Row (13 x 1.0u + 2.0u = 15.0u)
        let row1: [(UInt16, String, CGFloat, String?)] = [
            (50, "`", 1.0, "` / ~"), (18, "1", 1.0, nil), (19, "2", 1.0, nil), (20, "3", 1.0, nil),
            (21, "4", 1.0, nil), (23, "5", 1.0, nil), (22, "6", 1.0, nil), (26, "7", 1.0, nil),
            (28, "8", 1.0, nil), (25, "9", 1.0, nil), (29, "0", 1.0, nil), (27, "-", 1.0, nil),
            (24, "=", 1.0, nil), (51, "⌫", 2.0, L("退格 (Delete)", "Delete"))
        ]
        var x: CGFloat = 0
        for (code, lbl, w, fn) in row1 {
            list.append(PixelKeySpec(code, lbl, fullName: fn, row: 1, x: x, w: w))
            x += w
        }

        // Row 2: QWERTY Row (1.5u + 12 x 1.0u + 1.5u = 15.0u)
        let row2: [(UInt16, String, CGFloat, String?)] = [
            (48, "⇥", 1.5, "Tab"), (12, "Q", 1.0, nil), (13, "W", 1.0, nil), (14, "E", 1.0, nil),
            (15, "R", 1.0, nil), (17, "T", 1.0, nil), (16, "Y", 1.0, nil), (32, "U", 1.0, nil),
            (34, "I", 1.0, nil), (31, "O", 1.0, nil), (35, "P", 1.0, nil), (33, "[", 1.0, nil),
            (30, "]", 1.0, nil), (42, "\\", 1.5, "\\")
        ]
        x = 0
        for (code, lbl, w, fn) in row2 {
            list.append(PixelKeySpec(code, lbl, fullName: fn, row: 2, x: x, w: w))
            x += w
        }

        // Row 3: ASDF Row (1.75u + 11 x 1.0u + 2.25u = 15.0u)
        let row3: [(UInt16, String, CGFloat, String?)] = [
            (57, "⇪", 1.75, "Caps Lock"), (0, "A", 1.0, nil), (1, "S", 1.0, nil), (2, "D", 1.0, nil),
            (3, "F", 1.0, nil), (5, "G", 1.0, nil), (4, "H", 1.0, nil), (38, "J", 1.0, nil),
            (40, "K", 1.0, nil), (37, "L", 1.0, nil), (41, ";", 1.0, nil), (39, "'", 1.0, nil),
            (36, "⏎", 2.25, L("回车 (Return)", "Return"))
        ]
        x = 0
        for (code, lbl, w, fn) in row3 {
            list.append(PixelKeySpec(code, lbl, fullName: fn, row: 3, x: x, w: w))
            x += w
        }

        // Row 4: ZXCV Row (2.25u + 10 x 1.0u + 2.75u = 15.0u)
        let row4: [(UInt16, String, CGFloat, String?)] = [
            (56, "⇧", 2.25, L("左 Shift", "Left Shift")), (6, "Z", 1.0, nil), (7, "X", 1.0, nil),
            (8, "C", 1.0, nil), (9, "V", 1.0, nil), (11, "B", 1.0, nil), (45, "N", 1.0, nil),
            (46, "M", 1.0, nil), (43, ",", 1.0, nil), (47, ".", 1.0, nil), (44, "/", 1.0, nil),
            (60, "⇧", 2.75, L("右 Shift", "Right Shift"))
        ]
        x = 0
        for (code, lbl, w, fn) in row4 {
            list.append(PixelKeySpec(code, lbl, fullName: fn, row: 4, x: x, w: w))
            x += w
        }

        // Row 5: Bottom Modifiers + Space + Inverted-T Arrows (15.0u exact)
        let row5Base: [(UInt16, String, CGFloat, String)] = [
            (63, "fn", 1.0, "Fn"),
            (59, "⌃", 1.0, "Control"),
            (58, "⌥", 1.0, L("左 Option", "Left Option")),
            (55, "⌘", 1.25, L("左 Command", "Left Command")),
            (49, "Space", 5.5, L("空格 (Space)", "Space")),
            (54, "⌘", 1.25, L("右 Command", "Right Command")),
            (61, "⌥", 1.0, L("右 Option", "Right Option")),
            (123, "◀", 1.0, L("左方向键", "Left Arrow"))
        ]
        x = 0
        for (code, lbl, w, fn) in row5Base {
            list.append(PixelKeySpec(code, lbl, fullName: fn, row: 5, x: x, w: w))
            x += w
        }
        // Stacked half-height Up / Down arrows at x = 13.0..14.0
        list.append(PixelKeySpec(126, "▲", fullName: L("上方向键", "Up Arrow"), row: 5, x: x, w: 1.0, yFrac: 0.0, hFrac: 0.5))
        list.append(PixelKeySpec(125, "▼", fullName: L("下方向键", "Down Arrow"), row: 5, x: x, w: 1.0, yFrac: 0.5, hFrac: 0.5))
        x += 1.0
        list.append(PixelKeySpec(124, "▶", fullName: L("右方向键", "Right Arrow"), row: 5, x: x, w: 1.0))

        return list
    }()

    private static let byCode: [UInt16: PixelKeySpec] = {
        var map: [UInt16: PixelKeySpec] = [:]
        for k in allKeys { map[k.keyCode] = k }
        return map
    }()

    static func shortLabel(for code: UInt16) -> String {
        let normalized = (code == 179) ? 63 : code
        if let spec = byCode[normalized] { return spec.label }
        if normalized == 76 { return "⏎" } // Numpad Enter
        return "#\(normalized)"
    }

    static func displayName(for code: UInt16) -> String {
        let normalized = (code == 179) ? 63 : code
        if let spec = byCode[normalized] { return spec.fullName }
        if normalized == 76 { return L("小键盘回车", "Numpad Enter") }
        return "Key #\(normalized)"
    }
}

// MARK: - 8-Bit Bitmap Pixel Font & Modifier Icon Renderer (Pure CoreGraphics)

private enum PixelBitmapGlyphs {
    /// Crisp 5x5 / 7x5 / 7x7 pixel-art bitmaps for keyboard legends, modifier icons, and arrows.
    static let legendBitmaps: [String: [String]] = [
        // Letters A-Z (5x5 chunky arcade font)
        "A": [".XXX.", "X...X", "XXXXX", "X...X", "X...X"],
        "B": ["XXXX.", "X...X", "XXXX.", "X...X", "XXXX."],
        "C": [".XXXX", "X....", "X....", "X....", ".XXXX"],
        "D": ["XXXX.", "X...X", "X...X", "X...X", "XXXX."],
        "E": ["XXXXX", "X....", "XXXX.", "X....", "XXXXX"],
        "F": ["XXXXX", "X....", "XXXX.", "X....", "X...."],
        "G": [".XXXX", "X....", "X..XX", "X...X", ".XXXX"],
        "H": ["X...X", "X...X", "XXXXX", "X...X", "X...X"],
        "I": [".XXX.", "..X..", "..X..", "..X..", ".XXX."],
        "J": ["..XXX", "...X.", "...X.", "X..X.", ".XX.."],
        "K": ["X...X", "X..X.", "XXX..", "X..X.", "X...X"],
        "L": ["X....", "X....", "X....", "X....", "XXXXX"],
        "M": ["X...X", "XX.XX", "X.X.X", "X...X", "X...X"],
        "N": ["X...X", "XX..X", "X.X.X", "X..XX", "X...X"],
        "O": [".XXX.", "X...X", "X...X", "X...X", ".XXX."],
        "P": ["XXXX.", "X...X", "XXXX.", "X....", "X...."],
        "Q": [".XXX.", "X...X", "X.X.X", "X..X.", ".XX.X"],
        "R": ["XXXX.", "X...X", "XXXX.", "X..X.", "X...X"],
        "S": [".XXXX", "X....", ".XXX.", "....X", "XXXX."],
        "T": ["XXXXX", "..X..", "..X..", "..X..", "..X.."],
        "U": ["X...X", "X...X", "X...X", "X...X", ".XXX."],
        "V": ["X...X", "X...X", "X...X", ".X.X.", "..X.."],
        "W": ["X...X", "X...X", "X.X.X", "XX.XX", "X...X"],
        "X": ["X...X", ".X.X.", "..X..", ".X.X.", "X...X"],
        "Y": ["X...X", ".X.X.", "..X..", "..X..", "..X.."],
        "Z": ["XXXXX", "...X.", "..X..", ".X...", "XXXXX"],

        // Digits 0-9 (4x5 crisp pixel numerals)
        "0": [".XX.", "X..X", "X..X", "X..X", ".XX."],
        "1": [".X..", "XX..", ".X..", ".X..", "XXX."],
        "2": ["XXX.", "...X", ".XX.", "X...", "XXXX"],
        "3": ["XXX.", "...X", ".XX.", "...X", "XXX."],
        "4": ["X..X", "X..X", "XXXX", "...X", "...X"],
        "5": ["XXXX", "X...", "XXX.", "...X", "XXX."],
        "6": [".XXX", "X...", "XXX.", "X..X", ".XX."],
        "7": ["XXXX", "...X", "..X.", ".X..", ".X.."],
        "8": [".XX.", "X..X", ".XX.", "X..X", ".XX."],
        "9": [".XX.", "X..X", ".XXX", "...X", "XXX."],

        // Punctuation (4x5 / 5x5)
        "`": ["X...", ".X..", "....", "....", "...."],
        "-": ["....", "....", "XXXX", "....", "...."],
        "=": ["....", "XXXX", "....", "XXXX", "...."],
        "[": ["XXX", "X..", "X..", "X..", "XXX"],
        "]": ["XXX", "..X", "..X", "..X", "XXX"],
        "\\": ["X...", ".X..", "..X.", "...X", "...."],
        ";": ["..", ".X", "..", ".X", "X."],
        "'": ["X", "X", ".", ".", "."],
        ",": ["..", "..", "..", ".X", "X."],
        ".": ["..", "..", "..", "..", "XX"],
        "/": ["...X", "..X.", ".X..", "X...", "...."],

        // Custom 8-bit macOS Modifier & Special Key Icons (7x7 / 7x5)
        "⌘": [
            "XX...XX",
            "X.X.X.X",
            "XXXXXXX",
            "..X.X..",
            "XXXXXXX",
            "X.X.X.X",
            "XX...XX"
        ],
        "⌥": [
            "XX..XXX",
            "..X....",
            "...X...",
            "....X..",
            ".....XX"
        ],
        "⌃": [
            "...X...",
            "..X.X..",
            ".X...X.",
            "X.....X",
            "......."
        ],
        "⇧": [
            "...X...",
            "..XXX..",
            ".XXXXX.",
            "XXXXXXX",
            "..X.X..",
            "..XXX.."
        ],
        "⇪": [
            "...X...",
            "..XXX..",
            ".XXXXX.",
            "..XXX..",
            ".......",
            ".XXXXX."
        ],
        "⌫": [
            "..XXXXX",
            ".X.X.XX",
            "X...X.X",
            ".X.X.XX",
            "..XXXXX"
        ],
        "⏎": [
            ".....XX",
            "..X..XX",
            ".XXXXXX",
            "..X....",
            "...X..."
        ],
        "⇥": [
            "...X..X",
            "....X.X",
            "XXXXX.X",
            "....X.X",
            "...X..X"
        ],
        "◀": [
            "...X",
            "..XX",
            ".XXX",
            "..XX",
            "...X"
        ],
        "▶": [
            "X...",
            "XX..",
            "XXX.",
            "XX..",
            "X..."
        ],
        "▲": [
            "..X..",
            ".XXX.",
            "XXXXX"
        ],
        "▼": [
            "XXXXX",
            ".XXX.",
            "..X.."
        ]
    ]

    /// Compact 3x5 pixel numerals for per-key counts so even 4-char counts ("1.2k") stay crisp.
    static let compactDigits: [Character: [String]] = [
        "0": ["XXX", "X.X", "X.X", "X.X", "XXX"],
        "1": [".X.", "XX.", ".X.", ".X.", "XXX"],
        "2": ["XXX", "..X", "XXX", "X..", "XXX"],
        "3": ["XXX", "..X", "XXX", "..X", "XXX"],
        "4": ["X.X", "X.X", "XXX", "..X", "..X"],
        "5": ["XXX", "X..", "XXX", "..X", "XXX"],
        "6": ["XXX", "X..", "XXX", "X.X", "XXX"],
        "7": ["XXX", "..X", "..X", ".X.", ".X."],
        "8": ["XXX", "X.X", "XXX", "X.X", "XXX"],
        "9": ["XXX", "X.X", "XXX", "..X", "XXX"],
        ".": [".", ".", ".", ".", "X"],
        "K": ["X.X", "X.X", "XX.", "X.X", "X.X"],
        "E": ["XXX", "X..", "XX.", "X..", "XXX"],
        "S": ["XXX", "X..", "XXX", "..X", "XXX"],
        "C": ["XXX", "X..", "X..", "X..", "XXX"],
        "F": ["XXX", "X..", "XX.", "X..", "X.."],
        "N": ["X.X", "XXX", "XXX", "X.X", "X.X"],
        "D": ["XX.", "X.X", "X.X", "X.X", "XX."],
        "L": ["X..", "X..", "X..", "X..", "XXX"],
        "P": ["XXX", "X.X", "XXX", "X..", "X.."],
        "A": [".X.", "X.X", "XXX", "X.X", "X.X"],
        "B": ["XX.", "X.X", "XX.", "X.X", "XX."],
        "I": ["XXX", ".X.", ".X.", ".X.", "XXX"],
        "T": ["XXX", ".X.", ".X.", ".X.", ".X."],
        "-": ["...", "...", "XXX", "...", "..."]
    ]

    static func measureLegend(_ text: String, px: CGFloat) -> CGSize {
        if let icon = legendBitmaps[text] {
            let cols = icon.first?.count ?? 0
            return CGSize(width: CGFloat(cols) * px, height: CGFloat(icon.count) * px)
        }
        let upper = text.uppercased()
        let useCompact = upper.count > 1
        var totalCols = 0
        var maxRows = 5
        for (idx, ch) in upper.enumerated() {
            let bmp = useCompact ? (compactDigits[ch] ?? legendBitmaps[String(ch)]) : (legendBitmaps[String(ch)] ?? compactDigits[ch])
            let cols = bmp?.first?.count ?? 3
            let rows = bmp?.count ?? 5
            totalCols += cols
            if idx < upper.count - 1 { totalCols += 1 }
            maxRows = max(maxRows, rows)
        }
        return CGSize(width: CGFloat(totalCols) * px, height: CGFloat(maxRows) * px)
    }

    static func drawLegend(
        _ text: String,
        centeredIn rect: CGRect,
        px: CGFloat,
        color: NSColor,
        shadowColor: NSColor?,
        ctx: CGContext
    ) {
        let size = measureLegend(text, px: px)
        let originX = floor(rect.minX + (rect.width - size.width) * 0.5)
        let originY = floor(rect.minY + (rect.height - size.height) * 0.5)

        if let icon = legendBitmaps[text] {
            if let shadow = shadowColor {
                drawBitmap(icon, at: CGPoint(x: originX + px * 0.5, y: originY + px * 0.5), px: px, color: shadow, ctx: ctx)
            }
            drawBitmap(icon, at: CGPoint(x: originX, y: originY), px: px, color: color, ctx: ctx)
            return
        }

        let upper = text.uppercased()
        let useCompact = upper.count > 1
        var cursorX = originX
        for ch in upper {
            let bmp = useCompact ? (compactDigits[ch] ?? legendBitmaps[String(ch)]) : (legendBitmaps[String(ch)] ?? compactDigits[ch])
            guard let glyph = bmp else {
                cursorX += 3 * px
                continue
            }
            if let shadow = shadowColor {
                drawBitmap(glyph, at: CGPoint(x: cursorX + max(1, floor(px * 0.5)), y: originY + max(1, floor(px * 0.5))), px: px, color: shadow, ctx: ctx)
            }
            drawBitmap(glyph, at: CGPoint(x: cursorX, y: originY), px: px, color: color, ctx: ctx)
            cursorX += CGFloat((glyph.first?.count ?? 3) + 1) * px
        }
    }

    static func drawCompactString(
        _ text: String,
        at origin: CGPoint,
        px: CGFloat,
        color: NSColor,
        shadowColor: NSColor?,
        ctx: CGContext
    ) {
        let upper = text.uppercased()
        var cursorX = floor(origin.x)
        let oy = floor(origin.y)
        for ch in upper {
            guard let glyph = compactDigits[ch] else {
                cursorX += 2 * px
                continue
            }
            if let shadow = shadowColor {
                drawBitmap(glyph, at: CGPoint(x: cursorX + 1, y: oy + 1), px: px, color: shadow, ctx: ctx)
            }
            drawBitmap(glyph, at: CGPoint(x: cursorX, y: oy), px: px, color: color, ctx: ctx)
            cursorX += CGFloat((glyph.first?.count ?? 3) + 1) * px
        }
    }

    static func measureCompactString(_ text: String, px: CGFloat) -> CGSize {
        let upper = text.uppercased()
        var totalCols = 0
        for (idx, ch) in upper.enumerated() {
            let cols = compactDigits[ch]?.first?.count ?? 2
            totalCols += cols
            if idx < upper.count - 1 { totalCols += 1 }
        }
        return CGSize(width: CGFloat(totalCols) * px, height: 5 * px)
    }

    private static func drawBitmap(_ bitmap: [String], at origin: CGPoint, px: CGFloat, color: NSColor, ctx: CGContext) {
        ctx.setFillColor(color.cgColor)
        for (r, row) in bitmap.enumerated() {
            for (c, ch) in row.enumerated() where ch == "X" {
                ctx.fill(CGRect(x: origin.x + CGFloat(c) * px, y: origin.y + CGFloat(r) * px, width: px, height: px))
            }
        }
    }
}

// MARK: - Authentic 8-Bit Pixel-Art Keyboard Canvas

@MainActor
private final class PixelKeyboardCanvasView: NSView {
    var onHoverKey: ((PixelKeySpec?, Int, Int) -> Void)?

    private var counts: [UInt16: Int] = [:]
    private var maxCount: Int = 1
    private var totalKeystrokes: Int = 0
    private var activeFlashCodes: Set<UInt16> = []
    private var hoveredKeyCode: UInt16?
    private var keyRects: [(spec: PixelKeySpec, rect: CGRect)] = []
    private var trackingAreaRef: NSTrackingArea?

    override var isFlipped: Bool { true }

    func updateCounts(_ newCounts: [UInt16: Int], totalKeystrokes: Int) {
        self.counts = newCounts
        self.totalKeystrokes = totalKeystrokes
        self.maxCount = max(newCounts.values.max() ?? 1, 1)
        needsDisplay = true
    }

    func flashKey(_ keyCode: UInt16) {
        let mapped: UInt16
        if keyCode == 76 {
            mapped = 36
        } else if keyCode == 179 {
            mapped = 63
        } else {
            mapped = keyCode
        }
        activeFlashCodes.insert(mapped)
        needsDisplay = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            self?.activeFlashCodes.remove(mapped)
            self?.needsDisplay = true
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if let hit = keyRects.first(where: { $0.rect.contains(pt) }) {
            if hoveredKeyCode != hit.spec.keyCode {
                hoveredKeyCode = hit.spec.keyCode
                let c = countForKey(hit.spec.keyCode)
                onHoverKey?(hit.spec, c, totalKeystrokes)
                needsDisplay = true
            }
        } else if hoveredKeyCode != nil {
            hoveredKeyCode = nil
            onHoverKey?(nil, 0, totalKeystrokes)
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        if hoveredKeyCode != nil {
            hoveredKeyCode = nil
            onHoverKey?(nil, 0, totalKeystrokes)
            needsDisplay = true
        }
    }

    private func countForKey(_ code: UInt16) -> Int {
        if code == 36 {
            return (counts[36] ?? 0) + (counts[76] ?? 0)
        }
        if code == 63 {
            return (counts[63] ?? 0) + (counts[179] ?? 0)
        }
        return counts[code] ?? 0
    }

    private func snap(_ value: CGFloat, to unit: CGFloat) -> CGFloat {
        floor(value / unit) * unit
    }

    /// Draws an authentic notched 8-bit pixel rectangle (missing 4 outer corner pixels).
    private func fillNotchedPixelRect(_ rect: CGRect, notch: CGFloat, ctx: CGContext) {
        guard rect.width > notch * 2, rect.height > notch * 2 else {
            ctx.fill(rect)
            return
        }
        ctx.fill(CGRect(x: rect.minX + notch, y: rect.minY, width: rect.width - notch * 2, height: rect.height))
        ctx.fill(CGRect(x: rect.minX, y: rect.minY + notch, width: rect.width, height: rect.height - notch * 2))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        ctx.saveGState()
        ctx.setShouldAntialias(false)
        ctx.interpolationQuality = .none

        let px: CGFloat = 2
        let w = snap(bounds.width, to: px)
        let h = snap(bounds.height, to: px)
        guard w > 80, h > 80 else {
            ctx.restoreGState()
            return
        }

        // 1. Chunky 8-Bit Retro Mechanical Keyboard Chassis
        let chassisOutline = NSColor(calibratedRed: 0.03, green: 0.04, blue: 0.06, alpha: 1)
        let chassisBody = isDark
            ? NSColor(calibratedRed: 0.14, green: 0.16, blue: 0.21, alpha: 1)
            : NSColor(calibratedRed: 0.26, green: 0.29, blue: 0.36, alpha: 1)
        let chassisHighlight = isDark
            ? NSColor(calibratedRed: 0.29, green: 0.33, blue: 0.42, alpha: 1)
            : NSColor(calibratedRed: 0.43, green: 0.47, blue: 0.56, alpha: 1)
        let chassisLip = isDark
            ? NSColor(calibratedRed: 0.08, green: 0.09, blue: 0.13, alpha: 1)
            : NSColor(calibratedRed: 0.16, green: 0.18, blue: 0.24, alpha: 1)
        let wellBg = isDark
            ? NSColor(calibratedRed: 0.06, green: 0.07, blue: 0.10, alpha: 1)
            : NSColor(calibratedRed: 0.12, green: 0.14, blue: 0.18, alpha: 1)

        // Outer stepped 8-bit chassis silhouette (notched 4pt corners, thick black border)
        let bezelPx: CGFloat = 3
        ctx.setFillColor(chassisOutline.cgColor)
        fillNotchedPixelRect(CGRect(x: 0, y: 0, width: w, height: h), notch: bezelPx * 2, ctx: ctx)

        // Main chassis plate
        let bodyRect = CGRect(x: bezelPx, y: bezelPx, width: w - bezelPx * 2, height: h - bezelPx * 2)
        ctx.setFillColor(chassisBody.cgColor)
        fillNotchedPixelRect(bodyRect, notch: bezelPx, ctx: ctx)

        // Chunky 8-bit bottom front lip (retro mechanical keyboard slope)
        ctx.setFillColor(chassisLip.cgColor)
        ctx.fill(CGRect(x: bezelPx * 2, y: h - bezelPx * 3, width: w - bezelPx * 4, height: bezelPx * 2))

        // Top & left crisp pixel highlight bevel
        ctx.setFillColor(chassisHighlight.cgColor)
        ctx.fill(CGRect(x: bezelPx * 2, y: bezelPx, width: w - bezelPx * 4, height: bezelPx))
        ctx.fill(CGRect(x: bezelPx, y: bezelPx * 2, width: bezelPx, height: h - bezelPx * 5))

        // 4 retro 8-bit corner rivets/screws
        let rivetPositions: [CGPoint] = [
            CGPoint(x: 8, y: 8),
            CGPoint(x: w - 12, y: 8),
            CGPoint(x: 8, y: h - 12),
            CGPoint(x: w - 12, y: h - 12)
        ]
        for rp in rivetPositions {
            ctx.setFillColor(chassisOutline.cgColor)
            ctx.fill(CGRect(x: rp.x, y: rp.y, width: 4, height: 4))
            ctx.setFillColor(chassisHighlight.cgColor)
            ctx.fill(CGRect(x: rp.x, y: rp.y, width: 2, height: 2))
        }

        // Retro top-left 8-bit pixel badge ("8-BIT")
        PixelBitmapGlyphs.drawCompactString(
            "8-BIT",
            at: CGPoint(x: 18, y: 7),
            px: 1.5,
            color: chassisHighlight,
            shadowColor: chassisOutline,
            ctx: ctx
        )

        // Chunky 8-bit pixel status LEDs in dark recessed housings at top-right
        let ledColors: [NSColor] = [
            activeFlashCodes.isEmpty ? NSColor(calibratedRed: 0.22, green: 0.80, blue: 0.52, alpha: 1) : PixelHeatPalette.liveFlashRim,
            NSColor(calibratedRed: 0.98, green: 0.74, blue: 0.20, alpha: 1),
            NSColor(calibratedRed: 0.92, green: 0.26, blue: 0.38, alpha: 1)
        ]
        for (idx, c) in ledColors.enumerated() {
            let lx = w - 26 - CGFloat(idx) * 14
            let ly: CGFloat = 7
            ctx.setFillColor(chassisOutline.cgColor)
            ctx.fill(CGRect(x: lx - 2, y: ly - 1, width: 10, height: 7))
            ctx.setFillColor(c.cgColor)
            ctx.fill(CGRect(x: lx, y: ly + 1, width: 6, height: 3))
            ctx.setFillColor(NSColor.white.withAlphaComponent(0.75).cgColor)
            ctx.fill(CGRect(x: lx, y: ly + 1, width: 2, height: 2))
        }

        // Recessed inner pixel key well
        let padX: CGFloat = 12
        let padTop: CGFloat = 18
        let padBottom: CGFloat = 14
        let wellRect = CGRect(
            x: snap(padX, to: px),
            y: snap(padTop, to: px),
            width: snap(w - padX * 2, to: px),
            height: snap(h - padTop - padBottom, to: px)
        )
        ctx.setFillColor(chassisOutline.cgColor)
        ctx.fill(CGRect(x: wellRect.minX - px, y: wellRect.minY - px, width: wellRect.width + px * 2, height: wellRect.height + px * 2))
        ctx.setFillColor(wellBg.cgColor)
        ctx.fill(wellRect)

        // Subtle bottom-right inner well bevel rim
        ctx.setFillColor(chassisHighlight.withAlphaComponent(0.35).cgColor)
        ctx.fill(CGRect(x: wellRect.minX, y: wellRect.maxY, width: wellRect.width + px, height: px))

        // 2. Compute & Draw Every Chunky 8-Bit Pixel Keycap
        let gap: CGFloat = px * 2
        let innerRect = wellRect.insetBy(dx: px * 2, dy: px * 2)
        let unitW = innerRect.width / PixelKeyboardLayout.totalUnitsX
        let rowH = snap((innerRect.height - gap * CGFloat(PixelKeyboardLayout.totalRows - 1)) / CGFloat(PixelKeyboardLayout.totalRows), to: px)

        keyRects.removeAll(keepingCapacity: true)

        for spec in PixelKeyboardLayout.allKeys {
            let kx = snap(innerRect.minX + spec.xUnits * unitW, to: px) + px
            let nextX = snap(innerRect.minX + (spec.xUnits + spec.widthUnits) * unitW, to: px) - px
            let kw = max(nextX - kx, px * 6)
            let rowY = innerRect.minY + CGFloat(spec.row) * (rowH + gap)
            let ky: CGFloat
            let kh: CGFloat
            if spec.heightFraction < 1.0 {
                let halfH = snap((rowH - px) / 2, to: px)
                ky = rowY + (spec.yOffsetFraction > 0 ? halfH + px : 0)
                kh = max(halfH, px * 5)
            } else {
                ky = rowY
                kh = max(rowH, px * 8)
            }
            let rect = CGRect(x: kx, y: ky, width: kw, height: kh)
            keyRects.append((spec, rect))

            let count = countForKey(spec.keyCode)
            let level = PixelHeatPalette.level(count: count, maxCount: maxCount)
            let isPressed = activeFlashCodes.contains(spec.keyCode)
            let isHovered = (hoveredKeyCode == spec.keyCode)

            drawPixelKeycap(
                ctx: ctx,
                rect: rect,
                px: px,
                spec: spec,
                count: count,
                level: level,
                isPressed: isPressed,
                isHovered: isHovered,
                isDark: isDark
            )
        }

        ctx.restoreGState()
    }

    private func drawPixelKeycap(
        ctx: CGContext,
        rect: CGRect,
        px: CGFloat,
        spec: PixelKeySpec,
        count: Int,
        level: Int,
        isPressed: Bool,
        isHovered: Bool,
        isDark: Bool
    ) {
        let isHalfHeight = (spec.heightFraction < 1.0)
        let pressShift: CGFloat = isPressed ? px : 0
        let skirtH: CGFloat = isHalfHeight ? px : (isPressed ? px : px * 2)

        let outlineColor = isPressed
            ? PixelHeatPalette.liveFlashRim
            : (isHovered ? NSColor.white : NSColor(calibratedRed: 0.03, green: 0.04, blue: 0.06, alpha: 1))
        let fillColor = isPressed
            ? PixelHeatPalette.liveFlashFill
            : PixelHeatPalette.fillColor(forLevel: level, isDark: isDark)
        let highlightColor = isPressed
            ? PixelHeatPalette.liveFlashRim
            : PixelHeatPalette.highlightColor(forLevel: level, isDark: isDark)
        let shadowColor = PixelHeatPalette.shadowColor(forLevel: level, isDark: isDark)

        // 1. Notched 8-bit outer pixel border (missing 4 outer corner pixels -> unmistakable retro silhouette)
        ctx.setFillColor(outlineColor.cgColor)
        fillNotchedPixelRect(rect, notch: px, ctx: ctx)

        // 2. Chunky 3D pixel keycap skirt
        let inner = rect.insetBy(dx: px, dy: px)
        ctx.setFillColor(shadowColor.cgColor)
        ctx.fill(inner)

        // 3. Keycap top face
        let faceRect = CGRect(
            x: inner.minX,
            y: inner.minY + pressShift,
            width: inner.width,
            height: max(inner.height - skirtH, px * 3)
        )
        ctx.setFillColor(fillColor.cgColor)
        ctx.fill(faceRect)

        // 4. Crisp 8-bit bevel: 2pt top & left highlight, 2pt right shade, and 2x2 top-left specular glint
        ctx.setFillColor(highlightColor.cgColor)
        ctx.fill(CGRect(x: faceRect.minX, y: faceRect.minY, width: faceRect.width, height: px))
        ctx.fill(CGRect(x: faceRect.minX, y: faceRect.minY, width: px, height: faceRect.height))

        ctx.setFillColor(shadowColor.withAlphaComponent(0.55).cgColor)
        ctx.fill(CGRect(x: faceRect.maxX - px, y: faceRect.minY + px, width: px, height: max(0, faceRect.height - px)))

        // Top-left 2x2 pixel glint dot
        ctx.setFillColor(NSColor.white.withAlphaComponent(level >= 1 ? 0.45 : 0.22).cgColor)
        ctx.fill(CGRect(x: faceRect.minX, y: faceRect.minY, width: px, height: px))

        // 5. Classic 8-bit checkerboard pixel dither band on high-heat keys (level 3-4)
        if level >= 3 && !isPressed && !isHalfHeight && faceRect.height >= px * 7 {
            ctx.setFillColor(shadowColor.withAlphaComponent(0.38).cgColor)
            let ditherY = faceRect.maxY - px
            var dx = faceRect.minX + px
            var step = 0
            while dx + px <= faceRect.maxX - px {
                if step % 2 == 0 {
                    ctx.fill(CGRect(x: dx, y: ditherY, width: px, height: px))
                }
                dx += px
                step += 1
            }
        }

        // 6. Crisp 8-Bit Bitmap Pixel Legend & Compact Pixel Count
        let glyphColor: NSColor
        let glyphShadow: NSColor?
        if isPressed || level >= 1 {
            glyphColor = .white
            glyphShadow = shadowColor.blended(withFraction: 0.45, of: .black) ?? shadowColor
        } else {
            glyphColor = isDark
                ? NSColor(calibratedWhite: 0.90, alpha: 1)
                : NSColor(calibratedWhite: 0.14, alpha: 1)
            glyphShadow = isDark ? NSColor(calibratedRed: 0.05, green: 0.06, blue: 0.09, alpha: 0.85) : nil
        }

        let showCount = (count > 0 && !isHalfHeight && faceRect.height >= 22)
        let legendBox = showCount
            ? CGRect(x: faceRect.minX + px, y: faceRect.minY + px, width: max(4, faceRect.width - px * 2), height: max(8, faceRect.height * 0.56))
            : faceRect.insetBy(dx: px, dy: px)

        // Pick largest integer pixel size (2pt preferred, 1pt fallback for narrow/multi-char keys) that fits cleanly
        let candidatePx: CGFloat = isHalfHeight ? 1.5 : 2.0
        let testSize = PixelBitmapGlyphs.measureLegend(spec.label, px: candidatePx)
        let legendPx: CGFloat
        if testSize.width <= legendBox.width - 2 && testSize.height <= legendBox.height {
            legendPx = candidatePx
        } else {
            legendPx = max(1.0, min(1.5, floor(min((legendBox.width - 2) / max(testSize.width / candidatePx, 1), legendBox.height / max(testSize.height / candidatePx, 1)) * 2) / 2))
        }

        PixelBitmapGlyphs.drawLegend(
            spec.label,
            centeredIn: legendBox,
            px: legendPx,
            color: glyphColor,
            shadowColor: glyphShadow,
            ctx: ctx
        )

        if showCount {
            let countText = PixelInputHeatmapView.formatCompactKeyCount(count)
            let maxCountW = max(8, faceRect.width - px * 2)
            let countPx: CGFloat = (PixelBitmapGlyphs.measureCompactString(countText, px: 1.5).width <= maxCountW) ? 1.5 : 1.0
            let countSize = PixelBitmapGlyphs.measureCompactString(countText, px: countPx)
            let cx = floor(faceRect.minX + (faceRect.width - countSize.width) * 0.5)
            let cy = floor(faceRect.maxY - countSize.height - (level >= 3 ? px * 1.5 : px))
            PixelBitmapGlyphs.drawCompactString(
                countText,
                at: CGPoint(x: cx, y: cy),
                px: countPx,
                color: glyphColor.withAlphaComponent(0.95),
                shadowColor: glyphShadow,
                ctx: ctx
            )
        }
    }
}

// MARK: - Crisp Pixel-Art Mouse Canvas

@MainActor
private final class PixelMouseCanvasView: NSView {
    enum ButtonPart {
        case left, right, scroll
    }

    private var leftClicks = 0
    private var rightClicks = 0
    private var scrollEvents = 0
    private var distanceMeters = 0.0
    private var activeFlash: Set<ButtonPart> = []

    override var isFlipped: Bool { true }

    func updateStats(leftClicks: Int, rightClicks: Int, scrollEvents: Int, distanceMeters: Double) {
        self.leftClicks = leftClicks
        self.rightClicks = rightClicks
        self.scrollEvents = scrollEvents
        self.distanceMeters = distanceMeters
        needsDisplay = true
    }

    func flash(button: ButtonPart) {
        activeFlash.insert(button)
        needsDisplay = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            self?.activeFlash.remove(button)
            self?.needsDisplay = true
        }
    }

    // 22x26 Procedural Pixel-Art Mouse Template:
    // '.' = empty, 'O' = dark outline, 'C' = cable, 'L' = left button, 'R' = right button,
    // 'W' = scroll wheel, 'B' = body, 'H' = highlight, 'S' = shadow, 'A' = accent badge
    private static let mouseGrid: [String] = [
        "..........CC..........",
        "..........CC..........",
        ".........CC...........",
        ".........CC...........",
        "......OOOOOOOOOO......",
        "....OOLLLLWWWRRROO....",
        "...OLLHLLLWWWRRHRRO...",
        "..OLLHLLLLWWWRRRHRRO..",
        "..OLLLLLLLWWWRRRRRRO..",
        "..OLLLLLLLWWWRRRRRRO..",
        "..OLLLLLLLWWWRRRRRRO..",
        "..OLLLLLLLWWWRRRRRRO..",
        "..OLLLLLLOOOOORRRRRO..",
        "..OOOOOOOOOOOOOOOOOO..",
        "..OBBBBBBBBBBBBBBBBO..",
        "..OBHBBBBBBBBBBBBBBO..",
        "..OBHBBBBBBBBBBBBBBO..",
        "..OBBBBBBBAAABBBBBBO..",
        "..OBBBBBBBAAABBBBBBO..",
        "..OBBBBBBBBBBBBBBBBO..",
        "..OBBBBBBBBBBBBBBBBO..",
        "...OBBBBBBBBBBBBBBO...",
        "...OSBBBBBBBBBBBBSO...",
        "....OSSSSSSSSSSSSO....",
        ".....OOOOOOOOOOOO.....",
        "......................"
    ]

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        ctx.saveGState()
        ctx.setShouldAntialias(false)
        ctx.interpolationQuality = .none

        let w = floor(bounds.width)
        let h = floor(bounds.height)

        // Pixel desk pad container matching the keyboard chassis
        let chassisBg = isDark
            ? NSColor(calibratedRed: 0.11, green: 0.12, blue: 0.16, alpha: 1)
            : NSColor(calibratedRed: 0.24, green: 0.26, blue: 0.32, alpha: 1)
        let chassisRim = isDark
            ? NSColor(calibratedRed: 0.25, green: 0.28, blue: 0.35, alpha: 1)
            : NSColor(calibratedRed: 0.38, green: 0.41, blue: 0.48, alpha: 1)
        let chassisShadow = NSColor(calibratedRed: 0.05, green: 0.06, blue: 0.09, alpha: 1)

        let px: CGFloat = 2
        ctx.setFillColor(chassisShadow.cgColor)
        ctx.fill(CGRect(x: px, y: 0, width: w - px * 2, height: h))
        ctx.fill(CGRect(x: 0, y: px, width: w, height: h - px * 2))
        ctx.setFillColor(chassisBg.cgColor)
        ctx.fill(CGRect(x: px, y: px, width: w - px * 2, height: h - px * 3))
        ctx.setFillColor(chassisRim.cgColor)
        ctx.fill(CGRect(x: px * 2, y: px, width: w - px * 4, height: px))

        // Heatmap levels for Left / Right / Scroll
        let maxMouse = max(leftClicks, rightClicks, scrollEvents, 1)
        let leftLevel = PixelHeatPalette.level(count: leftClicks, maxCount: maxMouse)
        let rightLevel = PixelHeatPalette.level(count: rightClicks, maxCount: maxMouse)
        let scrollLevel = PixelHeatPalette.level(count: scrollEvents, maxCount: maxMouse)

        let leftFill = activeFlash.contains(.left) ? PixelHeatPalette.liveFlashFill : PixelHeatPalette.fillColor(forLevel: leftLevel, isDark: true)
        let rightFill = activeFlash.contains(.right) ? PixelHeatPalette.liveFlashFill : PixelHeatPalette.fillColor(forLevel: rightLevel, isDark: true)
        let scrollFill = activeFlash.contains(.scroll) ? PixelHeatPalette.liveFlashRim : PixelHeatPalette.fillColor(forLevel: scrollLevel, isDark: true)

        let rows = Self.mouseGrid.count
        let cols = Self.mouseGrid[0].count
        let cellSize: CGFloat = 6
        let drawW = CGFloat(cols) * cellSize
        let originX = floor((w - drawW) / 2)
        let originY: CGFloat = 14

        for (r, rowStr) in Self.mouseGrid.enumerated() {
            for (c, ch) in rowStr.enumerated() {
                guard ch != "." else { continue }
                let color: NSColor
                switch ch {
                case "O": color = NSColor(calibratedRed: 0.04, green: 0.05, blue: 0.08, alpha: 1)
                case "C": color = NSColor(calibratedRed: 0.34, green: 0.38, blue: 0.46, alpha: 1)
                case "L": color = leftFill
                case "R": color = rightFill
                case "W": color = (r % 2 == 0) ? scrollFill : scrollFill.blended(withFraction: 0.35, of: .black) ?? scrollFill
                case "B": color = NSColor(calibratedRed: 0.22, green: 0.25, blue: 0.31, alpha: 1)
                case "H":
                    if r < 13 {
                        color = (c < 10)
                            ? (activeFlash.contains(.left) ? PixelHeatPalette.liveFlashRim : PixelHeatPalette.highlightColor(forLevel: leftLevel, isDark: true))
                            : (activeFlash.contains(.right) ? PixelHeatPalette.liveFlashRim : PixelHeatPalette.highlightColor(forLevel: rightLevel, isDark: true))
                    } else {
                        color = NSColor(calibratedRed: 0.32, green: 0.36, blue: 0.44, alpha: 1)
                    }
                case "S": color = NSColor(calibratedRed: 0.14, green: 0.16, blue: 0.21, alpha: 1)
                case "A": color = NSColor(calibratedRed: 0.26, green: 0.84, blue: 0.94, alpha: 0.9)
                default: continue
                }
                ctx.setFillColor(color.cgColor)
                ctx.fill(CGRect(x: originX + CGFloat(c) * cellSize, y: originY + CGFloat(r) * cellSize, width: cellSize, height: cellSize))
            }
        }

        // Compact pixel-aligned counters underneath the pixel mouse
        let statsTop = originY + CGFloat(rows) * cellSize + 8
        let items: [(label: String, val: String, color: NSColor)] = [
            (L("左键", "Left"), PixelInputHeatmapView.formatCount(leftClicks), leftFill),
            (L("右键", "Right"), PixelInputHeatmapView.formatCount(rightClicks), rightFill),
            (L("滚轮", "Scroll"), PixelInputHeatmapView.formatCount(scrollEvents), scrollFill),
            (L("里程", "Dist"), PixelInputHeatmapView.formatDistance(distanceMeters), NSColor(calibratedRed: 0.36, green: 0.80, blue: 0.96, alpha: 1))
        ]

        let colW = floor((w - 24) / 2)
        for (idx, item) in items.enumerated() {
            let col = idx % 2
            let row = idx / 2
            let bx = 12 + CGFloat(col) * colW
            let by = statsTop + CGFloat(row) * 38

            // Tiny pixel dot indicator
            ctx.setFillColor(item.color.cgColor)
            ctx.fill(CGRect(x: bx, y: by + 4, width: 6, height: 6))

            let lblStr = NSAttributedString(string: item.label, attributes: [
                .font: NSFont.systemFont(ofSize: 10, weight: .medium),
                .foregroundColor: NSColor(calibratedWhite: 0.72, alpha: 1)
            ])
            lblStr.draw(at: NSPoint(x: bx + 10, y: by))

            let valStr = NSAttributedString(string: item.val, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .bold),
                .foregroundColor: NSColor.white
            ])
            valStr.draw(at: NSPoint(x: bx + 10, y: by + 14))
        }

        ctx.restoreGState()
    }
}



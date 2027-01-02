import AppKit
import Foundation

// MARK: - Unified Productivity & AI Quota Desktop Widget

@MainActor
private enum ProductivityWidgetMode: Int {
    case overview = 0
    case inputStats = 1
    case llmQuota = 2
}

@MainActor
final class ProductivityWidgetPanel: DesktopWidgetBasePanel {
    private var inputToken: UUID?
    private var quotaToken: UUID?
    private var visibilityObserver: NSObjectProtocol?
    private var lastInputSnapshot: InputStatsSnapshot?
    private var lastQuotaBundle: LLMQuotaBundle?
    private var mode: ProductivityWidgetMode = .overview

    private let titleLabel = NSTextField(labelWithString: "")
    private let modeSwitch = NSSegmentedControl()
    private let refreshButton = NSButton()
    private let lockButton = NSButton()

    // Input stats views
    private let inputSection = NSStackView()
    private let permissionBanner = NSStackView()
    private let permissionLabel = NSTextField(wrappingLabelWithString: "")
    private let permissionBtn = NSButton()
    private let keyCountValue = NSTextField(labelWithString: "0")
    private let clickCountValue = NSTextField(labelWithString: "0")
    private let kpmBadgeLabel = NSTextField(labelWithString: "0 KPM")
    private let distanceValue = NSTextField(labelWithString: "0 m")
    private let hourlyChartTitle = NSTextField(labelWithString: "")
    private let hourlyChart = MiniActivityBarChartView()
    private let categoryLineLabel = NSTextField(labelWithString: "")

    // LLM quota views
    private let quotaSection = NSStackView()
    private let quotaHeaderLabel = NSTextField(labelWithString: "")
    private let quotaUpdatedLabel = NSTextField(labelWithString: "")
    private let tokenSummaryContainer = AppearanceAwareView()
    private let tokenSummaryTitleLabel = NSTextField(labelWithString: "")
    private let tokenTotalRollingLabel = RollingNumberLabel(
        font: RollingNumberLabel.makeRoundedTabularFont(size: 21, weight: .semibold),
        textColor: .labelColor
    )
    private let tokenCostDetailLabel = NSTextField(labelWithString: "")
    private let tokenMeterBar = SegmentedMeterBarView(barHeight: 7, showsLegend: true)
    private let quotaCardsStack = NSStackView()

    private let midSeparator = SoftSeparatorView(axis: .horizontal)
    private var mainStack: NSStackView?
    private struct QuotaCard {
        let snapshot: LLMProviderQuotaSnapshot
        let compact: Bool
        let expanded: Bool
        let view: NSView
    }
    private var quotaCards: [LLMProviderKind: QuotaCard] = [:]
    private var expandedQuotaProviders: Set<LLMProviderKind> = []
    private var quotaEmptyLabel: NSTextField?

    init() {
        super.init(size: NSSize(width: 308, height: 320))
        setupContent()
        updatePanelHeightToFit(anchorTop: false)
        ensureVisibleOnCurrentScreens()

        visibilityObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: self, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reconcileVisibility() }
        }
    }

    func reconcileVisibility() {
        let visible = isVisible && occlusionState.contains(.visible)
        let wantsInput = visible && mode != .llmQuota
        let wantsQuota = visible && mode != .inputStats
        if wantsInput && inputToken == nil {
            inputToken = GlobalInputStatsService.shared.subscribeSnapshots { [weak self] snap in
                guard let self, self.mode != .llmQuota, self.isVisible, self.occlusionState.contains(.visible) else { return }
                self.lastInputSnapshot = snap
                self.renderInput(snap)
            }
        } else if !wantsInput, let token = inputToken {
            inputToken = nil
            GlobalInputStatsService.shared.unsubscribeSnapshots(token)
            lastInputSnapshot = nil
        }
        if wantsQuota && quotaToken == nil {
            quotaToken = LLMQuotaService.shared.subscribe { [weak self] bundle in
                guard let self, self.mode != .inputStats, self.isVisible, self.occlusionState.contains(.visible) else { return }
                self.lastQuotaBundle = bundle
                self.renderQuotas(bundle)
            }
        } else if !wantsQuota, let token = quotaToken {
            quotaToken = nil
            LLMQuotaService.shared.unsubscribe(token)
            lastQuotaBundle = nil
        }
    }

    func stopAndClose() {
        if let visibilityObserver { NotificationCenter.default.removeObserver(visibilityObserver); self.visibilityObserver = nil }
        if let token = inputToken {
            GlobalInputStatsService.shared.unsubscribeSnapshots(token)
            inputToken = nil
        }
        if let token = quotaToken {
            LLMQuotaService.shared.unsubscribe(token)
            quotaToken = nil
        }
        orderOut(nil)
    }

    func applySettings() {
        updateGlassAppearance()
        titleLabel.stringValue = L("效率与 AI", "Input & AI")
        modeSwitch.setLabel(L("概览", "All"), forSegment: 0)
        modeSwitch.setLabel(L("键鼠", "Keys"), forSegment: 1)
        modeSwitch.setLabel(L("额度", "AI"), forSegment: 2)
        hourlyChartTitle.stringValue = L("今日 24 小时敲击分布", "Today's 24h Keystroke Activity")
        quotaHeaderLabel.stringValue = L("大模型套餐额度", "LLM Quotas")
        tokenSummaryTitleLabel.stringValue = L("7 日用量样本", "7d Token Sample")
        updateLockIcon()
        if mode != .llmQuota, isVisible, let lastInputSnapshot { renderInput(lastInputSnapshot) }
        if mode != .inputStats, isVisible, let lastQuotaBundle { renderQuotas(lastQuotaBundle, force: true) }
        updatePanelHeightToFit(anchorTop: true)
    }

    private func defaultOrigin() -> NSPoint {
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        // Place neatly to the left of the System Monitor widget on the top-right area
        return NSPoint(x: visible.maxX - frame.width - 348, y: visible.maxY - frame.height - 24)
    }

    func resetToDefaultPosition() {
        setFrameOrigin(defaultOrigin())
    }

    func ensureVisibleOnCurrentScreens() {
        applyPositionEnsuringVisible(
            savedOrigin: AppSettings.shared.productivityWidgetOrigin,
            fallbackOrigin: { self.defaultOrigin() }
        )
    }

    override func saveOrigin(_ origin: NSPoint) {
        AppSettings.shared.productivityWidgetOrigin = origin
    }

    // MARK: - UI Construction

    private func setupContent() {
        let root = widgetContentView

        let icon = NSImageView(image: NSImage(systemSymbolName: "keyboard.badge.ellipsis", accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = .controlAccentColor
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 15).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 15).isActive = true

        titleLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .semibold)
        titleLabel.textColor = .labelColor

        modeSwitch.segmentStyle = .texturedRounded
        modeSwitch.controlSize = .mini
        modeSwitch.segmentCount = 3
        modeSwitch.selectedSegment = 0
        modeSwitch.target = self
        modeSwitch.action = #selector(modeChanged)

        configureMiniButton(refreshButton, symbol: "arrow.clockwise", tooltip: L("刷新 AI 额度", "Refresh AI Quotas"), action: #selector(refreshClicked))
        configureMiniButton(lockButton, symbol: "lock.open", tooltip: L("锁定 / 解锁位置", "Lock / Unlock Position"), action: #selector(toggleLock))

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let header = NSStackView(views: [icon, titleLabel, spacer, modeSwitch, refreshButton, lockButton])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 5

        let headerSep = SoftSeparatorView(axis: .horizontal)

        // --- Input Stats Section ---
        setupInputSection()


        // --- LLM Quota Section ---
        setupQuotaSection()

        let stack = NSStackView(views: [
            header,
            headerSep,
            inputSection,
            midSeparator,
            quotaSection
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        self.mainStack = stack

        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 13),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 15),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -15)
        ])
        for v in stack.arrangedSubviews {
            v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        applySettings()
        applyModeVisibility()
    }

    private func setupInputSection() {
        permissionLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        permissionLabel.textColor = .systemOrange
        permissionLabel.stringValue = L("需要「辅助功能 / 输入监控」权限以统计全局按键（若已开启请关闭再重开开关）", "Needs Accessibility / Input Monitoring for global keys (toggle OFF/ON after rebuild)")

        permissionBtn.title = L("修复授权", "Fix Access")
        permissionBtn.bezelStyle = .rounded
        permissionBtn.controlSize = .mini
        permissionBtn.target = self
        permissionBtn.action = #selector(grantPermissionClicked)

        permissionBanner.orientation = .horizontal
        permissionBanner.alignment = .centerY
        permissionBanner.spacing = 8
        permissionBanner.addArrangedSubview(permissionLabel)
        permissionBanner.addArrangedSubview(permissionBtn)
        permissionBanner.isHidden = true

        let keysTile = makeMetricTile(title: L("今日按键", "Keys Today"), valueLabel: keyCountValue, tint: .labelColor)
        let clicksTile = makeMetricTile(title: L("鼠标点击", "Clicks"), valueLabel: clickCountValue, tint: .labelColor)
        let distTile = makeMetricTile(title: L("移动距离", "Travel"), valueLabel: distanceValue, tint: .labelColor)

        let metricsRow = NSStackView(views: [keysTile, clicksTile, distTile])
        metricsRow.orientation = .horizontal
        metricsRow.distribution = .fillEqually
        metricsRow.spacing = 6

        hourlyChartTitle.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
        hourlyChartTitle.textColor = .secondaryLabelColor

        kpmBadgeLabel.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
        kpmBadgeLabel.textColor = .systemGreen
        kpmBadgeLabel.alignment = .right

        let chartHeader = NSStackView(views: [hourlyChartTitle, NSView(), kpmBadgeLabel])
        chartHeader.orientation = .horizontal
        chartHeader.alignment = .centerY

        hourlyChart.translatesAutoresizingMaskIntoConstraints = false
        hourlyChart.heightAnchor.constraint(equalToConstant: 32).isActive = true

        categoryLineLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        categoryLineLabel.textColor = .secondaryLabelColor
        categoryLineLabel.lineBreakMode = .byTruncatingTail

        inputSection.orientation = .vertical
        inputSection.alignment = .leading
        inputSection.spacing = 6
        inputSection.addArrangedSubview(permissionBanner)
        inputSection.addArrangedSubview(metricsRow)
        inputSection.addArrangedSubview(chartHeader)
        inputSection.addArrangedSubview(hourlyChart)
        inputSection.addArrangedSubview(categoryLineLabel)

        for v in inputSection.arrangedSubviews {
            v.widthAnchor.constraint(equalTo: inputSection.widthAnchor).isActive = true
        }
    }

    private func setupQuotaSection() {
        quotaHeaderLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
        quotaHeaderLabel.textColor = LiquidGlassTokens.readableSecondaryText

        quotaUpdatedLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        quotaUpdatedLabel.textColor = LiquidGlassTokens.readableSecondaryText
        quotaUpdatedLabel.alignment = .right

        let qHeader = NSStackView(views: [quotaHeaderLabel, NSView(), quotaUpdatedLabel])
        qHeader.orientation = .horizontal
        qHeader.alignment = .centerY

        // One hero metric inside the widget's native glass surface. Provider
        // details are rows below, not another series of nested cards.
        tokenSummaryTitleLabel.font = .systemFont(ofSize: 10, weight: .semibold)
        tokenSummaryTitleLabel.textColor = LiquidGlassTokens.readableSecondaryText
        tokenSummaryTitleLabel.toolTip = L("仅已验证的本地记录；Codex 为最多 40 个文件的限量日志样本，不是完整账单。未支持的提供方不计入。",
                                           "Verified local records only; Codex reads a bounded sample of up to 40 files. Not a complete bill; unsupported providers are excluded.")
        tokenSummaryTitleLabel.lineBreakMode = .byTruncatingTail
        tokenSummaryTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tokenSummaryTitleLabel.stringValue = L("7 日用量样本", "7d Token Sample")

        tokenCostDetailLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        tokenCostDetailLabel.textColor = LiquidGlassTokens.readableSecondaryText
        tokenCostDetailLabel.alignment = .right
        tokenCostDetailLabel.lineBreakMode = .byTruncatingTail

        tokenTotalRollingLabel.alignment = .right
        tokenTotalRollingLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        let tokenTopRow = NSStackView(views: [tokenSummaryTitleLabel, NSView(), tokenTotalRollingLabel])
        tokenTopRow.orientation = .horizontal
        tokenTopRow.alignment = .centerY
        tokenTopRow.spacing = 6

        let tokenCol = NSStackView(views: [tokenTopRow, tokenMeterBar, tokenCostDetailLabel])
        tokenCol.orientation = .vertical
        tokenCol.alignment = .leading
        tokenCol.spacing = 5
        tokenCol.translatesAutoresizingMaskIntoConstraints = false
        tokenSummaryContainer.addSubview(tokenCol)
        NSLayoutConstraint.activate([
            tokenCol.topAnchor.constraint(equalTo: tokenSummaryContainer.topAnchor, constant: 4),
            tokenCol.bottomAnchor.constraint(equalTo: tokenSummaryContainer.bottomAnchor, constant: -8),
            tokenCol.leadingAnchor.constraint(equalTo: tokenSummaryContainer.leadingAnchor, constant: 4),
            tokenCol.trailingAnchor.constraint(equalTo: tokenSummaryContainer.trailingAnchor, constant: -4)
        ])
        for v in tokenCol.arrangedSubviews {
            v.widthAnchor.constraint(equalTo: tokenCol.widthAnchor).isActive = true
        }
        tokenSummaryContainer.isHidden = true

        quotaCardsStack.orientation = .vertical
        quotaCardsStack.alignment = .leading
        quotaCardsStack.spacing = 0

        quotaSection.orientation = .vertical
        quotaSection.alignment = .leading
        quotaSection.spacing = 6
        quotaSection.addArrangedSubview(qHeader)
        quotaSection.addArrangedSubview(tokenSummaryContainer)
        quotaSection.addArrangedSubview(quotaCardsStack)

        for v in quotaSection.arrangedSubviews {
            v.widthAnchor.constraint(equalTo: quotaSection.widthAnchor).isActive = true
        }
    }

    private func makeMetricTile(title: String, valueLabel: NSTextField, tint: NSColor) -> NSView {
        let box = AppearanceAwareView()
        box.wantsLayer = true
        box.layer?.cornerRadius = 8
        box.layer?.cornerCurve = .continuous
        let updateBg: () -> Void = { [weak box] in
            box?.effectiveAppearance.performAsCurrentDrawingAppearance {
                box?.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.06).cgColor
            }
        }
        box.onAppearanceChanged = updateBg
        updateBg()

        let titleLbl = NSTextField(labelWithString: title)
        titleLbl.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        titleLbl.textColor = .secondaryLabelColor

        valueLabel.font = .monospacedDigitSystemFont(ofSize: 14, weight: .bold)
        valueLabel.textColor = tint
        valueLabel.lineBreakMode = .byTruncatingTail

        let col = NSStackView(views: [titleLbl, valueLabel])
        col.orientation = .vertical
        col.alignment = .leading
        col.spacing = 2
        col.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(col)

        NSLayoutConstraint.activate([
            col.topAnchor.constraint(equalTo: box.topAnchor, constant: 6),
            col.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -6),
            col.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 8),
            col.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -6)
        ])
        return box
    }

    // MARK: - Rendering

    private func renderInput(_ snap: InputStatsSnapshot) {
        let oldPermissionHidden = permissionBanner.isHidden
        permissionBanner.isHidden = snap.isMonitoring
        keyCountValue.stringValue = Self.formatCompactInt(snap.today.keystrokes)
        clickCountValue.stringValue = Self.formatCompactInt(snap.today.totalClicks)
        distanceValue.stringValue = snap.today.mouseDistanceMeters >= 1000
            ? String(format: "%.1f km", snap.today.mouseDistanceMeters / 1000.0)
            : String(format: "%.0f m", snap.today.mouseDistanceMeters)

        if snap.keysPerMinute > 0 {
            kpmBadgeLabel.stringValue = "\(snap.keysPerMinute) KPM"
            kpmBadgeLabel.textColor = snap.keysPerMinute >= 180 ? .systemOrange : .systemGreen
        } else {
            kpmBadgeLabel.stringValue = L("空闲", "Idle")
            kpmBadgeLabel.textColor = LiquidGlassTokens.readableSecondaryText
        }

        hourlyChart.values = snap.today.hourlyKeystrokes

        if snap.topKeyCategories.isEmpty {
            categoryLineLabel.stringValue = L("滚动 \(snap.today.scrollEvents) 次 · 仅统计计数", "Scrolls \(snap.today.scrollEvents) · Counts only")
        } else {
            let parts = snap.topKeyCategories.prefix(4).map { "\($0.label) \(Self.formatCompactInt($0.count))" }
            categoryLineLabel.stringValue = parts.joined(separator: " · ")
        }
        if oldPermissionHidden != permissionBanner.isHidden { updatePanelHeightToFit(anchorTop: true) }
    }

    private func renderQuotas(_ bundle: LLMQuotaBundle, force: Bool = false) {
        if bundle.isRefreshing {
            quotaUpdatedLabel.stringValue = L("刷新中…", "Refreshing…")
        } else if bundle.updatedAt != .distantPast {
            let timeStr = DisplayFormatters.hourMinute(bundle.updatedAt)
            quotaUpdatedLabel.stringValue = L("更新于 \(timeStr)", "Updated \(timeStr)")
        } else {
            quotaUpdatedLabel.stringValue = ""
        }

        var structureChanged = false
        let totalTokens = bundle.totalTokens7d
        let shouldShowTokenSummary = totalTokens > 0
        if tokenSummaryContainer.isHidden == shouldShowTokenSummary {
            tokenSummaryContainer.isHidden = !shouldShowTokenSummary
            structureChanged = true
        }
        if shouldShowTokenSummary {
            tokenTotalRollingLabel.setText(
                "\(LLMQuotaService.formatTokens(totalTokens)) tokens",
                animated: true
            )
            let segments = bundle.tokenBreakdownByProvider.map { item in
                SegmentedMeterBarView.Segment(
                    id: item.provider.rawValue,
                    label: item.provider.shortName,
                    value: Double(item.tokens),
                    formattedValue: LLMQuotaService.formatTokens(item.tokens),
                    color: item.provider.accentColor
                )
            }
            tokenMeterBar.update(segments: segments, animated: true)

            var detailParts: [String] = []
            if bundle.totalInputTokens7d > 0 || bundle.totalOutputTokens7d > 0 {
                detailParts.append(L(
                    "非缓存入 \(LLMQuotaService.formatTokens(bundle.totalInputTokens7d)) · 出 \(LLMQuotaService.formatTokens(bundle.totalOutputTokens7d))",
                    "Uncached in \(LLMQuotaService.formatTokens(bundle.totalInputTokens7d)) · Out \(LLMQuotaService.formatTokens(bundle.totalOutputTokens7d))"
                ))
            }
            if bundle.totalCacheTokens7d > 0 {
                detailParts.append(L(
                    "缓存 \(LLMQuotaService.formatTokens(bundle.totalCacheTokens7d))",
                    "Cache \(LLMQuotaService.formatTokens(bundle.totalCacheTokens7d))"
                ))
            }
            if bundle.totalEstimatedCostUSD7d > 0.01 {
                detailParts.append(L(
                    "部分估算 \(LLMQuotaService.formatUSD(bundle.totalEstimatedCostUSD7d))",
                    "Partial est. \(LLMQuotaService.formatUSD(bundle.totalEstimatedCostUSD7d))"
                ))
            }
            tokenCostDetailLabel.stringValue = detailParts.joined(separator: " · ")
            tokenCostDetailLabel.toolTip = tokenCostDetailLabel.stringValue
            tokenCostDetailLabel.isHidden = detailParts.isEmpty
        }

        let visible = Array(bundle.activeProviders.prefix(mode == .overview ? 3 : bundle.activeProviders.count))
        let compact = mode == .overview
        let desired = Set(visible.map(\.provider))
        for provider in Array(quotaCards.keys) where !desired.contains(provider) {
            if let old = quotaCards.removeValue(forKey: provider) {
                quotaCardsStack.removeArrangedSubview(old.view)
                old.view.removeFromSuperview()
                structureChanged = true
            }
        }
        if visible.isEmpty {
            if quotaEmptyLabel == nil || force {
                if let old = quotaEmptyLabel { quotaCardsStack.removeArrangedSubview(old); old.removeFromSuperview() }
                let empty = NSTextField(wrappingLabelWithString: L(
                    "暂未检测到本机 Claude Code / Codex / Cursor / Gemini 会话日志，或在设置中填写 OpenRouter Key。",
                    "No local Claude Code / Codex / Cursor / Gemini sessions found yet, or add an OpenRouter key in Settings."))
                empty.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
                empty.textColor = .secondaryLabelColor
                quotaCardsStack.addArrangedSubview(empty)
                empty.widthAnchor.constraint(equalTo: quotaCardsStack.widthAnchor).isActive = true
                quotaEmptyLabel = empty
                structureChanged = true
            }
        } else {
            if let old = quotaEmptyLabel {
                quotaCardsStack.removeArrangedSubview(old); old.removeFromSuperview(); quotaEmptyLabel = nil
                structureChanged = true
            }
            for (index, snapshot) in visible.enumerated() {
                let isExpanded = expandedQuotaProviders.contains(snapshot.provider)
                let existing = quotaCards[snapshot.provider]
                if force || existing?.snapshot != snapshot || existing?.compact != compact || existing?.expanded != isExpanded {
                    if let old = existing {
                        quotaCardsStack.removeArrangedSubview(old.view)
                        old.view.removeFromSuperview()
                    }
                    let card = makeProviderRow(snapshot, compact: compact, expanded: isExpanded)
                    quotaCards[snapshot.provider] = QuotaCard(snapshot: snapshot, compact: compact, expanded: isExpanded, view: card)
                    quotaCardsStack.insertArrangedSubview(card, at: min(index, quotaCardsStack.arrangedSubviews.count))
                    card.widthAnchor.constraint(equalTo: quotaCardsStack.widthAnchor).isActive = true
                    structureChanged = true
                } else if let card = existing?.view, (index >= quotaCardsStack.arrangedSubviews.count || quotaCardsStack.arrangedSubviews[index] !== card) {
                    quotaCardsStack.removeArrangedSubview(card)
                    quotaCardsStack.insertArrangedSubview(card, at: min(index, quotaCardsStack.arrangedSubviews.count))
                    structureChanged = true
                }
            }
        }
        if !structureChanged { return }
        updatePanelHeightToFit(anchorTop: true)
    }

    private func toggleQuotaCardExpansion(for provider: LLMProviderKind) {
        if expandedQuotaProviders.contains(provider) {
            expandedQuotaProviders.remove(provider)
        } else {
            expandedQuotaProviders.insert(provider)
        }
        // Re-render purely from the already-cached snapshot — never triggers extra log scanning.
        if let bundle = lastQuotaBundle {
            renderQuotas(bundle)
        }
    }

    private func makeProviderRow(_ snap: LLMProviderQuotaSnapshot, compact: Bool, expanded: Bool) -> NSView {
        let card = QuotaRingCardView()
        card.onClick = { [weak self, weak card] in
            if let card { FinderMotion.animateTapPop(card, scale: 0.985) }
            self?.toggleQuotaCardExpansion(for: snap.provider)
        }
        card.toolTip = L("点击查看重置时间与周期明细（仅读取已有快照）", "Click to view reset time & window details (cached snapshot only)")

        let primaryWindow = snap.windows.first
        let remainingFraction: Double? = primaryWindow?.usedFraction.map { max(0, min(1, 1.0 - $0)) }
        let ringColor: NSColor
        if let rem = remainingFraction {
            ringColor = rem <= 0.15 ? .systemRed : (rem <= 0.35 ? .systemOrange : snap.provider.accentColor)
        } else {
            ringColor = snap.provider.accentColor
        }

        let ringSize: CGFloat = compact ? 30 : 34
        let ring = QuotaRemainingRingView(
            remainingFraction: remainingFraction,
            tintColor: ringColor,
            symbolName: snap.provider.symbolName,
            diameter: ringSize
        )

        let name = NSTextField(labelWithString: snap.provider.displayName)
        name.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
        name.textColor = .labelColor
        name.lineBreakMode = .byTruncatingTail
        name.toolTip = name.stringValue

        let badge = NSTextField(labelWithString: snap.planBadge)
        badge.font = .systemFont(ofSize: 10, weight: .medium)
        badge.textColor = LiquidGlassTokens.readableSecondaryText
        badge.toolTip = badge.stringValue
        badge.alignment = .right
        badge.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let chevronName = expanded ? "chevron.up" : "chevron.down"
        let chevronCfg = NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold)
        let chevron = NSImageView(image: NSImage(systemSymbolName: chevronName, accessibilityDescription: nil)?.withSymbolConfiguration(chevronCfg) ?? NSImage())
        chevron.contentTintColor = LiquidGlassTokens.readableSecondaryText

        let topRow = NSStackView(views: [name, NSView(), badge, chevron])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 4

        let summaryText: String
        if let rem = remainingFraction {
            let pct = Int(round(rem * 100))
            let winTitle = primaryWindow?.title ?? ""
            summaryText = winTitle.isEmpty
                ? L("剩余 \(pct)%", "\(pct)% left")
                : L("\(winTitle) · 剩余 \(pct)%", "\(winTitle) · \(pct)% left")
        } else if let primaryWindow {
            summaryText = "\(primaryWindow.title) · \(primaryWindow.valueText)"
        } else {
            summaryText = snap.detailLine
        }
        let summaryLabel = NSTextField(labelWithString: summaryText)
        summaryLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        summaryLabel.textColor = LiquidGlassTokens.readableSecondaryText
        summaryLabel.lineBreakMode = .byTruncatingTail
        summaryLabel.toolTip = summaryText
        summaryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        card.setAccessibilityElement(true)
        card.setAccessibilityRole(.button)
        card.setAccessibilityLabel([snap.provider.displayName, snap.planBadge, summaryText,
                 expanded ? L("已展开", "Expanded") : L("已折叠", "Collapsed")].joined(separator: ", "))

        let rightCol = NSStackView(views: [topRow, summaryLabel])
        rightCol.orientation = .vertical
        rightCol.alignment = .leading
        rightCol.spacing = 2
        topRow.widthAnchor.constraint(equalTo: rightCol.widthAnchor).isActive = true

        let headerRow = NSStackView(views: [ring, rightCol])
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 9
        rightCol.setContentHuggingPriority(.defaultLow, for: .horizontal)
        rightCol.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        rightCol.widthAnchor.constraint(equalTo: headerRow.widthAnchor, constant: -(ringSize + headerRow.spacing)).isActive = true
        summaryLabel.widthAnchor.constraint(equalTo: rightCol.widthAnchor).isActive = true

        let outerStack = NSStackView(views: [headerRow])
        outerStack.orientation = .vertical
        outerStack.alignment = .leading
        outerStack.spacing = 5
        outerStack.translatesAutoresizingMaskIntoConstraints = false
        headerRow.widthAnchor.constraint(equalTo: outerStack.widthAnchor).isActive = true

        if expanded {
            let sep = SoftSeparatorView(axis: .horizontal)
            outerStack.addArrangedSubview(sep)
            sep.widthAnchor.constraint(equalTo: outerStack.widthAnchor).isActive = true

            for win in snap.windows {
                let wTitle = NSTextField(labelWithString: win.title)
                wTitle.font = .systemFont(ofSize: 10, weight: .medium)
                wTitle.textColor = LiquidGlassTokens.readableSecondaryText
                wTitle.toolTip = win.title

                var rightText = win.valueText
                if let reset = win.resetCountdownText {
                    rightText += " · \(reset)"
                }
                let wVal = NSTextField(labelWithString: rightText)
                wVal.font = .monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
                wVal.textColor = .labelColor
                wVal.alignment = .right
                wVal.lineBreakMode = .byTruncatingMiddle
                wVal.toolTip = rightText
                wVal.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

                let wRow = NSStackView(views: [wTitle, NSView(), wVal])
                wRow.orientation = .horizontal
                wRow.alignment = .centerY
                outerStack.addArrangedSubview(wRow)
                wRow.widthAnchor.constraint(equalTo: outerStack.widthAnchor).isActive = true
            }
            if !snap.detailLine.isEmpty {
                let detail = NSTextField(labelWithString: snap.detailLine)
                detail.font = .systemFont(ofSize: 10)
                detail.textColor = LiquidGlassTokens.readableSecondaryText
                detail.lineBreakMode = .byTruncatingTail
                detail.toolTip = detail.stringValue
                outerStack.addArrangedSubview(detail)
                detail.widthAnchor.constraint(equalTo: outerStack.widthAnchor).isActive = true
            }
        }

        card.addSubview(outerStack)
        let divider = SoftSeparatorView(axis: .horizontal)
        divider.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(divider)
        NSLayoutConstraint.activate([
            divider.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 6),
            divider.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -6),
            divider.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1),
            outerStack.topAnchor.constraint(equalTo: card.topAnchor, constant: 6),
            outerStack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -6),
            outerStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 8),
            outerStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -8)
        ])
        return card
    }

    private func applyModeVisibility() {
        switch mode {
        case .overview:
            inputSection.isHidden = false
            midSeparator.isHidden = false
            quotaSection.isHidden = false
            hourlyChart.isHidden = true
            hourlyChartTitle.superview?.isHidden = true
            categoryLineLabel.isHidden = true
        case .inputStats:
            inputSection.isHidden = false
            midSeparator.isHidden = true
            quotaSection.isHidden = true
            hourlyChart.isHidden = false
            hourlyChartTitle.superview?.isHidden = false
            categoryLineLabel.isHidden = false
        case .llmQuota:
            inputSection.isHidden = true
            midSeparator.isHidden = true
            quotaSection.isHidden = false
        }
        if mode != .inputStats, let lastQuotaBundle { renderQuotas(lastQuotaBundle, force: true) }
        updatePanelHeightToFit(anchorTop: true)
    }

    private func updatePanelHeightToFit(anchorTop: Bool = true) {
        guard let mainStack else { return }
        widgetContentView.layoutSubtreeIfNeeded()
        let targetHeight = ceil(mainStack.fittingSize.height + 26)
        guard targetHeight > 110, abs(frame.height - targetHeight) > 1.5 else { return }
        var newFrame = frame
        if anchorTop {
            let topY = frame.maxY
            newFrame.origin.y = topY - targetHeight
        }
        newFrame.size.height = targetHeight
        setFrame(newFrame, display: true, animate: false)
    }

    private func updateLockIcon() {
        let locked = AppSettings.shared.desktopWidgetsLocked
        lockButton.image = NSImage(systemSymbolName: locked ? "lock.fill" : "lock.open", accessibilityDescription: nil)
        lockButton.contentTintColor = locked ? .controlAccentColor : .secondaryLabelColor
    }

    @objc private func modeChanged() {
        mode = ProductivityWidgetMode(rawValue: modeSwitch.selectedSegment) ?? .overview
        applyModeVisibility()
        reconcileVisibility()
        if mode == .llmQuota,
           LLMQuotaService.shared.latestBundle.updatedAt == .distantPast {
            LLMQuotaService.shared.refreshNow()
        }
    }

    @objc private func refreshClicked() {
        LLMQuotaService.shared.refreshNow()
    }

    @objc private func toggleLock() {
        AppSettings.shared.desktopWidgetsLocked.toggle()
        updateLockIcon()
    }

    @objc private func grantPermissionClicked() {
        GlobalInputStatsService.shared.requestPermissionAndStart()
    }

    #if DEBUG
    func renderQuotaLayoutFixture(_ bundle: LLMQuotaBundle, width: CGFloat, expanded: LLMProviderKind? = nil) {
        // Never subscribe or request network/permissions in a layout test.
        mode = .llmQuota
        modeSwitch.selectedSegment = 2
        lastQuotaBundle = bundle
        expandedQuotaProviders = expanded.map { [$0] } ?? []
        var newFrame = frame
        newFrame.size.width = width
        setFrame(newFrame, display: false)
        applyModeVisibility()
        renderQuotas(bundle, force: true)
        widgetContentView.layoutSubtreeIfNeeded()
    }
    var quotaRowsForLayoutFixture: [NSView] { quotaCardsStack.arrangedSubviews }
    var quotaHeroForLayoutFixture: RollingNumberLabel { tokenTotalRollingLabel }
    #endif

    private static func formatCompactInt(_ n: Int) -> String {
        if n >= 100_000 {
            return String(format: "%.1f万", Double(n) / 10_000.0)
        } else if n >= 10_000 {
            return String(format: "%.2f万", Double(n) / 10_000.0)
        }
        return "\(n)"
    }
}

// MARK: - Lightweight 24h Activity Bar Chart

private final class MiniActivityBarChartView: NSView {
    var values: [Int] = Array(repeating: 0, count: 24) {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !values.isEmpty else { return }
        let maxVal = max(1, values.max() ?? 1)
        let count = CGFloat(values.count)
        let gap: CGFloat = 2
        let barWidth = max(2, (bounds.width - gap * (count - 1)) / count)
        let currentHour = Calendar.current.component(.hour, from: Date())

        for (idx, val) in values.enumerated() {
            let x = CGFloat(idx) * (barWidth + gap)
            let ratio = CGFloat(val) / CGFloat(maxVal)
            let h = val > 0 ? max(3, bounds.height * ratio) : 2
            let rect = NSRect(x: x, y: 0, width: barWidth, height: h)
            let path = NSBezierPath(roundedRect: rect, xRadius: 1.5, yRadius: 1.5)
            if idx == currentHour {
                NSColor.controlAccentColor.setFill()
            } else if val > 0 {
                NSColor.controlAccentColor.withAlphaComponent(0.55).setFill()
            } else {
                NSColor.labelColor.withAlphaComponent(0.12).setFill()
            }
            path.fill()
        }
    }
}

// MARK: - Restrained Remaining Quota Ring & Clickable Card

@MainActor
private final class QuotaRingCardView: NSView {
    var onClick: (() -> Void)?
    private var isHovered = false
    private var hoverArea: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.cornerCurve = .continuous
        updateBackground()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBackground()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateBackground()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateBackground()
    }

    override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if bounds.contains(pt) {
            onClick?()
        }
    }

    override func accessibilityPerformPress() -> Bool {
        guard let onClick else { return false }
        onClick()
        return true
    }

    private func updateBackground() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let alpha: CGFloat = self.isHovered ? 0.065 : 0
            self.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(alpha).cgColor
        }
    }
}

@MainActor
private final class QuotaRemainingRingView: NSView {
    private let remainingFraction: Double?
    private let tintColor: NSColor
    private let trackLayer = CAShapeLayer()
    private let progressLayer = CAShapeLayer()
    private let centerLabel = NSTextField(labelWithString: "")
    private let centerIcon = NSImageView()

    init(remainingFraction: Double?, tintColor: NSColor, symbolName: String, diameter: CGFloat) {
        self.remainingFraction = remainingFraction
        self.tintColor = tintColor
        super.init(frame: NSRect(x: 0, y: 0, width: diameter, height: diameter))
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: diameter),
            heightAnchor.constraint(equalToConstant: diameter)
        ])

        trackLayer.fillColor = NSColor.clear.cgColor
        trackLayer.lineWidth = 3.0
        trackLayer.lineCap = .round
        layer?.addSublayer(trackLayer)

        progressLayer.fillColor = NSColor.clear.cgColor
        progressLayer.lineWidth = 3.0
        progressLayer.lineCap = .round
        layer?.addSublayer(progressLayer)

        if let rem = remainingFraction {
            centerLabel.stringValue = "\(Int(round(rem * 100)))"
            centerLabel.font = .monospacedDigitSystemFont(ofSize: diameter >= 34 ? 9.5 : 8.5, weight: .bold)
            centerLabel.textColor = .labelColor
            centerLabel.alignment = .center
            centerLabel.translatesAutoresizingMaskIntoConstraints = false
            addSubview(centerLabel)
            NSLayoutConstraint.activate([
                centerLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
                centerLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])
        } else {
            let cfg = NSImage.SymbolConfiguration(pointSize: diameter >= 34 ? 12 : 11, weight: .semibold)
            centerIcon.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
            centerIcon.contentTintColor = tintColor
            centerIcon.translatesAutoresizingMaskIntoConstraints = false
            addSubview(centerIcon)
            NSLayoutConstraint.activate([
                centerIcon.centerXAnchor.constraint(equalTo: centerXAnchor),
                centerIcon.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])
        }

        updatePathsAndColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        updatePathsAndColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updatePathsAndColors()
    }

    private func updatePathsAndColors() {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = max(4, min(bounds.width, bounds.height) * 0.5 - 2.0)
        // Start at 12 o'clock and sweep clockwise in AppKit's bottom-left coordinate space
        let startAngle = CGFloat.pi * 0.5
        let endAngle = startAngle - CGFloat.pi * 2.0
        let circlePath = CGMutablePath()
        circlePath.addArc(center: center, radius: radius, startAngle: startAngle, endAngle: endAngle, clockwise: true)

        trackLayer.path = circlePath
        progressLayer.path = circlePath
        progressLayer.strokeStart = 0
        progressLayer.strokeEnd = CGFloat(remainingFraction ?? 1.0)

        effectiveAppearance.performAsCurrentDrawingAppearance {
            self.trackLayer.strokeColor = NSColor.labelColor.withAlphaComponent(0.14).cgColor
            self.progressLayer.strokeColor = self.tintColor.cgColor
        }
    }
}

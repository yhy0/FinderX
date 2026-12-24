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
    private let quotaCardsStack = NSStackView()

    private let midSeparator = SoftSeparatorView(axis: .horizontal)
    private var mainStack: NSStackView?
    private struct QuotaCard {
        let snapshot: LLMProviderQuotaSnapshot
        let compact: Bool
        let view: NSView
    }
    private var quotaCards: [LLMProviderKind: QuotaCard] = [:]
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

        let keysTile = makeMetricTile(title: L("今日按键", "Keys Today"), valueLabel: keyCountValue, tint: .controlAccentColor)
        let clicksTile = makeMetricTile(title: L("鼠标点击", "Clicks"), valueLabel: clickCountValue, tint: .systemTeal)
        let distTile = makeMetricTile(title: L("移动距离", "Travel"), valueLabel: distanceValue, tint: .systemIndigo)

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
        quotaHeaderLabel.textColor = .secondaryLabelColor

        quotaUpdatedLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        quotaUpdatedLabel.textColor = .tertiaryLabelColor
        quotaUpdatedLabel.alignment = .right

        let qHeader = NSStackView(views: [quotaHeaderLabel, NSView(), quotaUpdatedLabel])
        qHeader.orientation = .horizontal
        qHeader.alignment = .centerY

        quotaCardsStack.orientation = .vertical
        quotaCardsStack.alignment = .leading
        quotaCardsStack.spacing = 8

        quotaSection.orientation = .vertical
        quotaSection.alignment = .leading
        quotaSection.spacing = 6
        quotaSection.addArrangedSubview(qHeader)
        quotaSection.addArrangedSubview(quotaCardsStack)

        for v in quotaSection.arrangedSubviews {
            v.widthAnchor.constraint(equalTo: quotaSection.widthAnchor).isActive = true
        }
    }

    private func makeMetricTile(title: String, valueLabel: NSTextField, tint: NSColor) -> NSView {
        let box = AppearanceAwareView()
        box.wantsLayer = true
        box.layer?.cornerRadius = 8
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
            kpmBadgeLabel.textColor = .tertiaryLabelColor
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

        let visible = Array(bundle.activeProviders.prefix(mode == .overview ? 3 : bundle.activeProviders.count))
        let compact = mode == .overview
        let desired = Set(visible.map(\.provider))
        var structureChanged = false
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
                let existing = quotaCards[snapshot.provider]
                if force || existing?.snapshot != snapshot || existing?.compact != compact {
                    if let old = existing {
                        quotaCardsStack.removeArrangedSubview(old.view)
                        old.view.removeFromSuperview()
                    }
                    let card = makeProviderRow(snapshot, compact: compact)
                    quotaCards[snapshot.provider] = QuotaCard(snapshot: snapshot, compact: compact, view: card)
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

    private func makeProviderRow(_ snap: LLMProviderQuotaSnapshot, compact: Bool) -> NSView {
        let container = NSStackView()
        container.orientation = .vertical
        container.alignment = .leading
        container.spacing = 4

        let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        let icon = NSImageView(image: NSImage(systemSymbolName: snap.provider.symbolName, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) ?? NSImage())
        icon.contentTintColor = snap.provider.accentColor
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 14).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 14).isActive = true

        let name = NSTextField(labelWithString: snap.provider.displayName)
        name.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
        name.textColor = .labelColor

        let badge = NSTextField(labelWithString: snap.planBadge)
        badge.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        badge.textColor = .secondaryLabelColor
        badge.alignment = .right

        let topRow = NSStackView(views: [icon, name, NSView(), badge])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 5
        container.addArrangedSubview(topRow)
        topRow.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true

        let windowsToShow = compact ? Array(snap.windows.prefix(1)) : snap.windows
        for win in windowsToShow {
            let wTitle = NSTextField(labelWithString: win.title)
            wTitle.font = .systemFont(ofSize: 10, weight: .medium)
            wTitle.textColor = .secondaryLabelColor

            var rightText = win.valueText
            if let reset = win.resetCountdownText {
                rightText += " · \(reset)"
            }
            let wVal = NSTextField(labelWithString: rightText)
            wVal.font = .monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
            wVal.textColor = .labelColor
            wVal.alignment = .right
            wVal.lineBreakMode = .byTruncatingMiddle

            let wRow = NSStackView(views: [wTitle, NSView(), wVal])
            wRow.orientation = .horizontal
            wRow.alignment = .centerY
            container.addArrangedSubview(wRow)
            wRow.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true

            if let frac = win.usedFraction {
                let bar = VolumeCapacityBar()
                bar.fraction = frac
                bar.tintColor = frac >= 0.85 ? .systemRed : (frac >= 0.65 ? .systemOrange : snap.provider.accentColor)
                bar.translatesAutoresizingMaskIntoConstraints = false
                bar.heightAnchor.constraint(equalToConstant: 5).isActive = true
                container.addArrangedSubview(bar)
                bar.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true
            }
        }

        if !compact {
            let detail = NSTextField(labelWithString: snap.detailLine)
            detail.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
            detail.textColor = .tertiaryLabelColor
            detail.lineBreakMode = .byTruncatingTail
            container.addArrangedSubview(detail)
            detail.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true
        }

        return container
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

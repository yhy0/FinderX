import AppKit
import EventKit

// MARK: - 悬停一行状态提示（MorphGlass 风格的紧凑上下文 Peek）
//
// 只使用 FinderX 已有的真实数据源：BatteryGuardService（电量 / 剩余时间）、
// SystemMonitorService 轻量订阅（Top CPU 进程）、SpatialDockSystemActivityProvider
// 的控制中心会议查询（仅在已授权时读取）、SystemHUDMonitorService（当前输出设备）。
// 没有真实数据时宁可省略该片段，绝不展示占位或伪造数据。

struct HoverStatusPeekContent: Equatable {
    enum Kind: Equatable { case battery, calendar, audio }
    let kind: Kind
    let symbol: String
    /// 主体文字，空间不足时允许尾部截断。
    let primary: String
    /// 行尾补充信息（如 Top CPU 应用、倒计时），优先完整显示。
    let trailing: String?

    var accessibilityText: String {
        [primary, trailing].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

enum HoverStatusPeekFormatter {
    struct TopApp: Equatable {
        let name: String
        let cpuPercent: Double
    }

    static func duration(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        return h > 0 ? "\(h)h \(m)m" : "\(m)m"
    }

    /// 电池 / 电源：剩余时间（或充电 / 交流供电状态）+ 当前 CPU 占用最高的应用。
    static func battery(_ s: BatteryGuardStatus, topApp: TopApp?) -> HoverStatusPeekContent {
        let primary: String
        if !s.hasBattery {
            primary = L("交流供电", "AC Power")
        } else if s.isCharging {
            if s.timeRemainingMinutes > 0 {
                let d = duration(s.timeRemainingMinutes)
                primary = L("充电中 · 约 \(d) 充满", "Charging · \(d) to full")
            } else {
                primary = L("充电中 · \(s.capacity)%", "Charging · \(s.capacity)%")
            }
        } else if s.isCharged && !s.isOnBattery {
            primary = s.adapterWatts > 0 ? L("已充满 · \(s.adapterWatts)W 供电", "Full · \(s.adapterWatts)W AC") : L("已充满", "Full")
        } else if !s.isOnBattery {
            primary = s.adapterWatts > 0 ? L("交流供电 · \(s.adapterWatts)W", "AC Power · \(s.adapterWatts)W") : L("交流供电", "AC Power")
        } else if s.timeRemainingMinutes > 0 {
            let d = duration(s.timeRemainingMinutes)
            primary = L("电池供电 · 剩余约 \(d)", "On Battery · about \(d) left")
        } else {
            // 系统尚未估算出剩余时间：只说真实已知的电量，不编造时间。
            primary = L("电池供电 · \(s.capacity)%", "On Battery · \(s.capacity)%")
        }
        var trailing: String?
        if let topApp, !topApp.name.trimmingCharacters(in: .whitespaces).isEmpty,
           topApp.cpuPercent.isFinite, topApp.cpuPercent >= 1 {
            let pct = Int(topApp.cpuPercent.rounded())
            trailing = L("CPU 最高 \(topApp.name) \(pct)%", "Top CPU \(topApp.name) \(pct)%")
        }
        let symbol: String
        if !s.hasBattery { symbol = "powerplug.fill" }
        else if s.isCharging { symbol = "battery.100percent.bolt" }
        else if s.capacity <= 20 { symbol = "battery.25percent" }
        else { symbol = "battery.75percent" }
        return .init(kind: .battery, symbol: symbol, primary: primary, trailing: trailing)
    }

    static func clockText(_ date: Date, calendar: Calendar = .autoupdatingCurrent) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    /// 时钟 / 日历：下一场日程 + 倒计时。未授权或没有日程时返回 nil（整行不出现）。
    static func calendar(authorized: Bool, meeting: SpatialDockUpcomingMeeting?, now: Date,
                         systemCalendar: Calendar = .autoupdatingCurrent) -> HoverStatusPeekContent? {
        guard authorized, let meeting else { return nil }
        let seconds = meeting.start.timeIntervalSince(now)
        let countdown: String
        if seconds <= 0 {
            countdown = L("进行中", "Now")
        } else {
            let minutes = Int(ceil(seconds / 60))
            countdown = minutes <= 1 ? L("即将开始", "Soon") : L("\(minutes) 分钟后", "In \(minutes)m")
        }
        let start = clockText(meeting.start, calendar: systemCalendar)
        let title = meeting.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = title.isEmpty ? L("即将开始的日程", "Upcoming Event") : title
        return .init(kind: .calendar, symbol: "calendar.badge.clock",
                     primary: L("下一场 \(start) \(name)", "Next \(start) \(name)"),
                     trailing: countdown)
    }

    /// 声音：当前输出设备 + 音量 / 静音状态与快捷操作提示。
    static func audio(deviceName: String, symbol: String, volume: Float?, isMuted: Bool,
                      supportsVolumeControl: Bool) -> HoverStatusPeekContent? {
        let name = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let trailing: String
        if !supportsVolumeControl || volume == nil {
            trailing = L("点设备名切换输出", "Click device to switch")
        } else if isMuted {
            trailing = L("已静音 · 点喇叭取消", "Muted · click speaker to unmute")
        } else {
            let pct = Int((min(1, max(0, volume ?? 0)) * 100).rounded())
            trailing = L("音量 \(pct)% · 点喇叭静音", "Volume \(pct)% · click speaker to mute")
        }
        return .init(kind: .audio, symbol: symbol.isEmpty ? "speaker.wave.2.fill" : symbol,
                     primary: L("输出 \(name)", "Output \(name)"), trailing: trailing)
    }
}

enum HoverStatusPeekCalendarAccess {
    /// 与 SpatialDockCalendarWorker 相同的只读判定：只看授权状态，绝不弹权限框。
    static var isReadable: Bool {
        guard Bundle.main.bundleIdentifier == "com.local.FinderX",
              Bundle.main.object(forInfoDictionaryKey: "NSCalendarsUsageDescription") != nil,
              Bundle.main.object(forInfoDictionaryKey: "NSCalendarsFullAccessUsageDescription") != nil else { return false }
        let status = EKEventStore.authorizationStatus(for: .event)
        if #available(macOS 14, *) { return status == .fullAccess }
        return status == .authorized
    }
}

/// 单行提示条：嵌在控制中心已有的单层液态玻璃内部，只用一层淡色底，不叠加第二层毛玻璃。
/// 默认隐藏，由外层 NSStackView 的 detachesHiddenViews 保证隐藏时零占高。
@MainActor
final class HoverStatusPeekStripView: NSView {
    static let height: CGFloat = 26
    private let icon = NSImageView()
    private let primaryLabel = NSTextField(labelWithString: "")
    private let trailingLabel = NSTextField(labelWithString: "")
    private(set) var content: HoverStatusPeekContent?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.cornerCurve = .continuous
        icon.imageScaling = .scaleProportionallyDown
        primaryLabel.font = .systemFont(ofSize: 11, weight: .medium)
        primaryLabel.lineBreakMode = .byTruncatingTail
        primaryLabel.maximumNumberOfLines = 1
        primaryLabel.usesSingleLineMode = true
        trailingLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        trailingLabel.lineBreakMode = .byTruncatingTail
        trailingLabel.maximumNumberOfLines = 1
        trailingLabel.usesSingleLineMode = true
        trailingLabel.alignment = .right
        for v in [icon, primaryLabel, trailingLabel] { addSubview(v) }
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        refreshAppearance()
    }

    required init?(coder: NSCoder) { nil }

    func apply(_ content: HoverStatusPeekContent) {
        self.content = content
        icon.image = NSImage(systemSymbolName: content.symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
        primaryLabel.stringValue = content.primary
        trailingLabel.stringValue = content.trailing ?? ""
        trailingLabel.isHidden = (content.trailing ?? "").isEmpty
        toolTip = content.accessibilityText
        setAccessibilityLabel(content.accessibilityText)
        refreshAppearance()
        needsLayout = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    func refreshAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let solid = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ||
                NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            let fill: NSColor = dark
                ? NSColor.white.withAlphaComponent(solid ? 0.16 : 0.09)
                : NSColor.black.withAlphaComponent(solid ? 0.10 : 0.055)
            CATransaction.begin(); CATransaction.setDisableActions(true)
            layer?.backgroundColor = fill.cgColor
            CATransaction.commit()
            primaryLabel.textColor = .labelColor
            trailingLabel.textColor = .secondaryLabelColor
            switch content?.kind {
            case .battery: icon.contentTintColor = .systemGreen
            case .calendar: icon.contentTintColor = .systemOrange
            case .audio: icon.contentTintColor = .controlAccentColor
            case nil: icon.contentTintColor = .secondaryLabelColor
            }
        }
    }

    override func layout() {
        super.layout()
        let h = bounds.height, w = bounds.width
        icon.frame = CGRect(x: 9, y: (h - 14) / 2, width: 14, height: 14)
        let textX: CGFloat = 29
        let rightPad: CGFloat = 9
        var trailingW: CGFloat = 0
        if !trailingLabel.isHidden {
            let natural = ceil(trailingLabel.intrinsicContentSize.width)
            trailingW = min(natural, max(0, (w - textX - rightPad) * 0.62))
            trailingLabel.frame = CGRect(x: w - rightPad - trailingW, y: (h - 14) / 2, width: trailingW, height: 14)
        }
        let gap: CGFloat = trailingW > 0 ? 8 : 0
        let primaryW = max(0, w - rightPad - trailingW - gap - textX)
        primaryLabel.frame = CGRect(x: textX, y: (h - 15) / 2, width: primaryW, height: 15)
    }

    /// 测试用：主体与行尾文字是否在自身边界内且没有互相重叠。
    var layoutFitsForTesting: Bool {
        let primaryOK = bounds.insetBy(dx: -0.5, dy: -0.5).contains(primaryLabel.frame) && primaryLabel.frame.width > 20
        let trailingOK = trailingLabel.isHidden ||
            (bounds.insetBy(dx: -0.5, dy: -0.5).contains(trailingLabel.frame) && trailingLabel.frame.minX >= primaryLabel.frame.maxX)
        let verticalOK = primaryLabel.frame.height >= 13 && primaryLabel.frame.minY >= 0
        return primaryOK && trailingOK && verticalOK
    }
}

/// 不参与命中测试的悬停感应层：覆盖在卡片上，只接收 mouseEntered / mouseExited，点击照常落到下层控件。
@MainActor
final class HoverStatusPeekSensorView: NSView {
    var onHover: ((Bool) -> Void)?
    private var area: NSTrackingArea?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// 感应层不参与命中测试，因此把跟踪区域挂到宿主卡片上、由本视图接收进入/离开事件。
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area {
            if let superview, superview.trackingAreas.contains(area) {
                superview.removeTrackingArea(area)
            } else {
                removeTrackingArea(area)
            }
        }
        let next = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        if let superview {
            superview.addTrackingArea(next)
        } else {
            addTrackingArea(next)
        }
        area = next
    }

    override func viewWillMove(toSuperview newSuperview: NSView?) {
        if let area, let superview, superview !== newSuperview, superview.trackingAreas.contains(area) {
            superview.removeTrackingArea(area)
            self.area = nil
        }
        super.viewWillMove(toSuperview: newSuperview)
    }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
}

import AppKit
import QuartzCore

/// 物理黑刘海单轮廓内部专用紧凑活动体：支持单音乐、单会议、Duo 双栏（音乐 + 临近会议）与无播放三环态。
/// 严守纯黑单轮廓规范，绝不内嵌第二层毛玻璃或标题栏。
@MainActor
final class IslandPeekContentView: NSView {
    private final class ControlButton: NSButton {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    private let rings = SpatialDockResourceRingsView(frame: .zero)
    private let controls = ControlButton()
    private var player: SpatialDockMediaPill?

    // Duo 双栏 / 单会议右侧紧凑会议条（纯扁平语义视图，零额外毛玻璃）
    private let duoDivider = NSView()
    private let meetingContainer = NSView()
    private let meetingIcon = NSImageView()
    private let meetingTitleLabel = NSTextField(labelWithString: "")
    private let meetingTimeLabel = NSTextField(labelWithString: "")
    private let meetingJoinButton = ControlButton()

    var onOpenControls: (() -> Void)?
    var onMediaCommand: ((SpatialMediaTrack, SpatialMediaCommand) -> Void)?
    var onOpenPlayer: (() -> Bool)?
    var onJoinMeeting: ((SpatialDockUpcomingMeeting) -> Void)?

    private var displayedTrack: SpatialMediaTrack?
    private var displayedMeeting: SpatialDockUpcomingMeeting?

    override init(frame: NSRect) {
        super.init(frame: frame)
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true

        controls.isBordered = false
        controls.image = NSImage(systemSymbolName: "slider.horizontal.3", accessibilityDescription: L("打开控制中心", "Open Control Center"))?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
        controls.contentTintColor = .white
        controls.imagePosition = .imageOnly
        controls.target = self
        controls.action = #selector(openControls)
        controls.setAccessibilityLabel(L("打开控制中心", "Open Control Center"))
        controls.toolTip = L("打开控制中心", "Open Control Center")

        duoDivider.wantsLayer = true
        duoDivider.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
        duoDivider.isHidden = true

        meetingContainer.wantsLayer = true
        meetingContainer.isHidden = true

        meetingIcon.image = NSImage(systemSymbolName: "calendar.badge.clock", accessibilityDescription: L("日程", "Calendar"))?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))
        meetingIcon.contentTintColor = .systemGreen

        meetingTitleLabel.font = .systemFont(ofSize: 11.5, weight: .semibold)
        meetingTitleLabel.textColor = .white
        meetingTitleLabel.lineBreakMode = .byTruncatingTail
        meetingTitleLabel.maximumNumberOfLines = 1

        meetingTimeLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        meetingTimeLabel.textColor = NSColor.white.withAlphaComponent(0.68)
        meetingTimeLabel.lineBreakMode = .byTruncatingTail
        meetingTimeLabel.maximumNumberOfLines = 1

        meetingJoinButton.isBordered = false
        meetingJoinButton.wantsLayer = true
        meetingJoinButton.layer?.cornerRadius = 7
        meetingJoinButton.layer?.cornerCurve = .continuous
        meetingJoinButton.layer?.backgroundColor = NSColor.systemGreen.withAlphaComponent(0.28).cgColor
        meetingJoinButton.font = .systemFont(ofSize: 10.5, weight: .semibold)
        meetingJoinButton.contentTintColor = .systemGreen
        meetingJoinButton.target = self
        meetingJoinButton.action = #selector(joinMeetingClicked)

        meetingContainer.addSubview(meetingIcon)
        meetingContainer.addSubview(meetingTitleLabel)
        meetingContainer.addSubview(meetingTimeLabel)
        meetingContainer.addSubview(meetingJoinButton)

        addSubview(rings)
        addSubview(controls)
        addSubview(duoDivider)
        addSubview(meetingContainer)
    }

    required init?(coder: NSCoder) { nil }

    /// 兼容既有单测的无会议签名与 Duo 双栏签名。
    func update(track: SpatialMediaTrack?, usage: SpatialDockResourceUsage, meeting: SpatialDockUpcomingMeeting? = nil) {
        displayedTrack = track
        displayedMeeting = meeting
        let hasTrack = (track != nil)
        let hasMeeting = (meeting != nil)
        let isDuo = hasTrack && hasMeeting

        rings.isHidden = hasTrack || hasMeeting
        controls.isHidden = hasTrack
        duoDivider.isHidden = !isDuo
        meetingContainer.isHidden = !hasMeeting

        if let track {
            if player == nil {
                let p = SpatialDockMediaPill(frame: .zero, presentation: .island)
                p.onCommand = { [weak self] track, command in self?.onMediaCommand?(track, command) }
                p.onOpen = { [weak self] in self?.onOpenPlayer?() ?? false }
                addSubview(p)
                player = p
            }
            player?.apply(track, expanded: true, pinned: true)
        } else {
            player?.releaseResources()
            player = nil
            if !hasMeeting {
                rings.apply(usage, expanded: true)
                rings.refreshAppearance(dark: true, solid: false)
                rings.setAccessibilityElement(true)
                rings.setAccessibilityLabel(usage.accessibilitySummary)
            }
        }

        if let meeting {
            let deltaMin = Int(ceil(meeting.start.timeIntervalSinceNow / 60))
            let timeText: String
            if deltaMin <= 0 { timeText = L("进行中", "Now") }
            else if deltaMin <= 1 { timeText = L("即将开始", "Soon") }
            else { timeText = L("\(deltaMin) 分钟后", "In \(deltaMin)m") }
            meetingTitleLabel.stringValue = meeting.title
            meetingTimeLabel.stringValue = timeText
            let joinTitle = meeting.meetingURL != nil ? L("入会", "Join") : L("日历", "Open")
            meetingJoinButton.title = joinTitle
            meetingJoinButton.setAccessibilityLabel(joinTitle + " " + meeting.title)
        }

        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height

        if let player, displayedMeeting != nil {
            // Duo 双栏：左 56% 音乐微控，中 0.5pt 细分隔线，右 44% 临近会议 + 入会按钮。
            let leftWidth = max(210, floor(w * 0.56))
            player.frame = CGRect(x: 5, y: 2, width: leftWidth - 8, height: max(1, h - 4))
            duoDivider.frame = CGRect(x: leftWidth + 1, y: 10, width: 0.5, height: max(1, h - 20))
            let rightX = leftWidth + 7
            meetingContainer.frame = CGRect(x: rightX, y: 4, width: max(1, w - rightX - 8), height: max(1, h - 8))
            layoutMeetingSubviews()
        } else if let player {
            player.frame = CGRect(x: 5, y: 2, width: max(1, w - 10), height: max(1, h - 4))
        } else if displayedMeeting != nil {
            meetingContainer.frame = CGRect(x: 10, y: 4, width: max(1, w - 54), height: max(1, h - 8))
            layoutMeetingSubviews()
            controls.frame = CGRect(x: w - 40, y: max(0, (h - 32) / 2), width: 32, height: 32)
        } else {
            rings.frame = CGRect(x: 12, y: max(0, (h - 44) / 2), width: max(1, w - 64), height: 44)
            controls.frame = CGRect(x: w - 43, y: max(0, (h - 32) / 2), width: 32, height: 32)
        }
    }

    private func layoutMeetingSubviews() {
        let cw = meetingContainer.bounds.width
        let ch = meetingContainer.bounds.height
        let joinWidth: CGFloat = 46
        let joinHeight: CGFloat = 22
        meetingIcon.frame = CGRect(x: 2, y: max(0, (ch - 16) / 2), width: 16, height: 16)
        meetingJoinButton.frame = CGRect(x: max(22, cw - joinWidth), y: max(0, (ch - joinHeight) / 2), width: joinWidth, height: joinHeight)
        let textX: CGFloat = 22
        let textW = max(1, meetingJoinButton.frame.minX - textX - 6)
        meetingTitleLabel.frame = CGRect(x: textX, y: ch * 0.50, width: textW, height: 16)
        meetingTimeLabel.frame = CGRect(x: textX, y: max(2, ch * 0.50 - 15), width: textW, height: 14)
    }

    @objc private func openControls() { onOpenControls?() }

    @objc private func joinMeetingClicked() {
        guard let meeting = displayedMeeting else { return }
        onJoinMeeting?(meeting)
    }

    func releaseMedia() {
        player?.releaseResources()
        player = nil
        displayedTrack = nil
        displayedMeeting = nil
        onOpenControls = nil
        onMediaCommand = nil
        onOpenPlayer = nil
        onJoinMeeting = nil
    }
}

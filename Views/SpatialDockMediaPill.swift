import AppKit
import QuartzCore

/// A compact transport on the Dock rail. The equalizer depicts play state,
/// while the timeline exclusively uses timestamps supplied by the player.
@MainActor
final class SpatialDockMediaPill: NSView {
    enum Presentation { case dock, controlCenter, island }
    private final class TransportButton: NSButton {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
    private let presentation: Presentation
    private var bodyPressed = false
    private let wash = CAGradientLayer()
    private let cover = NSImageView()
    private let record = CAGradientLayer()
    private let label = CALayer()
    private let spindle = CALayer()
    private let metadata = NSView()
    private let openGlyph = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let artist = NSTextField(labelWithString: "")
    private let previous = TransportButton()
    private let toggle = TransportButton()
    private let next = TransportButton()
    private let progress = CALayer()
    private let fill = CALayer()
    private let bars = (0..<5).map { _ in CALayer() }
    private var track: SpatialMediaTrack?
    private var idleSource: SpatialMediaSource?
    var displayedSource: SpatialMediaSource? { track?.source ?? idleSource }
    private var expanded = false
    private var detailed = false
    private var configured = false
    private var lastFrame = CGRect.zero
    private var lastShift: CGFloat = 0
    private weak var hovered: NSButton?
    private weak var pressed: NSButton?
    private var scrubFraction: CGFloat?
    private var pendingSeekFraction: CGFloat?
    private var seekRecovery: DispatchWorkItem?
    private var lastToggleX: CGFloat?
    private var lastWaveCenter: CGPoint?
    var onCommand: ((SpatialMediaTrack, SpatialMediaCommand) -> Void)?
    var onOpen: (() -> Bool)?

    override convenience init(frame frameRect: NSRect) {
        self.init(frame:frameRect,presentation:.dock)
    }
    init(frame frameRect:NSRect, presentation:Presentation) {
        self.presentation = presentation
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = presentation != .dock ? 12 : 16
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        wash.startPoint = CGPoint(x: 0, y: 0.5)
        wash.endPoint = CGPoint(x: 1, y: 0.5)
        layer?.addSublayer(wash)

        // A small vinyl spindle replaces missing artwork without stretching
        // the app's icon or requesting images from an external music service.
        record.type = .conic
        record.startPoint = CGPoint(x: 0.5, y: 0.5)
        record.endPoint = CGPoint(x: 1, y: 0.5)
        record.colors = [0.08, 0.29, 0.12, 0.06, 0.09, 0.31, 0.13, 0.06, 0.08].map {
            NSColor(calibratedWhite: $0, alpha: 1).cgColor
        }
        record.cornerRadius = 17
        record.masksToBounds = true
        record.borderWidth = 0.5
        record.borderColor = NSColor.white.withAlphaComponent(0.26).cgColor
        layer?.addSublayer(record)
        for inset: CGFloat in [2, 4, 6, 8] {
            let groove = CALayer()
            groove.frame = CGRect(x: inset, y: inset, width: 34 - inset * 2, height: 34 - inset * 2)
            groove.cornerRadius = 17 - inset
            groove.borderWidth = 0.5
            groove.borderColor = NSColor.black.withAlphaComponent(0.35).cgColor
            record.addSublayer(groove)
        }
        label.frame = CGRect(x: 10, y: 10, width: 14, height: 14)
        label.cornerRadius = 7
        spindle.frame = CGRect(x: 5, y: 5, width: 4, height: 4)
        spindle.cornerRadius = 2
        spindle.backgroundColor = NSColor(calibratedWhite: 0.1, alpha: 1).cgColor
        label.addSublayer(spindle)
        record.addSublayer(label)

        cover.wantsLayer = true
        cover.imageScaling = .scaleProportionallyUpOrDown
        cover.layer?.cornerRadius = 9
        cover.layer?.cornerCurve = .continuous
        cover.layer?.masksToBounds = true
        cover.setAccessibilityElement(false)
        addSubview(cover)
        metadata.wantsLayer = true
        metadata.layer?.masksToBounds = true
        addSubview(metadata)
        openGlyph.image = NSImage(systemSymbolName: "arrow.up.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
        openGlyph.contentTintColor = NSColor.white.withAlphaComponent(0.8)
        openGlyph.setAccessibilityElement(false)
        addSubview(openGlyph)
        title.font = .systemFont(ofSize: presentation != .dock ? 13 : 11.5, weight: .semibold)
        artist.font = .systemFont(ofSize: 11, weight: .medium)
        for field in [title, artist] {
            field.wantsLayer = true
            field.lineBreakMode = .byTruncatingTail
            field.maximumNumberOfLines = 1
            field.cell?.truncatesLastVisibleLine = true
            metadata.addSubview(field)
        }
        for (button, symbol, action, name) in [
            (previous, "backward.fill", #selector(previousPressed), L("上一首", "Previous")),
            (toggle, "pause.fill", #selector(togglePressed), L("暂停", "Pause")),
            (next, "forward.fill", #selector(nextPressed), L("下一首", "Next"))
        ] {
            button.wantsLayer = true
            button.isBordered = false
            button.bezelStyle = .regularSquare
            button.imagePosition = .imageOnly
            button.target = self
            button.action = action
            button.layer?.cornerRadius = presentation != .dock ? (button === toggle ? 16 : 13) : (button === toggle ? 13 : 11)
            setSymbol(symbol, name: name, on: button)
            addSubview(button)
        }
        progress.name = "dock.mediaTimeline"
        fill.name = "dock.mediaElapsed"
        progress.cornerRadius = 1
        progress.anchorPoint = CGPoint(x: 0, y: 0.5)
        progress.masksToBounds = true
        fill.cornerRadius = 1
        fill.anchorPoint = CGPoint(x: 0, y: 0.5)
        progress.addSublayer(fill)
        layer?.addSublayer(progress)
        for bar in bars {
            bar.cornerRadius = 1.25
            layer?.addSublayer(bar)
        }
        setAccessibilityRole(.group)
        setAccessibilityElement(true)
        // Preserve individually accessible transport controls; offer the
        // equivalent of clicking the capsule's body as a named VO action.
        updateAccessibilityActions(for: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(accessibilityChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }
    required init?(coder: NSCoder) { nil }

    private func setSymbol(_ symbol: String, name: String, on button: NSButton) {
        let config = NSImage.SymbolConfiguration(pointSize: presentation != .dock ? (button === toggle ? 14 : 12) : (button === toggle ? 12 : 10), weight: .semibold)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: name)?.withSymbolConfiguration(config)
        button.setAccessibilityLabel(name)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    @objc private func accessibilityChanged() {
        updateColors()
        needsLayout = true
        layoutSubtreeIfNeeded()
        refreshMotion()
        refreshProgress()
        refreshTitleMotion()
    }

    /// Both the expanded player and compact notch shoulders use this
    /// same source palette, with an opaque black background in the island.
    static func playbackAccent(for source: SpatialMediaSource?) -> NSColor {
        switch source {
        case .qqMusic: return NSColor(srgbRed: 0.29, green: 0.92, blue: 0.72, alpha: 1)
        case .spotify: return NSColor(srgbRed: 0.39, green: 0.93, blue: 0.56, alpha: 1)
        case .music: return NSColor(srgbRed: 1, green: 0.49, blue: 0.58, alpha: 1)
        case .system: return NSColor(srgbRed: 0.45, green: 0.72, blue: 1.0, alpha: 1)
        case nil: return NSColor(calibratedWhite: 0.82, alpha: 1)
        }
    }

    private func updateColors() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let solid = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ||
                    NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let accent = Self.playbackAccent(for: track?.source)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = presentation == .island ? NSColor.clear.cgColor : NSColor(calibratedWhite: 0.055, alpha: solid ? 1 : (dark ? 0.66 : 0.74)).cgColor
        layer?.borderColor = presentation == .island ? NSColor.clear.cgColor : NSColor.white.withAlphaComponent(solid ? 0.52 : 0.17).cgColor
        wash.colors = [accent.withAlphaComponent(presentation == .island ? 0 : (track == nil ? 0.06 : 0.16)).cgColor, accent.withAlphaComponent(0).cgColor]
        label.backgroundColor = accent.cgColor
        title.textColor = .white
        artist.textColor = NSColor.white.withAlphaComponent(solid ? 0.98 : 0.86)
        progress.backgroundColor = NSColor.white.withAlphaComponent(0.22).cgColor
        fill.backgroundColor = accent.cgColor
        for bar in bars { bar.backgroundColor = (track?.playing == true ? accent : NSColor.white.withAlphaComponent(0.55)).cgColor }
        for button in [previous, toggle, next] {
            button.contentTintColor = (button === toggle ? NSColor(calibratedWhite: 0.1, alpha: 1) : .white).withAlphaComponent(button.isEnabled ? 1 : 0.42)
            button.layer?.backgroundColor = buttonColor(button)
        }
        CATransaction.commit()
    }

    private func buttonColor(_ button: NSButton) -> CGColor {
        let alpha: CGFloat = button === toggle ? (button.isEnabled ? (button === hovered ? 1 : 0.92) : 0.42) : (button === hovered && button.isEnabled ? 0.18 : 0)
        return NSColor.white.withAlphaComponent(alpha).cgColor
    }

    @objc private func previousPressed() { command(.previous) }
    @objc private func togglePressed() { command(.toggle) }
    @objc private func nextPressed() { command(.next) }
    private func command(_ value: SpatialMediaCommand) {
        guard let track, track.canPerform(value) else { return }
        onCommand?(track, value)
    }

    private func updateAccessibilityActions(for expected: SpatialMediaTrack?) {
        var actions = [NSAccessibilityCustomAction(name: L("打开播放器", "Open Player"), handler: { [weak self] in
            self?.onOpen?() ?? false
        })]
        // Compact controls intentionally hide their buttons. Provide the
        // equivalent transport actions without requiring a hover gesture.
        if let expected, expected.hasVerifiedTransport {
            for (name, value) in [(L("上一首", "Previous"), SpatialMediaCommand.previous),
                                  (L("下一首", "Next"), SpatialMediaCommand.next)] {
                actions.append(NSAccessibilityCustomAction(name: name, handler: { [weak self] in
                    guard let self, let live = self.track, live.matchesTransportTrack(expected),
                          live.canPerform(value), self.onCommand != nil else { return false }
                    self.command(value)
                    return true
                }))
            }
            if expected.canPerform(.seek(0)) {
                for (name, delta) in [(L("后退 10 秒", "Back 10 Seconds"), -10.0),
                                      (L("前进 10 秒", "Forward 10 Seconds"), 10.0)] {
                    actions.append(NSAccessibilityCustomAction(name: name, handler: { [weak self] in
                        guard let self, let live = self.track, live.matchesTransportTrack(expected),
                              let duration = live.duration, duration.isFinite, duration > 0,
                              let position = live.estimatedPosition(at: ProcessInfo.processInfo.systemUptime),
                              self.onCommand != nil else { return false }
                        let current = self.pendingSeekFraction.map { Double($0) * duration } ?? position
                        let seconds = min(duration, max(0, current + delta))
                        guard live.canPerform(.seek(seconds)) else { return false }
                        return self.commitSeek(fraction: CGFloat(seconds / duration))
                    }))
                }
            }
        }
        setAccessibilityCustomActions(actions)
    }

    override func accessibilityValue() -> Any? {
        guard let track, let duration = track.duration, duration.isFinite, duration > 0,
              let position = track.estimatedPosition(at: ProcessInfo.processInfo.systemUptime), position.isFinite else { return nil }
        let current = pendingSeekFraction.map { Double($0) * duration } ?? position
        func formatted(_ seconds: Double) -> String {
            let whole = Int(min(86_400, max(0, seconds)))
            let minutes = whole / 60
            return String(format: "%d:%02d", minutes, whole % 60)
        }
        return L("进度", "Progress") + " " + formatted(current) + " / " + formatted(duration)
    }

    func apply(_ track: SpatialMediaTrack?, expanded: Bool, pinned: Bool = false, idleSource: SpatialMediaSource? = nil) {
        let old = self.track
        let nextIdleSource = track == nil ? idleSource : nil
        let idleSourceChanged = self.idleSource != nextIdleSource
        let detailed = expanded || pinned
        let layoutChanged = self.expanded != expanded || self.detailed != detailed
        guard !configured || old != track || layoutChanged || idleSourceChanged else { return }
        let songChanged = old?.source != track?.source || old?.resolvedBundleID != track?.resolvedBundleID || old?.title != track?.title || old?.artist != track?.artist
        let artworkChanged = !configured || old?.artwork != track?.artwork
        let stateChanged = !configured || old?.playing != track?.playing
        if configured {
            if songChanged || artworkChanged {
                SpatialDockPillMotion.fadeContent(cover.layer)
                SpatialDockPillMotion.fadeContent(record)
            }
            if songChanged || idleSourceChanged {
                SpatialDockPillMotion.fadeContent(title.layer)
                SpatialDockPillMotion.fadeContent(artist.layer)
            }
            if stateChanged { SpatialDockPillMotion.fadeContent(toggle.layer) }
        }
        if songChanged || layoutChanged { cancelInteraction() }
        // Keep the requested position through geometry-only refreshes while
        // waiting for the player to acknowledge the seek.
        if songChanged || old?.position != track?.position || old?.duration != track?.duration || old?.playing != track?.playing || old?.updatedAt != track?.updatedAt {
            clearPendingSeek()
        }
        self.track = track
        if !configured || songChanged || old?.canPerform(.seek(0)) != track?.canPerform(.seek(0)) {
            updateAccessibilityActions(for: track)
        }
        for button in [previous, toggle, next] { button.isEnabled = track?.hasVerifiedTransport == true }
        self.idleSource = nextIdleSource
        self.expanded = expanded
        self.detailed = detailed
        if artworkChanged {
            cover.image = track?.artwork.flatMap { NSImage(data: $0) }
            cover.isHidden = cover.image == nil
            record.isHidden = !cover.isHidden
        }
        if stateChanged {
            let playing = track?.playing == true
            setSymbol(playing ? "pause.fill" : "play.fill", name: playing ? L("暂停", "Pause") : L("播放", "Play"), on: toggle)
        }
        let timeline = track?.duration != nil && track?.position != nil
        let layoutNeeded = !configured || layoutChanged || songChanged || idleSourceChanged || timeline == progress.isHidden
        if layoutNeeded || stateChanged {
            let source = track?.source.title ?? ""
            title.stringValue = track?.title ?? nextIdleSource?.title ?? L("播放器", "Music")
            if let track {
                artist.stringValue = !track.artist.isEmpty ? track.artist : (track.title != source ? source :
                    (track.playing ? L("播放中", "Playing") : L("已暂停", "Paused")))
            } else {
                artist.stringValue = nextIdleSource != nil ? L("等待播放信息", "Waiting for player") : L("暂无播放 · 点击打开", "Nothing playing · Open")
            }
            metadata.alphaValue = track != nil && !detailed ? 0 : 1
            artist.isHidden = track == nil && !detailed
            openGlyph.isHidden = track != nil
            for button in [previous, next] {
                button.isHidden = track == nil
                button.alphaValue = expanded ? 1 : 0
                button.setAccessibilityElement(expanded && track != nil)
            }
            toggle.isHidden = track == nil
            progress.isHidden = !timeline
            setAccessibilityLabel([title.stringValue, artist.stringValue].joined(separator: ", "))
            // Native tooltip provides the full verified text, including when
            // paused or Reduce Motion disables the one-off marquee.
            toolTip=[title.stringValue, artist.stringValue].filter{!$0.isEmpty}.joined(separator:"\n")
            updateColors()
        }
        configured = true
        if layoutNeeded || stateChanged {
            needsLayout = true
            layoutSubtreeIfNeeded()
        }
        if stateChanged || layoutChanged || artworkChanged { refreshMotion() }
        if stateChanged || layoutNeeded { refreshTitleMotion() }
        refreshProgress()
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let center = bounds.midY
        if presentation != .dock {
            layoutControlCenter(width:w, center:center)
            return
        }
        let art = CGRect(x: 5, y: center - 17, width: 34, height: 34)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        wash.frame = CGRect(x: 0, y: 0, width: 108, height: bounds.height)
        // frame is undefined on a rotating layer. Always set bounds + position.
        record.bounds = CGRect(origin: .zero, size: art.size)
        record.position = CGPoint(x: art.midX, y: art.midY)
        cover.frame = art
        let x: CGFloat = 46
        let activeWidth = detailed && !expanded
            ? SpatialDockRailLayout.mediaPinned - x - 38
            : SpatialDockRailLayout.mediaLarge - x - 82
        let textWidth = track == nil ? max(1, w - x - 22) : activeWidth
        let clipWidth = track == nil || detailed ? textWidth : 1
        metadata.frame = CGRect(x: x, y: 0, width: clipWidth, height: bounds.height)
        openGlyph.frame = CGRect(x: w - 23, y: center - 9, width: 18, height: 18)
        let lift: CGFloat = progress.isHidden ? 0 : 1
        let titleWidth = detailed && track?.playing == true && !FinderMotion.shouldReduceMotion
            ? min(720, max(textWidth, ceil(title.intrinsicContentSize.width))) : textWidth
        title.frame = CGRect(x: 0, y: detailed || track != nil ? center - 1 + lift : center - 7.5, width: titleWidth, height: 15)
        let waveInset: CGFloat = track == nil ? 0 : 20
        artist.frame = CGRect(x: waveInset, y: center - 14 + lift, width: max(1, textWidth - waveInset), height: 13)
        if let layer = toggle.layer, layer.bounds.width > 0 {
            lastToggleX = layer.presentation()?.position.x ?? layer.position.x
        }
        toggle.frame = CGRect(x: w - (expanded ? 55 : 33), y: center - 13, width: 26, height: 26)
        previous.frame = CGRect(x: toggle.frame.midX - 37, y: center - 11, width: 22, height: 22)
        next.frame = CGRect(x: toggle.frame.midX + 15, y: center - 11, width: 22, height: 22)
        progress.frame = CGRect(x: x, y: 4, width: max(0, w - x - 13), height: 2)
        let wave = CGPoint(x: detailed ? x + 8 : 56, y: detailed ? center - 7.5 + lift : center)
        if bars[2].position != .zero { lastWaveCenter = bars[2].presentation()?.position ?? bars[2].position }
        let spacing: CGFloat = detailed ? 3.5 : 5
        for (i, bar) in bars.enumerated() {
            bar.position = CGPoint(x: wave.x + CGFloat(i - 2) * spacing, y: wave.y)
            bar.bounds = CGRect(x: 0, y: 0, width: detailed ? 2 : 2.5, height: bar.bounds.height)
        }
        CATransaction.commit()
    }

    /// Full-width control-center treatment of the same vinyl and transport.
    /// Real cover art and progress share the Dock renderer; the Dock layout
    /// remains untouched. Spacing follows the card's actual width.
    private func layoutControlCenter(width w:CGFloat, center:CGFloat) {
        let oldProgressWidth = progress.bounds.width
        let x: CGFloat = 54
        let art = CGRect(x:10,y:center-17,width:34,height:34)
        let controlsWidth:CGFloat = 98
        let textWidth = max(1,w-x-controlsWidth-12)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        wash.frame = CGRect(x:0,y:0,width:min(160,w),height:bounds.height)
        record.bounds = CGRect(origin:.zero,size:art.size)
        record.position = CGPoint(x:art.midX,y:art.midY)
        cover.frame = art
        metadata.frame = CGRect(x:x,y:0,width:textWidth,height:bounds.height)
        title.frame = CGRect(x:0,y:center+1,width:textWidth,height:17)
        artist.frame = CGRect(x:19,y:center-15,width:max(1,textWidth-19),height:14)
        let right:CGFloat = w-10
        next.frame = CGRect(x:right-26,y:center-13,width:26,height:26)
        toggle.frame = CGRect(x:next.frame.minX-36,y:center-16,width:32,height:32)
        previous.frame = CGRect(x:toggle.frame.minX-30,y:center-13,width:26,height:26)
        openGlyph.frame = CGRect(x:w-23,y:center-9,width:18,height:18)
        progress.frame = CGRect(x:x,y:5,width:max(0,w-x-10),height:2)
        for (i,bar) in bars.enumerated() {
            bar.position = CGPoint(x:x+7+CGFloat(i-2)*3.2,y:center-8)
            bar.bounds = CGRect(x:0,y:0,width:2,height:bar.bounds.height)
        }
        CATransaction.commit()
        if abs(progress.bounds.width-oldProgressWidth)>0.5 { refreshProgress() }
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        guard presentation != .dock, let hit else { return hit }
        return hit is NSButton ? hit : self
    }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { presentation != .dock || super.acceptsFirstMouse(for:event) }
    override func mouseDown(with event:NSEvent) {
        guard presentation != .dock else { super.mouseDown(with:event); return }
        let point = convert(event.locationInWindow,from:nil)
        bodyPressed = progress.isHidden || !progress.frame.insetBy(dx:0,dy:-4).contains(point)
        if !bodyPressed { beginPress(at:convert(point,to:superview)) }
    }
    override func mouseDragged(with event:NSEvent) {
        guard presentation != .dock else { super.mouseDragged(with:event); return }
        let point = convert(event.locationInWindow,from:nil)
        if isScrubbing { updateScrub(at:convert(point,to:superview)) }
        if !bounds.contains(point) { bodyPressed = false }
    }
    override func mouseUp(with event:NSEvent) {
        guard presentation != .dock else { super.mouseUp(with:event); return }
        let point = convert(event.locationInWindow,from:nil)
        if !endPress(at:convert(point,to:superview)),bodyPressed,bounds.contains(point) { _ = onOpen?() }
        bodyPressed = false
    }

    /// A single unhurried reveal for a long title in detailed (pinned or
    /// hovered) mode. The clip protects controls during the reveal and resize.
    private func refreshTitleMotion() {
        guard let layer = title.layer else { return }
        layer.removeAnimation(forKey: "dock.titleReveal")
        let distance = title.bounds.width - metadata.bounds.width
        guard presentation == .dock, detailed, track?.playing == true, distance > 3, !FinderMotion.shouldReduceMotion else { return }
        let motion = CAKeyframeAnimation(keyPath: "transform.translation.x")
        motion.values = [0, 0, -distance, -distance, 0]
        motion.keyTimes = [0, 0.13, 0.5, 0.63, 1]
        motion.duration = min(26, max(6, 2 * Double(distance) / 25 + 2))
        motion.timingFunctions = Array(repeating: FinderMotion.Timing.easeInEaseOut, count: 4)
        layer.add(motion, forKey: "dock.titleReveal")
    }

    private func refreshMotion() {
        let playing = track?.playing == true
        let animate = playing && !FinderMotion.shouldReduceMotion
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if animate && !record.isHidden {
            if record.animation(forKey: "dock.vinyl") == nil {
                let spin = CABasicAnimation(keyPath: "transform.rotation.z")
                let phase = (record.value(forKeyPath: "transform.rotation.z") as? NSNumber)?.doubleValue ?? 0
                spin.fromValue = phase
                spin.toValue = phase - 2 * Double.pi
                spin.duration = 8
                spin.timingFunction = CAMediaTimingFunction(name: .linear)
                spin.repeatCount = .infinity
                record.add(spin, forKey: "dock.vinyl")
            }
        } else if record.animation(forKey: "dock.vinyl") != nil {
            record.transform = record.presentation()?.transform ?? record.transform
            record.removeAnimation(forKey: "dock.vinyl")
        }
        let rhythm: [CGFloat] = [0.38, 0.68, 0.28, 0.92, 0.56, 0.76, 0.38]
        let height: CGFloat = 19
        for (i, bar) in bars.enumerated() {
            let current = bar.presentation()?.bounds.height ?? bar.bounds.height
            bar.isHidden = track == nil
            let rest: CGFloat = playing ? height * [0.44, 0.8, 1, 0.63, 0.4][i] : 3
            bar.bounds.size.height = rest
            let factor: CGFloat = detailed ? 0.6 : 1
            let old = bar.presentation()?.transform.m22 ?? bar.transform.m22
            bar.transform = CATransform3DMakeScale(1, factor, 1)
            SpatialDockPillMotion.animate(bar, "transform.scale.y", from: old, to: factor)
            if animate {
                guard bar.animation(forKey: "spatialDock.playing") == nil else { continue }
                let motion = CAKeyframeAnimation(keyPath: "bounds.size.height")
                motion.values = rhythm.map { $0 * height }
                motion.calculationMode = .cubic
                motion.duration = [1.28, 1.07, 1.38, 1.17, 1.48][i]
                motion.timeOffset = Double(i) * 0.27
                motion.repeatCount = .infinity
                bar.add(motion, forKey: "spatialDock.playing")
            } else {
                bar.removeAnimation(forKey: "spatialDock.playing")
                if current > 0 { SpatialDockPillMotion.animate(bar, "bounds.size.height", from: current, to: rest) }
            }
        }
        CATransaction.commit()
    }

    private func refreshProgress() {
        fill.removeAnimation(forKey: "spatialDock.mediaProgress")
        guard !progress.isHidden, let track, let duration = track.duration,
              let position = track.estimatedPosition(at: ProcessInfo.processInfo.systemUptime), duration > 0 else { return }
        let width = progress.bounds.width
        let fraction = scrubFraction ?? pendingSeekFraction ?? CGFloat(min(1, max(0, position / duration)))
        let interpolate = scrubFraction == nil && pendingSeekFraction == nil && track.playing && duration - position > 0.1 && !FinderMotion.shouldReduceMotion
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.position = CGPoint(x: 0, y: progress.bounds.midY)
        fill.bounds = CGRect(x: 0, y: 0, width: width * (interpolate ? 1 : fraction), height: 2)
        if interpolate {
            let motion = CABasicAnimation(keyPath: "bounds.size.width")
            motion.fromValue = width * fraction
            motion.toValue = width
            motion.duration = duration - position
            motion.timingFunction = CAMediaTimingFunction(name: .linear)
            fill.add(motion, forKey: "spatialDock.mediaProgress")
        }
        CATransaction.commit()
    }

    func place(baseCenter: CGFloat, center: CGFloat, width: CGFloat, immediate: Bool) {
        guard let layer else { return }
        let target = CGRect(x: baseCenter - width / 2, y: (SpatialDockMagnification.baseHeight - 44) / 2, width: width, height: 44)
        let shift = center - baseCenter
        let changed = target != lastFrame
        guard changed || abs(shift - lastShift) >= 0.4 else { return }
        let old = layer.presentation()?.transform ?? layer.transform
        lastFrame = target
        lastShift = shift
        let transform = CATransform3DMakeTranslation(shift, 0, 0)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.removeAnimation(forKey: "spatialDock.mediaMove")
        if changed {
            SpatialDockPillMotion.resetGeometry(layer)
            layer.transform = CATransform3DIdentity
            frame = target
        }
        layer.transform = transform
        CATransaction.commit()
        if changed {
            needsLayout = true
            layoutSubtreeIfNeeded()
            refreshProgress()
            refreshTitleMotion()
        } else if !immediate && !FinderMotion.shouldReduceMotion {
            let motion = CABasicAnimation(keyPath: "transform")
            motion.fromValue = NSValue(caTransform3D: old)
            motion.toValue = NSValue(caTransform3D: transform)
            motion.duration = 0.085
            motion.timingFunction = FinderMotion.Timing.easeOut
            layer.add(motion, forKey: "spatialDock.mediaMove")
        }
    }

    var visibleFrame: CGRect { layer?.presentation()?.frame ?? layer?.frame ?? frame }
    func animateMorph(from old: CGRect?, duration: CFTimeInterval = SpatialDockPillMotion.duration) {
        guard let layer, !FinderMotion.shouldReduceMotion else { return }
        SpatialDockPillMotion.morph(layer, from: old, duration: duration)
        guard let old, abs(old.width - bounds.width) > 1 else { return }
        let wasDetailed = old.width > SpatialDockRailLayout.mediaSmall + 1
        let wasExpanded = old.width > SpatialDockRailLayout.mediaPinned + 1
        if let clip = metadata.layer {
            let width = track == nil ? max(1, old.width - 68) :
                (wasDetailed ? max(1, old.width - (wasExpanded ? 128 : 84)) : 1)
            SpatialDockPillMotion.animate(clip, "bounds.size.width", from: width, to: clip.bounds.width)
            if track != nil, wasDetailed != detailed {
                fadeControls(clip, showing: detailed)
            }
        }
        if !openGlyph.isHidden, let glyph = openGlyph.layer {
            SpatialDockPillMotion.animate(glyph, "position.x", from: glyph.position.x + old.width - bounds.width, to: glyph.position.x)
        }
        if let button = toggle.layer, let lastToggleX {
            SpatialDockPillMotion.animate(button, "position.x", from: lastToggleX, to: button.position.x)
        }
        for button in [previous, next] where !button.isHidden {
            guard let layer = button.layer, let lastToggleX, let toggleX = toggle.layer?.position.x else { continue }
            SpatialDockPillMotion.animate(layer, "position.x",
                from: layer.position.x + lastToggleX - toggleX, to: layer.position.x)
            if expanded != wasExpanded { fadeControls(layer, showing: expanded) }
        }
        if let lastWaveCenter {
            for bar in bars {
                SpatialDockPillMotion.animate(bar, "position.y", from: lastWaveCenter.y, to: bar.position.y)
                let dx = lastWaveCenter.x - bars[2].position.x
                SpatialDockPillMotion.animate(bar, "position.x", from: bar.position.x + dx, to: bar.position.x)
            }
        }
        if !progress.isHidden, progress.bounds.width > 0 {
            // Resize both the rail and its elapsed portion by the same ratio.
            SpatialDockPillMotion.animate(progress, "transform.scale.x", from: max(1, old.width - 59) / progress.bounds.width, to: 1)
        }
    }

    private func fadeControls(_ layer: CALayer, showing: Bool) {
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = showing ? [0, 0, 1] : [1, 0, 0]
        fade.keyTimes = showing ? [0, 0.36, 1] : [0, 0.32, 1]
        fade.duration = SpatialDockPillMotion.duration
        layer.add(fade, forKey: "dock.transportVisibility")
    }

    // Parent and controls can be in different phases of the morph. Use the
    // presented geometry for both instead of scaling hit targets with the rail.
    private func local(_ point: CGPoint) -> CGPoint {
        let frame = visibleFrame
        return CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
    }

    private func button(at point: CGPoint) -> NSButton? {
        guard track?.hasVerifiedTransport == true else { return nil }
        let p = local(point)
        for button in [toggle, previous, next] where expanded || button === toggle {
            let buttonFrame = button.layer?.presentation()?.frame ?? button.frame
            if button !== toggle, (button.layer?.presentation()?.opacity ?? 1) < 0.5 { continue }
            if buttonFrame.insetBy(dx: -1, dy: -2).contains(p) { return button }
        }
        return nil
    }

    func overCompactControl(at point: CGPoint) -> Bool {
        guard !expanded, track?.hasVerifiedTransport == true else { return false }
        let p = local(point)
        return toggle.frame.insetBy(dx: -3, dy: -3).contains(p) ||
            (!progress.isHidden && progress.frame.insetBy(dx: 0, dy: -3).contains(p))
    }

    func hover(at point: CGPoint?) {
        let button = point.flatMap(button(at:))
        guard hovered !== button else { return }
        let old = hovered
        hovered = button
        for control in [old, button].compactMap({ $0 }) {
            guard let layer = control.layer else { continue }
            let from = layer.presentation()?.backgroundColor ?? layer.backgroundColor
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.backgroundColor = buttonColor(control)
            CATransaction.commit()
            if !FinderMotion.shouldReduceMotion {
                let fade = CABasicAnimation(keyPath: "backgroundColor")
                fade.fromValue = from
                fade.toValue = layer.backgroundColor
                fade.duration = 0.12
                layer.add(fade, forKey: "dock.highlight")
            }
        }
    }

    func beginPress(at point: CGPoint) {
        guard let track, track.hasVerifiedTransport else { return }
        let p = local(point)
        let line = progress.presentation()?.frame ?? progress.frame
        if !progress.isHidden, track.canPerform(.seek(0)), line.insetBy(dx: 0, dy: -3).contains(p) {
            updateScrub(at: point)
        } else if let button = button(at: point) {
            pressed = button
            FinderMotion.animatePressDown(button, scale: 0.9)
        }
    }

    var isScrubbing: Bool { scrubFraction != nil }
    func updateScrub(at point: CGPoint) {
        clearPendingSeek()
        let line = progress.presentation()?.frame ?? progress.frame
        scrubFraction = min(1, max(0, (local(point).x - line.minX) / max(1, line.width)))
        refreshProgress()
    }

    func cancelInteraction() {
        bodyPressed = false
        if let pressed { FinderMotion.animatePressUp(pressed); self.pressed = nil }
        if isScrubbing { scrubFraction = nil; refreshProgress() }
        hover(at: nil)
    }

    /// A drag commits one seek on release. A transport press never turns into
    /// an "open player" click if the capsule moves while the button is held.
    @discardableResult
    func endPress(at point: CGPoint) -> Bool {
        if isScrubbing {
            updateScrub(at: point)
            let fraction = scrubFraction ?? 0
            scrubFraction = nil
            return commitSeek(fraction: fraction)
        }
        guard let pressed else { return false }
        self.pressed = nil
        FinderMotion.animatePressUp(pressed)
        if button(at: point) === pressed {
            if pressed === toggle { command(.toggle) }
            else if pressed === previous { command(.previous) }
            else if pressed === next { command(.next) }
        }
        return true
    }

    @discardableResult
    private func commitSeek(fraction: CGFloat) -> Bool {
        guard let track, let duration = track.duration, duration.isFinite, duration > 0,
              fraction.isFinite, onCommand != nil else { return false }
        let clamped = min(1, max(0, fraction))
        let target = Double(clamped) * duration
        guard track.canPerform(.seek(target)) else { return false }
        clearPendingSeek()
        pendingSeekFraction = clamped
        let restore = DispatchWorkItem { [weak self] in
            self?.clearPendingSeek()
            self?.refreshProgress()
        }
        seekRecovery = restore
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: restore)
        refreshProgress()
        command(.seek(target))
        return true
    }

    private func clearPendingSeek() {
        seekRecovery?.cancel()
        seekRecovery = nil
        pendingSeekFraction = nil
    }

    func releaseResources() {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        clearPendingSeek()
        title.layer?.removeAllAnimations()
        cancelInteraction()
        for sublayer in layer?.sublayers ?? [] { sublayer.removeAllAnimations() }
        fill.removeAllAnimations()
        layer?.removeAllAnimations()
        onCommand = nil
        onOpen = nil
        setAccessibilityCustomActions(nil)
        toolTip = nil
        track = nil
        cover.image = nil
        removeFromSuperview()
    }
}

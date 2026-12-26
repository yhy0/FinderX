import AppKit
import QuartzCore

/// A single adaptive activity in the same rail. This is metadata UI and
/// symbolic playing motion, not an audio tap or a measured spectrum.
@MainActor
final class SpatialDockMediaPill: NSView {
    private let cover = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let artist = NSTextField(labelWithString: "")
    private let previous = NSButton()
    private let toggle = NSButton()
    private let next = NSButton()
    private let progress = NSView()
    private let fill = CALayer()
    private var bars: [CALayer] = []
    private var track: SpatialMediaTrack?
    private var expanded = false
    private var lastFrame: CGRect = .zero
    private var lastShift: CGFloat = 0
    var onCommand: ((SpatialMediaSource, SpatialMediaCommand) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 16
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.16).cgColor
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
        cover.imageScaling = .scaleProportionallyUpOrDown
        cover.wantsLayer = true; cover.layer?.cornerRadius = 7; cover.layer?.masksToBounds = true
        addSubview(cover)
        title.font = .systemFont(ofSize: 11, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        artist.font = .systemFont(ofSize: 9.5, weight: .medium); artist.textColor = .secondaryLabelColor
        artist.lineBreakMode = .byTruncatingTail
        addSubview(title); addSubview(artist)
        for (button,symbol,action,label) in [
            (previous,"backward.fill",#selector(previousPressed),L("上一首","Previous")),
            (toggle,"pause.fill",#selector(togglePressed),L("暂停","Pause")),
            (next,"forward.fill",#selector(nextPressed),L("下一首","Next"))
        ] {
            button.isBordered = false
            button.imagePosition = .imageOnly
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold))
            button.target = self; button.action = action
            button.toolTip = label; button.setAccessibilityLabel(label)
            addSubview(button)
        }
        progress.wantsLayer = true
        progress.layer?.cornerRadius = 1.5
        progress.layer?.backgroundColor = NSColor.secondaryLabelColor.withAlphaComponent(0.2).cgColor
        fill.backgroundColor = NSColor.controlAccentColor.cgColor; fill.cornerRadius = 1.5
        progress.layer?.addSublayer(fill)
        addSubview(progress)
        for _ in 0..<3 {
            let bar = CALayer()
            bar.cornerRadius = 1.4; bar.backgroundColor = NSColor.controlAccentColor.cgColor
            layer?.addSublayer(bar); bars.append(bar)
        }
        setAccessibilityRole(.group); setAccessibilityLabel(L("正在播放","Now Playing"))
    }
    required init?(coder: NSCoder) { nil }

    @objc private func previousPressed() { command(.previous) }
    @objc private func togglePressed() { command(.toggle) }
    @objc private func nextPressed() { command(.next) }
    private func command(_ value: SpatialMediaCommand) {
        guard let track else { return }; onCommand?(track.source,value)
    }

    func apply(_ track: SpatialMediaTrack, expanded: Bool) {
        let changed = self.track != track
        let layoutChanged = self.expanded != expanded
        guard changed || layoutChanged || self.track == nil else { return }
        if self.track?.source != track.source || self.track?.artwork != track.artwork {
            if let artwork=track.artwork,let image=NSImage(data:artwork) { cover.image=image }
            else if let app=NSRunningApplication.runningApplications(withBundleIdentifier:track.source.bundleID).first?.icon,
                    let raster=SpatialDockIconRaster.image(app) {
                cover.image=NSImage(cgImage:raster,size:NSSize(width:26,height:26))
            } else {
                cover.image=NSImage(systemSymbolName:track.source == .music ? "music.note":"music.note.list",accessibilityDescription:track.source.title)
            }
        }
        self.track = track; self.expanded = expanded
        title.stringValue = track.title
        artist.stringValue = track.artist
        toolTip = [track.title,track.artist,track.source.title].filter { !$0.isEmpty }.joined(separator:" · ")
        let label = track.playing ? L("暂停","Pause") : L("播放","Play")
        toggle.image = NSImage(systemSymbolName: track.playing ? "pause.fill" : "play.fill", accessibilityDescription: label)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
        toggle.setAccessibilityLabel(label)
        previous.isHidden = !expanded; next.isHidden = !expanded; artist.isHidden = !expanded || track.artist.isEmpty
        progress.isHidden = !expanded || track.position == nil || track.duration == nil
        if changed || layoutChanged { needsLayout = true; layoutSubtreeIfNeeded(); refreshProgress(); refreshWave() }
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        cover.frame = CGRect(x: 8,y: 9,width:26,height:26)
        if expanded {
            previous.frame = CGRect(x: w-73,y:15,width:20,height:22)
            toggle.frame = CGRect(x: w-50,y:15,width:20,height:22)
            next.frame = CGRect(x:w-27,y:15,width:20,height:22)
            title.frame = CGRect(x:40,y:track?.artist.isEmpty==true ? 15:24,width:max(1,w-119),height:14)
            artist.frame = CGRect(x:40,y:11,width:max(1,w-119),height:12)
            progress.frame = CGRect(x:40,y:5,width:max(1,w-50),height:3)
        } else {
            toggle.frame = CGRect(x:w-23,y:11,width:18,height:22)
            title.frame = CGRect(x:38,y:15,width:max(1,w-69),height:14)
        }
        for (i,bar) in bars.enumerated() { bar.frame = CGRect(x: 13+CGFloat(i)*5, y: 3, width: 2.5, height: 5) }
    }

    private func refreshProgress() {
        fill.removeAnimation(forKey: "spatialDock.mediaProgress")
        guard !progress.isHidden, let track, let duration = track.duration,
              let position = track.estimatedPosition(at: ProcessInfo.processInfo.systemUptime), duration>0 else {
            fill.frame = .zero; return
        }
        let width = progress.bounds.width
        let fraction = min(1,max(0,position/duration))
        CATransaction.begin(); CATransaction.setDisableActions(true)
        fill.anchorPoint = CGPoint(x:0,y:0.5)
        fill.position = CGPoint(x:0,y:progress.bounds.midY)
        fill.bounds = CGRect(x:0,y:0,width:width*fraction,height:3)
        CATransaction.commit()
        if track.playing && !FinderMotion.shouldReduceMotion && duration-position>0.1 {
            // Interpolate the last known real timeline on the compositor only.
            let anim = CABasicAnimation(keyPath:"bounds.size.width")
            anim.fromValue = width*fraction; anim.toValue = width
            anim.duration = duration-position
            CATransaction.begin(); CATransaction.setDisableActions(true); fill.bounds.size.width = width; CATransaction.commit()
            fill.add(anim,forKey:"spatialDock.mediaProgress")
        }
    }

    private func refreshWave() {
        for (i,bar) in bars.enumerated() {
            bar.removeAnimation(forKey:"spatialDock.playing")
            bar.isHidden = track?.playing != true || expanded
            if !bar.isHidden && !FinderMotion.shouldReduceMotion {
                let motion = CABasicAnimation(keyPath:"transform.scale.y")
                motion.fromValue = 0.4; motion.toValue = 1
                motion.duration = [0.45,0.62,0.38][i]; motion.autoreverses = true; motion.repeatCount = .infinity
                bar.add(motion,forKey:"spatialDock.playing")
            }
        }
    }

    func place(baseCenter: CGFloat, center: CGFloat, width: CGFloat, immediate: Bool) {
        guard let layer else { return }
        let target = CGRect(x:baseCenter-width/2,y:10,width:width,height:44)
        let shift = center-baseCenter
        let changed = target != lastFrame
        if !changed && abs(shift-lastShift)<0.4 { return }
        let old = layer.presentation()?.transform ?? layer.transform
        layer.removeAnimation(forKey:"spatialDock.mediaMorph")
        lastFrame = target; lastShift = shift
        let transform = CATransform3DMakeTranslation(shift,0,0)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if changed {
            layer.removeAnimation(forKey:"spatialDock.mediaMove")
            layer.transform = CATransform3DIdentity; frame = target
        }
        layer.transform = transform
        CATransaction.commit()
        if changed { needsLayout = true; layoutSubtreeIfNeeded(); refreshProgress() }
        if !changed && !immediate && !FinderMotion.shouldReduceMotion {
            let motion = CABasicAnimation(keyPath:"transform")
            motion.fromValue = NSValue(caTransform3D:old); motion.toValue = NSValue(caTransform3D:transform)
            motion.duration = 0.085; motion.timingFunction = CAMediaTimingFunction(name:.easeOut)
            layer.add(motion,forKey:"spatialDock.mediaMove")
        }
    }
    var visibleFrame: CGRect { layer?.presentation()?.frame ?? layer?.frame ?? frame }
    func animateMorph(from old: CGRect?) {
        guard let layer, !FinderMotion.shouldReduceMotion else { return }
        if let old,old.width>1,layer.frame.width>1 {
            let end=layer.transform, next=layer.frame
            var start=end
            let ratio=old.width/next.width
            start.m11 *= ratio
            start.m41 += old.midX-next.midX+(layer.anchorPoint.x-0.5)*(old.width-next.width)
            let motion=CABasicAnimation(keyPath:"transform")
            motion.fromValue=NSValue(caTransform3D:start); motion.toValue=NSValue(caTransform3D:end)
            motion.duration=0.18; motion.timingFunction=CAMediaTimingFunction(name:.easeInEaseOut)
            layer.add(motion,forKey:"spatialDock.mediaMorph")
        } else {
            let fade=CABasicAnimation(keyPath:"opacity")
            fade.fromValue=0; fade.toValue=1; fade.duration=0.16; fade.timingFunction=CAMediaTimingFunction(name:.easeOut)
            layer.add(fade,forKey:"spatialDock.mediaEnter")
        }
    }
    @discardableResult
    func click(at point:NSPoint)->Bool {
        guard let track else{return false}
        let rect=visibleFrame
        guard rect.width>1,rect.height>1 else{return false}
        // Resolve against the *visible* morph, then invert its scaling into
        // the model controls. A click on the actual play icon remains valid
        // even while the capsule is still interpolating its width.
        let local=NSPoint(x:(point.x-rect.minX)*bounds.width/rect.width,
                          y:(point.y-rect.minY)*bounds.height/rect.height)
        if !previous.isHidden && previous.frame.insetBy(dx:-2,dy:-2).contains(local) { command(.previous) }
        else if !next.isHidden && next.frame.insetBy(dx:-2,dy:-2).contains(local) { command(.next) }
        else if toggle.frame.insetBy(dx:-3,dy:-3).contains(local) { command(.toggle) }
        else if !progress.isHidden && progress.frame.insetBy(dx:0,dy:-3).contains(local), let duration = track.duration {
            command(.seek(min(1,max(0,(local.x-progress.frame.minX)/max(1,progress.frame.width)))*duration))
        } else {return false}
        return true
    }
    func releaseResources() {
        for bar in bars { bar.removeAllAnimations() }
        fill.removeAllAnimations(); layer?.removeAllAnimations()
        onCommand = nil; track = nil; cover.image = nil; removeFromSuperview()
    }
}

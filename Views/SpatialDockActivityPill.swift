import AppKit
import QuartzCore

/// Widen the clipping surface and move its origin together. A horizontal
/// transform on the whole subtree would stretch every glyph and button.
@MainActor
enum SpatialDockPillMotion {
    nonisolated static let duration = FinderMotion.Duration.standard
    static var timing: CAMediaTimingFunction { FinderMotion.Timing.smoothEase }

    static func animate(_ layer: CALayer, _ property: String, from: CGFloat, to: CGFloat,
                        duration: CFTimeInterval = SpatialDockPillMotion.duration) {
        guard abs(from - to) > 0.25, !FinderMotion.shouldReduceMotion else { return }
        let animation = CABasicAnimation(keyPath: property)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.timingFunction = timing
        layer.add(animation, forKey: "dock.morph." + property)
    }

    static func morph(_ layer: CALayer, from old: CGRect?, duration: CFTimeInterval = SpatialDockPillMotion.duration) {
        guard !FinderMotion.shouldReduceMotion else { return }
        guard let old, old.width > 1, layer.bounds.width > 1 else {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = FinderMotion.Duration.quick
            fade.timingFunction = FinderMotion.Timing.easeOut
            layer.add(fade, forKey: "dock.pillEnter")
            return
        }
        let origin = old.minX + layer.anchorPoint.x * old.width - layer.transform.m41
        animate(layer, "position.x", from: origin, to: layer.position.x, duration: duration)
        animate(layer, "bounds.size.width", from: old.width, to: layer.bounds.width, duration: duration)
    }

    /// An NSPanel can change its local coordinate origin before the last
    /// Core Animation frame commits. Never carry old coordinates across it.
    static func resetGeometry(_ layer: CALayer) {
        layer.removeAnimation(forKey: "dock.morph.position.x")
        layer.removeAnimation(forKey: "dock.morph.bounds.size.width")
    }

    static func fadeContent(_ layer: CALayer?) {
        guard let layer, !FinderMotion.shouldReduceMotion else { return }
        let fade = CATransition()
        fade.type = .fade
        fade.duration = FinderMotion.Duration.fast
        fade.timingFunction = FinderMotion.Timing.easeOut
        layer.add(fade, forKey: "dock.pillContent")
    }
}

/// One subdued surface inside the Dock's existing glass rail. Contents are
/// semantic metadata from the provider, never a second floating glass layer.
@MainActor
final class SpatialDockActivityPill:NSView {
    static let compactWidth:CGFloat=108
    static let expandedWidth:CGFloat=196
    /// Data-first companion to the music capsule. Only real measurements
    /// (transfer meter and CPU history) may add a graphic to these widgets.
    private let title=NSTextField(labelWithString:"")
    private let detail=NSTextField(labelWithString:"")
    private let meter=CALayer()
    private let sparkline = CAShapeLayer()
    private let fill=CALayer()
    private let resourceRings=SpatialDockResourceRingsView(frame:.zero)
    private var snapshot:SpatialDockActivitySnapshot?
    private var expanded=false
    private var dropTarget=false
    private var lastFrame=CGRect.zero
    private var lastShift:CGFloat=0
    var onOpen: (() -> Bool)?

    override init(frame:CGRect) {
        super.init(frame:frame)
        wantsLayer=true
        layer?.masksToBounds = true
        layer?.cornerCurve = .continuous
        layer?.cornerRadius=16
        layer?.borderWidth=0.5
        title.font = .systemFont(ofSize:13,weight:.semibold)
        title.lineBreakMode = .byTruncatingTail
        detail.font = .systemFont(ofSize:11,weight:.medium)
        detail.lineBreakMode = .byTruncatingTail
        detail.textColor = NSColor.white.withAlphaComponent(0.82)
        title.wantsLayer = true
        detail.wantsLayer = true
        addSubview(title);addSubview(detail)
        resourceRings.preservesCompactLeadingInset = true
        resourceRings.isHidden = true; addSubview(resourceRings)
        meter.cornerRadius=1.25;fill.cornerRadius=1.25
        meter.anchorPoint = CGPoint(x: 0, y: 0.5)
        fill.anchorPoint = CGPoint(x: 0, y: 0.5)
        meter.addSublayer(fill);layer?.addSublayer(meter)
        sparkline.name = "dock.pressureSparkline"
        sparkline.fillColor = nil
        sparkline.lineWidth = 1.5
        sparkline.lineCap = .round
        sparkline.lineJoin = .round
        sparkline.isHidden = true
        layer?.addSublayer(sparkline)
        setAccessibilityRole(.button)
        setAccessibilityElement(true)
        refreshAppearance()
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(accessibilityChanged),
            name:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(systemColorsChanged),
            name:NSColor.systemColorsDidChangeNotification,object:nil)
    }
    required init?(coder:NSCoder){nil}
    override func accessibilityPerformPress() -> Bool { onOpen?() ?? false }
    override func viewDidChangeEffectiveAppearance(){super.viewDidChangeEffectiveAppearance();refreshAppearance()}
    @objc private func systemColorsChanged() { refreshAppearance() }
    @objc private func accessibilityChanged() {
        refreshAppearance()
        if FinderMotion.shouldReduceMotion {
            layer?.removeAllAnimations();meter.removeAllAnimations();fill.removeAllAnimations()
            sparkline.removeAllAnimations();title.layer?.removeAllAnimations();detail.layer?.removeAllAnimations()
            resourceRings.clearAnimations()
        }
    }
    func apply(_ state:SpatialDockActivitySnapshot,expanded:Bool) {
        guard state != snapshot || self.expanded != expanded else{return}
        let hadRings = snapshot?.resourceUsage != nil
        if let usage = state.resourceUsage {
            let geometryChanged = !hadRings || self.expanded != expanded
            let styleChanged = !hadRings || snapshot?.active != state.active || snapshot?.urgency != state.urgency
            snapshot = state; self.expanded = expanded
            title.isHidden = true; detail.isHidden = true; meter.isHidden = true; sparkline.isHidden = true
            sparkline.path = nil; sparkline.removeAllAnimations(); fill.removeAllAnimations()
            resourceRings.isHidden = false
            resourceRings.apply(usage, expanded: expanded)
            toolTip = state.detail
            setAccessibilityLabel([state.title, state.detail].filter { !$0.isEmpty }.joined(separator: ", "))
            if styleChanged { refreshAppearance() }
            if geometryChanged { needsLayout = true; layoutSubtreeIfNeeded() }
            return
        }
        if hadRings {
            resourceRings.isHidden = true; resourceRings.reset(); title.isHidden = false; toolTip = nil
        }
        let interpolate = snapshot?.kind == state.kind && snapshot?.progress != nil && state.progress != nil &&
            snapshot?.progress != state.progress && self.expanded == expanded
        let oldWidth = interpolate ? (fill.presentation()?.bounds.width ?? fill.bounds.width) : nil
        let trendChanged = snapshot?.pressureTrend != state.pressureTrend || snapshot?.active != state.active ||
            snapshot?.kind != state.kind
        let trendVisibilityChanged = Self.showsTrend(snapshot) != Self.showsTrend(state)
        if snapshot != nil, self.expanded != expanded {
            SpatialDockPillMotion.fadeContent(title.layer)
            SpatialDockPillMotion.fadeContent(detail.layer)
        }
        let colorChanged = snapshot?.kind != state.kind || snapshot?.active != state.active ||
            snapshot?.urgency != state.urgency || self.expanded != expanded ||
            snapshot?.shelfCountdownTone != state.shelfCountdownTone ||
            (snapshot?.progress == nil) != (state.progress == nil)
        let compactProgress = !expanded && (state.kind == .transfer || (state.kind == .pressure && state.active)) ? state.progress : nil
        let wasDetailHidden = detail.isHidden
        let detailStyleChanged = snapshot == nil || self.expanded != expanded || snapshot?.kind != state.kind ||
            (snapshot?.progress == nil) != (state.progress == nil) ||
            (state.kind == .pressure && snapshot?.active != state.active) ||
            snapshot?.compactDetailMonospaced != state.compactDetailMonospaced
        snapshot=state;self.expanded=expanded
        let heading = expanded ? state.title : state.compactTitle
        if title.stringValue != heading { title.stringValue = heading }
        // A single truncated label used to hide the percentage precisely
        // when more than one transfer was active. Keep the unit explicit.
        let compactDetail = expanded ? nil : state.compactDetail
        let secondary = compactDetail ?? compactProgress.map {
            let percent = "\(Int(($0 * 100).rounded()))%"
            return state.kind == .pressure ? "CPU " + percent : percent
        } ?? state.detail
        if detail.stringValue != secondary { detail.stringValue = secondary }
        detail.isHidden = compactDetail == nil && compactProgress == nil && (!expanded || state.detail.isEmpty)
        if detailStyleChanged {
            if compactProgress != nil {
                detail.font = .monospacedDigitSystemFont(ofSize:11,weight:.semibold)
            } else if state.compactDetailMonospaced {
                detail.font = .monospacedDigitSystemFont(ofSize:11,weight:.medium)
            } else {
                detail.font = .systemFont(ofSize:11,weight:.medium)
            }
            detail.lineBreakMode = state.progress == nil ? .byTruncatingTail : .byTruncatingMiddle
        }
        meter.isHidden=state.progress==nil
        setAccessibilityLabel([state.title,state.detail].filter{!$0.isEmpty}.joined(separator:", "))
        if colorChanged { refreshAppearance() }
        if detailStyleChanged || wasDetailHidden != detail.isHidden || trendVisibilityChanged {
            needsLayout=true;layoutSubtreeIfNeeded()
        } else if state.progress != nil {
            // Progress and label changes cannot alter the capsule's geometry.
            // Retarget only the fill instead of laying out every glyph again.
            CATransaction.begin(); CATransaction.setDisableActions(true)
            fill.frame = CGRect(x: 0, y: 0, width: meter.bounds.width * CGFloat(state.progress ?? 0), height: meter.bounds.height)
            CATransaction.commit()
        }
        if trendChanged { updateSparkline(animated:true) }
        if let oldWidth, abs(oldWidth-fill.bounds.width) > 0.25, !FinderMotion.shouldReduceMotion {
            SpatialDockPillMotion.animate(fill, "bounds.size.width", from: oldWidth, to: fill.bounds.width)
        } else {
            fill.removeAnimation(forKey: "dock.morph.bounds.size.width")
        }
    }
    private func refreshAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
            let solid = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ||
                NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            let urgent = snapshot?.urgency == true
            let active = snapshot?.active == true
            let numeric = !expanded && snapshot?.progress != nil &&
                (snapshot?.kind == .transfer || (snapshot?.kind == .pressure && active))
            // Keep all other existing activities and their semantics as-is;
            // only the system-resource activity adopts the refined surface.
            let resources = snapshot?.resourceUsage != nil
            let surface = LiquidGlassTokens.DockActivitySurface(dark:dark,solid:solid)
            if resources { resourceRings.refreshAppearance(dark:dark,solid:solid) }
            let alert = NSColor(srgbRed:1,green:0.74,blue:0.44,alpha:1)
            let shell = resources ? surface.shell : NSColor(calibratedWhite:0.055,alpha:solid ? 1 : (dark ? 0.66 : 0.74))
            let shelfTint = snapshot?.shelfCountdownTone.flatMap { ShelfCountdownPalette.dockTint(for:$0,over:shell) }
            CATransaction.begin();CATransaction.setDisableActions(true)
            layer?.backgroundColor=shell.cgColor
            let resourceAlert = resources && active
            let border = resourceAlert ? surface.readable(urgent ? .systemRed : .systemOrange).withAlphaComponent(urgent ? 1 : 0.8)
                : resources ? surface.border : NSColor.white.withAlphaComponent(dropTarget ? 0.64 : (solid ? 0.52 : 0.17))
            layer?.borderColor=border.cgColor
            layer?.borderWidth=resourceAlert ? (urgent ? 1.5 : 1) : 0.5
            title.textColor = .white
            detail.textColor=shelfTint ?? (urgent ? alert : NSColor.white.withAlphaComponent(solid ? 0.95 : (numeric ? 0.92 : 0.82)))
            meter.backgroundColor=NSColor.white.withAlphaComponent(0.22).cgColor
            fill.backgroundColor=(urgent ? alert : NSColor.white.withAlphaComponent(0.9)).cgColor
            sparkline.strokeColor=NSColor.white.withAlphaComponent(solid ? 0.95 : 0.8).cgColor
            CATransaction.commit()
        }
    }

    private static func showsTrend(_ state: SpatialDockActivitySnapshot?) -> Bool {
        state?.resourceUsage == nil && state?.kind == .pressure && state?.active == false && (state?.pressureTrend.count ?? 0) >= 2
    }
    /// A real trend appears only after two observations. Normal-to-normal
    /// ticks morph only this small path. An alarm prioritizes its actual text.
    private func updateSparkline(animated: Bool) {
        let values = snapshot?.pressureTrend ?? []
        let show = Self.showsTrend(snapshot)
        let previous = sparkline.presentation()?.path ?? sparkline.path
        let wasVisible = !sparkline.isHidden
        CATransaction.begin(); CATransaction.setDisableActions(true)
        sparkline.isHidden = !show
        guard show, sparkline.bounds.width > 0, sparkline.bounds.height > 0 else {
            sparkline.path = nil; sparkline.removeAnimation(forKey:"dock.pressureTrend")
            CATransaction.commit(); return
        }
        let path = CGMutablePath()
        let width = sparkline.bounds.width, height = sparkline.bounds.height
        let points = values.enumerated().map { index, value in
            CGPoint(x:1 + (width-2)*CGFloat(index)/CGFloat(values.count-1),
                    y:1 + (height-2)*CGFloat(value))
        }
        if let first = points.first {
            path.move(to:first)
            // Degenerate segments at the FIRST real point, not fake historical
            // samples, keep the path topology fixed for a smooth CA morph.
            for _ in 0..<(SpatialDockPressureTrend.capacity-points.count) { path.addLine(to:first) }
            for point in points.dropFirst() { path.addLine(to:point) }
        }
        sparkline.path = path
        CATransaction.commit()
        if animated, wasVisible, let previous, !FinderMotion.shouldReduceMotion {
            let motion = CABasicAnimation(keyPath:"path")
            motion.fromValue = previous
            motion.toValue = path
            motion.duration = SpatialDockPillMotion.duration
            motion.timingFunction = SpatialDockPillMotion.timing
            sparkline.add(motion,forKey:"dock.pressureTrend")
        } else { sparkline.removeAnimation(forKey:"dock.pressureTrend") }
    }

    func setDropTarget(_ enabled:Bool){guard dropTarget != enabled else{return};dropTarget=enabled;refreshAppearance()}
    override func layout() {
        super.layout()
        let w=bounds.width
        let height=bounds.height
        if snapshot?.resourceUsage != nil {
            resourceRings.frame = bounds
            resourceRings.needsLayout = true
            resourceRings.layoutSubtreeIfNeeded()
            return
        }
        let hasDetail = !detail.isHidden
        let hasProgress=snapshot?.progress != nil
        let x:CGFloat=12
        let textWidth=max(1,w-2*x)
        let hasTrend=Self.showsTrend(snapshot)
        let trendWidth:CGFloat=expanded ? 34 : 22
        let reservation = hasTrend ? trendWidth + 4 : 0
        // Primary values keep the whole compact title row. A real CPU trend
        // shares the shorter RAM row, or in expansion the short title row.
        let lift: CGFloat = hasProgress ? 2 : 0
        let titleY=hasDetail ? height/2-1+lift : height/2-8+lift
        let detailY=height/2-15+lift
        title.frame=CGRect(x:x,y:titleY,width:max(1,textWidth-(expanded ? reservation : 0)),height:16)
        detail.frame=CGRect(x:x,y:detailY,width:max(1,textWidth-(!expanded ? reservation : 0)),height:14)
        CATransaction.begin();CATransaction.setDisableActions(true)
        meter.frame=CGRect(x:x,y:4,width:textWidth,height:2.5)
        fill.frame=CGRect(x:0,y:0,width:textWidth*CGFloat(snapshot?.progress ?? 0),height:2.5)
        let trendFrame = CGRect(x:w-x-trendWidth,y:(expanded ? titleY+2 : detailY+1),width:trendWidth,height:12)
        let trendGeometryChanged = sparkline.frame != trendFrame
        sparkline.frame = trendFrame
        CATransaction.commit()
        if trendGeometryChanged { updateSparkline(animated:false) }
    }
    func place(baseCenter:CGFloat,center:CGFloat,width:CGFloat,immediate:Bool) {
        guard let layer else{return}
        let target=CGRect(x:baseCenter-width/2,y:10,width:width,height:SpatialDockResourceRingsView.dockHeight)
        let shift=center-baseCenter,changed=target != lastFrame
        guard changed || abs(shift-lastShift)>=0.4 else{return}
        let old=layer.presentation()?.transform ?? layer.transform
        lastFrame=target;lastShift=shift
        let transform=CATransform3DMakeTranslation(shift,0,0)
        CATransaction.begin();CATransaction.setDisableActions(true)
        if changed {
            SpatialDockPillMotion.resetGeometry(layer)
            layer.removeAnimation(forKey:"dock.activityMove")
            layer.transform=CATransform3DIdentity
            frame=target
        }
        layer.transform=transform
        CATransaction.commit()
        if changed {needsLayout=true;layoutSubtreeIfNeeded()}
        else if !immediate && !FinderMotion.shouldReduceMotion {
            let motion=CABasicAnimation(keyPath:"transform")
            motion.fromValue=NSValue(caTransform3D:old);motion.toValue=NSValue(caTransform3D:transform)
            motion.duration=0.085;motion.timingFunction=CAMediaTimingFunction(name:.easeOut)
            layer.add(motion,forKey:"dock.activityMove")
        }
    }
    var visibleFrame:CGRect {layer?.presentation()?.frame ?? layer?.frame ?? frame}
    func animateMorph(from old:CGRect?, duration: CFTimeInterval = SpatialDockPillMotion.duration) {
        guard let layer else { return }
        SpatialDockPillMotion.morph(layer, from: old, duration: duration)
        if let old, !meter.isHidden, meter.bounds.width > 0 {
            SpatialDockPillMotion.animate(meter, "transform.scale.x", from: max(1, old.width - 24) / meter.bounds.width, to: 1)
        }
    }
    func releaseResources(){
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        layer?.removeAllAnimations();meter.removeAllAnimations();fill.removeAllAnimations()
        sparkline.removeAllAnimations();sparkline.path=nil;resourceRings.clearAnimations();onOpen=nil;removeFromSuperview()
    }
}

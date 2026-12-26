import AppKit
import QuartzCore

/// One subdued surface inside the Dock's existing glass rail. Contents are
/// semantic metadata from the provider, never a second floating glass layer.
@MainActor
final class SpatialDockActivityPill:NSView {
    static let compactWidth:CGFloat=108
    static let expandedWidth:CGFloat=196
    private let art=NSImageView()
    private let title=NSTextField(labelWithString:"")
    private let detail=NSTextField(labelWithString:"")
    private let meter=CALayer()
    private let fill=CALayer()
    private var snapshot:SpatialDockActivitySnapshot?
    private var expanded=false
    private var dropTarget=false
    private var lastFrame=CGRect.zero
    private var lastShift:CGFloat=0

    override init(frame:CGRect) {
        super.init(frame:frame)
        wantsLayer=true
        layer?.cornerCurve = .continuous
        layer?.cornerRadius=16
        layer?.borderWidth=0.5
        art.imageScaling = .scaleProportionallyDown
        addSubview(art)
        title.font = .systemFont(ofSize:11,weight:.semibold)
        title.lineBreakMode = .byTruncatingTail
        detail.font = .systemFont(ofSize:10,weight:.medium)
        detail.lineBreakMode = .byTruncatingTail
        detail.textColor = .secondaryLabelColor
        addSubview(title);addSubview(detail)
        meter.cornerRadius=1.25;fill.cornerRadius=1.25
        meter.addSublayer(fill);layer?.addSublayer(meter)
        setAccessibilityRole(.button)
        refreshAppearance()
    }
    required init?(coder:NSCoder){nil}
    override func viewDidChangeEffectiveAppearance(){super.viewDidChangeEffectiveAppearance();refreshAppearance()}
    func apply(_ state:SpatialDockActivitySnapshot,expanded:Bool) {
        guard state != snapshot || self.expanded != expanded else{return}
        let symbolChanged=snapshot?.symbol != state.symbol
        snapshot=state;self.expanded=expanded
        if symbolChanged {
            art.image=NSImage(systemSymbolName:state.symbol,accessibilityDescription:nil)?
                .withSymbolConfiguration(.init(pointSize:16,weight:.semibold))
        }
        title.stringValue=expanded ? state.title:state.compactTitle
        detail.stringValue=state.detail
        detail.isHidden = !expanded || state.detail.isEmpty
        meter.isHidden=state.progress==nil
        setAccessibilityLabel([state.title,state.detail].filter{!$0.isEmpty}.joined(separator:", "))
        refreshAppearance();needsLayout=true;layoutSubtreeIfNeeded()
    }
    private func refreshAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let urgent=snapshot?.urgency==true
            let active=snapshot?.active==true
            CATransaction.begin();CATransaction.setDisableActions(true)
            layer?.backgroundColor=dropTarget ? NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor:NSColor.labelColor.withAlphaComponent(active ? 0.08:0.04).cgColor
            layer?.borderColor=dropTarget ? NSColor.controlAccentColor.cgColor:NSColor.labelColor.withAlphaComponent(0.14).cgColor
            let color:NSColor = urgent ? .systemOrange : active ? .controlAccentColor : .secondaryLabelColor
            art.contentTintColor=color
            title.textColor=active ? .labelColor : .secondaryLabelColor
            meter.backgroundColor=NSColor.labelColor.withAlphaComponent(0.15).cgColor
            fill.backgroundColor=color.cgColor
            CATransaction.commit()
        }
    }
    func setDropTarget(_ enabled:Bool){guard dropTarget != enabled else{return};dropTarget=enabled;refreshAppearance()}
    override func layout() {
        super.layout()
        let w=bounds.width
        let height=bounds.height
        art.frame=CGRect(x:9,y:(height-22)/2,width:22,height:22)
        let hasDetail=expanded && snapshot?.detail.isEmpty==false
        let hasProgress=snapshot?.progress != nil
        let x:CGFloat=36
        let textWidth=max(1,w-x-9)
        title.frame=CGRect(x:x,y:hasDetail ? 24 : (hasProgress ? 16:15),width:textWidth,height:15)
        detail.frame=CGRect(x:x,y:11,width:textWidth,height:12)
        CATransaction.begin();CATransaction.setDisableActions(true)
        meter.frame=CGRect(x:x,y:5,width:textWidth,height:2.5)
        fill.frame=CGRect(x:0,y:0,width:textWidth*CGFloat(snapshot?.progress ?? 0),height:2.5)
        CATransaction.commit()
    }
    func place(baseCenter:CGFloat,center:CGFloat,width:CGFloat,immediate:Bool) {
        guard let layer else{return}
        let target=CGRect(x:baseCenter-width/2,y:10,width:width,height:44)
        let shift=center-baseCenter,changed=target != lastFrame
        guard changed || abs(shift-lastShift)>=0.4 else{return}
        let old=layer.presentation()?.transform ?? layer.transform
        layer.removeAnimation(forKey:"dock.activityMorph")
        lastFrame=target;lastShift=shift
        let transform=CATransform3DMakeTranslation(shift,0,0)
        CATransaction.begin();CATransaction.setDisableActions(true)
        if changed {layer.removeAnimation(forKey:"dock.activityMove");layer.transform=CATransform3DIdentity;frame=target}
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
    func animateMorph(from old:CGRect?) {
        guard let layer,!FinderMotion.shouldReduceMotion else{return}
        if let old,old.width>1,layer.frame.width>1 {
            let end=layer.transform,next=layer.frame
            var start=end;start.m11*=old.width/next.width
            start.m41 += old.midX-next.midX+(layer.anchorPoint.x-0.5)*(old.width-next.width)
            let motion=CABasicAnimation(keyPath:"transform")
            motion.fromValue=NSValue(caTransform3D:start);motion.toValue=NSValue(caTransform3D:end)
            motion.duration=0.18;motion.timingFunction=CAMediaTimingFunction(name:.easeInEaseOut)
            layer.add(motion,forKey:"dock.activityMorph")
        } else {
            let fade=CABasicAnimation(keyPath:"opacity")
            fade.fromValue=0;fade.toValue=1;fade.duration=0.16
            layer.add(fade,forKey:"dock.activityEnter")
        }
    }
    func releaseResources(){layer?.removeAllAnimations();meter.removeAllAnimations();fill.removeAllAnimations();art.image=nil;removeFromSuperview()}
}

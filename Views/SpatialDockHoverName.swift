import AppKit
import QuartzCore

/// One native-material, non-interactive label per active rail. This is not an
/// AppKit child-view tooltip (the bar deliberately owns all hit-testing).
/// The bubble lives outside the magnification rail, so it cannot clip or
/// expand the clickable region of the Dock.
@MainActor
final class SpatialDockHoverName {
    private let panel:NSPanel
    private let bubble:SpatialDockHoverBubble
    private static let shadowPadding:CGFloat=7
    private var lastTitle:String?
    private var lastAnchor:CGRect?
    var isVisible:Bool {panel.isVisible}
    var title:String? {isVisible ? lastTitle:nil}
    var frame:NSRect {panel.convertToScreen(bubble.convert(bubble.bounds,to:nil))}
    init() {
        panel=NSPanel(contentRect:.init(x:0,y:0,width:64,height:34),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isOpaque=false;panel.backgroundColor = .clear;panel.hasShadow=false
        panel.level=NSWindow.Level(rawValue:NSWindow.Level.floating.rawValue+1)
        panel.collectionBehavior=[.canJoinAllSpaces,.stationary,.ignoresCycle]
        panel.isReleasedWhenClosed=false;panel.hidesOnDeactivate=false
        panel.animationBehavior = .none;panel.ignoresMouseEvents=true
        let host=NSView(frame:panel.contentView?.bounds ?? .zero)
        host.wantsLayer=true;host.layer?.masksToBounds=false
        bubble=SpatialDockHoverBubble(frame:host.bounds.insetBy(dx:Self.shadowPadding,dy:Self.shadowPadding))
        bubble.autoresizingMask=[.width,.height]
        host.addSubview(bubble)
        panel.contentView=host
    }

    func present(title:String,anchor:NSRect,screen:NSScreen) {
        let trimmed=title.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !trimmed.isEmpty else{hide();return}
        if lastTitle != trimmed {
            bubble.label.stringValue=trimmed
            lastTitle=trimmed
        } else if panel.isVisible,let old=lastAnchor,
                  abs(old.midX-anchor.midX)<1.5,abs(old.maxY-anchor.maxY)<1.5 {return}
        lastAnchor=anchor
        let maxWidth=min(240,screen.frame.width-16)
        let width=max(44,min(maxWidth,ceil(bubble.label.intrinsicContentSize.width)+24))
        let height:CGFloat=32
        let x=min(max(anchor.midX-width/2,screen.frame.minX+8),screen.frame.maxX-width-8)
        let scale=max(1,screen.backingScaleFactor)
        func align(_ v:CGFloat)->CGFloat {(v*scale).rounded()/scale}
        let target=NSRect(x:align(x),y:align(anchor.maxY+5),width:width,height:height)
        let tip=min(width-12,max(12,anchor.midX-target.minX))
        let envelope=target.insetBy(dx:-Self.shadowPadding,dy:-Self.shadowPadding)
        if panel.frame != envelope {panel.setFrame(envelope,display:panel.isVisible)}
        bubble.setTail(tip)
        if !panel.isVisible {panel.orderFrontRegardless()}
    }
    func hide() {
        lastAnchor=nil
        if panel.isVisible {panel.orderOut(nil)}
    }
    func close(){hide();panel.contentView=nil;panel.close()}
}

@MainActor
private final class SpatialDockHoverBubble:NSView {
    let label=NSTextField(labelWithString:"")
    private let material=NSVisualEffectView()
    private let maskShape=CAShapeLayer()
    private let outline=CAShapeLayer()
    private var tailX:CGFloat=32
    override init(frame:NSRect) {
        super.init(frame:frame)
        wantsLayer=true
        layer?.masksToBounds=false
        layer?.allowsEdgeAntialiasing=true
        material.wantsLayer=true
        material.material = .toolTip
        material.blendingMode = .behindWindow
        material.state = .active
        material.layer?.mask=maskShape
        addSubview(material)
        label.font = .systemFont(ofSize:13,weight:.medium)
        label.alignment = .center;label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines=1
        addSubview(label)
        outline.fillColor=NSColor.clear.cgColor
        outline.strokeColor=NSColor.white.withAlphaComponent(0.16).cgColor
        outline.lineWidth=0.6
        layer?.addSublayer(outline)
    }
    required init?(coder:NSCoder){nil}
    func setTail(_ value:CGFloat){if abs(tailX-value)>0.25{tailX=value};layoutShape()}
    override func layout(){super.layout();layoutShape()}
    override func viewDidChangeEffectiveAppearance(){super.viewDidChangeEffectiveAppearance();layoutShape()}
    override func viewDidChangeBackingProperties(){super.viewDidChangeBackingProperties();layoutShape()}
    private func layoutShape() {
        guard bounds.width>=24,bounds.height>=20 else{return}
        CATransaction.begin();CATransaction.setDisableActions(true)
        material.frame=bounds
        let w=bounds.width,h=bounds.height,r:CGFloat=13,t:CGFloat=6
        let x=min(w-12,max(12,tailX))
        let p=CGMutablePath()
        // Rounded 26pt body with a small centered native-style pointer below.
        p.move(to:CGPoint(x:r,y:t));p.addLine(to:CGPoint(x:x-6,y:t))
        p.addQuadCurve(to:CGPoint(x:x-2,y:1),control:CGPoint(x:x-4,y:t))
        p.addQuadCurve(to:CGPoint(x:x+2,y:1),control:CGPoint(x:x,y:-1))
        p.addQuadCurve(to:CGPoint(x:x+6,y:t),control:CGPoint(x:x+4,y:t))
        p.addLine(to:CGPoint(x:w-r,y:t))
        p.addQuadCurve(to:CGPoint(x:w,y:t+r),control:CGPoint(x:w,y:t))
        p.addLine(to:CGPoint(x:w,y:h-r))
        p.addQuadCurve(to:CGPoint(x:w-r,y:h),control:CGPoint(x:w,y:h))
        p.addLine(to:CGPoint(x:r,y:h))
        p.addQuadCurve(to:CGPoint(x:0,y:h-r),control:CGPoint(x:0,y:h))
        p.addLine(to:CGPoint(x:0,y:t+r))
        p.addQuadCurve(to:CGPoint(x:r,y:t),control:CGPoint(x:0,y:t));p.closeSubpath()
        maskShape.frame=bounds;maskShape.path=p;maskShape.fillColor=NSColor.white.cgColor
        outline.frame=bounds;outline.path=p
        let scale=max(1,window?.backingScaleFactor ?? 2)
        outline.lineWidth=1/scale
        // Shadow is explicitly the rounded tooltip/tail path, with space to
        // fade out; no WindowServer alpha silhouette or double dark outline.
        layer?.shadowPath=p
        layer?.shadowColor=NSColor.black.cgColor
        layer?.shadowOpacity=isDarkAppearance ? 0.23:0.13
        layer?.shadowRadius=4
        layer?.shadowOffset=CGSize(width:0,height:-1)
        label.frame=CGRect(x:10,y:t+2,width:max(0,w-20),height:h-t-4)
        CATransaction.commit()
    }
}

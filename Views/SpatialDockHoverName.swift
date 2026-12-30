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
    private var lastSubtitle:String?
    private var lastAnchor:CGRect?
    var isVisible:Bool {panel.isVisible}
    var title:String? {isVisible ? lastTitle:nil}
    var subtitle:String? {isVisible ? lastSubtitle:nil}
    var frame:NSRect {panel.convertToScreen(bubble.convert(bubble.bounds,to:nil))}
    #if DEBUG
    var windowNumberForTesting:Int {panel.windowNumber}
    var labelFramesForTesting:(CGRect,CGRect?) { (bubble.label.frame,bubble.subtitle.isHidden ? nil:bubble.subtitle.frame) }
    #endif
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

    func present(title:String,subtitle:String?=nil,anchor:NSRect,screen:NSScreen,appearance:NSAppearance?=nil) {
        let trimmed=title.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !trimmed.isEmpty else{hide();return}
        let rawDetail=subtitle?.trimmingCharacters(in:.whitespacesAndNewlines)
        let detail=rawDetail?.isEmpty == false ? rawDetail : nil
        let changed=lastTitle != trimmed || lastSubtitle != detail
        let appearanceChanged=panel.appearance?.name != appearance?.name
        if appearanceChanged {panel.appearance=appearance}
        if changed {
            bubble.label.stringValue=trimmed
            bubble.subtitle.stringValue=detail ?? ""
            bubble.subtitle.isHidden=detail==nil
            lastTitle=trimmed;lastSubtitle=detail
        } else if !appearanceChanged,panel.isVisible,let old=lastAnchor,
                  abs(old.midX-anchor.midX)<1.5,abs(old.maxY-anchor.maxY)<1.5 {return}
        lastAnchor=anchor
        let maxWidth=max(44,min(240,screen.frame.width-16))
        let intrinsic=max(bubble.label.intrinsicContentSize.width,
                          detail == nil ? 0 : bubble.subtitle.intrinsicContentSize.width)
        let width=max(44,min(maxWidth,ceil(intrinsic)+24))
        let height:CGFloat=detail == nil ? 32:42
        let x=min(max(anchor.midX-width/2,screen.frame.minX+8),screen.frame.maxX-width-8)
        let scale=max(1,screen.backingScaleFactor)
        func align(_ v:CGFloat)->CGFloat {(v*scale).rounded()/scale}
        let target=NSRect(x:align(x),y:align(anchor.maxY+5),width:width,height:height)
        let tip=min(width-19,max(19,anchor.midX-target.minX))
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
    let subtitle=NSTextField(labelWithString:"")
    private let material=NSVisualEffectView()
    private let solidBackdrop=CAShapeLayer()
    private let maskShape=CAShapeLayer()
    private let outline=CAShapeLayer()
    private var tailX:CGFloat=32
    override init(frame:NSRect) {
        super.init(frame:frame)
        wantsLayer=true
        layer?.masksToBounds=false
        layer?.allowsEdgeAntialiasing=true
        layer?.addSublayer(solidBackdrop)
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
        subtitle.font = .systemFont(ofSize:11,weight:.regular)
        subtitle.alignment = .center
        subtitle.textColor = LiquidGlassTokens.readableSecondaryText
        subtitle.lineBreakMode = .byTruncatingTail
        subtitle.maximumNumberOfLines=1
        subtitle.isHidden=true
        addSubview(subtitle)
        outline.fillColor=NSColor.clear.cgColor
        outline.strokeColor=NSColor.white.withAlphaComponent(0.16).cgColor
        outline.lineWidth=0.6
        layer?.addSublayer(outline)
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(accessibilityDisplayOptionsDidChange),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil
        )
    }
    required init?(coder:NSCoder){nil}
    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
    @objc private func accessibilityDisplayOptionsDidChange() { layoutShape() }
    func setTail(_ value:CGFloat){if abs(tailX-value)>0.25{tailX=value};layoutShape()}
    override func layout(){super.layout();layoutShape()}
    override func viewDidChangeEffectiveAppearance(){super.viewDidChangeEffectiveAppearance();layoutShape()}
    override func viewDidChangeBackingProperties(){super.viewDidChangeBackingProperties();layoutShape()}
    private func layoutShape() {
        guard bounds.width>=24,bounds.height>=20 else{return}
        CATransaction.begin();CATransaction.setDisableActions(true)
        material.frame=bounds
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let w=bounds.width,h=bounds.height,r:CGFloat=13,t:CGFloat=6
        let x=min(w-r-6,max(r+6,tailX))
        let p=CGMutablePath()
        // 单一原生工具提示气泡轮廓，仅在存在副标题时增高，底部尖角始终对准图标中心。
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
        solidBackdrop.frame=bounds;solidBackdrop.path=p
        // 正常模式完整保留原生材质；开启「降低透明度」时切换为高对比不透明实底。
        material.isHidden = reduceTransparency
        solidBackdrop.isHidden = !reduceTransparency
        effectiveAppearance.performAsCurrentDrawingAppearance {
            solidBackdrop.fillColor = reduceTransparency ? NSColor.windowBackgroundColor.cgColor : NSColor.clear.cgColor
            outline.strokeColor = reduceTransparency
                ? NSColor.separatorColor.cgColor
                : (isDarkAppearance ? NSColor.white.withAlphaComponent(0.16) : NSColor.black.withAlphaComponent(0.10)).cgColor
        }
        outline.frame=bounds;outline.path=p
        let scale=max(1,window?.backingScaleFactor ?? 2)
        outline.lineWidth=1/scale
        // 阴影绑定圆角气泡路径，避免 WindowServer 半透明轮廓或双重暗边。
        layer?.shadowPath=p
        layer?.shadowColor=NSColor.black.cgColor
        layer?.shadowOpacity=isDarkAppearance ? 0.23:0.13
        layer?.shadowRadius=4
        layer?.shadowOffset=CGSize(width:0,height:-1)
        if subtitle.isHidden {
            label.frame=CGRect(x:10,y:t+2,width:max(0,w-20),height:h-t-4)
        } else {
            subtitle.frame=CGRect(x:10,y:t+3,width:max(0,w-20),height:14)
            label.frame=CGRect(x:10,y:t+17,width:max(0,w-20),height:h-t-19)
        }
        CATransaction.commit()
    }
}

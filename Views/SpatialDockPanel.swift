import AppKit
import QuartzCore

@MainActor
enum SpatialDockIconRaster {
    /// Enough for a twofold 48pt icon on a Retina screen; never let AppKit
    /// regenerate 512/1024px NSImage representations while magnifying.
    static let pixelSide = 256
    static func image(_ source: NSImage) -> CGImage? {
        autoreleasepool {
            let side = Self.pixelSide
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let cg = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                     bytesPerRow: side * 4, space: space,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            let context = NSGraphicsContext(cgContext: cg, flipped: false)
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = context
            context.imageInterpolation = .high
            let rect = CGRect(x: 0, y: 0, width: side, height: side)
            cg.clear(rect)
            let image = (source.copy() as? NSImage) ?? source
            image.cacheMode = .never
            image.draw(in: rect, from: .zero, operation: .copy, fraction: 1,
                       respectFlipped: false, hints: [.interpolation: NSImageInterpolation.high])
            return cg.makeImage()
        }
    }
}

@MainActor
private final class SpatialDockTile: NSButton {
    private let picture = CALayer()
    private var currentPicture: CGImage?
    let indicator = NSView()
    var invoked: (() -> Void)?
    private var lastBaseCenter: CGPoint?
    private var lastCenter: CGPoint?
    private var lastScale: CGFloat = 1
    private var lastTitle: String?
    private var indicatorState: SpatialDockIndicator = .none

    init(image: CGImage?, title: String) {
        let size = SpatialDockMagnification.iconSide
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        isBordered = false
        self.title = ""
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.allowsEdgeAntialiasing = true
        picture.allowsEdgeAntialiasing = true
        picture.contents = image
        currentPicture = image
        picture.contentsGravity = .resizeAspect
        picture.contentsScale = 2
        picture.frame = bounds
        picture.magnificationFilter = .linear
        picture.minificationFilter = .trilinear
        layer?.addSublayer(picture)
        // A real, separately positioned NSView, not a flipped AppKit backing
        // layer sublayer. The running dot stays BELOW the icon and never scales.
        indicator.wantsLayer = true
        indicator.layer?.cornerRadius = 2
        indicator.setAccessibilityElement(false)
        updateLabel(title)
        target = self; action = #selector(activateTile)
    }
    required init?(coder: NSCoder) { nil }
    @objc private func activateTile() { invoked?() }

    func updatePicture(_ image:CGImage?) {
        guard let image, currentPicture !== image else { return }
        currentPicture = image
        CATransaction.begin();CATransaction.setDisableActions(true)
        picture.contents = image
        CATransaction.commit()
    }

    func updateLabel(_ title: String) {
        guard lastTitle != title else { return }
        lastTitle = title; setAccessibilityLabel(title)
    }
    func updateIndicator(_ state: SpatialDockIndicator) {
        guard indicatorState != state || indicator.layer?.backgroundColor == nil else { return }
        indicatorState = state; refreshIndicator()
    }
    private func refreshIndicator() {
        indicator.isHidden = indicatorState == .none
        effectiveAppearance.performAsCurrentDrawingAppearance {
            indicator.layer?.backgroundColor = (indicatorState == .local ? NSColor.labelColor.withAlphaComponent(0.65) : NSColor.tertiaryLabelColor).cgColor
        }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance(); refreshIndicator()
    }

    func place(baseCenter: CGPoint, center: CGPoint, scale: CGFloat, immediate: Bool) {
        guard let layer, let dotLayer = indicator.layer else { return }
        let baseChanged = lastBaseCenter != baseCenter
        if !baseChanged, let lastCenter, abs(lastCenter.x-center.x) < 0.3, abs(lastCenter.y-center.y) < 0.3,
           abs(lastScale-scale) < 0.008 { return }
        let old = layer.presentation()?.transform ?? layer.transform
        let oldDot = dotLayer.presentation()?.transform ?? dotLayer.transform
        layer.removeAnimation(forKey: "spatialDock.scope")
        dotLayer.removeAnimation(forKey: "spatialDock.scope")
        let first = lastCenter == nil
        let shiftX = center.x - baseCenter.x
        lastCenter = center; lastBaseCenter = baseCenter; lastScale = scale
        // AppKit backing layers can be anchored at (0,0), unlike standalone
        // CALayers. Convert desired center displacement to anchor displacement,
        // so both the actual icon center AND its lower edge match the layout.
        let side = SpatialDockMagnification.iconSide
        let anchor = layer.anchorPoint
        let x = shiftX + (anchor.x-0.5)*side*(scale-1)
        let y = center.y-baseCenter.y + (anchor.y-0.5)*side*(scale-1)
        let transform = CATransform3DScale(CATransform3DMakeTranslation(x, y, 0), scale, scale, 1)
        let dotTransform = CATransform3DMakeTranslation(shiftX, 0, 0)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if baseChanged {
            layer.removeAnimation(forKey: "spatialDock.magnification")
            dotLayer.removeAnimation(forKey: "spatialDock.dot")
            layer.transform = CATransform3DIdentity
            dotLayer.transform = CATransform3DIdentity
            let size = SpatialDockMagnification.iconSide
            frame = NSRect(x: baseCenter.x-size/2, y: baseCenter.y-size/2, width: size, height: size)
            indicator.frame = NSRect(x: baseCenter.x-2, y: SpatialDockMagnification.dotBottom, width: 4, height: 4)
        }
        layer.transform = transform; dotLayer.transform = dotTransform
        CATransaction.commit()
        if first || baseChanged || immediate || FinderMotion.shouldReduceMotion {
            layer.removeAnimation(forKey: "spatialDock.magnification")
            dotLayer.removeAnimation(forKey: "spatialDock.dot")
            return
        }
        // Only CA transforms during actual pointer motion. Fixed view slots
        // prevent AppKit layout churn and maintain accessibility identity.
        func retarget(_ layer: CALayer, key: String, from: CATransform3D, to: CATransform3D) {
            let animation = CABasicAnimation(keyPath: "transform")
            animation.fromValue = NSValue(caTransform3D: from); animation.toValue = NSValue(caTransform3D: to)
            animation.duration = 0.085; animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(animation, forKey: key)
        }
        retarget(layer, key: "spatialDock.magnification", from: old, to: transform)
        if abs(oldDot.m41-dotTransform.m41) > 0.3 { retarget(dotLayer, key: "spatialDock.dot", from: oldDot, to: dotTransform) }
    }
    var visibleFrame: CGRect { layer?.presentation()?.frame ?? layer?.frame ?? frame }

    func animateScopeArrival(from oldFrame: CGRect?) {
        guard !FinderMotion.shouldReduceMotion, let layer, let dot = indicator.layer else { return }
        if let oldFrame {
            let next = layer.frame
            let dx = oldFrame.midX-next.midX, dy = oldFrame.midY-next.midY
            guard abs(dx) > 0.5 || abs(dy) > 0.5 else { return }
            for (target, x, y) in [(layer, dx, dy), (dot, dx, CGFloat(0))] {
                let end = target.transform
                var start = end; start.m41 += x; start.m42 += y
                let motion = CABasicAnimation(keyPath: "transform")
                motion.fromValue = NSValue(caTransform3D: start); motion.toValue = NSValue(caTransform3D: end)
                motion.duration = 0.18; motion.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                target.add(motion, forKey: "spatialDock.scope")
            }
        } else {
            for target in [layer, dot] {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0; fade.toValue = 1
                fade.duration = 0.15; fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                target.add(fade, forKey: "spatialDock.scopeFade")
            }
        }
    }

    func fadeScopeDeparture() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for target in [layer, indicator.layer].compactMap({ $0 }) {
            let from = target.presentation()?.opacity ?? target.opacity
            target.opacity = 0
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = from; fade.toValue = 0
            fade.duration = 0.13; fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
            target.add(fade, forKey: "spatialDock.scopeFade")
        }
        CATransaction.commit()
    }

    func releaseResources() {
        invoked = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.removeAllAnimations(); indicator.layer?.removeAllAnimations()
        picture.removeAllAnimations(); picture.contents = nil; currentPicture = nil
        picture.removeFromSuperlayer()
        CATransaction.commit()
        indicator.removeFromSuperview(); removeFromSuperview()
    }
}

/// The glass is only as high as the resting icon rail. Icons live in a sibling
/// layer host, so native magnification is free to grow ABOVE the glass.
@MainActor
final class SpatialDockBarView: NSView, NSDraggingSource {
    private static let pinPasteboard = NSPasteboard.PasteboardType("com.local.FinderX.spatialDock.pin.v1")
    private static let activityPasteboard = NSPasteboard.PasteboardType("com.local.FinderX.spatialDock.activity.v1")
    private let glass = FloatingGlassPillView(cornerRadius: 20,systemDockMaterial:true)
    private let iconHost = NSView()
    private var tiles: [SpatialDockRailID: SpatialDockTile] = [:]
    private var retiredTiles: [UUID: (SpatialDockTile, DispatchWorkItem)] = [:]
    private var items: [SpatialDockRailItem] = []
    private var shown: [SpatialDockRailItem] = []
    private var overflow: [SpatialDockRailItem] = []
    private var separators: [CALayer] = []
    private let insertionLine = CALayer()
    private var media: SpatialMediaTrack?
    private var mediaPill: SpatialDockMediaPill?
    private var activityPills:[SpatialDockActivityKind:SpatialDockActivityPill]=[:]
    private var activities:[SpatialDockActivitySnapshot]=[]
    private var expandedActivity:SpatialDockActivityKind?
    private var activityHoverKind:SpatialDockActivityKind?
    private var activityHoverWork:DispatchWorkItem?
    private var tracking: NSTrackingArea?
    private var glassHostWidth: CGFloat = 0
    private var glassTarget: CGRect = .zero
    private var pointerX: CGFloat?
    private var down: (SpatialDockRailID, NSPoint)?
    private var draggedPin: SpatialDockPin?
    private var incomingURLs:[URL]=[]
    private var draggedActivity:SpatialDockActivityKind?
    private var activityInsertionBefore:SpatialDockActivityKind?
    private var insertionBefore: SpatialDockRailID?
    private(set) var magnifying = false
    private var expandedForRetreat = false
    private var retreatWork: DispatchWorkItem?
    private var hoverName:SpatialDockHoverName?
    private var hoverNameWork:DispatchWorkItem?
    private var hoveredNameID:SpatialDockRailID?
    var magnificationChanged: (() -> Void)?
    var selectItem: ((SpatialDockRailItem, NSPoint, Bool) -> Void)?
    var selectOverflow: (([SpatialDockRailItem], NSPoint) -> Void)?
    var pinDrop: ((SpatialDockPin, SpatialDockRailID?) -> Void)?
    var mediaCommand: ((SpatialMediaSource, SpatialMediaCommand) -> Void)?
    var activityOpen:((SpatialDockActivityKind)->Void)?
    var activityMenu:((SpatialDockActivityKind?,NSPoint)->Void)?
    var activityMove:((SpatialDockActivityKind,SpatialDockActivityKind?)->Void)?
    var shelfDrop:(([URL])->Bool)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        if #available(macOS 14.0, *) { clipsToBounds = false }
        // Only the glass surface casts a defined ambient shadow. Icons are
        // siblings, never part of the shadow silhouette.
        glass.glassView.usesPhysicalPixelOutline = true
        glass.layer?.allowsEdgeAntialiasing = true
        glass.glassView.layer?.allowsEdgeAntialiasing = true
        glass.frame = NSRect(x: 0, y: 0, width: bounds.width, height: SpatialDockMagnification.baseHeight)
        glass.autoresizingMask = []
        addSubview(glass)
        iconHost.frame = bounds; iconHost.autoresizingMask = [.width,.height]
        iconHost.wantsLayer = true; iconHost.layer?.masksToBounds = false
        if #available(macOS 14.0, *) { iconHost.clipsToBounds = false }
        addSubview(iconHost, positioned: .above, relativeTo: glass)
        insertionLine.backgroundColor = NSColor.controlAccentColor.cgColor
        insertionLine.cornerRadius = 1; insertionLine.isHidden = true
        iconHost.layer?.addSublayer(insertionLine)
        registerForDraggedTypes([.fileURL, Self.pinPasteboard,Self.activityPasteboard])
        setAccessibilityRole(.group)
        setAccessibilityLabel(L("空间感知 Dock","Spatial Dock"))
    }
    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func activityWidth(_ kind:SpatialDockActivityKind,expanded:Bool)->CGFloat {
        kind == .music && media != nil
            ? (expanded ? SpatialDockRailLayout.mediaLarge:SpatialDockRailLayout.mediaSmall)
            : (expanded ? SpatialDockActivityPill.expandedWidth:SpatialDockActivityPill.compactWidth)
    }
    private var slots:[SpatialDockRailSlot] {
        var result=shown.map{SpatialDockRailSlot(id:$0.id,section:$0.section)}
        let insert=result.firstIndex(where:{$0.section == .resources}) ?? result.count
        result.insert(contentsOf:activities.map{state in
            SpatialDockRailSlot(id:.slot(for:state.kind),section:.activity,width:activityWidth(state.kind,expanded:expandedActivity==state.kind))
        },at:insert)
        return result
    }
    private func frame(for kind:SpatialDockActivityKind)->CGRect? {
        kind == .music && mediaPill != nil ? mediaPill?.visibleFrame:activityPills[kind]?.visibleFrame
    }
    private func updateActivityViews() {
        let requested=Set(activities.map(\.kind))
        if !requested.contains(.music) || media == nil {mediaPill?.releaseResources();mediaPill=nil}
        for kind in Array(activityPills.keys) where !requested.contains(kind) || (kind == .music && media != nil) {
            activityPills.removeValue(forKey:kind)?.releaseResources()
        }
        for state in activities {
            if state.kind == .music,let media {
                if mediaPill == nil {
                    let view=SpatialDockMediaPill(frame:.zero)
                    view.onCommand={[weak self] source,command in self?.mediaCommand?(source,command)}
                    iconHost.addSubview(view);mediaPill=view
                }
                mediaPill?.apply(media,expanded:expandedActivity == .music)
            } else {
                let view:SpatialDockActivityPill
                if let existing=activityPills[state.kind]{view=existing}
                else {view=SpatialDockActivityPill(frame:.zero);iconHost.addSubview(view);activityPills[state.kind]=view}
                view.apply(state,expanded:expandedActivity==state.kind)
            }
        }
    }
    private func setExpandedActivity(_ kind:SpatialDockActivityKind?) {
        guard expandedActivity != kind else{return}
        expandedActivity=kind;updateActivityViews();magnificationChanged?()
    }
    var desiredHeight: CGFloat { magnifying || expandedForRetreat ? SpatialDockMagnification.expandedHeight : SpatialDockMagnification.baseHeight }
    func desiredWidth(availableWidth: CGFloat) -> CGFloat {
        min(availableWidth, SpatialDockRailLayout.width(slots,expanded:magnifying || expandedForRetreat))
    }

    /// Existing isolated icon fixture entry point intentionally retains its
    /// old semantics; the production rail uses explicit typed item identities.
    @discardableResult
    func render(_ values: [SpatialDockAppGroup], availableWidth: CGFloat,
                icon: (pid_t)->CGImage?, name: (pid_t)->String, animatedMembership: Bool = false) -> CGFloat {
        renderRail(values.map { .dynamic($0,name:name($0.pid)) }, media:nil, availableWidth:availableWidth,
                   icon:{ $0.group.flatMap { icon($0.pid) } }, animatedMembership:animatedMembership)
    }

    @discardableResult
    func renderRail(_ values: [SpatialDockRailItem], media: SpatialMediaTrack?, availableWidth: CGFloat,
                    activities requestedActivities:[SpatialDockActivitySnapshot]?=nil,icon: (SpatialDockRailItem)->CGImage?, animatedMembership: Bool = false) -> CGFloat {
        items = values
        // Keep at most two activities and reserve one expansion; very narrow
        // panels retain app hit areas instead of clipping controls.
        let widthLimit=availableWidth>=560 ? 2:availableWidth>=320 ? 1:0
        let source=requestedActivities ?? media.map{[SpatialDockActivitySnapshot.playing($0)]} ?? []
        var seen=Set<SpatialDockActivityKind>()
        activities=Array(source.filter{seen.insert($0.kind).inserted}.prefix(widthLimit))
        self.media=activities.contains(where:{$0.kind == .music}) ? media:nil
        if let kind=expandedActivity,!activities.contains(where:{$0.kind==kind}) {expandedActivity=nil}
        if let kind=activityHoverKind,!activities.contains(where:{$0.kind==kind}) {
            activityHoverWork?.cancel();activityHoverWork=nil;activityHoverKind=nil
        }
        updateActivityViews()
        let compact=activities.reduce(CGFloat(0)){$0+activityWidth($1.kind,expanded:false)+SpatialDockMagnification.gap}
        let expansion=activities.map{activityWidth($0.kind,expanded:true)-activityWidth($0.kind,expanded:false)}.max() ?? 0
        let reserved=compact+expansion+CGFloat(max(0,Set(values.map(\.section)).count-1)+(activities.isEmpty ? 0:1))*SpatialDockRailLayout.separator
        let capacity = min(32,SpatialDockMagnification.tileCapacity(availableWidth:max(0,availableWidth-max(0,reserved))))
        let bounded = SpatialDockRailPolicy.bounded(values,capacity:capacity)
        let ids = Set(bounded.shown.map(\.id))
        if shown.map(\.id) != bounded.shown.map(\.id) { flushRetiredTiles() }
        for id in Set(tiles.keys).subtracting(ids) {
            guard let tile = tiles.removeValue(forKey:id) else { continue }
            if animatedMembership && !FinderMotion.shouldReduceMotion {
                tile.invoked = nil; tile.fadeScopeDeparture()
                let token = UUID()
                let work = DispatchWorkItem { [weak self] in self?.retiredTiles.removeValue(forKey:token)?.0.releaseResources() }
                retiredTiles[token] = (tile,work)
                DispatchQueue.main.asyncAfter(deadline:.now()+0.14,execute:work)
            } else { tile.releaseResources() }
        }
        shown = bounded.shown; overflow = bounded.overflow
        if let id=hoveredNameID,!shown.contains(where:{$0.id==id}) {hideHoverName()}
        for item in shown {
            let label = item.group.map { "\(item.title) · \($0.windows.count) " + L("个窗口","windows") } ?? item.title
            if tiles[item.id] == nil {
                let fallback = item.id == .overflow ? "ellipsis.circle.fill" : item.id == .trash ? "trash" : item.pin?.kind == .folder ? "folder.fill" : item.pin?.kind == .file ? "doc" : "app"
                let tile = SpatialDockTile(image:icon(item) ?? NSImage(systemSymbolName:fallback,accessibilityDescription:nil).flatMap(SpatialDockIconRaster.image),title:label)
                tile.invoked = { [weak self] in self?.invoke(item.id,menu:false) }
                tiles[item.id] = tile
                iconHost.addSubview(tile.indicator); iconHost.addSubview(tile)
            }
            if item.pin?.kind == .folder { tiles[item.id]?.updatePicture(icon(item)) }
            tiles[item.id]?.updateLabel(label)
            tiles[item.id]?.updateIndicator(item.indicator)
        }
        return max(1,desiredWidth(availableWidth:availableWidth))
    }

    override func layout() {
        super.layout()
        iconHost.frame = bounds
        settle(immediate:true)
    }
    override func updateTrackingAreas() {
        if tracking == nil {
            let area = NSTrackingArea(rect:.zero,options:[.activeAlways,.mouseEnteredAndExited,.mouseMoved,.inVisibleRect],owner:self,userInfo:nil)
            tracking=area; addTrackingArea(area)
        }
        super.updateTrackingAreas()
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard super.hitTest(point) != nil else { return nil }
        let local=convert(point,from:superview)
        return visibleGlassFrame.contains(local) || item(at:local) != nil ? self : nil
    }
    override func mouseEntered(with event:NSEvent) { move(event) }
    override func mouseMoved(with event:NSEvent) { move(event) }
    override func mouseExited(with event:NSEvent) {
        if let window {
            let point=convert(window.convertPoint(fromScreen:NSEvent.mouseLocation),from:nil)
            if bounds.contains(point), visibleGlassFrame.contains(point) || item(at:point) != nil { return }
        }
        retract()
    }

    private func move(_ event:NSEvent) {
        guard let window else { return }
        let screenPoint=window.convertPoint(toScreen:event.locationInWindow)
        var point=convert(event.locationInWindow,from:nil)
        // Hit-test while the original presentation is still on screen. Widening
        // the panel for magnification changes its local coordinate origin.
        let hoveredBeforeLayout=item(at:point)
        defer { updateHoverName(for: hoveredBeforeLayout) }
        let candidate=activities.first{state in frame(for:state.kind)?.insetBy(dx:-5,dy:-5).contains(point)==true}?.kind
        if let candidate {
            // Intentional dwell; crossing an activity during an icon sweep
            // does not resize the window. At most one expanded at a time.
            if activityHoverKind != candidate {
                activityHoverWork?.cancel();activityHoverWork=nil;activityHoverKind=candidate
            }
            if expandedActivity != candidate && activityHoverWork==nil {
                let work=DispatchWorkItem{[weak self] in
                    guard let self,self.activityHoverKind==candidate,self.activities.contains(where:{$0.kind==candidate}) else{return}
                    self.activityHoverWork=nil
                    if self.magnifying || self.expandedForRetreat {self.retractIcons(immediate:true)}
                    self.setExpandedActivity(candidate);self.settle(immediate:false)
                }
                activityHoverWork=work;DispatchQueue.main.asyncAfter(deadline:.now()+0.13,execute:work)
            }
            return
        }
        activityHoverWork?.cancel();activityHoverWork=nil;activityHoverKind=nil
        if expandedActivity != nil {
            setExpandedActivity(nil)
            point=convert(window.convertPoint(fromScreen:screenPoint),from:nil)
        }
        if FinderMotion.shouldReduceMotion {
            if magnifying { retractIcons(immediate:true) }
            return
        }
        if !magnifying && bounds.contains(point) && point.y<=SpatialDockMagnification.baseHeight {
            retreatWork?.cancel(); retreatWork=nil
            let alreadyExpanded=expandedForRetreat
            expandedForRetreat=false; magnifying=true; pointerX=nil
            if !alreadyExpanded { magnificationChanged?() }
            point=convert(window.convertPoint(fromScreen:screenPoint),from:nil)
        }
        if !magnifying && expandedForRetreat && point.y>SpatialDockMagnification.baseHeight { retractIcons(immediate:true); return }
        guard magnifying else { return }
        if !bounds.contains(point) || (!visibleGlassFrame.insetBy(dx:-3,dy:-2).contains(point) && item(at:point)==nil) {
            retractIcons(immediate:true); return
        }
        if point.y>SpatialDockMagnification.baseHeight,let id=item(at:point),
           let placement=SpatialDockRailLayout.placements(slots,width:bounds.width,pointer:nil,reduced:true).first(where:{$0.id==id}) {
            pointerX=placement.baseCenter
        } else { pointerX=point.x }
        settle(immediate:false)
    }

    private func updateHoverName(for hovered:SpatialDockRailID?) {
        guard down==nil,let id=hovered,id.activityKind == nil,
              tiles[id] != nil,let entry=shown.first(where:{$0.id==id}),
              let window,window.isVisible,!window.ignoresMouseEvents else {
            DockHoverWindowListService.shared.endSpatialHover(owner:self)
            hideHoverName();return
        }
        if entry.group == nil {DockHoverWindowListService.shared.endSpatialHover(owner:self)}
        if let screen=window.screen,let displayID=SpatialDockController.displayID(screen),
           DockHoverWindowListService.shared.offerSpatialHover(owner:self,entry:entry,displayID:displayID,anchor:{[weak self] in
               guard let self,let tile=self.tiles[id],let window=self.window,window.isVisible,!window.ignoresMouseEvents else{return nil}
               return window.convertToScreen(self.convert(tile.visibleFrame,to:nil))
           },fallbackName:{[weak self] in self?.updateHoverName(for:id)}) {
            hideHoverName();return
        }
        let title=entry.title
        if hoveredNameID != id {
            hoverNameWork?.cancel();hoverNameWork=nil
            hoverName?.hide()
            hoveredNameID=id
        }
        // A screen-level panel move is much costlier than an icon CALayer
        // transform. Coalesce the name into a settled hover, never resize a
        // separate window on every 120 Hz pointer event.
        guard hoverNameWork==nil else{return}
        let delay:TimeInterval=hoverName?.isVisible==true ? 0.10 : 0.14
        let work=DispatchWorkItem { [weak self] in
            guard let self,self.hoveredNameID==id,let tile=self.tiles[id],
                  let window=self.window,let screen=window.screen,window.isVisible,!window.ignoresMouseEvents else{return}
            self.hoverNameWork=nil
            if self.hoverName==nil {self.hoverName=SpatialDockHoverName()}
            let anchor=window.convertToScreen(self.convert(tile.visibleFrame,to:nil))
            self.hoverName?.present(title:title,anchor:anchor,screen:screen)
        }
        hoverNameWork=work
        DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:work)
    }

    func hideHoverName() {
        hoverNameWork?.cancel();hoverNameWork=nil;hoveredNameID=nil
        hoverName?.hide()
    }
    var visibleHoverTitle:String? {hoverName?.title}
    var visibleHoverFrame:NSRect? {hoverName?.isVisible==true ? hoverName?.frame:nil}

    private func retract(immediate:Bool=false) {
        DockHoverWindowListService.shared.endSpatialHover(owner:self)
        hideHoverName()
        activityHoverWork?.cancel();activityHoverWork=nil;activityHoverKind=nil
        if expandedActivity != nil {setExpandedActivity(nil)}
        retractIcons(immediate:immediate)
    }
    private func retractIcons(immediate:Bool=false) {
        pointerX=nil; down=nil
        guard magnifying || expandedForRetreat else { settle(immediate:false); return }
        magnifying=false; retreatWork?.cancel()
        if immediate || FinderMotion.shouldReduceMotion {
            expandedForRetreat=false; retreatWork=nil
            magnificationChanged?(); settle(immediate:true); return
        }
        expandedForRetreat=true; settle(immediate:false)
        let work=DispatchWorkItem { [weak self] in
            guard let self,!self.magnifying else { return }
            self.expandedForRetreat=false; self.retreatWork=nil
            self.magnificationChanged?(); self.settle(immediate:true)
        }
        retreatWork=work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.1,execute:work)
    }

    func settle(immediate:Bool) {
        let model=slots
        let placements=SpatialDockRailLayout.placements(model,width:bounds.width,pointer:magnifying ? pointerX : nil,reduced:FinderMotion.shouldReduceMotion)
        updateGlass(SpatialDockRailLayout.glassFrame(placements,width:bounds.width),immediate:immediate)
        for p in placements {
            if let kind=p.id.activityKind {
                if kind == .music,let mediaPill {mediaPill.place(baseCenter:p.baseCenter,center:p.center,width:p.width,immediate:immediate)}
                else {activityPills[kind]?.place(baseCenter:p.baseCenter,center:p.center,width:p.width,immediate:immediate)}
            } else {
                let base=CGPoint(x:p.baseCenter,y:SpatialDockMagnification.iconCenterY(scale:1))
                let scale=p.scale*(down?.0==p.id ? 0.94:1)
                tiles[p.id]?.place(baseCenter:base,center:CGPoint(x:p.center,y:SpatialDockMagnification.iconCenterY(scale:scale)),
                                  scale:scale,immediate:immediate)
            }
        }
        let boundaries=zip(model,model.dropFirst()).enumerated().compactMap { i,pair -> CGFloat? in
            guard pair.0.section != pair.1.section, placements.indices.contains(i+1) else { return nil }
            return (placements[i].center+placements[i].width/2+placements[i+1].center-placements[i+1].width/2)/2
        }
        while separators.count>boundaries.count { separators.removeLast().removeFromSuperlayer() }
        while separators.count<boundaries.count {
            let line=CALayer(); line.backgroundColor=NSColor.labelColor.withAlphaComponent(0.22).cgColor
            iconHost.layer?.insertSublayer(line,at:0); separators.append(line)
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (line,x) in zip(separators,boundaries) {
            let inset:CGFloat=8
            let next=CGRect(x:x,y:inset,width:0.75,height:SpatialDockMagnification.baseHeight-2*inset)
            if line.frame != next { line.frame=next }
        }
        CATransaction.commit()
    }

    private func updateGlass(_ target:CGRect,immediate:Bool) {
        guard let layer=glass.layer,bounds.width>0 else { return }
        let hostChanged=abs(glassHostWidth-bounds.width)>0.5
        if !hostChanged,abs(glassTarget.minX-target.minX)<0.65 && abs(glassTarget.width-target.width)<0.65 { return }
        let old=layer.presentation()?.transform ?? layer.transform
        glassHostWidth=bounds.width; glassTarget=target
        let shift=target.minX+layer.anchorPoint.x*(target.width-glassHostWidth)
        let transform=CATransform3DScale(CATransform3DMakeTranslation(shift,0,0),target.width/glassHostWidth,1,1)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if hostChanged {
            layer.removeAnimation(forKey:"spatialDock.glassWidth"); layer.transform=CATransform3DIdentity
            glass.frame=CGRect(x:0,y:0,width:glassHostWidth,height:SpatialDockMagnification.baseHeight)
        }
        layer.transform=transform; CATransaction.commit()
        if hostChanged || immediate || FinderMotion.shouldReduceMotion { layer.removeAnimation(forKey:"spatialDock.glassWidth") }
        else {
            let motion=CABasicAnimation(keyPath:"transform")
            motion.fromValue=NSValue(caTransform3D:old); motion.toValue=NSValue(caTransform3D:transform)
            motion.duration=0.085; motion.timingFunction=CAMediaTimingFunction(name:.easeOut)
            layer.add(motion,forKey:"spatialDock.glassWidth")
        }
    }

    private func item(at point:NSPoint)->SpatialDockRailID? {
        if let kind=activities.first(where:{frame(for:$0.kind)?.contains(point)==true})?.kind {return .slot(for:kind)}
        return shown.map(\.id).filter { tiles[$0]?.visibleFrame.insetBy(dx:-3,dy:-3).contains(point)==true }
            .min { a,b in abs((tiles[a]?.visibleFrame.midX ?? 0)-point.x)<abs((tiles[b]?.visibleFrame.midX ?? 0)-point.x) }
    }
    override func mouseDown(with event:NSEvent) {
        DockHoverWindowListService.shared.endSpatialHover(owner:self,immediately:true)
        if event.modifierFlags.contains(.control) {rightMouseDown(with:event);return}
        hideHoverName()
        let point=convert(event.locationInWindow,from:nil)
        if let id=item(at:point) { down=(id,point); settle(immediate:false) }
    }
    override func mouseDragged(with event:NSEvent) {
        let point=convert(event.locationInWindow,from:nil)
        if let start=down,hypot(point.x-start.1.x,point.y-start.1.y)>7 {
            down=nil
            if let kind=start.0.activityKind,let rect=frame(for:kind),start.1.x-rect.minX<=34 {
                beginActivityDrag(kind,event:event);return
            }
            if let item=shown.first(where:{$0.id==start.0}),let pin=item.pin ?? item.pinCandidate {
                beginPinDrag(pin,item:item,event:event)
                return
            }
        }
        move(event)
    }
    override func mouseUp(with event:NSEvent) {
        let point=convert(event.locationInWindow,from:nil)
        let selected=down
        // Resolve the release against what was actually visible at mouse-up,
        // before retargeting the presentation transforms.
        let released=item(at:point)
        down=nil; settle(immediate:false)
        guard let selected,hypot(point.x-selected.1.x,point.y-selected.1.y)<=7,released==selected.0 else { return }
        if let kind=selected.0.activityKind {
            if kind == .music,let mediaPill {if !mediaPill.click(at:point){activityOpen?(kind)}}
            else {activityOpen?(kind)}
        } else {invoke(selected.0,menu:false)}
    }
    override func rightMouseDown(with event:NSEvent) {
        DockHoverWindowListService.shared.endSpatialHover(owner:self,immediately:true)
        hideHoverName()
        let point=convert(event.locationInWindow,from:nil)
        if let id=item(at:point) {
            if let kind=id.activityKind,let rect=frame(for:kind) {activityMenu?(kind,NSPoint(x:rect.midX,y:max(SpatialDockMagnification.baseHeight,rect.maxY)))}
            else {invoke(id,menu:true)}
        } else if visibleGlassFrame.contains(point) {activityMenu?(nil,NSPoint(x:point.x,y:SpatialDockMagnification.baseHeight))}

    }
    private func invoke(_ id:SpatialDockRailID,menu:Bool) {
        guard let tile=tiles[id] else { return }
        let anchor=NSPoint(x:tile.visibleFrame.midX,y:max(SpatialDockMagnification.baseHeight,tile.visibleFrame.maxY))
        if id == .overflow { selectOverflow?(overflow,anchor) }
        else if let item=items.first(where:{$0.id==id}) { selectItem?(item,anchor,menu) }
    }

    // Internal reorder uses a custom pasteboard type only: an actual file URL
    // is never put on an internal Move drag and therefore cannot be moved on disk.
    private func beginPinDrag(_ pin:SpatialDockPin,item:SpatialDockRailItem,event:NSEvent) {
        guard pinDrop != nil else { return }
        let board=NSPasteboardItem(); board.setString(pin.path,forType:Self.pinPasteboard)
        let drag=NSDraggingItem(pasteboardWriter:board)
        let rect=tiles[item.id]?.visibleFrame ?? CGRect(x:0,y:0,width:48,height:48)
        let image=NSWorkspace.shared.icon(forFile:pin.path)
        drag.setDraggingFrame(rect,contents:image)
        draggedPin=pin
        beginDraggingSession(with:[drag],event:event,source:self)
    }
    private func beginActivityDrag(_ kind:SpatialDockActivityKind,event:NSEvent) {
        guard activityMove != nil,let rect=frame(for:kind) else{return}
        let board=NSPasteboardItem();board.setString(kind.rawValue,forType:Self.activityPasteboard)
        let drag=NSDraggingItem(pasteboardWriter:board)
        let image=NSImage(systemSymbolName:kind.symbol,accessibilityDescription:kind.title) ?? NSImage(size:rect.size)
        drag.setDraggingFrame(rect,contents:image)
        draggedActivity=kind
        beginDraggingSession(with:[drag],event:event,source:self)
    }

    func draggingSession(_ session:NSDraggingSession,sourceOperationMaskFor context:NSDraggingContext)->NSDragOperation {
        context == .withinApplication ? .move : []
    }
    func draggingSession(_ session:NSDraggingSession,endedAt screenPoint:NSPoint,operation:NSDragOperation) {
        draggedPin=nil;draggedActivity=nil;resetDrop()
    }
    private func incomingPin(_ sender:NSDraggingInfo)->SpatialDockPin? {
        if let source=sender.draggingSource as? SpatialDockBarView { return source.draggedPin }
        guard let url=incomingURLs.first else { return nil }
        if url.pathExtension.lowercased()=="app" { return SpatialDockPin.make(url:url,kind:.application) }
        return SpatialDockPin.make(url:url,kind:url.hasDirectoryPath ? .folder:.file)
    }
    override func draggingEntered(_ sender:NSDraggingInfo)->NSDragOperation {
        guard pinDrop != nil else { return [] }
        if sender.draggingSource as? SpatialDockBarView == nil {
            incomingURLs=Array(((sender.draggingPasteboard.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL]) ?? []).prefix(256))
        }
        return draggingUpdated(sender)
    }
    override func draggingUpdated(_ sender:NSDraggingInfo)->NSDragOperation {
        let point=convert(sender.draggingLocation,from:nil)
        if let source=sender.draggingSource as? SpatialDockBarView,let kind=source.draggedActivity {
            guard activityMove != nil,let target=item(at:point)?.activityKind,target != kind else{resetDropLine();return []}
            let others=activities.map(\.kind).filter{$0 != kind}
            activityInsertionBefore=others.first{(frame(for:$0)?.midX ?? .greatestFiniteMagnitude)>point.x}
            let x=activityInsertionBefore.flatMap{frame(for:$0)?.minX}.map{$0-4} ?? ((others.last.flatMap{frame(for:$0)?.maxX} ?? point.x)+4)
            drawDropLine(x);return .move
        }
        if sender.draggingSource as? SpatialDockBarView == nil,!incomingURLs.isEmpty,
           item(at:point)?.activityKind == .shelf,shelfDrop != nil {
            resetDropLine();activityPills[.shelf]?.setDropTarget(true)
            return .copy
        }
        activityPills[.shelf]?.setDropTarget(false)
        guard item(at:point)?.activityKind==nil else{resetDropLine();return []}
        guard let pin=incomingPin(sender) else{return []}
        guard item(at:point) != .trash else { resetDropLine(); return [] } // no destructive Trash drop
        let targets=shown.filter { $0.pin?.section == pin.section && $0.id != pin.id }
        insertionBefore=targets.first { (tiles[$0.id]?.visibleFrame.midX ?? .greatestFiniteMagnitude)>point.x }?.id
        let x:CGFloat
        if let insertionBefore { x=(tiles[insertionBefore]?.visibleFrame.minX ?? point.x)-4 }
        else if let last=targets.last { x=(tiles[last.id]?.visibleFrame.maxX ?? point.x)+4 }
        else { x=point.x }
        drawDropLine(x)
        return sender.draggingSource as? SpatialDockBarView != nil ? .move:.copy
    }
    override func draggingExited(_ sender:NSDraggingInfo?) { resetDrop() }
    override func performDragOperation(_ sender:NSDraggingInfo)->Bool {
        defer {resetDrop()}
        let point=convert(sender.draggingLocation,from:nil)
        if let source=sender.draggingSource as? SpatialDockBarView,let kind=source.draggedActivity,
           let target=item(at:point)?.activityKind,target != kind,let activityMove {
            activityMove(kind,activityInsertionBefore);return true
        }
        if sender.draggingSource as? SpatialDockBarView == nil,item(at:point)?.activityKind == .shelf,
           !incomingURLs.isEmpty,let shelfDrop{return shelfDrop(incomingURLs)}
        guard let callback=pinDrop,item(at:point) != .trash,item(at:point)?.activityKind==nil else{return false}
        let pin=(sender.draggingSource as? SpatialDockBarView)?.draggedPin ?? incomingURLs.first.flatMap(SpatialDockPin.dropped)
        guard let pin else{return false}
        callback(pin,insertionBefore);return true
    }
    private func drawDropLine(_ x:CGFloat){
        CATransaction.begin();CATransaction.setDisableActions(true)
        insertionLine.frame=CGRect(x:x-1,y:9,width:2,height:44);insertionLine.isHidden=false
        CATransaction.commit()
    }
    private func resetDropLine(){insertionLine.isHidden=true;insertionBefore=nil;activityInsertionBefore=nil}
    private func resetDrop(){incomingURLs=[];activityPills[.shelf]?.setDropTarget(false);resetDropLine()}

    func membershipObjectID(for pid:pid_t)->ObjectIdentifier? { tiles[.process(pid)].map(ObjectIdentifier.init) }
    var membershipFrames: [SpatialDockRailID:CGRect] { Dictionary(uniqueKeysWithValues:shown.compactMap { i in tiles[i.id].map{(i.id,$0.visibleFrame)} }) }
    func animateMembership(from oldFrames:[SpatialDockRailID:CGRect]) {
        guard !FinderMotion.shouldReduceMotion else { return }
        for item in shown { tiles[item.id]?.animateScopeArrival(from:oldFrames[item.id]) }
    }
    func prepareForScopeChange() {
        DockHoverWindowListService.shared.endSpatialHover(owner:self,immediately:true)
        down=nil; retreatWork?.cancel(); retreatWork=nil
        retract(immediate:true); flushRetiredTiles(); resetDrop()
    }
    private func flushRetiredTiles() {
        for (tile,work) in retiredTiles.values { work.cancel(); tile.releaseResources() }
        retiredTiles.removeAll()
    }
    func releaseResources() {
        DockHoverWindowListService.shared.endSpatialHover(owner:self,immediately:true)
        hideHoverName();hoverName?.close();hoverName=nil
        retreatWork?.cancel(); retreatWork=nil
        activityHoverWork?.cancel();activityHoverWork=nil;activityHoverKind=nil
        pointerX=nil; down=nil; magnifying=false; expandedForRetreat=false
        magnificationChanged=nil; selectItem=nil; selectOverflow=nil; pinDrop=nil; mediaCommand=nil;activityOpen=nil;activityMenu=nil;activityMove=nil;shelfDrop=nil
        if let tracking { removeTrackingArea(tracking); self.tracking=nil }
        unregisterDraggedTypes(); flushRetiredTiles(); resetDrop()
        for tile in tiles.values { tile.releaseResources() }
        tiles.removeAll(); items.removeAll(); shown.removeAll(); overflow.removeAll()
        mediaPill?.releaseResources();mediaPill=nil;media=nil
        for pill in activityPills.values {pill.releaseResources()};activityPills.removeAll();activities=[];expandedActivity=nil
        separators.forEach{$0.removeFromSuperlayer()}; separators.removeAll()
        glass.layer?.removeAllAnimations(); glass.removeFromSuperview(); iconHost.removeFromSuperview()
    }
    var activityFrame:CGRect? {frame(for:.music) ?? activities.first.flatMap{frame(for:$0.kind)}}
    var activityFrames:[SpatialDockActivityKind:CGRect] {Dictionary(uniqueKeysWithValues:activities.compactMap{snapshot in frame(for:snapshot.kind).map{(snapshot.kind,$0)}})}
    var visibleActivityKinds:Set<SpatialDockActivityKind>{Set(activities.map(\.kind))}
    var visibleActivityOrder:[SpatialDockActivityKind]{activities.map(\.kind)}
    var activityDesiredWidth:CGFloat {activities.reduce(0){$0+activityWidth($1.kind,expanded:expandedActivity==$1.kind)}}
    func animateActivityMorph(from old:[SpatialDockActivityKind:CGRect]){
        mediaPill?.animateMorph(from:old[.music])
        for (kind,pill) in activityPills {pill.animateMorph(from:old[kind])}
    }
    var isActivityExpanded:Bool {expandedActivity != nil}
    var railItemIDs: [SpatialDockRailID] { shown.map(\.id) }
    var visibleTileCount:Int { shown.count }
    var presentationIconFrames:[CGRect] { shown.compactMap { tiles[$0.id]?.visibleFrame } }
    var visibleGlassFrame:CGRect { glass.layer?.presentation()?.frame ?? glass.layer?.frame ?? glassTarget }
    var runningIndicatorFrames:[CGRect] {
        shown.compactMap { i in
            guard i.indicator != .none,let dot=tiles[i.id]?.indicator.layer else { return nil }
            return dot.presentation()?.frame ?? dot.frame
        }
    }
}

/// Transparent space for the glass-only shadow. The logical rail and its
/// click coordinates stay unchanged; no second shadow window is necessary.
@MainActor
private final class SpatialDockPanelHost:NSView {
    let bar:SpatialDockBarView
    let padding:CGFloat
    init(bar:SpatialDockBarView,padding:CGFloat) {
        self.bar=bar;self.padding=padding
        let size=bar.frame.size
        super.init(frame:CGRect(x:0,y:0,width:size.width+padding*2,height:size.height+padding*2))
        wantsLayer=true;layer?.masksToBounds=false
        bar.frame=bounds.insetBy(dx:padding,dy:padding)
        bar.autoresizingMask=[.width,.height]
        addSubview(bar)
    }
    required init?(coder:NSCoder){nil}
    override func hitTest(_ point:NSPoint)->NSView? {
        let local=convert(point,from:superview)
        guard bar.frame.contains(local) else{return nil}
        return bar.hitTest(local)
    }
}

@MainActor
final class SpatialDockPanel {
    let displayID: CGDirectDisplayID
    let panel: NSPanel
    let bar: SpatialDockBarView
    static let shadowPadding:CGFloat=12
    private var lastFrame: CGRect = .zero
    private var lastActivityWidth: CGFloat = 0
    private var lastActivityOrder:[SpatialDockActivityKind]=[]
    private var screen: NSScreen?
    private var nativeDockSuppressed = false
    private var nativeDockMotionActive = false
    private var nativeDockMotionGeneration = 0
    private var scopeInteractionRequested = true
    private var membershipMotionActive = false
    private var membershipMotionWork: DispatchWorkItem?

    init(displayID: CGDirectDisplayID) {
        self.displayID = displayID
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 180, height: SpatialDockMagnification.baseHeight),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // WindowServer shadows the alpha union of every protruding tile,
        // producing the hard jagged outline. Keep it disabled permanently;
        // a path-based shadow on just the glass pill supplies the elevation.
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        panel.acceptsMouseMovedEvents = true
        panel.animationBehavior = .none
        bar = SpatialDockBarView(frame: panel.contentView?.bounds ?? NSRect(x: 0, y: 0, width: 180, height: SpatialDockMagnification.baseHeight))
        panel.contentView = SpatialDockPanelHost(bar:bar,padding:Self.shadowPadding)
        bar.magnificationChanged = { [weak self] in self?.updateFrame() }
    }

    private func updateFrame(animateNativeShift: Bool = false) {
        guard let screen else { return }
        let visible = nativeDockSuppressed ? screen.frame : screen.visibleFrame
        let pad=Self.shadowPadding
        let width=bar.desiredWidth(availableWidth:visible.width-pad*2)
        let bottom=nativeDockSuppressed ? screen.frame.minY+8 : max(visible.minY+8,screen.frame.minY+70)
        // Align the window and its fixed backing store to physical pixels,
        // while retaining continuous subpixel CoreAnimation icon transforms.
        let scale=max(1,screen.backingScaleFactor)
        func align(_ value:CGFloat)->CGFloat {(value*scale).rounded()/scale}
        let x=align(visible.midX-width/2-pad),y=align(bottom-pad)
        let right=align(visible.midX+width/2+pad),top=align(bottom+bar.desiredHeight+pad)
        let frame=CGRect(x:x,y:y,width:right-x,height:top-y)
        let mediaChanged = lastActivityWidth != bar.activityDesiredWidth || lastActivityOrder != bar.visibleActivityOrder
        let oldOrigin = panel.frame.origin
        let oldFrames = mediaChanged ? bar.membershipFrames : [:]
        let oldActivity = mediaChanged ? bar.activityFrames : [:]
        lastActivityWidth = bar.activityDesiredWidth
        lastActivityOrder=bar.visibleActivityOrder
        if lastFrame != frame {
            lastFrame = frame
            if animateNativeShift, panel.isVisible, !FinderMotion.shouldReduceMotion {
                nativeDockMotionGeneration &+= 1
                let generation = nativeDockMotionGeneration
                nativeDockMotionActive = true
                syncInputPolicy()
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.20
                    context.timingFunction = FinderMotion.Timing.easeOutExpo
                    panel.animator().setFrame(frame, display: true)
                }, completionHandler: { [weak self] in
                    Task { @MainActor [weak self] in
                        guard let self, self.nativeDockMotionGeneration == generation else { return }
                        self.nativeDockMotionActive = false
                        self.syncInputPolicy()
                    }
                })
            } else {
                nativeDockMotionGeneration &+= 1
                nativeDockMotionActive = false
                panel.setFrame(frame, display: true)
                syncInputPolicy()
            }
            bar.layoutSubtreeIfNeeded()
        }
        if mediaChanged {
            // Only once per activity appearance/expansion, never per progress tick.
            bar.settle(immediate:true)
            let dx=oldOrigin.x-panel.frame.minX,dy=oldOrigin.y-panel.frame.minY
            bar.animateMembership(from:oldFrames.mapValues{$0.offsetBy(dx:dx,dy:dy)})
            bar.animateActivityMorph(from:oldActivity.mapValues{$0.offsetBy(dx:dx,dy:dy)})
        }
    }

    func render(_ groups: [SpatialDockAppGroup], on screen: NSScreen,
                icon: (pid_t) -> CGImage?, name: (pid_t) -> String, animatedMembership: Bool = false) {
        renderRail(groups.map { .dynamic($0,name:name($0.pid)) },media:nil,on:screen,
                   icon:{ $0.group.flatMap { icon($0.pid) } },animatedMembership:animatedMembership)
    }

    func renderRail(_ items:[SpatialDockRailItem],media:SpatialMediaTrack?,on screen:NSScreen,
                    activities:[SpatialDockActivitySnapshot]?=nil,icon:(SpatialDockRailItem)->CGImage?,animatedMembership:Bool=false) {
        guard (!items.isEmpty || media != nil || activities?.isEmpty==false), screen.visibleFrame.width > 160 else { panel.orderOut(nil); return }
        let oldOrigin=panel.frame.origin
        let oldFrames=animatedMembership ? bar.membershipFrames : [:]
        self.screen=screen
        _=bar.renderRail(items,media:media,availableWidth:(nativeDockSuppressed ? screen.frame : screen.visibleFrame).width-Self.shadowPadding*2,activities:activities,icon:icon,animatedMembership:animatedMembership)
        updateFrame(); bar.settle(immediate:false)
        if animatedMembership,Set(oldFrames.keys) != Set(bar.membershipFrames.keys),!FinderMotion.shouldReduceMotion {
            let dx=oldOrigin.x-panel.frame.minX,dy=oldOrigin.y-panel.frame.minY
            bar.animateMembership(from:oldFrames.mapValues{$0.offsetBy(dx:dx,dy:dy)})
            membershipMotionWork?.cancel(); membershipMotionActive=true; syncInputPolicy()
            let work=DispatchWorkItem{[weak self] in
                guard let self else {return}; self.membershipMotionActive=false; self.membershipMotionWork=nil; self.syncInputPolicy()
            }
            membershipMotionWork=work; DispatchQueue.main.asyncAfter(deadline:.now()+0.18,execute:work)
        }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    private func syncInputPolicy() { panel.ignoresMouseEvents = !scopeInteractionRequested || membershipMotionActive || nativeDockMotionActive }

    func setNativeDockSuppressed(_ suppressed: Bool) {
        guard nativeDockSuppressed != suppressed else { return }
        nativeDockSuppressed = suppressed
        bar.hideHoverName()
        if panel.isVisible { updateFrame(animateNativeShift: true) }
    }

    func setScopeInteractionEnabled(_ enabled: Bool) {
        scopeInteractionRequested = enabled
        if !enabled {
            membershipMotionWork?.cancel(); membershipMotionWork = nil; membershipMotionActive = false
            bar.prepareForScopeChange()
        }
        syncInputPolicy()
    }
    func hide() {DockHoverWindowListService.shared.endSpatialHover(owner:bar,immediately:true);bar.hideHoverName();panel.orderOut(nil)}
    func close() {
        nativeDockMotionGeneration &+= 1; nativeDockMotionActive = false
        membershipMotionWork?.cancel(); membershipMotionWork = nil; membershipMotionActive = false
        scopeInteractionRequested = false
        panel.orderOut(nil)
        bar.releaseResources()
        panel.contentView = nil
        panel.close()
    }
}

@MainActor
final class SpatialDockMenuAction: NSObject {
    let invoke: () -> Void
    init(_ invoke: @escaping () -> Void) { self.invoke = invoke }
    @objc func run() { invoke() }
}

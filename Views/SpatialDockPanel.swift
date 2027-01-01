import AppKit
import QuartzCore

@MainActor
enum SpatialDockIconRaster {
    /// Enough for a twofold 48pt icon on a Retina screen; never let AppKit
    /// regenerate 512/1024px NSImage representations while magnifying.
    nonisolated static let pixelSide = 256
    private static var fallbackSymbolCache: [String: CGImage] = [:]

    static func fallbackSymbol(_ name: String) -> CGImage? {
        if let cached = fallbackSymbolCache[name] { return cached }
        guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil).flatMap(image) else { return nil }
        fallbackSymbolCache[name] = img
        return img
    }

    /// Thread-safe background rasterizer for file/app bundle icons. Uses
    /// pure CoreGraphics (never touches NSGraphicsContext.current) so
    /// SpatialDock can resolve icons off the main thread without stalls.
    nonisolated static func backgroundImage(forFile path: String) -> CGImage? {
        autoreleasepool {
            let side = Self.pixelSide
            let source = NSWorkspace.shared.icon(forFile: path)
            var proposed = CGRect(x: 0, y: 0, width: side, height: side)
            guard let rawCG = source.cgImage(forProposedRect: &proposed, context: nil, hints: nil),
                  let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let cg = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                     bytesPerRow: side * 4, space: space,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            let rect = CGRect(x: 0, y: 0, width: side, height: side)
            cg.clear(rect)
            cg.interpolationQuality = .high
            cg.draw(rawCG, in: rect)
            return cg.makeImage()
        }
    }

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
    private let nativeBadgeLayer = CALayer()
    private var nativeBadge: String?
    private var nativeBadgeSide: CGFloat = 0
    private var nativeBadgeIncreasedContrast = false
    #if DEBUG
    private(set) var nativeBadgeRasterCount=0
    #endif
    private(set) var currentPicture: CGImage?
    let indicator = NSView()
    var invoked: (() -> Void)?
    private var lastBaseCenter: CGPoint?
    private var lastCenter: CGPoint?
    private var lastScale: CGFloat = 1
    private var lastBaseSide: CGFloat = SpatialDockMagnification.iconSide
    private var lastTitle: String?
    private var indicatorState: SpatialDockIndicator = .none
    private var attentionRequested=false
    private static let attentionMotionKey="spatialDock.attention"
    #if DEBUG
    private(set) var attentionAnimationStarts=0
    #endif
    private var attentionAnimationActive:Bool { picture.animation(forKey:Self.attentionMotionKey) != nil }

    func updateAttention(_ requested:Bool) {
        let changed=attentionRequested != requested
        attentionRequested=requested
        if changed { refreshIndicator();refreshAccessibleLabel() }
        if !requested || FinderMotion.shouldReduceMotion {
            if attentionAnimationActive {picture.removeAnimation(forKey:Self.attentionMotionKey)}
            return
        }
        guard !attentionAnimationActive else{return}
        // Animate only artwork, independently of the tile's magnification,
        // desktop morph, running indicator and hit target. Native CA drives
        // the bounce without per-frame Swift work or a second animation timer.
        let bounce=CAKeyframeAnimation(keyPath:"transform.translation.y")
        // The artwork is a manually added AppKit backing-layer sublayer
        // (top-down, like the native badge). Negative Y lifts it towards
        // the screen interior, not towards the bottom bezel.
        bounce.values=[0,-18,0,-6,0,0]
        bounce.keyTimes=[0,0.16,0.36,0.48,0.60,1]
        bounce.timingFunctions=Array(repeating:CAMediaTimingFunction(name:.easeInEaseOut),count:5)
        bounce.duration=1.45
        bounce.repeatCount = .infinity
        #if DEBUG
        attentionAnimationStarts += 1
        #endif
        picture.add(bounce,forKey:Self.attentionMotionKey)
    }
    var attentionMotionRunning:Bool {attentionAnimationActive}
    #if DEBUG
    func freezeAttentionArtworkForTesting() {
        let time=picture.convertTime(CACurrentMediaTime(),from:nil)
        picture.speed=0
        picture.timeOffset=time
    }
    func attentionGeometryForTesting() -> (keyframes:[CGFloat], base:CGRect, peakHit:CGRect, currentArtworkY:CGFloat, currentHit:CGRect) {
        let keyframes = (picture.animation(forKey:Self.attentionMotionKey) as? CAKeyframeAnimation)?
            .values?.compactMap { ($0 as? NSNumber).map { CGFloat($0.doubleValue) } } ?? []
        let peak = keyframes.max(by:{abs($0)<abs($1)}) ?? 0
        return (keyframes,visibleFrame,hitFrame(artworkTranslationY:peak),
                picture.presentation()?.transform.m42 ?? 0,hitFrame)
    }
    #endif
    func updateBadge(_ value: String?) {
        let next = value.flatMap(SpatialDockBadgePolicy.normalized)
        guard nativeBadge != next else { return }
        nativeBadge = next
        nativeBadgeSide = 0
        layoutNativeBadge()
        refreshAccessibleLabel()
    }

    private func layoutNativeBadge(contrastOverride: Bool? = nil) {
        let side = picture.bounds.width
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let nativeBadge else {
            nativeBadgeLayer.isHidden = true
            nativeBadgeLayer.contents = nil
            nativeBadgeSide = 0
            return
        }
        let increasedContrast = contrastOverride ?? NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        guard abs(nativeBadgeSide-side) > 0.01 || nativeBadgeIncreasedContrast != increasedContrast,
              let art = SpatialDockBadgeArtwork.render(nativeBadge, side: side, increasedContrast: increasedContrast) else { return }
        nativeBadgeSide = side
        nativeBadgeIncreasedContrast = increasedContrast
        nativeBadgeLayer.frame = art.frame
        nativeBadgeLayer.contents = art.image
        // An explicit path avoids recalculating a content-derived shadow
        // during icon zoom. The notification follows the icon and its bounce.
        let badgeHeight = art.frame.height
        nativeBadgeLayer.shadowPath = CGPath(roundedRect: CGRect(origin: .zero, size: art.frame.size),
            cornerWidth: badgeHeight/2, cornerHeight: badgeHeight/2, transform: nil)
        nativeBadgeLayer.shadowRadius = badgeHeight*0.08
        nativeBadgeLayer.shadowOffset = CGSize(width: 0, height: badgeHeight*0.045)
        nativeBadgeLayer.isHidden = false
        #if DEBUG
        nativeBadgeRasterCount += 1
        #endif
    }

    func refreshNativeBadgeContrast(override: Bool? = nil) {
        layoutNativeBadge(contrastOverride: override)
    }

    #if DEBUG
    var nativeBadgeForTesting: String? { nativeBadge }
    var nativeBadgeFrameForTesting: CGRect? { nativeBadgeLayer.isHidden ? nil : nativeBadgeLayer.frame }
    var nativeBadgeIsArtworkChildForTesting: Bool { nativeBadgeLayer.superlayer === picture }
    #endif
    var hitFrame:CGRect {
        hitFrame(artworkTranslationY: attentionRequested ? (picture.presentation()?.transform.m42 ?? 0) : 0)
    }

    private func hitFrame(artworkTranslationY: CGFloat) -> CGRect {
        let base=visibleFrame
        guard bounds.width > 0, bounds.height > 0 else { return base }
        // Convert artwork-local top-down motion to the rail's bottom-up
        // AppKit hit-test coordinates before extending the click target.
        let lift = attentionRequested ? max(0,-artworkTranslationY) : 0
        let sx = base.width/bounds.width, sy = base.height/bounds.height
        var hit = base.union(base.offsetBy(dx: 0, dy: lift*sy))
        if !nativeBadgeLayer.isHidden {
            let badge = nativeBadgeLayer.frame
            hit = hit.union(CGRect(x: base.minX+badge.minX*sx,
                                   y: base.maxY-badge.maxY*sy+lift*sy,
                                   width: badge.width*sx, height: badge.height*sy))
        }
        return hit
    }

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
        picture.masksToBounds = false
        nativeBadgeLayer.isHidden = true
        nativeBadgeLayer.contentsScale = SpatialDockBadgeArtwork.rasterScale
        nativeBadgeLayer.shadowColor = CGColor(gray: 0, alpha: 1)
        nativeBadgeLayer.shadowOpacity = 0.20
        nativeBadgeLayer.contentsGravity = .resize
        nativeBadgeLayer.magnificationFilter = .linear
        nativeBadgeLayer.minificationFilter = .trilinear
        picture.addSublayer(nativeBadgeLayer)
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
        lastTitle = title; refreshAccessibleLabel()
    }
    func updateIndicator(_ state: SpatialDockIndicator) {
        guard indicatorState != state || indicator.layer?.backgroundColor == nil else { return }
        indicatorState = state; refreshIndicator(); refreshAccessibleLabel()
    }
    private func refreshAccessibleLabel() {
        guard let lastTitle else {return}
        let status: String
        switch indicatorState {
        case .none: status = ""
        case .local: status = L("当前桌面运行中", "Running on this desktop")
        case .minimized: status = L("窗口已最小化", "Window minimized")
        case .elsewhere: status = L("其他桌面运行中", "Running on another desktop")
        case .global: status = L("运行中", "Running")
        case .background: status = SpatialDockHoverStatus.background.subtitle
        }
        var parts = [lastTitle]
        if !status.isEmpty { parts.append(status) }
        if attentionRequested { parts.append(L("需要注意","Needs attention")) }
        if let nativeBadge { parts.append(L("角标：\(nativeBadge)", "Badge: \(nativeBadge)")) }
        setAccessibilityLabel(parts.joined(separator: " · "))
    }
    private func refreshIndicator() {
        indicator.isHidden = indicatorState == .none && !attentionRequested
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let opacity:CGFloat = indicatorState == .background && !attentionRequested ? 0.58 : 0.96
            let ink=(attentionRequested ? NSColor.systemOrange : NSColor.labelColor).withAlphaComponent(opacity).cgColor
            let keyline=(isDarkAppearance ? NSColor.black : NSColor.white).cgColor
            guard let layer=indicator.layer else{return}
            // Keep the exact 4pt geometry and animation, but distinguish
            // minimized (square), elsewhere (hollow), and local (filled).
            layer.cornerRadius=indicatorState == .minimized ? 0.6 : 2
            layer.backgroundColor=indicatorState == .elsewhere && !attentionRequested ? NSColor.clear.cgColor : ink
            layer.borderColor=indicatorState == .elsewhere ? ink : keyline
            layer.borderWidth=indicatorState == .elsewhere ? 0.9 : 0.45
        }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance(); refreshIndicator()
        layoutNativeBadge()
    }

    func place(baseCenter: CGPoint, center: CGPoint, baseSide: CGFloat, scale: CGFloat, immediate: Bool) {
        guard let layer, let dotLayer = indicator.layer else { return }
        let baseChanged = lastBaseCenter != baseCenter || lastBaseSide != baseSide
        if !baseChanged, let lastCenter, abs(lastCenter.x-center.x) < 0.3, abs(lastCenter.y-center.y) < 0.3,
           abs(lastScale-scale) < 0.008 { return }
        let animated = !immediate && !baseChanged && lastCenter != nil
        let old = animated ? (layer.presentation()?.transform ?? layer.transform) : CATransform3DIdentity
        let showDot = animated && indicatorState != .none
        let oldDot = showDot ? (dotLayer.presentation()?.transform ?? dotLayer.transform) : CATransform3DIdentity
        layer.removeAnimation(forKey: "spatialDock.scope")
        dotLayer.removeAnimation(forKey: "spatialDock.scope")
        let shiftX = center.x - baseCenter.x
        lastCenter = center; lastBaseCenter = baseCenter; lastScale = scale; lastBaseSide = baseSide
        // AppKit backing layers can be anchored at (0,0), unlike standalone
        // CALayers. Convert desired center displacement to anchor displacement,
        // so both the actual icon center AND its lower edge match the layout.
        let side = baseSide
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
            frame = NSRect(x: baseCenter.x-side/2, y: baseCenter.y-side/2, width: side, height: side)
            picture.frame = bounds
            layoutNativeBadge()
            let dotY = max(SpatialDockMagnification.dotBottom, baseCenter.y-side/2-6)
            indicator.frame = NSRect(x: baseCenter.x-2, y: dotY, width: 4, height: 4)
        }
        layer.transform = transform; dotLayer.transform = dotTransform
        CATransaction.commit()
        if !animated {
            layer.removeAnimation(forKey: "spatialDock.magnification")
            dotLayer.removeAnimation(forKey: "spatialDock.dot")
            return
        }
        // 仅在进入/离开放大或按压回弹时执行短时速度继承弹簧；鼠标连续扫动期间由调用方传 immediate: true 实现零滞后实时贴手跟随。
        func retarget(_ layer: CALayer, key: String, from: CATransform3D, to: CATransform3D) {
            let animation = CASpringAnimation(keyPath: "transform")
            animation.fromValue = NSValue(caTransform3D: from)
            animation.toValue = NSValue(caTransform3D: to)
            animation.mass = 0.85
            animation.stiffness = 420
            animation.damping = 30
            animation.duration = min(0.24, animation.settlingDuration)
            layer.add(animation, forKey: key)
        }
        retarget(layer, key: "spatialDock.magnification", from: old, to: transform)
        if showDot, abs(oldDot.m41-dotTransform.m41) > 0.3 { retarget(dotLayer, key: "spatialDock.dot", from: oldDot, to: dotTransform) }
    }
    var visibleFrame: CGRect { layer?.presentation()?.frame ?? layer?.frame ?? frame }

    func animateScopeArrival(from oldFrame: CGRect?, movement: SpatialDockDesktopMovement? = nil,
                             gap: SpatialDockScopeMotion.Gap? = nil) {
        guard !FinderMotion.shouldReduceMotion, let layer, let dot = indicator.layer else { return }
        if let oldFrame {
            let next = layer.frame
            let dx = oldFrame.midX-next.midX, dy = oldFrame.midY-next.midY
            guard abs(dx) > 0.5 || abs(dy) > 0.5 || abs(oldFrame.width - next.width) > 0.5 else { return }
            for (target, x, y) in [(layer, dx, dy), (dot, dx, CGFloat(0))] {
                let end = target.transform
                var start = end; start.m41 += x; start.m42 += y
                if target === layer, next.width > 0, next.height > 0 {
                    start.m11 *= oldFrame.width / next.width
                    start.m22 *= oldFrame.height / next.height
                    start.m41 += (target.anchorPoint.x - 0.5) * (oldFrame.width - next.width)
                    start.m42 += (target.anchorPoint.y - 0.5) * (oldFrame.height - next.height)
                }
                let motion = CABasicAnimation(keyPath: "transform")
                motion.fromValue = NSValue(caTransform3D: start); motion.toValue = NSValue(caTransform3D: end)
                motion.duration = movement == nil ? SpatialDockPillMotion.duration : SpatialDockScopeMotion.duration
                motion.timingFunction = SpatialDockPillMotion.timing
                target.add(motion, forKey: "spatialDock.scope")
            }
        } else if let movement, let gap {
            SpatialDockScopeMotion.enter(layer, dot: dot, movement: movement, gap: gap)
        } else {
            for target in [layer, dot] {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0; fade.toValue = 1
                fade.duration = 0.15; fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                target.add(fade, forKey: "spatialDock.scopeFade")
            }
        }
    }

    func leaveScope() {
        guard let layer, let dot = indicator.layer else { return }
        invoked = nil
        setAccessibilityElement(false)
        updateAttention(false)
        SpatialDockScopeMotion.fadeOut(layer, dot: dot)
    }

    func returnToScope() {
        setAccessibilityElement(true)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for target in [layer, indicator.layer].compactMap({ $0 }) {
            let from = target.presentation()?.opacity ?? target.opacity
            target.opacity = 1
            target.removeAnimation(forKey: "spatialDock.scope")
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = from; fade.toValue = 1
            fade.duration = SpatialDockScopeMotion.departure
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            target.add(fade, forKey: "spatialDock.scopeFade")
        }
        CATransaction.commit()
    }

    func shiftOrigin(by delta: CGPoint) {
        guard delta != .zero else { return }
        for view in [self as NSView, indicator] {
            view.setFrameOrigin(view.frame.offsetBy(dx: delta.x, dy: delta.y).origin)
        }
        lastBaseCenter = nil
    }

    func releaseResources() {
        invoked = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.removeAllAnimations(); indicator.layer?.removeAllAnimations()
        picture.removeAllAnimations(); picture.contents = nil; currentPicture = nil
        nativeBadgeLayer.removeAllAnimations(); nativeBadgeLayer.contents = nil
        nativeBadgeLayer.removeFromSuperlayer()
        picture.removeFromSuperlayer()
        CATransaction.commit()
        indicator.removeFromSuperview(); removeFromSuperview()
    }
}

/// CADisplayLink and Timer both retain their targets. Keep the driver target
/// weak so an unexpectedly detached AppKit view cannot be kept alive by a
/// frame callback. The normal cancellation paths still invalidate immediately.
@MainActor
private final class SpatialDockEdgeFrameTarget: NSObject {
    weak var owner: SpatialDockBarView?

    init(owner: SpatialDockBarView) { self.owner = owner }

    @available(macOS 14.0, *)
    @objc func displayFrame(_ link: CADisplayLink) {
        guard let owner else { link.invalidate(); return }
        owner.stepEdgeScroll(timestamp: link.targetTimestamp,
                             interval: link.targetTimestamp - link.timestamp)
    }

    @objc func timerFrame(_ timer: Timer) {
        guard let owner else { timer.invalidate(); return }
        owner.stepEdgeScroll(timestamp: CACurrentMediaTime(), interval: timer.timeInterval)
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
    private let railEdgeMask = CAGradientLayer()
    private var lastEdgeMask: CGRect = .zero
    private var lastEdgeMaskSides = (left:false,right:false)
    private var tiles: [SpatialDockRailID: SpatialDockTile] = [:]
    private var retiredTiles: [SpatialDockRailID: (SpatialDockTile, DispatchWorkItem)] = [:]
    private var items: [SpatialDockRailItem] = []
    private var shown: [SpatialDockRailItem] = []
    private var railScrollOffset: CGFloat = 0
    private var edgeScrollPoint: CGPoint?
    private var edgeScrollWork: DispatchWorkItem? // one-shot dwell only
    private var edgeScrollDisplayLink: AnyObject?
    private var edgeScrollTimer: Timer? // macOS 13 fallback
    private weak var edgeScrollWindow: NSWindow?
    private var edgeScrollSawVisible = false
    private var edgeScrollGeneration: UInt64 = 0
    private var lastEdgeScrollTime: CFTimeInterval?
    #if DEBUG
    // Opt-in fixture driver. It exercises the actual view responder, one-shot
    // dwell, and elapsed-time scroll implementation with no WindowServer
    // tracking events or display-link timing dependency.
    private var manualEdgeClock = false
    private var manualEdgeDriving = false
    func useManualEdgeClockForTesting() { manualEdgeClock = true }
    func finishEdgeDwellForTesting() { if manualEdgeClock { edgeScrollWork?.perform() } }
    func tickEdgeClockForTesting(timestamp: CFTimeInterval, interval: CFTimeInterval) {
        guard manualEdgeClock, manualEdgeDriving else { return }
        stepEdgeScroll(timestamp:timestamp,interval:interval)
    }
    #endif
    private var isManualEdgeClock: Bool {
        #if DEBUG
        manualEdgeClock
        #else
        false
        #endif
    }
    private var edgeScrollDriving: Bool {
        #if DEBUG
        if manualEdgeDriving { return true }
        #endif
        return edgeScrollDisplayLink != nil || edgeScrollTimer != nil
    }
    var edgeScrollInFlight: Bool { edgeScrollWork != nil || edgeScrollDriving }
    private var scrollLimit: CGFloat { SpatialDockRailLayout.scrollLimit(slots, width: bounds.width) }
    private var separators: [CALayer] = []
    private var separatorIndices: [Int] = []
    private let insertionLine = CALayer()
    private var media: SpatialMediaTrack?
    private var mediaPill: SpatialDockMediaPill?
    private var activityPills:[SpatialDockActivityKind:SpatialDockActivityPill]=[:]
    private var showsPinnedTrack = false
    private var lastRailAvailableWidth: CGFloat?
    private var fullscreenLayout = false
    private var tileSide = SpatialDockMagnification.iconSide
    private var activities:[SpatialDockActivitySnapshot]=[]
    private var slots: [SpatialDockRailSlot] = []
    private var expandedActivity:SpatialDockActivityKind?
    private var activityHoverKind:SpatialDockActivityKind?
    private var activityHoverWork:DispatchWorkItem?
    private var tracking: NSTrackingArea?
    private var glassHostWidth: CGFloat = 0
    private var glassTarget: CGRect = .zero
    private var pointerX: CGFloat?
    private var compactPlayerOffset: CGFloat?
    private var down: (SpatialDockRailID, NSPoint)?
    private var draggedPin: SpatialDockPin?
    private var incomingURLs:[URL]=[]
    private var draggedActivity:SpatialDockActivityKind?
    private var activityInsertionBefore:SpatialDockActivityKind?
    private var insertionBefore: SpatialDockRailID?
    private(set) var magnifying = false
    private var expandedForRetreat = false
    // Keep the already expanded transparent canvas through a continuous
    // hover session. Moving into an activity does not require shrinking
    // and re-growing its native WindowServer backing store.
    private var keepsMagnifiedCanvas = false
    var hoverDisplayID: CGDirectDisplayID?
    private var retreatWork: DispatchWorkItem?
    private var collapseWork: DispatchWorkItem?
    private var nextPointerMove: (() -> Void)?
    #if DEBUG
    private var qaHoverService: DockHoverWindowListService?
    var qaMotionRecorder: ((String, Double) -> Void)?
    func useRealDataHoverServiceForTesting(_ service: DockHoverWindowListService) { qaHoverService=service }
    func finishRealDataHoverForTesting() {retract(immediate:true)}
    #endif
    fileprivate func motionTraceStart() -> Double? {
        #if DEBUG
        if qaMotionRecorder != nil { return CACurrentMediaTime() }
        #endif
        return nil
    }
    fileprivate func motionTraceEnd(_ name: String, _ started: Double?) {
        #if DEBUG
        if let started { qaMotionRecorder?(name,(CACurrentMediaTime()-started)*1000) }
        #endif
    }
    private var hoverService: DockHoverWindowListService {
        #if DEBUG
        if let qaHoverService { return qaHoverService }
        #endif
        return DockHoverWindowListService.shared
    }
    private func acceptsHover(in window: NSWindow) -> Bool {
        #if DEBUG
        if qaHoverService != nil { return window.isVisible }
        #endif
        return window.isVisible && !window.ignoresMouseEvents
    }
    private var hoverName:SpatialDockHoverName?
    private var hoverNameWork:DispatchWorkItem?
    private var hoveredNameID:SpatialDockRailID?
    var hoverStatusResolver:((SpatialDockRailItem)->SpatialDockHoverStatus?)?
    var hoverPIDResolver:((SpatialDockRailItem)->pid_t?)?
    var magnificationChanged: (() -> Void)?
    var selectItem: ((SpatialDockRailItem, NSPoint, Bool) -> Void)?
    var pinDrop: ((SpatialDockPin, SpatialDockRailID?) -> Void)?
    var mediaCommand: ((SpatialMediaTrack, SpatialMediaCommand) -> Void)?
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
        railEdgeMask.startPoint=CGPoint(x:0,y:0.5);railEdgeMask.endPoint=CGPoint(x:1,y:0.5)
        if #available(macOS 14.0, *) { iconHost.clipsToBounds = false }
        addSubview(iconHost, positioned: .above, relativeTo: glass)
        insertionLine.backgroundColor = NSColor.controlAccentColor.cgColor
        insertionLine.cornerRadius = 1; insertionLine.isHidden = true
        iconHost.layer?.addSublayer(insertionLine)
        registerForDraggedTypes([.fileURL, Self.pinPasteboard,Self.activityPasteboard])
        setAccessibilityRole(.group)
        setAccessibilityLabel(L("空间感知 Dock","Spatial Dock"))
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(nativeBadgeAccessibilityChanged),
            name:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil)
    }
    @objc private func nativeBadgeAccessibilityChanged() {
        for tile in tiles.values { tile.refreshNativeBadgeContrast() }
    }
    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func activityWidth(_ kind:SpatialDockActivityKind,expanded:Bool)->CGFloat {
        if kind == .pressure {
            // One concentric ring cluster at rest, matching values on hover.
            return expanded ? SpatialDockResourceRingsView.expandedWidth : SpatialDockResourceRingsView.compactWidth
        }
        return kind == .music
            ? (expanded ? SpatialDockRailLayout.mediaLarge :
                (showsPinnedTrack ? SpatialDockRailLayout.mediaPinned : SpatialDockRailLayout.mediaSmall))
            : (expanded ? SpatialDockActivityPill.expandedWidth:SpatialDockActivityPill.compactWidth)
    }
    func setFullscreenLayout(_ enabled: Bool) {
        guard fullscreenLayout != enabled else { return }
        fullscreenLayout = enabled
        stopEdgeScroll(); railScrollOffset = 0
        tileSide = SpatialDockMagnification.iconSide
        lastRailAvailableWidth = nil // mode changes must rebuild membership even at the same width
    }
    private func updateSlots() {
        let activitySlots = activities.map { state in
            SpatialDockRailSlot(id:.slot(for:state.kind),section:.activity,width:activityWidth(state.kind,expanded:expandedActivity==state.kind))
        }
        slots = SpatialDockRailLayout.slots(items:shown,iconSide:tileSide,activitySlots:activitySlots)
        separatorIndices = slots.indices.dropFirst().filter { slots[$0-1].section != slots[$0].section }
    }
    private func frame(for kind:SpatialDockActivityKind)->CGRect? {
        let rect=kind == .music && mediaPill != nil ? mediaPill?.visibleFrame:activityPills[kind]?.visibleFrame
        return rect.map { viewportRect($0) }
    }
    private func updateActivityViews() {
        let requested=Set(activities.map(\.kind))
        if !requested.contains(.music) {
            if down?.0 == .music { down = nil }
            mediaPill?.releaseResources()
            mediaPill = nil
        }
        for kind in Array(activityPills.keys) where !requested.contains(kind) {
            activityPills.removeValue(forKey:kind)?.releaseResources()
        }
        for state in activities {
            if state.kind == .music {
                if mediaPill == nil {
                    let view=SpatialDockMediaPill(frame:.zero)
                    view.onCommand={[weak self] track,command in self?.mediaCommand?(track,command)}
                    view.onOpen={[weak self] in self?.performActivityOpen(.music) ?? false}
                    iconHost.addSubview(view);mediaPill=view
                }
                mediaPill?.apply(media, expanded: expandedActivity == .music, pinned: showsPinnedTrack)
            } else {
                let view:SpatialDockActivityPill
                if let existing=activityPills[state.kind]{view=existing}
                else {
                    view=SpatialDockActivityPill(frame:.zero)
                    let kind=state.kind
                    view.onOpen={[weak self] in self?.performActivityOpen(kind) ?? false}
                    iconHost.addSubview(view);activityPills[kind]=view
                }
                view.apply(state,expanded:expandedActivity==state.kind)
            }
        }
    }
    private func setExpandedActivity(_ kind:SpatialDockActivityKind?) {
        guard expandedActivity != kind else{return}
        let old = kind.flatMap { frame(for: $0) }
        expandedActivity=kind;updateSlots();updateActivityViews()
        // An activity is never denied hover just because the rail is dense.
        // If expansion creates a scroll lane, reveal the whole control
        // while keeping its center as close to the pointer as possible.
        if let kind, let old, scrollLimit > 0.5 {
            let placement = SpatialDockRailLayout.viewportPlacements(slots, width: bounds.width, offset: 0,
                pointer: nil, reduced: true).first { $0.id == .slot(for: kind) }
            if let placement {
                let margin = SpatialDockMagnification.glassEdgePadding
                let minimum = placement.center+placement.width/2+margin-bounds.width
                let maximum = placement.center-placement.width/2-margin
                railScrollOffset = min(scrollLimit,max(0,max(minimum,min(maximum,placement.center-old.midX))))
            }
        }
        magnificationChanged?()
    }
    var hasMediaControls: Bool { media != nil && mediaPill != nil }
    var displayedMediaSource: SpatialMediaSource? { mediaPill?.displayedSource }

    /// No membership, layout or window changes for a play/pause or track event.
    func updatePlayback(_ track: SpatialMediaTrack) {
        guard let mediaPill, let index = activities.firstIndex(where: { $0.kind == .music }) else { return }
        if down?.0 == .music, media?.source != track.source || media?.title != track.title || media?.artist != track.artist {
            down = nil
            mediaPill.cancelInteraction()
        }
        media = track
        activities[index] = .playing(track)
        mediaPill.apply(track, expanded: expandedActivity == .music, pinned: showsPinnedTrack)
    }
    var desiredHeight: CGFloat {
        let expanded=magnifying || expandedForRetreat || keepsMagnifiedCanvas
        let base=expanded ? SpatialDockMagnification.expandedHeight : SpatialDockMagnification.baseHeight
        let bouncing=shown.contains(where:{$0.requestsAttention}) && !FinderMotion.shouldReduceMotion
        // Preserve the ordinary glass and its reserved work area; only grow
        // the transparent backing store above it to avoid clipping artwork.
        return base+(bouncing ? (expanded ? 36:24):0)
    }
    func desiredWidth(availableWidth: CGFloat) -> CGFloat {
        // The activity expansion fits inside the same slack as a magnified
        // icon. Crossing between the two should not resize the window twice.
        if let kind = expandedActivity {
            let extra = activityWidth(kind, expanded: true) - activityWidth(kind, expanded: false)
            return min(availableWidth, SpatialDockRailLayout.width(slots, expanded: true) - extra)
        }
        return min(availableWidth, SpatialDockRailLayout.width(slots,expanded:magnifying || expandedForRetreat || keepsMagnifiedCanvas))
    }

    /// Existing isolated icon fixture entry point intentionally retains its
    /// old semantics; the production rail uses explicit typed item identities.
    @discardableResult
    func render(_ values: [SpatialDockAppGroup], availableWidth: CGFloat,
                icon: (pid_t)->CGImage?, name: (pid_t)->String, animatedMembership: Bool = false) -> CGFloat {
        renderRail(values.map { .dynamic($0,name:name($0.pid)) }, media:nil, availableWidth:availableWidth,
                   icon:{ $0.group.flatMap { icon($0.pid) } }, animatedMembership:animatedMembership)
    }

    /// Activity metadata can change many times per second while the rail stays
    /// put. Keep the existing hit targets, glass and membership animations.
    /// Folder previews still go through the normal render, even for equal pins.
    func updateActivityContentIfUnchanged(_ values: [SpatialDockRailItem], media: SpatialMediaTrack?,
                                          availableWidth: CGFloat, requestedActivities: [SpatialDockActivitySnapshot]?,
                                          musicPinned: Bool) -> Bool {
        guard items == values, !values.contains(where: { $0.pin?.kind == .folder }) else { return false }
        return updateExistingActivityContent(media: media, availableWidth: availableWidth,
                                             requestedActivities: requestedActivities, musicPinned: musicPinned)
    }

    /// The producer sent only new activity metadata; the current rail model
    /// and folder previews are owned by the independent window/folder refresh.
    func updateExistingActivityContent(media: SpatialMediaTrack?, availableWidth: CGFloat,
                                       requestedActivities: [SpatialDockActivitySnapshot]?, musicPinned: Bool) -> Bool {
        guard lastRailAvailableWidth == availableWidth else { return false }
        let limit = SpatialDockActivityPolicy.capacity(width: availableWidth)
        guard showsPinnedTrack == (musicPinned && limit > 1) else { return false }
        let next = SpatialDockActivityPolicy.railSnapshots(requestedActivities, media: media, limit: limit)
        guard next.map(\.kind) == activities.map(\.kind) else { return false }
        let nextMedia = next.contains(where: { $0.kind == .music }) ? media : nil
        guard compactPlayerOffset == nil || nextMedia != nil else { return false }
        if down?.0 == .music, self.media?.source != nextMedia?.source || self.media?.title != nextMedia?.title || self.media?.artist != nextMedia?.artist {
            down = nil
            mediaPill?.cancelInteraction()
        }
        activities = next
        self.media = nextMedia
        updateActivityViews()
        return true
    }

    @discardableResult
    func renderRail(_ values: [SpatialDockRailItem], media: SpatialMediaTrack?, availableWidth: CGFloat,
                    activities requestedActivities:[SpatialDockActivitySnapshot]?=nil, musicPinned: Bool = false,
                    icon: (SpatialDockRailItem)->CGImage?, animatedMembership: Bool = false) -> CGFloat {
        // A changed title/window group with identical rail identities is not
        // a new gesture or scope. Keep the frame clock running through normal
        // membership-content updates; the following settle rebases geometry.
        if edgeScrollInFlight && (lastRailAvailableWidth != availableWidth ||
            items.count != values.count || !zip(items,values).allSatisfy({$0.0.id==$0.1.id})) {
            stopEdgeScroll()
        }
        items = values
        lastRailAvailableWidth = availableWidth
        // Keep at most two activities and reserve one expansion; very narrow
        // panels retain app hit areas instead of clipping controls.
        let widthLimit = SpatialDockActivityPolicy.capacity(width: availableWidth)
        showsPinnedTrack = musicPinned && widthLimit > 1
        activities=SpatialDockActivityPolicy.railSnapshots(requestedActivities, media: media, limit: widthLimit)
        self.media=activities.contains(where:{$0.kind == .music}) ? media:nil
        if compactPlayerOffset != nil, self.media == nil {
            compactPlayerOffset = nil
            expandedForRetreat = false
        }
        if let kind=expandedActivity,!activities.contains(where:{$0.kind==kind}) {expandedActivity=nil}
        if let kind=activityHoverKind,!activities.contains(where:{$0.kind==kind}) {
            activityHoverWork?.cancel();activityHoverWork=nil;activityHoverKind=nil
        }
        updateActivityViews()
        let expansion=activities.map{activityWidth($0.kind,expanded:true)-activityWidth($0.kind,expanded:false)}.max() ?? 0
        let act = activities.map { state in
            SpatialDockRailSlot(id:.slot(for:state.kind),section:.activity,width:activityWidth(state.kind,expanded:false))
        }
        let fit = SpatialDockRailLayout.fitRail(values,availableWidth:availableWidth,
                                                       activitySlots:act,activityExpansion:expansion)
        tileSide=fit.iconSide
        let ids = Set(fit.shown.map(\.id))
        if !animatedMembership, shown.map(\.id) != fit.shown.map(\.id) { flushRetiredTiles() }
        for id in Set(tiles.keys).subtracting(ids) {
            guard let tile = tiles.removeValue(forKey:id) else { continue }
            if animatedMembership && !FinderMotion.shouldReduceMotion {
                tile.leaveScope()
                let work = DispatchWorkItem { [weak self, weak tile] in
                    guard let self, let tile, self.retiredTiles[id]?.0 === tile else { return }
                    self.retiredTiles.removeValue(forKey: id)
                    tile.releaseResources()
                }
                retiredTiles[id] = (tile,work)
                DispatchQueue.main.asyncAfter(deadline:.now()+SpatialDockScopeMotion.departure+0.02,execute:work)
            } else { tile.releaseResources() }
        }
        shown = fit.shown
        updateSlots()
        if let id=hoveredNameID,!shown.contains(where:{$0.id==id}) {hideHoverName()}
        for item in shown {
            let label = item.group == nil ? item.displayTitle : "\(item.displayTitle) · \(item.entryCount) " +
                (item.isFullscreen ? L("个空间", "Spaces") : L("个窗口", "windows"))
            if let (tile, cleanup) = retiredTiles.removeValue(forKey: item.id) {
                cleanup.cancel()
                tile.returnToScope()
                tile.invoked = { [weak self] in self?.invoke(item.id, menu: false) }
                tiles[item.id] = tile
            }
            if tiles[item.id] == nil {
                let fallback = item.id == .trash ? "trash" : item.pin?.kind == .folder ? "folder.fill" : item.pin?.kind == .file ? "doc" : "app"
                let artwork = icon(item) ?? SpatialDockIconRaster.fallbackSymbol(fallback)
                let tile = SpatialDockTile(image:artwork,title:label)
                tile.invoked = { [weak self] in self?.invoke(item.id,menu:false) }
                tiles[item.id] = tile
                iconHost.addSubview(tile.indicator); iconHost.addSubview(tile)
            }
            if item.id == .trash || item.pin?.kind == .folder { tiles[item.id]?.updatePicture(icon(item)) }
            tiles[item.id]?.updateLabel(label)
            tiles[item.id]?.updateIndicator(item.indicator)
            tiles[item.id]?.updateAttention(item.requestsAttention)
            tiles[item.id]?.updateBadge(item.notificationBadge)
        }
        return max(1,desiredWidth(availableWidth:availableWidth))
    }

    /// Native badge labels are updated in place on all extant tiles. A
    /// polling notification change must never recalculate rail geometry.
    func updateNativeBadges(_ snapshot: SpatialDockNativeTileSnapshot,
                           applications: [SpatialDockAppDescriptor]) {
        items = SpatialDockBadgePolicy.project(items, applications: applications, snapshot: snapshot)
        shown = SpatialDockBadgePolicy.project(shown, applications: applications, snapshot: snapshot)
        for item in shown { tiles[item.id]?.updateBadge(item.notificationBadge) }
    }

    #if DEBUG
    func nativeBadgeTileForTesting(_ id: SpatialDockRailID) ->
        (identity: ObjectIdentifier, label: String?, frame: CGRect?, artworkChild: Bool, rasterCount: Int, accessibilityLabel: String?)? {
        guard let tile = tiles[id] else { return nil }
        return (ObjectIdentifier(tile), tile.nativeBadgeForTesting, tile.nativeBadgeFrameForTesting,
                tile.nativeBadgeIsArtworkChildForTesting, tile.nativeBadgeRasterCount, tile.accessibilityLabel())
    }
    func setNativeBadgeContrastForTesting(_ enabled: Bool) {
        for tile in tiles.values { tile.refreshNativeBadgeContrast(override:enabled) }
    }
    func nativeBadgeFixtureModelFrameForTesting(_ id: SpatialDockRailID) -> CGRect? {
        tiles[id]?.layer?.frame
    }
    func setNativeBadgeFixturePointerForTesting(_ x: CGFloat?) {
        magnifying = x != nil
        pointerX = x
        settle(immediate: true)
    }
    #endif

    /// Artwork-only state change: preserve the actual button, its transform,
    /// hit area, hover state, accessibility focus and neighboring glass.
    func updateTrashPicture(_ picture: CGImage?) {
        tiles[.trash]?.updatePicture(picture)
    }

    /// Artwork-only async icon swap: updates existing tiles in place when
    /// background icon resolution completes without recalculating rail geometry.
    func updateTilePictures(_ resolver: (SpatialDockRailItem) -> CGImage?) {
        for item in shown {
            if let picture = resolver(item) {
                tiles[item.id]?.updatePicture(picture)
            }
        }
    }

    #if DEBUG
    func attentionTileForTesting(_ id:SpatialDockRailID)->(ObjectIdentifier,Bool,String?,Int)? {
        guard let tile=tiles[id] else{return nil}
        return (ObjectIdentifier(tile),tile.attentionMotionRunning,tile.accessibilityLabel(),tile.attentionAnimationStarts)
    }
    func freezeAttentionArtworkForTesting(_ id:SpatialDockRailID) { tiles[id]?.freezeAttentionArtworkForTesting() }
    func attentionGeometryForTesting(_ id:SpatialDockRailID) -> (keyframes:[CGFloat], base:CGRect, peakHit:CGRect, currentArtworkY:CGFloat, currentHit:CGRect)? {
        tiles[id]?.attentionGeometryForTesting()
    }
    var trashTileIdentityForTesting: ObjectIdentifier? { tiles[.trash].map(ObjectIdentifier.init) }
    var trashPictureForTesting: CGImage? { tiles[.trash]?.currentPicture }
    func indicatorStyleForTesting(_ id:SpatialDockRailID)->(radius:CGFloat,fillAlpha:CGFloat,borderWidth:CGFloat,label:String?)? {
        guard let tile=tiles[id],let layer=tile.indicator.layer else{return nil}
        return (layer.cornerRadius,layer.backgroundColor?.alpha ?? 0,layer.borderWidth,tile.accessibilityLabel())
    }
    #endif

    override func layout() {
        super.layout()
        if iconHost.frame.width != bounds.width { stopEdgeScroll() }
        iconHost.frame = bounds
        settle(immediate:true)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopEdgeScroll()
    }

    override func viewDidHide() {
        super.viewDidHide()
        stopEdgeScroll()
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
        stopEdgeScroll()
        if mediaPill?.isScrubbing == true { return }
        if let window {
            let point=convert(window.convertPoint(fromScreen:NSEvent.mouseLocation),from:nil)
            if bounds.contains(point), visibleGlassFrame.contains(point) || item(at:point) != nil { return }
        }
        if collapseWork != nil {
            nextPointerMove = { [weak self] in self?.retract() }
        } else { retract() }
    }

    private func move(_ event:NSEvent) {
        guard let window else { return }
        let screenPoint = window.convertPoint(toScreen: event.locationInWindow)
        if collapseWork != nil {
            nextPointerMove = { [weak self] in self?.move(to: screenPoint) }
        } else { move(to: screenPoint) }
    }

    private func move(to screenPoint: NSPoint) {
        guard let window else { return }
        let trace=motionTraceStart()
        defer {motionTraceEnd("move.total",trace)}
        var point = convert(window.convertPoint(fromScreen: screenPoint), from: nil)
        // Hit-test while the original presentation is still on screen. Widening
        // the panel for magnification changes its local coordinate origin.
        let edgeStart=motionTraceStart()
        let edgeHandled=updateEdgeHover(at: point)
        motionTraceEnd("move.edge",edgeStart)
        if edgeHandled { return }
        let hitStart=motionTraceStart()
        let hoveredBeforeLayout=item(at:point)
        motionTraceEnd("move.hit",hitStart)
        defer { let hoverStart=motionTraceStart();updateHoverName(for: hoveredBeforeLayout);motionTraceEnd("move.hover",hoverStart) }
        let candidate=activities.first{state in frame(for:state.kind)?.insetBy(dx:-5,dy:-5).contains(point)==true}?.kind
        mediaPill?.hover(at: candidate == .music ? presentedHostPoint(point) : nil)
        if let candidate {
            // Intentional dwell; crossing an activity during an icon sweep
            // does not resize the window. At most one expanded at a time.
            if activityHoverKind != candidate {
                activityHoverWork?.cancel();activityHoverWork=nil;activityHoverKind=candidate
            }
            if candidate == .music, expandedActivity != .music, mediaPill?.overCompactControl(at: presentedHostPoint(point)) == true {
                activityHoverWork?.cancel(); activityHoverWork = nil
                if down == nil, magnifying || expandedActivity != nil || retreatWork != nil,
                   let frame = frame(for:.music) {
                    // Keep the button under the pointer while the neighboring
                    // icon or activity returns to its resting size.
                    compactPlayerOffset = frame.midX - bounds.midX
                    retreatWork?.cancel()
                    retreatWork = nil
                    magnifying = false
                    pointerX = nil
                    expandedForRetreat = true
                    setExpandedActivity(nil)
                    settle(immediate: false)
                }
                return
            }
            if expandedActivity != candidate && activityHoverWork==nil {
                let work=DispatchWorkItem{[weak self] in
                    guard let self,self.activityHoverKind==candidate else{return}
                    self.activityHoverWork=nil
                    guard self.down == nil, self.activities.contains(where:{$0.kind==candidate}) else{return}
                    self.retreatWork?.cancel()
                    self.retreatWork = nil
                    self.pointerX = nil
                    self.compactPlayerOffset = nil
                    self.magnifying = false
                    self.expandedForRetreat = false
                    self.setExpandedActivity(candidate);self.settle(immediate:false)
                }
                activityHoverWork=work;DispatchQueue.main.asyncAfter(deadline:.now()+0.13,execute:work)
            }
            return
        }
        compactPlayerOffset = nil
        activityHoverWork?.cancel();activityHoverWork=nil;activityHoverKind=nil
        if expandedActivity != nil {
            // Give the collapse and the neighboring icon a single end
            // geometry. Two consecutive settles would send the icons home
            // in 85 ms while the wider activity is still shrinking.
            if !FinderMotion.shouldReduceMotion, bounds.contains(point),
               visibleGlassFrame.insetBy(dx: -3, dy: -2).contains(point) {
                retreatWork?.cancel()
                retreatWork = nil
                expandedForRetreat = false
                magnifying = true
                keepsMagnifiedCanvas=true
                pointerX = point.x
            }
            setExpandedActivity(nil)
            if magnifying { finishCollapse() }
            return
        }
        if FinderMotion.shouldReduceMotion {
            if magnifying { retractIcons(immediate:true) }
            return
        }
        // At the physical width limit, hovering a rail edge traverses
        // the actual icons. Do not magnify beyond the available viewport.
        if scrollLimit > 0.5 {
            if magnifying { retractIcons(immediate:true) }
            return
        }
        let wasMagnifying = magnifying
        if !magnifying && bounds.contains(point) && point.y<=SpatialDockMagnification.baseHeight {
            guard visibleGlassFrame.insetBy(dx:-3,dy:-2).contains(point) || hoveredBeforeLayout != nil else { return }
            retreatWork?.cancel(); retreatWork=nil
            let alreadyExpanded=expandedForRetreat || keepsMagnifiedCanvas
            expandedForRetreat=false; magnifying=true; keepsMagnifiedCanvas=true; pointerX=nil
            if !alreadyExpanded { magnificationChanged?() }
            point=convert(window.convertPoint(fromScreen:screenPoint),from:nil)
        }
        if !magnifying && expandedForRetreat && point.y>SpatialDockMagnification.baseHeight { retractIcons(immediate:true); return }
        guard magnifying else { return }
        if !bounds.contains(point) || (!visibleGlassFrame.insetBy(dx:-3,dy:-2).contains(point) && item(at:point)==nil) {
            retractIcons(); return
        }
        if point.y>SpatialDockMagnification.baseHeight,let id=item(at:point),
           let placement=SpatialDockRailLayout.placements(slots,width:bounds.width,pointer:nil,reduced:true).first(where:{$0.id==id}) {
            pointerX=placement.baseCenter
        } else { pointerX=point.x }
        // 首次进入 Dock 放大时走短时弹簧起跳；已处于放大态的连续横向扫动直接实时插值跟随，消除逐像素重启 85ms 动画的粘滞感。
        settle(immediate: wasMagnifying)
    }

    /// Convert presented icon geometry out of the translated host. Its
    /// NSView bounds also move, so AppKit accessibility conversions remain
    /// consistent with the actual viewport and no control identity changes.
    private var presentedEdgeTranslation: CGFloat {
        // An offscreen fixture cannot rely on a WindowServer presentation
        // layer; its submitted model geometry is exactly the frame sampled.
        if isManualEdgeClock { return iconHost.bounds.minX }
        return iconHost.layer?.presentation()?.bounds.minX ?? iconHost.bounds.minX
    }

    private func viewportRect(_ rect: CGRect) -> CGRect {
        rect.offsetBy(dx: -presentedEdgeTranslation, dy: 0)
    }

    private func presentedHostPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x:point.x+presentedEdgeTranslation,y:point.y)
    }

    private func cancelEdgeScrollDriver() {
        edgeScrollGeneration &+= 1
        edgeScrollWork?.cancel(); edgeScrollWork=nil
        if #available(macOS 14.0, *), let link = edgeScrollDisplayLink as? CADisplayLink {
            link.invalidate()
        }
        edgeScrollDisplayLink=nil
        #if DEBUG
        manualEdgeDriving=false
        #endif
        edgeScrollTimer?.invalidate(); edgeScrollTimer=nil
        if let window=edgeScrollWindow {
            let center=NotificationCenter.default
            for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didChangeScreenNotification,
                         NSWindow.didMiniaturizeNotification, NSWindow.willCloseNotification] {
                center.removeObserver(self,name:name,object:window)
            }
        }
        edgeScrollWindow=nil
        edgeScrollSawVisible=false
        edgeScrollPoint=nil; lastEdgeScrollTime=nil
    }

    fileprivate func stopEdgeScroll(preservePresentedOffset: Bool = true) {
        let translation=iconHost.bounds.minX
        guard edgeScrollPoint != nil || edgeScrollInFlight || translation != 0 else { return }
        if preservePresentedOffset,translation != 0 {
            // A press is resolved against what the user sees, not a frame
            // that was submitted for the next display refresh.
            railScrollOffset += presentedEdgeTranslation-translation
        }
        cancelEdgeScrollDriver()
        // Rebase real child frames exactly once after a run. Other operations
        // (hover expansion, a menu, drag, membership animation) can then keep
        // using their usual viewport coordinates, with no offset jump.
        if translation != 0 { settle(immediate:true) }
    }

    @objc private func edgeScrollWindowChanged(_ note: Notification) {
        guard let window=edgeScrollWindow else { stopEdgeScroll(); return }
        if note.name != NSWindow.didChangeOcclusionStateNotification ||
            !window.isVisible || !window.occlusionState.contains(.visible) {
            stopEdgeScroll()
        } else {
            edgeScrollSawVisible=true
        }
    }

    private func edgeClockWindowAvailable(_ window: NSWindow) -> Bool {
        isManualEdgeClock || (window.isVisible && window.screen != nil)
    }

    @discardableResult
    private func updateEdgeHover(at point: CGPoint) -> Bool {
        guard let window,edgeClockWindowAvailable(window),!window.ignoresMouseEvents,!isHiddenOrHasHiddenAncestor,
              down == nil, draggedPin == nil, draggedActivity == nil, mediaPill?.isScrubbing != true,
              SpatialDockRailLayout.edgeScrollVelocity(pointer:point,width:bounds.width,offset:railScrollOffset,limit:scrollLimit) != 0 else {
            stopEdgeScroll(); return false
        }
        edgeScrollPoint=point
        guard !edgeScrollInFlight else { return true }
        hideHoverName()
        hoverService.endSpatialHover(owner:self,immediately:true)
        activityHoverWork?.cancel(); activityHoverWork=nil; activityHoverKind=nil
        mediaPill?.hover(at:nil)
        edgeScrollWindow=window
        edgeScrollSawVisible=window.occlusionState.contains(.visible)
        if !isManualEdgeClock {
            for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didChangeScreenNotification,
                         NSWindow.didMiniaturizeNotification, NSWindow.willCloseNotification] {
                NotificationCenter.default.addObserver(self, selector:#selector(edgeScrollWindowChanged(_:)),name:name,object:window)
            }
        }
        edgeScrollGeneration &+= 1
        let generation=edgeScrollGeneration
        let work=DispatchWorkItem { [weak self] in
            guard let self,self.edgeScrollGeneration==generation else{return}
            self.edgeScrollWork=nil
            self.beginEdgeScroll()
        }
        edgeScrollWork=work
        if !isManualEdgeClock { DispatchQueue.main.asyncAfter(deadline:.now()+0.16,execute:work) }
        return true
    }

    private func canDriveEdgeScroll() -> Bool {
        guard let window,window===edgeScrollWindow,edgeClockWindowAvailable(window),
              !window.ignoresMouseEvents,!isHiddenOrHasHiddenAncestor,
              down==nil,draggedPin==nil,draggedActivity==nil,
              mediaPill?.isScrubbing != true,let point=edgeScrollPoint else { return false }
        // A nonactivating panel can receive hover events while WindowServer
        // reports no visible occlusion bit (notably across Spaces). Trust the
        // actual event to start; once WindowServer confirms visibility, stop
        // at a subsequent loss of that state. An occlusion notification also
        // cancels independently, as do mouseExited and explicit panel hides.
        if !isManualEdgeClock {
            if window.occlusionState.contains(.visible) { edgeScrollSawVisible=true }
            else if edgeScrollSawVisible { return false }
        }
        return SpatialDockRailLayout.edgeScrollVelocity(pointer:point,width:bounds.width,
                offset:railScrollOffset,limit:scrollLimit) != 0
    }

    private func beginEdgeScroll() {
        guard canDriveEdgeScroll() else { stopEdgeScroll(); return }
        lastEdgeScrollTime=nil
        #if DEBUG
        if manualEdgeClock {
            manualEdgeDriving=true
            return
        }
        #endif
        let target=SpatialDockEdgeFrameTarget(owner:self)
        if #available(macOS 14.0, *),let screen=window?.screen {
            // A view/window display link pauses when orderOut hides the
            // view, before a final callback can invalidate it. A screen link
            // lasts only for this active gesture; the next refresh cancels
            // immediately if the window is hidden or detached. Screen-change
            // notifications also cancel rather than using the old cadence.
            let link=screen.displayLink(target:target,selector:#selector(SpatialDockEdgeFrameTarget.displayFrame(_:)))
            let maximum=Float(min(120,max(1,screen.maximumFramesPerSecond)))
            // Prefer the display's native rate, but permit ProMotion to
            // adapt. Scroll velocity is points per second, not per callback.
            link.preferredFrameRateRange=CAFrameRateRange(minimum:min(60,maximum),maximum:maximum,preferred:maximum)
            edgeScrollDisplayLink=link
            link.add(to:.main,forMode:.common)
        } else {
            // Pre-macOS 14 has no NSView displayLink. A repeating run-loop
            // timer integrates elapsed time, never schedules after settle.
            let timer=Timer(timeInterval:1.0/60.0,target:target,
                            selector:#selector(SpatialDockEdgeFrameTarget.timerFrame(_:)),userInfo:nil,repeats:true)
            edgeScrollTimer=timer
            RunLoop.main.add(timer,forMode:.common)
        }
    }

    fileprivate func stepEdgeScroll(timestamp: CFTimeInterval, interval: CFTimeInterval) {
        guard canDriveEdgeScroll(),let point=edgeScrollPoint else { stopEdgeScroll();return }
        let limit=scrollLimit
        let speed=SpatialDockRailLayout.edgeScrollVelocity(pointer:point,width:bounds.width,offset:railScrollOffset,limit:limit)
        // When a stall occurs, never jump to repay all lost motion. At
        // 60/120Hz a healthy interval integrates the exact display time.
        let firstInterval=min(1.0/30.0,max(1.0/240.0,interval))
        let dt=min(0.05,max(0,timestamp-(lastEdgeScrollTime ?? (timestamp-firstInterval))))
        lastEdgeScrollTime=timestamp
        var next=min(limit,max(0,railScrollOffset+speed*dt))
        if speed<0,next<0.5 { next=0 }
        if speed>0,limit-next<0.5 { next=limit }
        let delta=next-railScrollOffset
        guard delta != 0 else {return}
        railScrollOffset=next

        // Dense rail geometry (slot sizes, separations, activity layout and
        // full-width glass) is invariant during a pure translation. Scroll
        // the single AppKit host's bounds instead of reassigning 60+ tile
        // frames and running the media/pressure layout on every display tick.
        CATransaction.begin(); CATransaction.setDisableActions(true)
        iconHost.setBoundsOrigin(CGPoint(x:iconHost.bounds.minX+delta,y:0))
        if iconHost.layer?.mask === railEdgeMask { railEdgeMask.frame=iconHost.bounds }
        CATransaction.commit()
        updateScrollEdges(limit:limit)
        if next==0 || next==limit { stopEdgeScroll(preservePresentedOffset:false) }
    }

    override func scrollWheel(with event: NSEvent) {
        guard scrollLimit > 0.5, down == nil, mediaPill?.isScrubbing != true else { super.scrollWheel(with:event); return }
        let delta=abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
        guard delta != 0 else { return }
        stopEdgeScroll(); hideHoverName()
        hoverService.endSpatialHover(owner:self,immediately:true)
        activityHoverWork?.cancel(); activityHoverWork=nil; activityHoverKind=nil
        railScrollOffset=min(scrollLimit,max(0,railScrollOffset-delta*(event.hasPreciseScrollingDeltas ? 1 : 12)))
        settle(immediate:true)
    }

    /// The first neighboring icon already animates towards the pointer.
    /// Coalesce further motion until its neighbors clear the shrinking slot.
    /// Clicks continue to use presentation frames throughout the animation.
    private func finishCollapse() {
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let move = self.nextPointerMove
            self.cancelCollapse()
            if self.down == nil { move?() }
        }
        collapseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + SpatialDockPillMotion.duration, execute: work)
    }

    private func cancelCollapse() {
        collapseWork?.cancel()
        collapseWork = nil
        nextPointerMove = nil
    }

    private func updateHoverName(for hovered:SpatialDockRailID?) {
        guard !edgeScrollInFlight,down==nil,let id=hovered,id.activityKind == nil,
              tiles[id] != nil,let entry=shown.first(where:{$0.id==id}),
              let window,acceptsHover(in:window) else {
            hoverService.endSpatialHover(owner:self)
            hideHoverName();return
        }
        // The hover chooser is app-wide. A click chooses the exact window;
        // dragging remains limited to a positively scoped local window.
        if let displayID=hoverDisplayID ?? window.screen.flatMap(SpatialDockController.displayID),
           hoverService.offerSpatialHover(owner:self,entry:entry,displayID:displayID,
               runningPID:{[weak self] in entry.runningElsewhere ? self?.hoverPIDResolver?(entry) : nil},
               fullscreenReveal:fullscreenLayout,anchor:{[weak self] in
               guard let self,let tile=self.tiles[id],let window=self.window,self.acceptsHover(in:window) else{return nil}
               return window.convertToScreen(self.convert(self.viewportRect(tile.visibleFrame),to:nil))
           },fallbackName:{[weak self] in self?.updateHoverName(for:id)}) {
            hideHoverName();return
        }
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
            guard let self,self.hoveredNameID==id else{return}
            self.hoverNameWork=nil
            self.presentCurrentHoverName(for:id)
        }
        hoverNameWork=work
        DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:work)
    }

    private func presentCurrentHoverName(for id:SpatialDockRailID) {
        guard hoveredNameID==id,!edgeScrollInFlight,down==nil,
              let current=shown.first(where:{$0.id==id}),let tile=tiles[id],
              let window,let screen=window.screen,window.isVisible,!window.ignoresMouseEvents else {
            hideHoverName();return
        }
        if hoverName==nil {hoverName=SpatialDockHoverName()}
        let anchor=window.convertToScreen(convert(viewportRect(tile.visibleFrame),to:nil))
        let status=hoverStatusResolver?(current) ?? (current.nativeBackgroundRunning ? .background : nil)
        hoverName?.present(title:current.displayTitle,subtitle:status?.subtitle,
                           anchor:anchor,screen:screen,appearance:window.effectiveAppearance)
    }

    /// Called only when authoritative rail/native runtime state changes.
    /// Updating a visible bubble must not reset its hover dwell or recreate it.
    func refreshVisibleHoverStatus() {
        guard hoverName?.isVisible == true, let id=hoveredNameID else{return}
        presentCurrentHoverName(for:id)
    }

    func hideHoverName() {
        hoverNameWork?.cancel();hoverNameWork=nil;hoveredNameID=nil
        hoverName?.hide()
    }
    var visibleHoverTitle:String? {hoverName?.title}
    var visibleHoverSubtitle:String? {hoverName?.subtitle}
    #if DEBUG
    var visibleHoverWindowNumberForTesting:Int? {hoverName?.isVisible == true ? hoverName?.windowNumberForTesting:nil}
    var visibleHoverLabelFramesForTesting:(CGRect,CGRect?)? {hoverName?.isVisible == true ? hoverName?.labelFramesForTesting:nil}
    #endif
    var visibleHoverFrame:NSRect? {hoverName?.isVisible==true ? hoverName?.frame:nil}

    private func retract(immediate:Bool=false) {
        stopEdgeScroll()
        cancelCollapse()
        hoverService.endSpatialHover(owner:self)
        mediaPill?.cancelInteraction()
        hideHoverName()
        activityHoverWork?.cancel();activityHoverWork=nil;activityHoverKind=nil
        if expandedActivity != nil {setExpandedActivity(nil)}
        retractIcons(immediate:immediate)
    }
    private func retractIcons(immediate:Bool=false) {
        compactPlayerOffset = nil
        pointerX=nil; down=nil
        guard magnifying || expandedForRetreat || keepsMagnifiedCanvas else { settle(immediate:false); return }
        magnifying=false; retreatWork?.cancel()
        if immediate || FinderMotion.shouldReduceMotion {
            expandedForRetreat=false; keepsMagnifiedCanvas=false; retreatWork=nil
            magnificationChanged?(); settle(immediate:true); return
        }
        expandedForRetreat=true; settle(immediate:false)
        let work=DispatchWorkItem { [weak self] in
            guard let self,!self.magnifying else { return }
            self.expandedForRetreat=false; self.keepsMagnifiedCanvas=false; self.retreatWork=nil
            self.magnificationChanged?(); self.settle(immediate:true)
        }
        retreatWork=work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.1,execute:work)
    }

    func settle(immediate:Bool) {
        let trace=motionTraceStart()
        CATransaction.begin();CATransaction.setDisableActions(true)
        defer {CATransaction.commit();motionTraceEnd("settle.total",trace)}
        let reduced = FinderMotion.shouldReduceMotion
        let immediate = immediate || reduced
        let limit = scrollLimit
        railScrollOffset = max(0,min(limit,railScrollOffset))
        if limit<=0.5,edgeScrollInFlight { cancelEdgeScrollDriver() }
        if iconHost.bounds.minX != 0 {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            iconHost.setBoundsOrigin(.zero)
            if iconHost.layer?.mask === railEdgeMask { railEdgeMask.frame=iconHost.bounds }
            CATransaction.commit()
        }
        // Only a genuinely scrollable rail clips horizontally. Normal icons
        // retain their existing free upward magnification outside the glass.
        updateScrollEdges(limit:limit)
        let placementsStart=motionTraceStart()
        let placements = SpatialDockRailLayout.viewportPlacements(slots, width: bounds.width,
            offset: railScrollOffset, pointer: magnifying ? pointerX : nil, reduced: reduced,
            playerAnchor: compactPlayerOffset.map { bounds.midX + $0 }, preserveEdgePadding: fullscreenLayout)
        motionTraceEnd("settle.placements",placementsStart)
        let glassStart=motionTraceStart()
        updateGlass(SpatialDockRailLayout.glassFrame(placements,width:bounds.width),immediate:immediate)
        motionTraceEnd("settle.glass",glassStart)
        let tileStart=motionTraceStart()
        for p in placements {
            if let kind=p.id.activityKind {
                if kind == .music,let mediaPill {mediaPill.place(baseCenter:p.baseCenter,center:p.center,width:p.width,immediate:immediate)}
                else {activityPills[kind]?.place(baseCenter:p.baseCenter,center:p.center,width:p.width,immediate:immediate)}
            } else {
                let size = (p.width / max(1,p.scale)).rounded()
                let bottom = (SpatialDockMagnification.baseHeight-size)/2
                let base=CGPoint(x:p.baseCenter,y:bottom+size/2)
                let scale=p.scale*(down?.0==p.id ? 0.94:1)
                tiles[p.id]?.place(baseCenter:base,center:CGPoint(x:p.center,y:bottom+size*scale/2),
                                  baseSide:size,scale:scale,immediate:immediate)
            }
        }
        motionTraceEnd("settle.tiles",tileStart)
        while separators.count>separatorIndices.count { separators.removeLast().removeFromSuperlayer() }
        while separators.count<separatorIndices.count {
            let line=CALayer(); line.backgroundColor=NSColor.labelColor.withAlphaComponent(0.22).cgColor
            iconHost.layer?.insertSublayer(line,at:0); separators.append(line)
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (line,i) in zip(separators,separatorIndices) {
            let left = placements[i-1], right = placements[i]
            let x = (left.center + left.width/2 + right.center - right.width/2) / 2
            let inset:CGFloat=8
            let next=CGRect(x:x-0.375,y:inset,width:0.75,height:SpatialDockMagnification.baseHeight-2*inset)
            guard line.frame != next else { continue }
            let old = !immediate && line.bounds.width > 0 ? line.presentation()?.position.x : nil
            line.removeAnimation(forKey: "dock.morph.position.x")
            line.removeAnimation(forKey: "dock.separatorMove")
            line.frame = next
            if let old, abs(old - x) > 0.3 {
                let animation = CABasicAnimation(keyPath: "position.x")
                animation.fromValue = old
                animation.toValue = x
                animation.duration = 0.085
                animation.timingFunction = FinderMotion.Timing.easeOut
                line.add(animation, forKey: "dock.separatorMove")
            }
        }
        CATransaction.commit()
    }

    /// A tiny fade on the clipped edge hints that the rail continues.
    /// It is part of the real icon surface, not a button or another menu.
    private func updateScrollEdges(limit: CGFloat) {
        let scrollable=limit > 0.5
        let left=scrollable && railScrollOffset > 0.5
        let right=scrollable && railScrollOffset < limit-0.5
        guard lastEdgeMask != bounds || lastEdgeMaskSides != (left,right) else { return }
        lastEdgeMask=bounds;lastEdgeMaskSides=(left,right)
        CATransaction.begin();CATransaction.setDisableActions(true)
        defer {CATransaction.commit()}
        iconHost.layer?.masksToBounds=scrollable
        if #available(macOS 14.0, *) { iconHost.clipsToBounds=scrollable }
        guard left || right, bounds.width > 0 else {iconHost.layer?.mask=nil;return}
        let edge=min(0.2,30/bounds.width)
        let opaque=NSColor.black.cgColor,clear=NSColor.clear.cgColor
        railEdgeMask.frame=iconHost.bounds
        railEdgeMask.colors=[left ? clear:opaque,opaque,opaque,right ? clear:opaque]
        railEdgeMask.locations=[0,NSNumber(value:Double(edge)),NSNumber(value:Double(1-edge)),1]
        iconHost.layer?.mask=railEdgeMask
    }

    private func updateGlass(_ target:CGRect,immediate:Bool) {
        guard let layer=glass.layer,bounds.width>0 else { return }
        let hostChanged=abs(glassHostWidth-bounds.width)>0.5
        if !hostChanged,abs(glassTarget.minX-target.minX)<0.65 && abs(glassTarget.width-target.width)<0.65 { return }
        let old=layer.presentation()?.transform ?? layer.transform
        layer.removeAnimation(forKey: "dock.glassMorph")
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
            let motion = CASpringAnimation(keyPath: "transform")
            motion.fromValue = NSValue(caTransform3D: old)
            motion.toValue = NSValue(caTransform3D: transform)
            motion.mass = 0.85
            motion.stiffness = 420
            motion.damping = 30
            motion.duration = min(0.24, motion.settlingDuration)
            layer.add(motion, forKey: "spatialDock.glassWidth")
        }
    }

    var separatorPositions: [CGFloat] {
        let origin=presentedEdgeTranslation
        return separators.map { ($0.presentation()?.position.x ?? $0.position.x)-origin }
    }
    func animateRail(from oldGlass: CGRect, separators oldSeparators: [CGFloat], offset: CGFloat,
                     movement: SpatialDockDesktopMovement? = nil, reflectOnScope: Bool = true) {
        guard let layer = glass.layer, oldGlass.width > 1, glassHostWidth > 0, !FinderMotion.shouldReduceMotion else { return }
        let shift = oldGlass.minX + offset + layer.anchorPoint.x * (oldGlass.width - glassHostWidth)
        let start = CATransform3DScale(CATransform3DMakeTranslation(shift, 0, 0), oldGlass.width / glassHostWidth, 1, 1)
        let motion = CABasicAnimation(keyPath: "transform")
        motion.fromValue = NSValue(caTransform3D: start)
        motion.toValue = NSValue(caTransform3D: layer.transform)
        motion.duration = movement == nil ? SpatialDockPillMotion.duration : SpatialDockScopeMotion.duration
        motion.timingFunction = SpatialDockPillMotion.timing
        layer.add(motion, forKey: "dock.glassMorph")
        if let movement, reflectOnScope { SpatialDockScopeMotion.reflect(on: layer, movement: movement) }
        // Match from the trailing edge. A section of unpinned apps can enter
        // or leave without replacing the separator next to the Trash.
        for (line, oldX) in zip(separators.reversed(), oldSeparators.reversed()) {
            SpatialDockPillMotion.animate(line, "position.x", from: oldX + offset, to: line.position.x, duration: motion.duration)
        }
    }

    private func item(at point:NSPoint, tolerance:CGFloat = 3)->SpatialDockRailID? {
        guard bounds.contains(point) else { return nil }
        if let kind=activities.first(where:{frame(for:$0.kind)?.contains(point)==true})?.kind {return .slot(for:kind)}
        var best: SpatialDockRailID?
        var distance = CGFloat.greatestFiniteMagnitude
        let origin=presentedEdgeTranslation
        for item in shown {
            guard let tile=tiles[item.id] else {continue}
            let rect=tile.hitFrame.offsetBy(dx:-origin,dy:0)
            guard rect.insetBy(dx: -tolerance, dy: -tolerance).contains(point) else { continue }
            let delta = abs(rect.midX - point.x)
            if delta < distance { distance = delta; best = item.id }
        }
        return best
    }
    /// A queued responder event can outlive the native panel's input policy.
    /// Never arm a press during a scope/membership transition; otherwise its
    /// later mouse-up can hit the reused tile in a different accepted Space.
    private func acceptPointerEvent()->Bool {
        guard window?.ignoresMouseEvents != true else {
            down=nil
            mediaPill?.cancelInteraction()
            return false
        }
        return true
    }
    override func mouseDown(with event:NSEvent) {
        guard acceptPointerEvent() else {
            DebugLog.info("SpatialDock","railClickRejected stage=press reason=inputGate");return
        }
        down=nil
        stopEdgeScroll()
        hoverService.endSpatialHover(owner:self,immediately:true)
        if event.modifierFlags.contains(.control) {rightMouseDown(with:event);return}
        hideHoverName()
        let point=convert(event.locationInWindow,from:nil)
        if let id=item(at:point) {
            let pid = shown.first(where:{$0.id==id})?.appPID ?? 0
            DebugLog.info("SpatialDock","railClickPress pid=\(pid)")
            down=(id,point)
            if id == .music {
                activityHoverWork?.cancel(); activityHoverWork = nil
                mediaPill?.beginPress(at: presentedHostPoint(point))
            } else { settle(immediate:false) }
        }
    }
    override func mouseDragged(with event:NSEvent) {
        guard acceptPointerEvent() else { return }
        let point=convert(event.locationInWindow,from:nil)
        if let mediaPill, mediaPill.isScrubbing { mediaPill.updateScrub(at: presentedHostPoint(point)); return }
        if let start=down,hypot(point.x-start.1.x,point.y-start.1.y)>7 {
            down=nil
            if start.0 == .music { mediaPill?.cancelInteraction() }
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
        guard acceptPointerEvent() else {
            DebugLog.info("SpatialDock","railClickRejected stage=release reason=inputGate");return
        }
        let point=convert(event.locationInWindow,from:nil)
        let selected=down
        // Resolve the release against what was actually visible at mouse-up,
        // before retargeting the presentation transforms.
        let released=item(at:point)
        down=nil; settle(immediate:false)
        if selected?.0 == .music, let mediaPill, mediaPill.endPress(at: presentedHostPoint(point)) {
            if !bounds.contains(point) { retract() }
            return
        }
        guard let selected else {
            if released != nil { DebugLog.info("SpatialDock","railClickRejected stage=release reason=missingPress") }
            return
        }
        guard hypot(point.x-selected.1.x,point.y-selected.1.y)<=7,released==selected.0 else {
            DebugLog.info("SpatialDock","railClickRejected stage=release reason=dragOrHitChanged");return
        }
        if let kind=selected.0.activityKind {
            _ = performActivityOpen(kind)
        } else {invoke(selected.0,menu:false)}
    }
    private func performActivityOpen(_ kind:SpatialDockActivityKind)->Bool {
        guard window?.ignoresMouseEvents != true, activities.contains(where:{$0.kind==kind}),let activityOpen else{return false}
        activityOpen(kind)
        return true
    }
    override func rightMouseDown(with event:NSEvent) {
        guard acceptPointerEvent() else { return }
        stopEdgeScroll()
        hoverService.endSpatialHover(owner:self,immediately:true)
        hideHoverName()
        let point=convert(event.locationInWindow,from:nil)
        // A right-click in visible space between icons belongs to the Dock,
        // not the adjacent app's forgiving left-click target.
        if let id=item(at:point,tolerance:0) {
            if let kind=id.activityKind,let rect=frame(for:kind) {activityMenu?(kind,NSPoint(x:rect.midX,y:max(SpatialDockMagnification.baseHeight,rect.maxY)))}
            else {invoke(id,menu:true)}
        } else if visibleGlassFrame.contains(point) {activityMenu?(nil,NSPoint(x:point.x,y:SpatialDockMagnification.baseHeight))}

    }
    /// Resolve the current presentation rect, not a click-time local point:
    /// async menu payload discovery can outlive a rail resize or magnification.
    func contextMenuAnchor(for id: SpatialDockRailID) -> NSPoint? {
        let rect: CGRect?
        if let kind = id.activityKind {
            rect = frame(for: kind)
        } else {
            rect = tiles[id].map { viewportRect($0.visibleFrame) }
        }
        guard let rect, bounds.intersects(rect) else { return nil }
        return NSPoint(x: max(0,min(bounds.width,rect.midX)), y: max(SpatialDockMagnification.baseHeight, rect.maxY))
    }

    private func invoke(_ id:SpatialDockRailID,menu:Bool) {
        guard window?.ignoresMouseEvents != true else { return }
        stopEdgeScroll()
        guard tiles[id] != nil, let item=items.first(where:{$0.id==id}) else { return }
        // Accessibility activation of an offscreen real tile reveals it first.
        if scrollLimit > 0.5, let rect=tiles[id]?.visibleFrame, !bounds.contains(rect) {
            railScrollOffset = min(scrollLimit,max(0,railScrollOffset+rect.midX-bounds.midX))
            settle(immediate:true)
        }
        guard let anchor = contextMenuAnchor(for: id) else { return }
        selectItem?(item,anchor,menu)
    }

    // Internal reorder uses a custom pasteboard type only: an actual file URL
    // is never put on an internal Move drag and therefore cannot be moved on disk.
    private func beginPinDrag(_ pin:SpatialDockPin,item:SpatialDockRailItem,event:NSEvent) {
        guard pinDrop != nil else { return }
        let board=NSPasteboardItem(); board.setString(pin.path,forType:Self.pinPasteboard)
        let drag=NSDraggingItem(pasteboardWriter:board)
        let rect=tiles[item.id].map{viewportRect($0.visibleFrame)} ?? CGRect(x:0,y:0,width:48,height:48)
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
        stopEdgeScroll()
        guard pinDrop != nil else { return [] }
        if sender.draggingSource as? SpatialDockBarView == nil {
            incomingURLs=Array(((sender.draggingPasteboard.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL]) ?? []).prefix(256))
        }
        return draggingUpdated(sender)
    }
    override func draggingUpdated(_ sender:NSDraggingInfo)->NSDragOperation {
        let point=convert(sender.draggingLocation,from:nil)
        updateFileDragWindowReveal(sender,point:point)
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
        insertionBefore=targets.first { (tiles[$0.id].map{viewportRect($0.visibleFrame).midX} ?? .greatestFiniteMagnitude)>point.x }?.id
        let x:CGFloat
        if let insertionBefore { x=(tiles[insertionBefore].map{viewportRect($0.visibleFrame).minX} ?? point.x)-4 }
        else if let last=targets.last { x=(tiles[last.id].map{viewportRect($0.visibleFrame).maxX} ?? point.x)+4 }
        else { x=point.x }
        drawDropLine(x)
        return sender.draggingSource as? SpatialDockBarView != nil ? .move:.copy
    }
    override func draggingExited(_ sender:NSDraggingInfo?) {
        resetDrop()
        // Moving from the icon up into the revealed window cards leaves the rail;
        // keep the cards while the pointer is inside them or the bridge.
        DispatchQueue.main.asyncAfter(deadline:.now()+0.25) { [weak self] in
            guard let self else { return }
            if !self.hoverService.fileDragPointerInsidePanel(NSEvent.mouseLocation) { self.hoverService.endSpatialFileDrag(owner:self) }
        }
    }
    override func draggingEnded(_ sender:NSDraggingInfo) {
        DispatchQueue.main.asyncAfter(deadline:.now()+0.3) { [weak self] in
            guard let self else { return }
            self.hoverService.endSpatialFileDrag(owner:self)
        }
    }

    /// Reveal the hovered app's window cards while files are dragged over its tile,
    /// so the file can be steered onto one specific window card.
    private func updateFileDragWindowReveal(_ sender:NSDraggingInfo,point:NSPoint) {
        guard sender.draggingSource as? SpatialDockBarView == nil,!incomingURLs.isEmpty,
              let id=item(at:point),id.activityKind == nil,id != .trash,
              let entry=shown.first(where:{$0.id==id}),entry.appPID != nil || entry.runningElsewhere,
              let window,let displayID=hoverDisplayID ?? window.screen.flatMap(SpatialDockController.displayID) else {
            if hoverService.fileDragSessionActive { hoverService.endSpatialFileDrag(owner:self) }
            return
        }
        hoverService.offerSpatialFileDrag(owner:self,entry:entry,displayID:displayID,
            runningPID:{[weak self] in entry.runningElsewhere ? self?.hoverPIDResolver?(entry) : nil},
            fullscreenReveal:fullscreenLayout,anchor:{[weak self] in
            guard let self,let tile=self.tiles[id],let window=self.window else{return nil}
            return window.convertToScreen(self.convert(self.viewportRect(tile.visibleFrame),to:nil))
        })
    }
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
    var membershipFrames: [SpatialDockRailID:CGRect] {
        let origin=presentedEdgeTranslation
        return Dictionary(uniqueKeysWithValues:shown.compactMap { i in
            tiles[i.id].map{(i.id,$0.visibleFrame.offsetBy(dx:-origin,dy:0))}
        })
    }
    var transitionFrames: [SpatialDockRailID: CGRect] {
        membershipFrames.merging(retiredTiles.mapValues { viewportRect($0.0.visibleFrame) }) { live, _ in live }
    }
    var retiringTileCount: Int { retiredTiles.count }
    var hasScopeReflection: Bool {
        glass.layer?.sublayers?.contains { $0.name == SpatialDockScopeMotion.sheenKey } == true
    }
    func animateMembership(from oldFrames:[SpatialDockRailID:CGRect], movement: SpatialDockDesktopMovement? = nil,
                           originShift: CGPoint = .zero, previousGlass: CGRect = .zero,
                           previousActivities: [SpatialDockActivityKind: CGRect] = [:]) {
        guard !FinderMotion.shouldReduceMotion else { return }
        guard let movement else {
            for item in shown { tiles[item.id]?.animateScopeArrival(from: oldFrames[item.id]) }
            return
        }
        for (tile, _) in retiredTiles.values { tile.shiftOrigin(by: originShift) }
        let origin = previousGlass.offsetBy(dx: originShift.x, dy: originShift.y)
        var anchors: [(CGRect, CGRect)] = []
        for (id, tile) in tiles {
            if let old = oldFrames[id], let next = tile.layer?.frame { anchors.append((old, next)) }
        }
        for (kind, old) in previousActivities {
            let next = kind == .music ? mediaPill?.layer?.frame ?? activityPills[kind]?.layer?.frame : activityPills[kind]?.layer?.frame
            if let next { anchors.append((old.offsetBy(dx: originShift.x, dy: originShift.y), next)) }
        }
        for (id, pair) in retiredTiles {
            guard let old = oldFrames[id], let layer = pair.0.layer, let dot = pair.0.indicator.layer else { continue }
            let projection = SpatialDockScopeMotion.Gap.project(old.midX, from: origin, to: glassTarget, anchors: anchors)
            let gap = SpatialDockScopeMotion.Gap(offset: projection.offset + old.midX - layer.frame.midX, scale: projection.scale)
            SpatialDockScopeMotion.collapse(layer, dot: dot, movement: movement, gap: gap)
        }
        let reversed = anchors.map { ($0.1, $0.0) }
        for (id, tile) in tiles {
            let gap = oldFrames[id] == nil ? tile.layer.map {
                SpatialDockScopeMotion.Gap.project($0.frame.midX, from: glassTarget, to: origin, anchors: reversed)
            } : nil
            tile.animateScopeArrival(from: oldFrames[id], movement: movement, gap: gap)
        }
    }
    func prepareForScopeChange(animated: Bool = false,preserveViewport:Bool=false) {
        hoverService.endSpatialHover(owner:self,immediately:true)
        down=nil; retreatWork?.cancel(); retreatWork=nil
        stopEdgeScroll()
        if !preserveViewport {railScrollOffset=0}
        retract(immediate: !animated)
        if !animated { flushRetiredTiles() }
        resetDrop()
    }
    private func flushRetiredTiles() {
        for (tile,work) in retiredTiles.values { work.cancel(); tile.releaseResources() }
        retiredTiles.removeAll()
    }
    func releaseResources() {
        NSWorkspace.shared.notificationCenter.removeObserver(self,
            name:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil)
        hoverService.endSpatialHover(owner:self,immediately:true)
        cancelCollapse()
        hideHoverName();hoverName?.close();hoverName=nil
        retreatWork?.cancel(); retreatWork=nil
        activityHoverWork?.cancel();activityHoverWork=nil;activityHoverKind=nil
        pointerX=nil; compactPlayerOffset=nil; down=nil; magnifying=false; expandedForRetreat=false; keepsMagnifiedCanvas=false
        stopEdgeScroll(); railScrollOffset=0
        magnificationChanged=nil; selectItem=nil; pinDrop=nil; mediaCommand=nil;activityOpen=nil;activityMenu=nil;activityMove=nil;shelfDrop=nil
        if let tracking { removeTrackingArea(tracking); self.tracking=nil }
        unregisterDraggedTypes(); flushRetiredTiles(); resetDrop()
        for tile in tiles.values { tile.releaseResources() }
        tiles.removeAll(); items.removeAll(); shown.removeAll(); slots.removeAll(); lastRailAvailableWidth = nil
        mediaPill?.releaseResources();mediaPill=nil;media=nil
        for pill in activityPills.values {pill.releaseResources()};activityPills.removeAll();activities=[];expandedActivity=nil
        separators.forEach{$0.removeFromSuperlayer()}; separators.removeAll(); separatorIndices.removeAll()
        glass.layer?.removeAllAnimations(); glass.removeFromSuperview(); iconHost.layer?.mask=nil; iconHost.removeFromSuperview()
    }
    var activityFrame:CGRect? {frame(for:.music) ?? activities.first.flatMap{frame(for:$0.kind)}}
    var activityFrames:[SpatialDockActivityKind:CGRect] {Dictionary(uniqueKeysWithValues:activities.compactMap{snapshot in frame(for:snapshot.kind).map{(snapshot.kind,$0)}})}
    var visibleActivityKinds:Set<SpatialDockActivityKind>{Set(activities.map(\.kind))}
    var visibleActivityOrder:[SpatialDockActivityKind]{activities.map(\.kind)}
    var activityDesiredWidth:CGFloat {activities.reduce(0){$0+activityWidth($1.kind,expanded:expandedActivity==$1.kind)}}
    func animateActivityMorph(from old:[SpatialDockActivityKind:CGRect], duration: CFTimeInterval = SpatialDockPillMotion.duration){
        mediaPill?.animateMorph(from:old[.music], duration: duration)
        for (kind,pill) in activityPills {pill.animateMorph(from:old[kind], duration: duration)}
    }
    var isActivityExpanded:Bool {expandedActivity != nil}
    var expandedActivityKind: SpatialDockActivityKind? { expandedActivity }
    var railItemIDs: [SpatialDockRailID] { shown.map(\.id) }
    var visibleTileCount:Int { shown.count }
    var presentationIconFrames:[CGRect] {
        let origin=presentedEdgeTranslation
        return shown.compactMap { tiles[$0.id]?.visibleFrame.offsetBy(dx:-origin,dy:0) }
    }
    var visibleGlassFrame:CGRect { glass.layer?.presentation()?.frame ?? glass.layer?.frame ?? glassTarget }
    var runningIndicatorFrames:[CGRect] {
        shown.compactMap { i in
            guard i.indicator != .none,let dot=tiles[i.id]?.indicator.layer else { return nil }
            return viewportRect(dot.presentation()?.frame ?? dot.frame)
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
    private(set) var panel: NSPanel
    let bar: SpatialDockBarView
    static let shadowPadding:CGFloat=12
    private var lastFrame: CGRect = .zero
    private var lastActivityWidth: CGFloat = 0
    private var lastActivityOrder:[SpatialDockActivityKind]=[]
    private var lastExpandedActivity: SpatialDockActivityKind?
    private var shrinkWork: DispatchWorkItem?
    private var retiringSize = CGSize.zero
    private var screen: NSScreen?
    private var nativeDockSuppressed = false
    private var nativeDockMotionActive = false
    private var nativeDockMotionGeneration = 0
    private var scopeInteractionRequested = true
    private var scopeReadyMetric:(startedAt:TimeInterval,generation:UInt64)?
    private var membershipMotionActive = false
    private var membershipMotionWork: DispatchWorkItem?
    private(set) var isFullscreenReveal = false
    private(set) var edgeHidden = false
    private var edgeMotionGeneration = 0
    private var edgeMotionActive = false

    private var lastNativeRepairAt: TimeInterval = -.infinity
    /// 停放超期或内存压力下拆壳释放底层 NSPanel 时保留的宿主视图树，复用时由 renewNativeSurface 零重建重挂。
    private var retainedHostView: NSView?

    private static func makeNativePanel(frame: CGRect, fullscreen: Bool) -> NSPanel {
        let panel = NSPanel(contentRect: frame,
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // WindowServer shadows the alpha union of every protruding tile,
        // producing the hard jagged outline. Keep it disabled permanently;
        // a path-based shadow on just the glass pill supplies the elevation.
        panel.hasShadow = false
        panel.level = fullscreen ? .statusBar : FinderOverlayLevel.spatialDock
        panel.collectionBehavior = fullscreen
            ? [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            : [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        panel.acceptsMouseMovedEvents = true
        panel.animationBehavior = .none
        return panel
    }

    init(displayID: CGDirectDisplayID, fullscreen: Bool = false) {
        self.displayID = displayID
        isFullscreenReveal = fullscreen
        panel = Self.makeNativePanel(frame: NSRect(x: 0, y: 0, width: 180, height: SpatialDockMagnification.baseHeight), fullscreen: fullscreen)
        bar = SpatialDockBarView(frame: panel.contentView?.bounds ?? NSRect(x: 0, y: 0, width: 180, height: SpatialDockMagnification.baseHeight))
        panel.contentView = SpatialDockPanelHost(bar:bar,padding:Self.shadowPadding)
        bar.setFullscreenLayout(fullscreen)
        bar.hoverDisplayID=displayID
        bar.magnificationChanged = { [weak self] in self?.updateFrame() }
    }

    private var lastRenderAvailableFrame: CGRect?

    /// Window avoidance reserves the resting rail, not a transient hover
    /// enlargement. Keep this geometry while an ordinary rail is ordered out.
    var restingDockContentFrame: CGRect {
        let frame = lastFrame.width > 0 ? lastFrame : panel.frame
        return CGRect(x: frame.minX + Self.shadowPadding, y: frame.minY + Self.shadowPadding,
                      width: max(0, frame.width - Self.shadowPadding * 2), height: SpatialDockMagnification.baseHeight)
    }

    /// The last authoritative rail render resolved the Space's usable frame.
    /// A content-only activity refresh must not synchronously ask WindowServer
    /// again. Geometry changes still use renderRail/updateFrame.
    var activityContentWidth: CGFloat? {
        guard panel.isVisible || edgeHidden, let frame = lastRenderAvailableFrame else { return nil }
        return frame.width - Self.shadowPadding * 2
    }

    func refreshActivityContent(media: SpatialMediaTrack?, activities: [SpatialDockActivitySnapshot], musicPinned: Bool) -> Bool {
        guard let width = activityContentWidth else { return false }
        return bar.updateExistingActivityContent(media: media, availableWidth: width,
                                                 requestedActivities: activities, musicPinned: musicPinned)
    }

    private func updateFrame(animateNativeShift: Bool = false, movingBetweenDesktops: Bool = false,
                             availableFrame: CGRect? = nil, trace: SpatialDockMainTrace? = nil) {
        trace?.advance("frameGeometry")
        guard let screen else { return }
        let motionStart=bar.motionTraceStart()
        defer {bar.motionTraceEnd("panel.updateFrame",motionStart)}
        let visible = availableFrame ?? ((nativeDockSuppressed || isFullscreenReveal) ? screen.frame : screen.visibleFrame)
        let pad=Self.shadowPadding
        let mediaChanged = lastActivityWidth != bar.activityDesiredWidth ||
            lastActivityOrder != bar.visibleActivityOrder || lastExpandedActivity != bar.expandedActivityKind
        let desiredWidth = bar.desiredWidth(availableWidth: visible.width - pad * 2)
        let animateRail = (mediaChanged || movingBetweenDesktops) && panel.isVisible && !FinderMotion.shouldReduceMotion
        if mediaChanged || movingBetweenDesktops {
            shrinkWork?.cancel()
            shrinkWork = nil
            retiringSize = .zero
            if animateRail, bar.bounds.width > desiredWidth || bar.bounds.height > bar.desiredHeight {
                // Keep the transparent backing store until the outer icons
                // finish returning, or the smaller NSPanel cuts them off.
                retiringSize = bar.bounds.size
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.retiringSize = .zero
                    self.shrinkWork = nil
                    self.updateFrame()
                }
                shrinkWork = work
                let duration = movingBetweenDesktops ? SpatialDockScopeMotion.duration : SpatialDockPillMotion.duration
                DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.04, execute: work)
            }
        }
        let width = min(visible.width - 2 * pad, max(desiredWidth, retiringSize.width))
        let height = max(bar.desiredHeight, retiringSize.height)
        let bottom=(nativeDockSuppressed || isFullscreenReveal) ? screen.frame.minY+8 : max(visible.minY+8,screen.frame.minY+70)
        // Align the window and its fixed backing store to physical pixels,
        // while retaining continuous subpixel CoreAnimation icon transforms.
        let scale=max(1,screen.backingScaleFactor)
        func align(_ value:CGFloat)->CGFloat {(value*scale).rounded()/scale}
        let x=align(visible.midX-width/2-pad),y=align(bottom-pad)
        let right=align(visible.midX+width/2+pad),top=align(bottom+height+pad)
        let frame=CGRect(x:x,y:y,width:right-x,height:top-y)
        let oldOrigin = panel.frame.origin
        let animateActivity = mediaChanged && !movingBetweenDesktops
        let oldGlass = animateActivity ? bar.visibleGlassFrame : .zero
        let oldSeparators = animateActivity ? bar.separatorPositions : []
        let oldFrames = animateActivity ? bar.membershipFrames : [:]
        let oldActivity = animateActivity ? bar.activityFrames : [:]
        lastActivityWidth = bar.activityDesiredWidth
        lastActivityOrder=bar.visibleActivityOrder
        lastExpandedActivity = bar.expandedActivityKind
        if lastFrame != frame {
            let setFrameStart=bar.motionTraceStart()
            defer{bar.motionTraceEnd("panel.frameSetAndLayout",setFrameStart)}
            lastFrame = frame
            trace?.advance("frameSet")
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
                panel.setFrame(frame, display: !movingBetweenDesktops)
                trace?.advance("frameInputPolicy")
                syncInputPolicy()
            }
            trace?.advance("panelLayout")
            bar.layoutSubtreeIfNeeded()
        }
        if animateActivity {
            trace?.advance("activityMotion")
            // Only once per activity appearance/expansion, never per progress tick.
            bar.settle(immediate:true)
            let dx=oldOrigin.x-panel.frame.minX,dy=oldOrigin.y-panel.frame.minY
            bar.animateMembership(from:oldFrames.mapValues{$0.offsetBy(dx:dx,dy:dy)})
            bar.animateActivityMorph(from:oldActivity.mapValues{$0.offsetBy(dx:dx,dy:dy)})
            if animateRail { bar.animateRail(from: oldGlass, separators: oldSeparators, offset: dx) }
        }
    }

    func render(_ groups: [SpatialDockAppGroup], on screen: NSScreen,
                icon: (pid_t) -> CGImage?, name: (pid_t) -> String, animatedMembership: Bool = false) {
        renderRail(groups.map { .dynamic($0,name:name($0.pid)) },media:nil,on:screen,
                   icon:{ $0.group.flatMap { icon($0.pid) } },animatedMembership:animatedMembership)
    }

    func renderRail(_ items:[SpatialDockRailItem],media:SpatialMediaTrack?,on screen:NSScreen,
                    availableFrame: CGRect? = nil,
                    activities:[SpatialDockActivitySnapshot]?=nil, musicPinned: Bool = false,
                    icon:(SpatialDockRailItem)->CGImage?,animatedMembership:Bool=false,
                    desktopMovement: SpatialDockDesktopMovement? = nil,
                    present: Bool = true, trace: SpatialDockMainTrace? = nil) {
        trace?.advance("railContent")
        // visibleFrame synchronously consults WindowServer. Take one measurement
        // for this render, so activity selection and placement see the same Space.
        let visible = availableFrame ?? ((nativeDockSuppressed || isFullscreenReveal) ? screen.frame : screen.visibleFrame)
        let railWidth = visible.width - Self.shadowPadding * 2
        let hasRenderableActivities = !SpatialDockActivityPolicy.railSnapshots(activities, media: media,
            limit: SpatialDockActivityPolicy.capacity(width: railWidth)).isEmpty
        guard (!items.isEmpty || hasRenderableActivities), visible.width > 160 else {
            trace?.advance("railVisibility")
            bar.stopEdgeScroll();bar.hideHoverName()
            // Clear stale controls even when the last activity was the only
            // content in this panel. It may later be shown again.
            if items.isEmpty {
                _ = bar.renderRail([], media: nil, availableWidth: max(0, railWidth), activities: [],
                                   musicPinned: musicPinned, icon: icon)
            }
            panel.orderOut(nil);return
        }
        let sameAvailableFrame = lastRenderAvailableFrame == visible
        lastRenderAvailableFrame = visible
        if sameAvailableFrame, panel.isVisible, !animatedMembership, desktopMovement == nil,
           abs(bar.bounds.height-bar.desiredHeight)<0.5,
           bar.updateActivityContentIfUnchanged(items, media: media, availableWidth: visible.width - Self.shadowPadding * 2,
                                                requestedActivities: activities, musicPinned: musicPinned) {
            self.screen = screen
            trace?.advance("railVisibility")
            if present, edgeHidden { showNormally() }
            else if !present, !edgeHidden { hideForEdgeRetreat(animated: false) }
            return
        }
        let canAnimate = (animatedMembership || desktopMovement != nil) && panel.isVisible && !FinderMotion.shouldReduceMotion
        let oldOrigin = panel.frame.origin
        let oldIDs = canAnimate ? bar.railItemIDs : []
        let oldFrames = canAnimate ? bar.transitionFrames : [:]
        let oldGlass = canAnimate ? bar.visibleGlassFrame : .zero
        let oldSeparators = canAnimate ? bar.separatorPositions : []
        let oldActivities = canAnimate ? bar.activityFrames : [:]
        let direction = desktopMovement ?? .neutral
        if canAnimate { CATransaction.begin(); CATransaction.setDisableActions(true) }
        defer { if canAnimate { CATransaction.commit() } }
        self.screen=screen
        trace?.advance("railBuild")
        _=bar.renderRail(items, media:media, availableWidth:visible.width-Self.shadowPadding*2,
                         activities:activities, musicPinned:musicPinned, icon:icon, animatedMembership:canAnimate)
        let changed = canAnimate && oldIDs != bar.railItemIDs
        let moving = changed || (canAnimate && desktopMovement != nil)
        updateFrame(movingBetweenDesktops: moving, availableFrame: visible, trace: trace)
        trace?.advance("railSettle")
        bar.settle(immediate: moving)
        if moving {
            // The panel grows once before motion, or shrinks once after it.
            // Rebase the *presentation* frames to preserve screen coordinates,
            // including when a second gesture interrupts the first.
            let delta = CGPoint(x: oldOrigin.x - panel.frame.minX, y: oldOrigin.y - panel.frame.minY)
            bar.animateMembership(from: oldFrames.mapValues { $0.offsetBy(dx: delta.x, dy: delta.y) },
                                  movement: direction, originShift: delta,
                                  previousGlass: oldGlass, previousActivities: oldActivities)
            bar.animateActivityMorph(from: oldActivities.mapValues { $0.offsetBy(dx: delta.x, dy: delta.y) },
                                     duration: SpatialDockScopeMotion.duration)
            // A second verified membership batch is a local insertion,
            // not another desktop slide: don't replay the glass reflection.
            bar.animateRail(from: oldGlass, separators: oldSeparators, offset: delta.x, movement: direction,
                            reflectOnScope: desktopMovement != nil)
        }
        if changed {
            membershipMotionWork?.cancel(); membershipMotionActive=true; syncInputPolicy()
            let work=DispatchWorkItem{[weak self] in
                guard let self else {return}; self.membershipMotionActive=false; self.membershipMotionWork=nil; self.syncInputPolicy()
            }
            membershipMotionWork=work
            DispatchQueue.main.asyncAfter(deadline: .now() + SpatialDockScopeMotion.duration, execute: work)
        }
        trace?.advance("railVisibility")
        if present {
            if edgeHidden { showNormally() }
            else if !panel.isVisible { panel.orderFrontRegardless() }
        } else if !edgeHidden {
            hideForEdgeRetreat(animated: false)
        }
    }

    /// Nonactivating, above a native fullscreen window without taking key
    /// focus. The controller orders out immediately on every Space change.
    func setFullscreenReveal(_ enabled: Bool) {
        guard isFullscreenReveal != enabled else { return }
        if panel.isVisible { hideForEdgeRetreat(animated: false) }
        isFullscreenReveal = enabled
        bar.setFullscreenLayout(enabled)
        // Changing the collection behavior of an already-used native
        // window is not equivalent to a fresh All-Spaces attachment.
        renewNativeSurface()
    }

    /// 停放超期或内存压力告警时卸载底层 NSPanel 释放 WindowServer IOSurface，仅保留 bar 视图树供复用。
    func releaseBackingForParkedReuse() {
        edgeMotionGeneration &+= 1; edgeMotionActive = false
        nativeDockMotionGeneration &+= 1; nativeDockMotionActive = false
        membershipMotionWork?.cancel(); membershipMotionWork = nil; membershipMotionActive = false
        shrinkWork?.cancel(); shrinkWork = nil
        if let host = panel.contentView {
            retainedHostView = host
        }
        panel.orderOut(nil)
        panel.contentView = nil
        panel.close()
        edgeHidden = true
        lastRenderAvailableFrame = nil
        syncInputPolicy()
    }

    /// 保留昂贵的玻璃/图标视图树，重建底层 WindowServer 表面供复用。
    func renewNativeSurface() {
        edgeMotionGeneration &+= 1; edgeMotionActive = false
        nativeDockMotionGeneration &+= 1; nativeDockMotionActive = false
        membershipMotionWork?.cancel(); membershipMotionWork = nil; membershipMotionActive = false
        shrinkWork?.cancel(); shrinkWork = nil
        let old = panel
        let host = old.contentView ?? retainedHostView ?? SpatialDockPanelHost(bar: bar, padding: Self.shadowPadding)
        retainedHostView = nil
        old.orderOut(nil)
        old.contentView = nil
        old.close()
        panel = Self.makeNativePanel(frame: lastFrame.width > 0 ? lastFrame : old.frame, fullscreen: isFullscreenReveal)
        panel.contentView = host
        panel.alphaValue = 1
        resetEdgeLayerState()
        edgeHidden = true
        lastRenderAvailableFrame = nil
        syncInputPolicy()
    }

    var ordinaryNativeWindowID: CGWindowID? {
        // edgeHidden tracks intentional retreat; isVisible is only AppKit
        // bookkeeping and can be false even for an intended ordinary rail.
        guard !edgeHidden, !isFullscreenReveal, panel.windowNumber > 0,
              let id = CGWindowID(exactly: panel.windowNumber) else { return nil }
        return id
    }

    /// Repair only a current, expected ordinary rail with independently
    /// confirmed missing native membership. Ignore superseded window IDs and
    /// bound repeated attempts if WindowServer is temporarily unhealthy.
    @discardableResult
    func repairDetachedOrdinaryRail(_ detached: Set<CGWindowID>, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard let id = ordinaryNativeWindowID, detached.contains(id), now-lastNativeRepairAt >= 10 else { return false }
        lastNativeRepairAt = now
        renewNativeSurface()
        showNormally()
        return true
    }

    private func resetEdgeLayerState() {
        bar.wantsLayer = true
        guard let layer = bar.layer else { return }
        layer.removeAnimation(forKey: "spatialDock.edgeSlide")
        layer.removeAnimation(forKey: "spatialDock.edgeFade")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DIdentity
        layer.opacity = 1
        CATransaction.commit()
    }

    func showNormally() {
        edgeMotionGeneration &+= 1; edgeMotionActive = false; edgeHidden = false
        resetEdgeLayerState()
        panel.alphaValue = 1
        if lastFrame.width > 0 { panel.setFrame(lastFrame, display: false) }
        syncInputPolicy()
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    /// 全屏边缘唤出：窗口一次定位于目标 frame，在内部液态玻璃胶囊图层做上浮+淡入，避免逐帧重排 WindowServer 玻璃框，并在动画后半程提前允许点击图标。
    func showForEdgeDwell() {
        guard !panel.isVisible || edgeHidden else { return }
        edgeMotionGeneration &+= 1
        let generation = edgeMotionGeneration
        edgeHidden = false
        guard !FinderMotion.shouldReduceMotion, lastFrame.width > 0 else { showNormally(); return }
        edgeMotionActive = true; syncInputPolicy()
        let target = lastFrame
        panel.alphaValue = 1
        if panel.frame != target { panel.setFrame(target, display: false) }
        bar.wantsLayer = true
        guard let layer = bar.layer else { showNormally(); return }
        let startY = -min(36, target.height * 0.5)
        let fromTransform = panel.isVisible
            ? (layer.presentation()?.transform ?? CATransform3DMakeTranslation(0, startY, 0))
            : CATransform3DMakeTranslation(0, startY, 0)
        let fromOpacity: Float = panel.isVisible ? (layer.presentation()?.opacity ?? 0) : 0
        layer.removeAnimation(forKey: "spatialDock.edgeSlide")
        layer.removeAnimation(forKey: "spatialDock.edgeFade")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DIdentity
        layer.opacity = 1
        CATransaction.commit()
        if !panel.isVisible { panel.orderFrontRegardless() }

        let slide = CABasicAnimation(keyPath: "transform")
        slide.fromValue = NSValue(caTransform3D: fromTransform)
        slide.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        slide.duration = 0.18
        slide.timingFunction = FinderMotion.Timing.easeOutExpo

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = fromOpacity
        fade.toValue = 1.0
        fade.duration = 0.16
        fade.timingFunction = FinderMotion.Timing.easeOutExpo

        layer.add(slide, forKey: "spatialDock.edgeSlide")
        layer.add(fade, forKey: "spatialDock.edgeFade")

        // 动画后半程提前放开鼠标命中，让用户无需苦等收尾即可直点图标。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self, self.edgeMotionGeneration == generation, !self.edgeHidden else { return }
            self.edgeMotionActive = false
            self.syncInputPolicy()
        }
    }

    // Parked panels are never eligible for input, even if their exit
    // animation is still visible. Reuse clears old transition work before
    // the new destination's rail is presented.
    func parkForReuse(animated: Bool) {
        membershipMotionWork?.cancel(); membershipMotionWork = nil; membershipMotionActive = false
        nativeDockMotionGeneration &+= 1; nativeDockMotionActive = false
        scopeInteractionRequested = false
        hideForEdgeRetreat(animated: animated)
    }

    func hideForEdgeRetreat(animated: Bool, completion: (() -> Void)? = nil) {
        edgeMotionGeneration &+= 1
        let generation = edgeMotionGeneration
        edgeHidden = true; edgeMotionActive = false; scopeReadyMetric=nil; syncInputPolicy()
        DockHoverWindowListService.shared.endSpatialHover(owner: bar, immediately: true)
        bar.hideHoverName()
        bar.prepareForScopeChange(animated: false)
        func finish() {
            panel.orderOut(nil)
            panel.alphaValue = 1
            resetEdgeLayerState()
            if lastFrame.width > 0 { panel.setFrame(lastFrame, display: false) }
            completion?()
        }
        guard animated, panel.isVisible, !FinderMotion.shouldReduceMotion else { finish(); return }
        bar.wantsLayer = true
        guard let layer = bar.layer else { finish(); return }
        let dropY = -min(28, max(16, panel.frame.height * 0.42))
        let fromTransform = layer.presentation()?.transform ?? layer.transform
        let toTransform = CATransform3DMakeTranslation(0, dropY, 0)
        let fromOpacity = layer.presentation()?.opacity ?? layer.opacity
        layer.removeAnimation(forKey: "spatialDock.edgeSlide")
        layer.removeAnimation(forKey: "spatialDock.edgeFade")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = toTransform
        layer.opacity = 0
        CATransaction.commit()

        let slide = CABasicAnimation(keyPath: "transform")
        slide.fromValue = NSValue(caTransform3D: fromTransform)
        slide.toValue = NSValue(caTransform3D: toTransform)
        slide.duration = 0.14
        slide.timingFunction = FinderMotion.Timing.exitAccelerate

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = fromOpacity
        fade.toValue = 0.0
        fade.duration = 0.14
        fade.timingFunction = FinderMotion.Timing.exitAccelerate

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.edgeMotionGeneration == generation, self.edgeHidden else { return }
                finish()
            }
        }
        layer.add(slide, forKey: "spatialDock.edgeSlide")
        layer.add(fade, forKey: "spatialDock.edgeFade")
        CATransaction.commit()
    }

    private func syncInputPolicy() {
        panel.ignoresMouseEvents = edgeHidden || edgeMotionActive || !scopeInteractionRequested || membershipMotionActive || nativeDockMotionActive
        // Log the actual native input gate, not the preview query or model
        // commit. Hidden/fullscreen rails are intentionally not clickable.
        if !panel.ignoresMouseEvents,let metric=scopeReadyMetric {
            scopeReadyMetric=nil
            if panel.isVisible,!isFullscreenReveal,DebugLog.isEnabled {
                let readyMs=Int(max(0,ProcessInfo.processInfo.systemUptime-metric.startedAt)*1000)
                DebugLog.info("SpatialDock","spaceClickReady readyMs=\(readyMs) display=\(displayID) gen=\(metric.generation)")
            }
        }
    }

    func setNativeDockSuppressed(_ suppressed: Bool) {
        guard nativeDockSuppressed != suppressed else { return }
        nativeDockSuppressed = suppressed
        lastRenderAvailableFrame = nil
        bar.hideHoverName()
        if panel.isVisible { updateFrame(animateNativeShift: true) }
    }

    func setScopeInteractionEnabled(_ enabled: Bool,readyMetric:(startedAt:TimeInterval,generation:UInt64)?=nil,
                                    preserveViewport:Bool=false) {
        scopeInteractionRequested = enabled
        scopeReadyMetric = enabled && panel.isVisible && !isFullscreenReveal && !edgeHidden && DebugLog.isEnabled ? readyMetric:nil
        if !enabled {
            membershipMotionWork?.cancel(); membershipMotionWork = nil; membershipMotionActive = false
            bar.prepareForScopeChange(animated: panel.isVisible && !FinderMotion.shouldReduceMotion,preserveViewport:preserveViewport)
        }
        syncInputPolicy()
    }
    func hide() {bar.stopEdgeScroll();DockHoverWindowListService.shared.endSpatialHover(owner:bar,immediately:true);bar.hideHoverName();panel.orderOut(nil)}
    func close() {
        edgeMotionGeneration &+= 1; edgeMotionActive = false; edgeHidden = true; scopeReadyMetric=nil; syncInputPolicy()
        shrinkWork?.cancel(); shrinkWork = nil
        nativeDockMotionGeneration &+= 1; nativeDockMotionActive = false
        membershipMotionWork?.cancel(); membershipMotionWork = nil; membershipMotionActive = false
        scopeInteractionRequested = false
        retainedHostView = nil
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

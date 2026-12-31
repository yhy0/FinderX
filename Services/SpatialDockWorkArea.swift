import AppKit
import ApplicationServices
import CoreGraphics

/// Finder X can reserve a stable *logical* work area for its own window
/// manager. macOS only lets the system Dock reserve a global NSScreen area.
/// Do not attempt to change system Dock settings or resize every window.
struct SpatialDockWorkAreaGeometry: Equatable, Sendable {
    let displayID: CGDirectDisplayID
    let screenFrame: CGRect
    let systemVisibleFrame: CGRect
    let usableFrame: CGRect
    let dockFrame: CGRect
    let quartzScreen: CGRect

    init(displayID: CGDirectDisplayID, screen: CGRect, visible: CGRect,
         quartzScreen: CGRect, dockFrame: CGRect, nativeSuppressed: Bool) {
        self.displayID = displayID
        screenFrame = screen
        systemVisibleFrame = visible
        self.quartzScreen = quartzScreen
        // Only the resting 64pt body reserves space; hover magnification,
        // tooltip windows and the shadow margins never resize applications.
        let bottom = nativeSuppressed ? screen.minY + 8 : max(visible.minY + 8, screen.minY + 70)
        let validWidth = dockFrame.width > 1 && !dockFrame.isNull
        let width = validWidth ? min(screen.width, dockFrame.width) : screen.width
        let center = validWidth ? min(max(dockFrame.midX,screen.minX + width/2),screen.maxX - width/2) : screen.midX
        self.dockFrame = CGRect(x:center-width/2, y:bottom, width:width, height:SpatialDockMagnification.baseHeight)
        let reservedBottom = min(visible.maxY - min(160,visible.height),
                                 max(visible.minY, bottom + SpatialDockMagnification.baseHeight + 4))
        usableFrame = CGRect(x:visible.minX, y:reservedBottom, width:visible.width,
                             height:max(0,visible.maxY-reservedBottom))
    }

    func quartz(_ cocoa: CGRect) -> CGRect {
        CGRect(x:quartzScreen.minX + cocoa.minX - screenFrame.minX,
               y:quartzScreen.minY + screenFrame.maxY - cocoa.maxY,
               width:cocoa.width,height:cocoa.height)
    }
    func cocoa(_ quartz: CGRect) -> CGRect {
        CGRect(x:screenFrame.minX + quartz.minX - quartzScreen.minX,
               y:screenFrame.maxY - (quartz.maxY-quartzScreen.minY),
               width:quartz.width,height:quartz.height)
    }
}

/// A stable reservation is not a command to continually resize all windows.
/// Only a current-Space, visible, full-height/half-height edge-aligned tile
/// that actually intersects the resting Dock is a candidate for a one-shot
/// height adjustment. Freeform, minimized and fullscreen windows never move.
enum SpatialDockWorkAreaPolicy {
    static func near(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 5) -> Bool {
        abs(a.minX-b.minX) <= tolerance && abs(a.minY-b.minY) <= tolerance &&
        abs(a.width-b.width) <= tolerance && abs(a.height-b.height) <= tolerance
    }

    static func adjustedFrame(window: CGRect, geometry: SpatialDockWorkAreaGeometry) -> CGRect? {
        let available = geometry.quartz(geometry.systemVisibleFrame)
        let safe = geometry.quartz(geometry.usableFrame)
        let dock = geometry.quartz(geometry.dockFrame)
        guard window.width >= 160, window.height >= 200,
              window.minX >= available.minX - 6, window.maxX <= available.maxX + 6,
              abs(window.maxY - available.maxY) <= 8,
              window.maxY > safe.maxY + 4,
              !window.intersection(dock).isNull else { return nil }
        // Only standard maximize/half/quarter-like geometry. A manual
        // floating window extending over the bottom uses Dock retreat.
        let topAligned = abs(window.minY - available.minY) <= 8
        let splitAligned = abs(window.minY - available.midY) <= 8
        let sideAligned = abs(window.minX - available.minX) <= 8 ||
                          abs(window.maxX - available.maxX) <= 8
        guard sideAligned, topAligned || splitAligned else { return nil }
        let height = safe.maxY - window.minY
        guard height >= 180, height >= window.height * 0.55 else { return nil }
        return CGRect(x:window.minX,y:window.minY,width:window.width,height:height)
    }

    /// Only uncovered pixels in the Dock's resting footprint matter.
    /// Workspace WindowServer order is front-to-back. Adjacent left/right
    /// windows both count; a fully covered background window is never moved.
    static func exposedOverlaps(_ windows: [SpatialDockWindow],
                                geometry: SpatialDockWorkAreaGeometry) -> [SpatialDockWindow] {
        var exposed = [geometry.quartz(geometry.dockFrame)]
        var result: [SpatialDockWindow] = []
        for window in windows where !window.minimized {
            let overlap = exposed.map { $0.intersection(window.bounds) }.filter { !$0.isNull && !$0.isEmpty }
            if overlap.contains(where:{$0.width >= 24 && $0.height >= 8}) { result.append(window) }
            exposed = exposed.flatMap { subtract($0, covered:window.bounds) }
            if exposed.isEmpty { break }
        }
        return result
    }

    private static func subtract(_ rect:CGRect, covered:CGRect) -> [CGRect] {
        let i=rect.intersection(covered)
        guard !i.isNull,!i.isEmpty else{return [rect]}
        return [
            CGRect(x:rect.minX,y:rect.minY,width:i.minX-rect.minX,height:rect.height),
            CGRect(x:i.maxX,y:rect.minY,width:rect.maxX-i.maxX,height:rect.height),
            CGRect(x:i.minX,y:rect.minY,width:i.width,height:i.minY-rect.minY),
            CGRect(x:i.minX,y:i.maxY,width:i.width,height:rect.maxY-i.maxY)
        ].filter{$0.width > 0.5 && $0.height > 0.5}
    }
}

/// Owns the ordinary-desktop reservation and retreat state. Safe AX height
/// adjustments are bounded per exact window/Space/target, run off-main,
/// and never retry against an app that refuses or a user who resizes back.
@MainActor
final class SpatialDockWorkArea {
    static let shared = SpatialDockWorkArea()
    private var geometry: [CGDirectDisplayID:SpatialDockWorkAreaGeometry] = [:]
    private var retreat: Set<CGDirectDisplayID> = []
    private var activeIDs: [CGDirectDisplayID:UInt64] = [:]
    private var attempted: Set<Key> = []
    private let generation = Epoch()
    private let queue = DispatchQueue(label:"com.local.FinderX.dock.workArea",qos:.utility)
    nonisolated static let didChangeNotification = Notification.Name("SpatialDockWorkAreaDidChange")
    var onGeometryChange: (() -> Void)?

    private struct Key:Hashable,Sendable {
        let display:CGDirectDisplayID
        let space:UInt64
        let pid:pid_t
        let id:CGWindowID
        let bottom:Int
    }
    private struct Candidate:Sendable {
        let key:Key
        let before:CGRect
        let target:CGRect
        let geometry:SpatialDockWorkAreaGeometry
        let identity:SpatialDockProcessIdentity
    }
    private final class Epoch:@unchecked Sendable {
        private let lock=NSLock()
        private var value:UInt64=0
        func advance(){lock.lock();value &+= 1;lock.unlock()}
        func read()->UInt64{lock.lock();defer{lock.unlock()};return value}
        func matches(_ token:UInt64)->Bool{read()==token}
    }

    private init() {}

    func visibleFrame(for screen:NSScreen) -> CGRect {
        guard let id=SpatialDockController.displayID(screen), let geometry=geometry[id] else {
            return screen.visibleFrame
        }
        return geometry.usableFrame
    }
    func shouldRetreat(displayID:CGDirectDisplayID) -> Bool {retreat.contains(displayID)}

    func clear() {
        generation.advance()
        geometry.removeAll()
        retreat.removeAll()
        activeIDs.removeAll()
        attempted.removeAll()
    }

    func update(snapshot:SpatialDockSnapshot, screenFrames:[(NSScreen, CGRect)], displays:[SpatialDockDisplay], nativeSuppressed:Bool,
                dockFrames:[CGDirectDisplayID:CGRect], foregroundPID:pid_t?) {
        guard !snapshot.unifiedGeometryPending else { return }
        let next:[CGDirectDisplayID:SpatialDockWorkAreaGeometry]=Dictionary(uniqueKeysWithValues:screenFrames.compactMap { screen, visible in
            guard let id=SpatialDockController.displayID(screen), !snapshot.blockedDisplays.contains(id),
                  let dockFrame=dockFrames[id], let display=displays.first(where: {$0.id == id}) else { return nil }
            return (id, SpatialDockWorkAreaGeometry(displayID:id, screen:screen.frame, visible:visible,
                quartzScreen:display.bounds, dockFrame:dockFrame, nativeSuppressed:nativeSuppressed))
        })
        // Dock width changes with content and hover. Only the stable work
        // area's actual bounds/Space invalidate queued window adjustments.
        let changed = activeIDs != snapshot.activeSpaceIDs ||
            geometry.mapValues(\.usableFrame) != next.mapValues(\.usableFrame)
        if changed { generation.advance(); NotificationCenter.default.post(name: Self.didChangeNotification, object: nil) }
        activeIDs = snapshot.activeSpaceIDs
        geometry = next
        let token = generation.read()
        var nextRetreat = Set<CGDirectDisplayID>()
        var candidates:[Candidate]=[]
        // During startup the native lease may be recovering and the system
        // Dock can briefly reserve its old work area. Never shrink windows
        // for that transitional double-Dock geometry.
        let waitingForReplacement = AppSettings.shared.spatialDockHidesNativeDock && !nativeSuppressed
        let canAdjust = snapshot.authoritativeSpace && !waitingForReplacement && NSEvent.pressedMouseButtons == 0
        let accessibility = canAdjust && AXIsProcessTrusted()
        for (id,g) in next {
            let local = snapshot.windows.filter { window in
                // Geometry fallback can drive retreat only; a resize needs
                // the explicit authoritative ownership proof below.
                (window.scopeDisplay ?? SpatialDockPolicy.owner(of:window.bounds,
                    displays:[SpatialDockDisplay(id:id,bounds:g.quartzScreen)])) == id
            }
            let overlaps = SpatialDockWorkAreaPolicy.exposedOverlaps(local,geometry:g)
            if !overlaps.isEmpty {nextRetreat.insert(id)}
            guard canAdjust, let space=snapshot.activeSpaceIDs[id] else {continue}
            for window in overlaps where candidates.count < 8 {
                guard window.scopeDisplay==id,window.scopeSpaceID==space,
                      window.pid == getpid() || accessibility,
                      let target=SpatialDockWorkAreaPolicy.adjustedFrame(window:window.bounds,geometry:g),
                      let app=NSRunningApplication(processIdentifier:window.pid),
                      let identity=SpatialDockProcessIdentity.read(app) else {continue}
                let key=Key(display:id,space:space,pid:window.pid,id:window.id,bottom:Int(target.maxY.rounded()))
                guard !attempted.contains(key) else {continue}
                attempted.insert(key)
                candidates.append(.init(key:key,before:window.bounds,target:target,geometry:g,identity:identity))
            }
        }
        // Bounded ownership ledger. Purge only terminated/recycled windows
        // when it grows, not merely on Space changes, so a manual resize is
        // never fought when coming back to the same desktop.
        if attempted.count > 512 {
            let live=Set(snapshot.windows.map(\.id))
            attempted=Set(attempted.filter{live.contains($0.id)})
        }
        retreat=nextRetreat
        if !candidates.isEmpty {
            let ordered=candidates.sorted { ($0.key.pid == foregroundPID ? 0:1) < ($1.key.pid == foregroundPID ? 0:1) }
            adjust(ordered,token:token)
        }
    }

    private func adjust(_ candidates:[Candidate],token:UInt64) {
        let generation=self.generation
        let own=candidates.filter { $0.key.pid == getpid() }
        let external=candidates.filter {$0.key.pid != getpid()}
        if !own.isEmpty {
            DispatchQueue.main.async { [weak self] in
                guard let self,generation.matches(token),NSEvent.pressedMouseButtons==0 else {return}
                var changed=false
                for c in own {
                    guard let window=NSApp.windows.first(where:{SpatialDockPolicy.windowID(for:$0.windowNumber)==c.key.id}),
                          window.isVisible,window.isOnActiveSpace,!(window is NSPanel),!window.styleMask.contains(.fullScreen),
                          let screen=window.screen,SpatialDockController.displayID(screen)==c.key.display,
                          SpatialDockWorkAreaPolicy.near(window.frame,c.geometry.cocoa(c.before)),
                          window.minSize.height <= c.target.height else {continue}
                    let original=window.frame
                    window.setFrame(c.geometry.cocoa(c.target),display:true,animate:false)
                    if SpatialDockWorkAreaPolicy.near(window.frame,c.geometry.cocoa(c.target)) { changed=true }
                    else if generation.matches(token),NSEvent.pressedMouseButtons==0,
                            !SpatialDockWorkAreaPolicy.near(window.frame,original) {
                        // A native content minimum or system layout can
                        // reject the proposed frame. Restore our exact
                        // initial frame, then let the Dock retreat.
                        window.setFrame(original,display:true,animate:false)
                    }
                }
                if changed {self.onGeometryChange?()}
            }
        }
        guard !external.isEmpty else {return}
        queue.async { [weak self] in
            var changed=false
            for c in external {
                guard generation.matches(token),!CGEventSource.buttonState(.combinedSessionState,button:.left) else {break}
                if Self.adjustExternal(c,continues:{generation.matches(token) &&
                    !CGEventSource.buttonState(.combinedSessionState,button:.left)}) {changed=true}
            }
            if changed {DispatchQueue.main.async { [weak self] in
                guard generation.matches(token) else{return}
                self?.onGeometryChange?()
            }}
        }
    }

    nonisolated private static func adjustExternal(_ c:Candidate,continues:()->Bool) -> Bool {
        // Own windows are adjusted natively on the main thread in `adjust`.
        guard c.key.pid != getpid() else { return false }
        guard continues(), let app=NSRunningApplication(processIdentifier:c.key.pid),
              SpatialDockProcessIdentity.read(app)==c.identity else {return false}
        let display=SpatialDockDisplay(id:c.key.display,bounds:c.geometry.quartzScreen)
        guard SpatialDockSpaceScope.topology(displays:[display])?.contains(where:{
            $0.display==c.key.display && $0.currentID==c.key.space && $0.isOrdinary
        }) == true,
        SpatialDockSpaceScope.workspaceWindowOrder(spaceID:c.key.space)?.contains(c.key.id)==true else{return false}
        let ax=DockWindowActionExecutor.makeAXApp(c.key.pid)
        AXUIElementSetMessagingTimeout(ax,0.10)
        guard let handles=DockWindowActionExecutor.windows(of:ax) else{return false}
        let exact=handles.filter{SpatialDockAXWindowID.read($0)==c.key.id}
        guard exact.count==1,let handle=exact.first else{return false}
        AXUIElementSetMessagingTimeout(handle,0.10)
        var full:CFTypeRef?
        _ = AXUIElementCopyAttributeValue(handle,"AXFullScreen" as CFString,&full)
        var settable=DarwinBoolean(false)
        guard continues(),DockWindowActionExecutor.isStandard(handle),
              DockWindowActionExecutor.minimizedState(handle) == .visible,(full as? NSNumber)?.boolValue != true,
              AXUIElementIsAttributeSettable(handle,kAXSizeAttribute as CFString,&settable) == .success,settable.boolValue,
              let before=DockWindowActionExecutor.frame(of:handle),
              SpatialDockWorkAreaPolicy.near(before,c.before),
              SpatialDockProcessIdentity.read(app)==c.identity else{return false}
        // Resize height only; x/y/width and foreground focus must remain
        // unchanged. Before the only mutation recheck the exact active Space.
        guard continues(),SpatialDockSpaceScope.topology(displays:[display])?.contains(where:{
            $0.display==c.key.display && $0.currentID==c.key.space && $0.isOrdinary
        })==true else{return false}
        var size=c.target.size
        guard let value=AXValueCreate(.cgSize,&size),
              AXUIElementSetAttributeValue(handle,kAXSizeAttribute as CFString,value) == .success,
              let actual=DockWindowActionExecutor.frame(of:handle) else{return false}
        let accepted=SpatialDockWorkAreaPolicy.near(actual,c.target)
        if !accepted,continues(),SpatialDockWorkAreaPolicy.near(actual,before)==false,
           SpatialDockProcessIdentity.read(app)==c.identity,
           SpatialDockAXWindowID.read(handle)==c.key.id,
           SpatialDockSpaceScope.topology(displays:[display])?.contains(where:{
               $0.display==c.key.display && $0.currentID==c.key.space && $0.isOrdinary
           })==true {
            // Respect enforced aspect/minimum constraints. If resizing
            // caused the app to move its anchor, restore the exact former
            // size and position only while the same window is still safe.
            var original=before.size
            if let rollback=AXValueCreate(.cgSize,&original) {
                _=AXUIElementSetAttributeValue(handle,kAXSizeAttribute as CFString,rollback)
            }
            if continues(),let after=DockWindowActionExecutor.frame(of:handle),
               abs(after.minX-before.minX)>3 || abs(after.minY-before.minY)>3 {
                var pos=before.origin
                var positionSettable=DarwinBoolean(false)
                if AXUIElementIsAttributeSettable(handle,kAXPositionAttribute as CFString,&positionSettable) == .success,
                   positionSettable.boolValue,let value=AXValueCreate(.cgPoint,&pos) {
                    _=AXUIElementSetAttributeValue(handle,kAXPositionAttribute as CFString,value)
                }
            }
        }
        DebugLog.info("SpatialDock","workArea heightAdjustment accepted=\(accepted) pid=\(c.key.pid)")
        return accepted
    }
}

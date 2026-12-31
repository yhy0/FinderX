import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Geometry-only policy. Native resize owns the dragged window during the
/// gesture; the policy adjusts only the connected seam's other tiled windows.
enum LinkedWindowTiling {
    enum Axis: Equatable { case horizontal, vertical } // coordinate being changed (x/y)
    enum Side: Equatable { case low, high }
    struct Tile: Equatable {
        let id: CGWindowID
        let frame: CGRect
        let minimum: CGSize
    }
    struct Session {
        let activeID: CGWindowID
        let axis: Axis
        let seam: CGFloat
        let tiles: [Tile]
        let sides: [CGWindowID: Side]
        let minimumDivider: CGFloat
        let maximumDivider: CGFloat

        func frames(at divider: CGFloat) -> [CGWindowID: CGRect] {
            let value = min(maximumDivider, max(minimumDivider, divider))
            return Dictionary(uniqueKeysWithValues: tiles.map { tile in
                var frame = tile.frame
                let low = sides[tile.id] == .low
                if axis == .horizontal {
                    if low { frame.size.width = value - frame.minX }
                    else { frame = CGRect(x: value, y: frame.minY, width: frame.maxX-value, height: frame.height) }
                } else {
                    if low { frame.size.height = value - frame.minY }
                    else { frame = CGRect(x: frame.minX, y: value, width: frame.width, height: frame.maxY-value) }
                }
                return (tile.id, frame)
            })
        }

        func plan(observed: CGRect) -> (divider: CGFloat, frames: [CGWindowID:CGRect])? {
            guard let original = tiles.first(where: { $0.id == activeID }), let side = sides[activeID],
                  observed.width > 0, observed.height > 0 else { return nil }
            let old = original.frame
            let near: (CGFloat,CGFloat) -> Bool = { abs($0 - $1) <= 3 }
            // Reject moving, diagonal/corner resize, or change of an outer edge.
            let requested: CGFloat
            if axis == .horizontal {
                guard near(observed.minY,old.minY),near(observed.maxY,old.maxY),
                      near(side == .low ? observed.minX : observed.maxX, side == .low ? old.minX : old.maxX) else { return nil }
                requested = side == .low ? observed.maxX : observed.minX
            } else {
                guard near(observed.minX,old.minX),near(observed.maxX,old.maxX),
                      near(side == .low ? observed.minY : observed.maxY, side == .low ? old.minY : old.maxY) else { return nil }
                requested = side == .low ? observed.maxY : observed.minY
            }
            guard requested.isFinite else { return nil }
            let divider = min(maximumDivider,max(minimumDivider,requested.rounded()))
            return (divider,frames(at:divider))
        }
    }

    static func near(_ a:CGRect,_ b:CGRect,tolerance:CGFloat = 3) -> Bool {
        abs(a.minX-b.minX)<=tolerance && abs(a.minY-b.minY)<=tolerance &&
        abs(a.maxX-b.maxX)<=tolerance && abs(a.maxY-b.maxY)<=tolerance
    }

    static func begin(activeID:CGWindowID, point:CGPoint, tiles:[Tile], edgeTolerance:CGFloat = 7) -> Session? {
        guard let active = tiles.first(where:{$0.id==activeID}) else {return nil}
        let f=active.frame
        let edges:[(Axis,Side,CGFloat,CGFloat)] = [
            (.horizontal,.high,f.minX,abs(point.x-f.minX)),(.horizontal,.low,f.maxX,abs(point.x-f.maxX)),
            (.vertical,.high,f.minY,abs(point.y-f.minY)),(.vertical,.low,f.maxY,abs(point.y-f.maxY))
        ]
        let nearby=edges.filter { axis,_,_,distance in
            let p = axis == .horizontal ? point.y : point.x
            let min = axis == .horizontal ? f.minY : f.minX
            let max = axis == .horizontal ? f.maxY : f.maxX
            return distance <= edgeTolerance && p >= min && p <= max
        }
        guard nearby.count == 1, let (axis,activeSide,seam,_) = nearby.first else {return nil}
        func classify(_ tile:Tile) -> Side? {
            let low = axis == .horizontal ? tile.frame.maxX : tile.frame.maxY
            let high = axis == .horizontal ? tile.frame.minX : tile.frame.minY
            if abs(low-seam)<=3 { return .low }
            if abs(high-seam)<=3 { return .high }
            return nil
        }
        let possible=tiles.compactMap { tile in classify(tile).map { (tile,$0) } }
        guard classify(active)==activeSide else{return nil}
        func overlap(_ a:Tile,_ b:Tile)->Bool {
            let minA=axis == .horizontal ? a.frame.minY:a.frame.minX
            let maxA=axis == .horizontal ? a.frame.maxY:a.frame.maxX
            let minB=axis == .horizontal ? b.frame.minY:b.frame.minX
            let maxB=axis == .horizontal ? b.frame.maxY:b.frame.maxX
            return min(maxA,maxB)-max(minA,minB)>3
        }
        // Bipartite seam connectivity includes a half against two quarters
        // but not a separate row touching only at a corner.
        var linked=Set([activeID]),changed=true
        while changed {
            changed=false
            for (tile,side) in possible where !linked.contains(tile.id) {
                if possible.contains(where:{linked.contains($0.0.id) && $0.1 != side && overlap(tile,$0.0)}) {
                    linked.insert(tile.id);changed=true
                }
            }
        }
        guard linked.count>=2 else{return nil}
        let members=possible.filter{linked.contains($0.0.id)}
        let sides=Dictionary(uniqueKeysWithValues:members.map{($0.0.id,$0.1)})
        var lower = -CGFloat.greatestFiniteMagnitude, upper = CGFloat.greatestFiniteMagnitude
        for (tile,side) in members {
            let minimum=axis == .horizontal ? tile.minimum.width:tile.minimum.height
            let low=axis == .horizontal ? tile.frame.minX:tile.frame.minY
            let high=axis == .horizontal ? tile.frame.maxX:tile.frame.maxY
            // Existing smaller-than-reported frames aren't expanded by a
            // zero-length drag; otherwise enforce the known app minimum.
            let bounded=min(high-low,max(1,minimum))
            if side == .low { lower=max(lower,low+bounded) }
            else { upper=min(upper,high-bounded) }
        }
        guard lower<=seam+3,upper>=seam-3,lower<=upper else{return nil}
        return Session(activeID:activeID,axis:axis,seam:seam,tiles:members.map(\.0),sides:sides,
                       minimumDivider:lower,maximumDivider:upper)
    }
}

/// Exact snap identity. Foreign handles are accessed only on the serial AX
/// queue. Native windows are re-resolved by windowNumber on the main actor.
final class LinkedNativeTileIdentity: @unchecked Sendable {
    weak var window:NSWindow?
    init(_ window:NSWindow){self.window=window}
}

struct LinkedTileRecord: @unchecked Sendable {
    let id: CGWindowID
    let pid: pid_t
    let identity: SpatialDockProcessIdentity
    let display: CGDirectDisplayID
    let space: UInt64
    let workArea: CGRect
    let minimum: CGSize
    let handle: AXUIElement?
    let nativeIdentity: LinkedNativeTileIdentity?
    var frame: CGRect

    var tile: LinkedWindowTiling.Tile { .init(id:id,frame:frame,minimum:minimum) }

    static func make(id:CGWindowID,app:NSRunningApplication,display:CGDirectDisplayID,
                     displays:[SpatialDockDisplay],workArea:CGRect,frame:CGRect,
                     minimum:CGSize,handle:AXUIElement?,nativeIdentity:LinkedNativeTileIdentity? = nil) -> Self? {
        guard id != 0,let identity=SpatialDockProcessIdentity.read(app),
              let scope=SpatialDockSpaceScope.topology(displays:displays)?.first(where:{$0.display==display}),
              scope.isOrdinary,SpatialDockSpaceScope.spaces(for:[id])==[scope.currentID],
              SpatialDockSpaceScope.workspaceWindowOrder(spaceID:scope.currentID)?.contains(id)==true,
              Self.visibleWindow(id:id,pid:app.processIdentifier) else{return nil}
        return Self(id:id,pid:app.processIdentifier,identity:identity,display:display,space:scope.currentID,
                    workArea:workArea,minimum:minimum,handle:handle,nativeIdentity:nativeIdentity,frame:frame)
    }

    /// Revalidate the exact Quartz window rather than re-enumerating every
    /// application window for each drag/read-back. The native including-window
    /// query preserves owner, level and current visibility evidence.
    static func visibleWindow(id:CGWindowID,pid:pid_t)->Bool {
        guard let rows=CGWindowListCopyWindowInfo(.optionIncludingWindow,id) as? [[String:Any]] else{return false}
        return rows.contains { row in
            guard row[kCGWindowNumber as String] as? CGWindowID == id,
                  row[kCGWindowOwnerPID as String] as? pid_t == pid,
                  row[kCGWindowLayer as String] as? Int == 0,
                  row[kCGWindowIsOnscreen as String] as? Bool == true,
                  (row[kCGWindowAlpha as String] as? Double ?? 1)>0.01,
                  let dict=row[kCGWindowBounds as String] as? [String:Any],
                  let frame=CGRect(dictionaryRepresentation:dict as CFDictionary) else{return false}
            return frame.width>=64 && frame.height>=48
        }
    }
}

private final class LinkedResizeEpoch: @unchecked Sendable {
    private let lock=NSLock()
    private var value:UInt64=0
    func advance()->UInt64 { lock.lock();defer{lock.unlock()};value &+= 1;return value }
    func matches(_ token:UInt64)->Bool {lock.lock();defer{lock.unlock()};return value==token}
}

/// Passive edge observer. No global input tap, event injection, overlays, or
/// persistent polling. AX writes coalesce on a serial worker at at most 30Hz.
@MainActor
final class LinkedWindowResizeController {
    private struct Drag {
        let token:UInt64
        let geometry:LinkedWindowTiling.Session
        let records:[CGWindowID:LinkedTileRecord]
        let displays:[SpatialDockDisplay]
        let primaryTop:CGFloat
        var expected:[CGWindowID:CGRect]
        var lastDivider:CGFloat
        var blockedDivider:CGFloat?
        let startPoint:CGPoint
        var latestPoint:CGPoint
        var didDrag=false
    }
    private var records:[CGWindowID:LinkedTileRecord]=[:]
    private var global:Any?,local:Any?
    private var drag:Drag?
    private var pending=false,pendingFinal=false,updating=false,scheduled=false
    private var lastUpdate:TimeInterval=0
    private let queue=DispatchQueue(label:"com.local.FinderX.linkedResize.ax",qos:.userInitiated)
    private let epoch=LinkedResizeEpoch()

    func cancelGesture() {
        _=epoch.advance();drag=nil;pending=false;pendingFinal=false
    }
    #if DEBUG
    /// Test the same epoch gate checked before asynchronous AX operations.
    func enqueueCancellationFixture() -> UInt64 {
        pending = true
        pendingFinal = true
        return epoch.advance()
    }
    func cancellationFixtureIsInvalidated(_ token: UInt64) -> Bool {
        !epoch.matches(token) && !pending && !pendingFinal && drag == nil
    }
    #endif

    func stop() {
        cancelGesture();records.removeAll()
        if let global { NSEvent.removeMonitor(global);self.global=nil }
        if let local { NSEvent.removeMonitor(local);self.local=nil }
    }
    func record(_ record:LinkedTileRecord) {
        guard AppSettings.shared.windowManagementEnabled else{return}
        cancelGesture()
        // An explicitly snapped replacement owns its slot; never resize
        // former managed windows hidden underneath it.
        records=records.filter { id,other in
            id != record.id && (other.space != record.space || other.display != record.display ||
                SpatialDockPolicy.area(other.frame.intersection(record.frame)) < 16)
        }
        records[record.id]=record
        if records.count>16 { records.removeValue(forKey:records.keys.first(where:{$0 != record.id})!) }
        installIfNeeded()
    }
    func forget(_ id:CGWindowID) { cancelGesture();records.removeValue(forKey:id) }

    private func installIfNeeded() {
        guard global==nil,local==nil else{return}
        let types:NSEvent.EventTypeMask=[.leftMouseDown,.leftMouseDragged,.leftMouseUp]
        global=NSEvent.addGlobalMonitorForEvents(matching:types){[weak self] event in
            let kind=event.type,point=NSEvent.mouseLocation
            Task{@MainActor [weak self] in self?.observe(kind,point:point)}
        }
        local=NSEvent.addLocalMonitorForEvents(matching:types){[weak self] event in
            self?.observe(event.type,point:NSEvent.mouseLocation);return event
        }
    }
    private func observe(_ type:NSEvent.EventType,point:CGPoint) {
        guard records.count>=2 else{return}
        switch type {
        case .leftMouseDown: begin(point)
        case .leftMouseDragged:
            guard var state=drag else{return}
            state.latestPoint=point
            state.didDrag = state.didDrag || hypot(point.x-state.startPoint.x,point.y-state.startPoint.y)>2
            drag=state
            if state.didDrag {request(final:false)}
        case .leftMouseUp:
            guard var state=drag,state.didDrag else{cancelGesture();return}
            state.latestPoint=point;drag=state
            request(final:true)
        default:break
        }
    }
    private func begin(_ point:CGPoint) {
        cancelGesture()
        // Early exit for clicks nowhere near a managed edge.
        guard records.values.contains(where:{ rect in
            rect.frame.insetBy(dx:-8,dy:-8).contains(point) &&
            !rect.frame.insetBy(dx:8,dy:8).contains(point)
        }) else{return}
        let screens=NSScreen.screens
        guard let top=screens.first(where:{$0.frame.origin == .zero})?.frame.maxY ?? screens.first?.frame.maxY else{return}
        let displays=screens.compactMap{screen in SpatialDockController.displayID(screen).map{SpatialDockDisplay(id:$0,bounds:CGDisplayBounds($0))}}
        guard let rows=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] else{return}
        var live:[CGWindowID:(pid_t,CGRect)]=[:]
        var hit:CGWindowID?
        for row in rows {
            guard row[kCGWindowLayer as String] as? Int==0,
                  (row[kCGWindowAlpha as String] as? Double ?? 1)>0.01,
                  let id=row[kCGWindowNumber as String] as? CGWindowID,
                  let pid=row[kCGWindowOwnerPID as String] as? pid_t,
                  let dict=row[kCGWindowBounds as String] as? [String:Any],
                  let frame=CGRect(dictionaryRepresentation:dict as CFDictionary) else{continue}
            let cocoa=CGRect(x:frame.minX,y:top-frame.maxY,width:frame.width,height:frame.height)
            live[id]=(pid,cocoa)
            if hit==nil,cocoa.insetBy(dx:-2,dy:-2).contains(point) { hit=id }
        }
        guard let hit,let active=records[hit],let screen=screens.first(where:{SpatialDockController.displayID($0)==active.display}),
              LinkedWindowTiling.near(SpatialDockWorkArea.shared.visibleFrame(for:screen),active.workArea) else{return}
        let eligible=records.values.filter { record in
            guard record.space==active.space,record.display==active.display,
                  let actual=live[record.id],actual.0==record.pid,
                  LinkedWindowTiling.near(actual.1,record.frame) else{return false}
            return Self.validScope(record,displays:displays)
        }
        guard let geometry=LinkedWindowTiling.begin(activeID:hit,point:point,tiles:eligible.map(\.tile)) else{return}
        let members=eligible.filter{geometry.sides[$0.id] != nil}
        let token=epoch.advance()
        drag=Drag(token:token,geometry:geometry,records:Dictionary(uniqueKeysWithValues:members.map{($0.id,$0)}),
                  displays:displays,primaryTop:top,expected:Dictionary(uniqueKeysWithValues:members.map{($0.id,$0.frame)}),
                  lastDivider:geometry.seam,startPoint:point,latestPoint:point)
    }

    private func request(final:Bool) {
        guard drag != nil else{return}
        pending=true;pendingFinal = pendingFinal || final
        guard !updating,!scheduled else{return}
        let delay=final ? 0:max(0,1.0/30-(ProcessInfo.processInfo.systemUptime-lastUpdate))
        if delay>0 {
            scheduled=true
            DispatchQueue.main.asyncAfter(deadline:.now()+delay){[weak self] in
                guard let self else{return};self.scheduled=false;self.launch()
            }
        } else { launch() }
    }
    private func launch() {
        guard !updating,pending,drag != nil else{return}
        let final=pendingFinal;pending=false;pendingFinal=false;updating=true
        lastUpdate=ProcessInfo.processInfo.systemUptime
        Task{@MainActor [weak self] in
            guard let self else{return}
            await self.update(final:final)
            self.updating=false
            if self.pending { self.request(final:self.pendingFinal) }
        }
    }

    private func update(final:Bool) async {
        guard var state=drag,let active=state.records[state.geometry.activeID] else{return}
        guard let screen=NSScreen.screens.first(where:{SpatialDockController.displayID($0)==active.display}),
              LinkedWindowTiling.near(SpatialDockWorkArea.shared.visibleFrame(for:screen),active.workArea),
              let observed=await read(active,state:state) else{invalidate(state);return}
        guard epoch.matches(state.token) else{return}
        guard let plan=state.geometry.plan(observed:observed) else{invalidate(state);return}
        // A programmatic work-area adjustment, snap, or unrelated movement
        // is not a native divider drag. Require a real mouse displacement
        // consistent with the active edge's movement.
        let p=drag?.latestPoint ?? state.latestPoint
        let mouseDelta=state.geometry.axis == .horizontal ? p.x-state.startPoint.x:p.y-state.startPoint.y
        let edgeDelta=plan.divider-state.geometry.seam
        if abs(edgeDelta)>3 && (edgeDelta*mouseDelta<0 || abs(edgeDelta)>abs(mouseDelta)+8) {
            if final {invalidate(state)}
            return
        }
        let siblings=state.records.values.filter{$0.id != active.id}.sorted{$0.id<$1.id}
        // Validate every sibling before changing any of them; a manually
        // redirected window or a recycled ID aborts the entire update.
        for item in siblings {
            guard let frame=await read(item,state:state),epoch.matches(state.token),
                  let expected=state.expected[item.id],LinkedWindowTiling.near(frame,expected) else{
                invalidate(state);return
            }
        }
        let blocked=state.blockedDivider.map {
            ($0>state.lastDivider && plan.divider >= $0-1) || ($0<state.lastDivider && plan.divider <= $0+1)
        } ?? false
        var success = !blocked
        var unreadableWrite=false
        var written:[(LinkedTileRecord,CGRect,CGRect)]=[]
        if !blocked {
            for item in siblings {
                guard let target=plan.frames[item.id],let old=state.expected[item.id],
                      epoch.matches(state.token) else{success=false;break}
                if LinkedWindowTiling.near(target,old,tolerance:0.7) {continue}
                guard let actual=await write(item,target:target,expected:old,state:state),epoch.matches(state.token) else{success=false;unreadableWrite=true;break}
                written.append((item,old,actual))
                if !LinkedWindowTiling.near(actual,target) {success=false;break}
            }
        }
        if success {
            state.lastDivider=plan.divider
            state.blockedDivider=nil
            for (item,_,actual) in written {state.expected[item.id]=actual}
        } else {
            // A sibling may enforce an undisclosed AX minimum. Return to the
            // last mutually accepted seam rather than stretching its outer
            // edge, then settle the dragged window only when the user releases.
            for (item,old,actual) in written.reversed() {
                guard epoch.matches(state.token),let restored=await write(item,target:old,expected:actual,state:state),
                      LinkedWindowTiling.near(restored,old) else{invalidate(state);return}
            }
            if unreadableWrite { invalidate(state);return }
            state.blockedDivider=plan.divider
        }
        guard epoch.matches(state.token) else{return}
        if final {
            guard let activeTarget=state.geometry.frames(at:state.lastDivider)[active.id] else{invalidate(state);return}
            var actual=observed
            if !LinkedWindowTiling.near(observed,activeTarget) {
                // Never fight the native resize while the mouse is down.
                guard let settled=await write(active,target:activeTarget,expected:observed,state:state),
                      LinkedWindowTiling.near(settled,activeTarget),epoch.matches(state.token) else{invalidate(state);return}
                actual=settled
            }
            state.expected[active.id]=actual
            for (id,frame) in state.expected {records[id]?.frame=frame}
            cancelGesture()
        } else {
            if let latest=drag,latest.token==state.token {
                state.latestPoint=latest.latestPoint;state.didDrag=latest.didDrag
            }
            drag=state
        }
    }

    private func invalidate(_ state:Drag) {
        guard epoch.matches(state.token) else{return}
        for id in state.records.keys { records.removeValue(forKey:id) }
        cancelGesture()
    }

    nonisolated private static func validScope(_ record:LinkedTileRecord,displays:[SpatialDockDisplay])->Bool {
        guard let running=NSRunningApplication(processIdentifier:record.pid),
              SpatialDockProcessIdentity.read(running)==record.identity,!running.isHidden,
              SpatialDockSpaceScope.topology(displays:displays)?.contains(where:{$0.display==record.display && $0.isOrdinary && $0.currentID==record.space})==true,
              SpatialDockSpaceScope.spaces(for:[record.id])==[record.space],
              SpatialDockSpaceScope.workspaceWindowOrder(spaceID:record.space)?.contains(record.id)==true,
              LinkedTileRecord.visibleWindow(id:record.id,pid:record.pid) else{return false}
        return true
    }

    private func native(_ record:LinkedTileRecord)->NSWindow? {
        guard record.pid==getpid(),let window=record.nativeIdentity?.window,
              NSApp.windows.contains(where:{$0 === window}),!(window is NSPanel),window.isVisible,
              !window.isMiniaturized,window.styleMask.contains(.resizable),!window.styleMask.contains(.fullScreen),
              SpatialDockPolicy.windowID(for:window.windowNumber)==record.id else{return nil}
        return window
    }
    private func read(_ record:LinkedTileRecord,state:Drag) async -> CGRect? {
        guard epoch.matches(state.token) else{return nil}
        if record.handle==nil || record.pid==getpid() {
            guard Self.validScope(record,displays:state.displays) else{return nil}
            return native(record)?.frame
        }
        let gate=epoch,token=state.token,top=state.primaryTop,displays=state.displays
        return await withCheckedContinuation{continuation in
            queue.async {
                guard gate.matches(token),Self.validScope(record,displays:displays),
                      let handle=record.handle,Self.validAX(handle,record:record) else{continuation.resume(returning:nil);return}
                continuation.resume(returning:Self.axFrame(handle,top:top))
            }
        }
    }
    private func write(_ record:LinkedTileRecord,target:CGRect,expected:CGRect,state:Drag) async -> CGRect? {
        guard epoch.matches(state.token) else{return nil}
        if record.handle==nil || record.pid==getpid() {
            // Finder X's own windows are resized natively on the main thread, even if a handle was attached.
            guard Self.validScope(record,displays:state.displays),let window=native(record),
                  LinkedWindowTiling.near(window.frame,expected) else{return nil}
            window.setFrame(target,display:true,animate:false);return window.frame
        }
        let gate=epoch,token=state.token,top=state.primaryTop,displays=state.displays
        return await withCheckedContinuation{continuation in
            queue.async {
                guard gate.matches(token),Self.validScope(record,displays:displays),
                      let handle=record.handle,Self.validAX(handle,record:record),
                      let before=Self.axFrame(handle,top:top),LinkedWindowTiling.near(before,expected) else{
                    continuation.resume(returning:nil);return
                }
                // Resize first; set position only when needed. Reading back
                // lets an app's own min/max sizing remain authoritative.
                var size=target.size
                if abs(before.width-size.width)>0.5 || abs(before.height-size.height)>0.5 {
                    var settable=DarwinBoolean(false)
                    guard AXUIElementIsAttributeSettable(handle,kAXSizeAttribute as CFString,&settable) == .success,settable.boolValue else{
                        continuation.resume(returning:before);return
                    }
                    if let value=AXValueCreate(.cgSize,&size) { _=AXUIElementSetAttributeValue(handle,kAXSizeAttribute as CFString,value) }
                }
                guard gate.matches(token),Self.validScope(record,displays:displays),Self.validAX(handle,record:record),
                      let sized=Self.axFrame(handle,top:top) else{continuation.resume(returning:nil);return}
                if abs(sized.minX-target.minX)>0.5 || abs(sized.minY-target.minY)>0.5 {
                    var point=CGPoint(x:target.minX,y:top-target.minY-sized.height)
                    var settable=DarwinBoolean(false)
                    guard AXUIElementIsAttributeSettable(handle,kAXPositionAttribute as CFString,&settable) == .success,settable.boolValue else{
                        continuation.resume(returning:sized);return
                    }
                    if let value=AXValueCreate(.cgPoint,&point) { _=AXUIElementSetAttributeValue(handle,kAXPositionAttribute as CFString,value) }
                }
                continuation.resume(returning:Self.axFrame(handle,top:top))
            }
        }
    }
    nonisolated private static func validAX(_ handle:AXUIElement,record:LinkedTileRecord)->Bool {
        AXUIElementSetMessagingTimeout(handle,0.12)
        var owner:pid_t=0,full:CFTypeRef?
        guard AXUIElementGetPid(handle,&owner) == .success,owner==record.pid,
              SpatialDockAXWindowID.read(handle)==record.id,DockWindowActionExecutor.isStandard(handle),
              DockWindowActionExecutor.minimizedState(handle) == .visible else{return false}
        _=AXUIElementCopyAttributeValue(handle,"AXFullScreen" as CFString,&full)
        return (full as? NSNumber)?.boolValue != true
    }
    nonisolated static func axFrame(_ handle:AXUIElement,top:CGFloat)->CGRect? {
        var p:CFTypeRef?,s:CFTypeRef?
        guard AXUIElementCopyAttributeValue(handle,kAXPositionAttribute as CFString,&p) == .success,
              AXUIElementCopyAttributeValue(handle,kAXSizeAttribute as CFString,&s) == .success,
              let p,let s,CFGetTypeID(p)==AXValueGetTypeID(),CFGetTypeID(s)==AXValueGetTypeID() else{return nil}
        var point=CGPoint.zero,size=CGSize.zero
        guard AXValueGetValue(p as! AXValue,.cgPoint,&point),AXValueGetValue(s as! AXValue,.cgSize,&size) else{return nil}
        return CGRect(x:point.x,y:top-point.y-size.height,width:size.width,height:size.height)
    }
    nonisolated static func axMinimum(_ handle:AXUIElement)->CGSize {
        var value:CFTypeRef?,size=CGSize.zero
        for key in ["AXMinimumSize","AXMinSize"] {
            if AXUIElementCopyAttributeValue(handle,key as CFString,&value) == .success,let value,
               CFGetTypeID(value)==AXValueGetTypeID(),AXValueGetValue(value as! AXValue,.cgSize,&size),
               size.width.isFinite,size.height.isFinite,size.width>0,size.height>0 {return size}
        }
        return CGSize(width:120,height:80)
    }
}

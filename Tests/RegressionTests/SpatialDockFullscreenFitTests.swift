import AppKit
import QuartzCore
import XCTest
@testable import FinderX

final class SpatialDockFullscreenFitTests: XCTestCase {
    private func rail(_ count:Int) -> [SpatialDockRailItem] {
        var apps: [SpatialDockRailItem] = []
        for index in 0..<count {
            let pid = pid_t(index + 100)
            let section: SpatialDockRailSection = index < 4 ? .pinnedApps : .windows
            let title = "Fixture \(index + 1)"
            let item = SpatialDockRailItem(id: .process(pid), section: section, title: title,
                                           isUnifiedApplication: true, unifiedPIDs: [pid])
            apps.append(item)
        }
        apps.append(SpatialDockRailItem(id: .trash, section: .resources, title: "Trash"))
        return apps
    }
    private let activities = [SpatialDockRailSlot(id:.music,section:.activity,width:172),
                              SpatialDockRailSlot(id:.activity(.pressure),section:.activity,width:52)]

    func testFullscreenFitUsesLargestSafeSizeAndNeverHidesAppsForHoverReservation() {
        let source=rail(31), width:CGFloat=1704
        let fit=SpatialDockRailLayout.fitRail(source,availableWidth:width,activitySlots:activities,activityExpansion:80)
        XCTAssertLessThanOrEqual(fit.contentWidth,width)
        XCTAssertEqual(fit.shown.map(\.id),source.map(\.id))
        XCTAssertLessThan(fit.iconSide,48);XCTAssertGreaterThanOrEqual(fit.iconSide,32)
        let slots=SpatialDockRailLayout.slots(items:fit.shown,iconSide:fit.iconSide,activitySlots:activities)
        XCTAssertLessThanOrEqual(SpatialDockRailLayout.total(slots)+16+80,width)
        let next=SpatialDockRailLayout.slots(items:fit.shown,iconSide:fit.iconSide+1,activitySlots:activities)
        XCTAssertGreaterThan(SpatialDockRailLayout.total(next)+16+80,width)
        let compactMin=SpatialDockRailLayout.total(SpatialDockRailLayout.slots(items:source,iconSide:32,activitySlots:activities))+16
        // All fit at the minimum, but the old full expansion pre-reservation
        // would have hidden multiple applications. Prefer the direct tiles.
        let tight=SpatialDockRailLayout.fitRail(source,availableWidth:compactMin,activitySlots:activities,activityExpansion:122)
        XCTAssertEqual(tight.shown.map(\.id), source.map(\.id));XCTAssertEqual(tight.iconSide,32);XCTAssertEqual(tight.contentWidth,compactMin,accuracy:0.01)
        let wide=SpatialDockRailLayout.fitRail(rail(41),availableWidth:4000,activitySlots:activities,activityExpansion:80)
        XCTAssertLessThanOrEqual(wide.contentWidth,4000);XCTAssertEqual(wide.iconSide,48);XCTAssertGreaterThan(wide.shown.count,32)
    }

    func testDenseRailKeepsRealIconsAndEdgeHoverTraversesEveryEntry() throws {
        let source=rail(45), width:CGFloat=920
        let fit=SpatialDockRailLayout.fitRail(source,availableWidth:width,activitySlots:activities,activityExpansion:80)
        XCTAssertEqual(fit.iconSide,32)
        XCTAssertEqual(fit.shown.map(\.id),source.map(\.id))
        XCTAssertGreaterThan(fit.contentWidth,width)
        let slots=SpatialDockRailLayout.slots(items:fit.shown,iconSide:fit.iconSide,activitySlots:activities)
        let limit=SpatialDockRailLayout.scrollLimit(slots,width:width)
        let start=SpatialDockRailLayout.viewportPlacements(slots,width:width,offset:0,pointer:nil,reduced:false)
        let end=SpatialDockRailLayout.viewportPlacements(slots,width:width,offset:limit,pointer:nil,reduced:false)
        XCTAssertGreaterThanOrEqual(start.first!.center-start.first!.width/2,11.9)
        XCTAssertLessThanOrEqual(end.last!.center+end.last!.width/2,width-11.9)
        XCTAssertEqual(start.map(\.id),end.map(\.id))
        var accessible=Set<SpatialDockRailID>()
        for offset in Array(stride(from:CGFloat(0),through:limit,by:width/2)) + [limit] {
            let placed=SpatialDockRailLayout.viewportPlacements(slots,width:width,offset:offset,pointer:nil,reduced:false)
            accessible.formUnion(placed.filter{$0.center-$0.width/2>=0 && $0.center+$0.width/2<=width}.map(\.id))
        }
        XCTAssertEqual(accessible,Set(slots.map(\.id)))
        func velocity(_ x:CGFloat,_ offset:CGFloat,_ y:CGFloat=32)->CGFloat {
            SpatialDockRailLayout.edgeScrollVelocity(pointer:.init(x:x,y:y),width:width,offset:offset,limit:limit)
        }
        XCTAssertEqual(velocity(2,0),0)
        XCTAssertGreaterThan(velocity(width-2,0),0)
        XCTAssertLessThan(velocity(2,limit),0)
        XCTAssertEqual(velocity(width-2,limit),0)
        XCTAssertEqual(velocity(width/2,limit/2),0)
        XCTAssertEqual(velocity(width-2,0,90),0)
    }

    func testDenseFullscreenFitAndPointerPlacementBudget() {
        let source=rail(60), width:CGFloat=2820
        var fitTimes:[Double]=[], moveTimes:[Double]=[]
        for i in 0..<300 {
            let t=CACurrentMediaTime()
            let fit=SpatialDockRailLayout.fitRail(source,availableWidth:width,activitySlots:activities,activityExpansion:80)
            fitTimes.append((CACurrentMediaTime()-t)*1000)
            let slots=SpatialDockRailLayout.slots(items:fit.shown,iconSide:fit.iconSide,activitySlots:activities)
            let t2=CACurrentMediaTime()
            let placed=SpatialDockRailLayout.placements(slots,width:width,pointer:CGFloat(i%120)/120*width,reduced:false,preserveEdgePadding:true)
            moveTimes.append((CACurrentMediaTime()-t2)*1000)
            XCTAssertEqual(placed.count,slots.count)
            XCTAssertTrue(placed.allSatisfy{$0.center.isFinite && $0.width.isFinite})
        }
        func p95(_ times:[Double])->Double {let sorted=times.sorted();return sorted[Int(Double(times.count-1)*0.95)]}
        print(String(format:"FULLSCREEN_FIT_BUDGET fitP95=%.3fms pointerP95=%.3fms",p95(fitTimes),p95(moveTimes)))
        XCTAssertLessThan(p95(fitTimes),5)
        XCTAssertLessThan(p95(moveTimes),1)
    }

    #if DEBUG
    /// Real production bar with an injected monotonic frame source, not a
    /// duplicate model. The undisplayed panel cannot receive real pointer or
    /// occlusion events from the user's desktop.
    @MainActor
    func testActualBarHoverScrollClickCancellationAndWidthRecovery() throws {
        _ = NSApplication.shared
        let bar = SpatialDockBarView(frame:CGRect(x:0,y:0,width:920,height:64))
        bar.useManualEdgeClockForTesting()
        let window = NSPanel(contentRect:CGRect(x:0,y:0,width:920,height:64),
                             styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        window.contentView=bar
        defer { bar.releaseResources(); window.close() }
        XCTAssertFalse(window.isVisible)
        let source = rail(31)
        var selected:[SpatialDockRailID]=[]
        bar.selectItem={item,_,_ in selected.append(item.id)}
        func render(_ width:CGFloat,fullscreen:Bool) {
            bar.setFullscreenLayout(fullscreen)
            window.setContentSize(.init(width:width,height:64))
            bar.frame=CGRect(x:0,y:0,width:width,height:64)
            _=bar.renderRail(source,media:nil,availableWidth:width,icon:{_ in nil})
            bar.layoutSubtreeIfNeeded()
            bar.settle(immediate:true)
        }
        func event(_ type:NSEvent.EventType,_ point:CGPoint) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with:type,location:bar.convert(point,to:nil),modifierFlags:[],
                timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,
                clickCount:type == .mouseMoved ? 0:1,pressure:type == .mouseMoved ? 0:1))
        }
        var now:Double=1
        func frames(_ n:Int,hz:Double=120) {
            for _ in 0..<n { now += 1/hz; bar.tickEdgeClockForTesting(timestamp:now,interval:1/hz) }
        }
        func move(_ x:CGFloat) throws {bar.mouseMoved(with:try event(.mouseMoved,CGPoint(x:x,y:32)))}
        render(920,fullscreen:true)
        XCTAssertEqual(bar.railItemIDs,source.map(\.id))
        let initial=try XCTUnwrap(bar.membershipFrames[.trash]).minX
        XCTAssertGreaterThan(initial,bar.bounds.maxX)
        try move(918)
        XCTAssertTrue(bar.edgeScrollInFlight)
        frames(30)
        XCTAssertEqual(try XCTUnwrap(bar.membershipFrames[.trash]).minX,initial,accuracy:0.01,"No movement before dwell")
        bar.finishEdgeDwellForTesting()
        frames(30)
        XCTAssertLessThan(try XCTUnwrap(bar.membershipFrames[.trash]).minX,initial-50)
        // Center leave cancels the real clock and preserves viewport geometry.
        try move(460)
        XCTAssertFalse(bar.edgeScrollInFlight)
        let stopped=try XCTUnwrap(bar.membershipFrames[.trash]).minX
        frames(120)
        XCTAssertEqual(try XCTUnwrap(bar.membershipFrames[.trash]).minX,stopped,accuracy:0.5)
        // Same real responder path at a different refresh cadence reaches the
        // last control without guessing a scroll transform or click index.
        try move(918)
        bar.finishEdgeDwellForTesting()
        frames(240,hz:60)
        let trash=try XCTUnwrap(bar.membershipFrames[.trash])
        XCTAssertTrue(bar.bounds.contains(trash))
        let click=CGPoint(x:trash.midX,y:trash.midY)
        bar.mouseDown(with:try event(.leftMouseDown,click))
        bar.mouseUp(with:try event(.leftMouseUp,click))
        XCTAssertEqual(selected,[.trash])
        try move(2)
        bar.finishEdgeDwellForTesting()
        frames(18)
        bar.prepareForScopeChange()
        XCTAssertFalse(bar.edgeScrollInFlight)
        let reset=try XCTUnwrap(bar.membershipFrames[source[0].id]).minX
        frames(60)
        XCTAssertEqual(try XCTUnwrap(bar.membershipFrames[source[0].id]).minX,reset,accuracy:0.5)
        // A pending dwell cannot survive view hide or detachment.
        try move(918)
        bar.isHidden=true
        XCTAssertFalse(bar.edgeScrollInFlight)
        bar.isHidden=false
        render(1704,fullscreen:false)
        XCTAssertEqual(bar.railItemIDs,source.map(\.id))
        XCTAssertTrue(bar.membershipFrames.values.allSatisfy{bar.bounds.contains($0)})
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(bar.membershipFrames[source[0].id]).width,32)
        render(1900,fullscreen:true)
        XCTAssertEqual(try XCTUnwrap(bar.membershipFrames[source[0].id]).width,48,accuracy:0.01)
        print("DOCK_EDGE_MANUAL nativeResponder=1 dwell=1 cadence60=1 cadence120=1 cancellation=1 scopeReset=1 click=1 widthRecovery=1")
    }
    #endif

    /// Real WindowServer/cadence acceptance remains separate from required
    /// deterministic geometry because the physical pointer and session are
    /// not owned by XCTest. This never posts input to the user's desktop.
    @MainActor
    func testNativeActualBarHoverScrollClickCancellationAndWidthRecovery() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_NATIVE_DOCK_HOVER"] == "1" ||
              ProcessInfo.processInfo.environment["FINDERX_EXTENDED_PERF"] == "1" else {
            throw XCTSkip("Opt-in live WindowServer edge-hover and real cadence; deterministic responder/geometry is mandatory separately")
        }
        _=NSApplication.shared
        func locked()->Bool {
            let session=CGSessionCopyCurrentDictionary() as? [String:Any] ?? [:]
            return (session["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue == true
        }
        guard !locked(),let screen=NSScreen.main,screen.visibleFrame.width>=920 else {
            throw XCTSkip("Native hover driver requires an unlocked visible display")
        }
        let bar=SpatialDockBarView(frame:CGRect(x:0,y:0,width:920,height:64))
        let window=NSPanel(contentRect:CGRect(x:screen.visibleFrame.midX-460,y:screen.visibleFrame.midY+100,width:920,height:64),
                           styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false,screen:screen)
        window.isReleasedWhenClosed=false;window.hidesOnDeactivate=false;window.level = .statusBar;window.contentView=bar
        window.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary]
        window.orderFrontRegardless()
        defer {bar.releaseResources();window.orderOut(nil);window.close()}
        let source=rail(31)
        var selected:[SpatialDockRailID]=[]
        bar.selectItem={item,_,_ in selected.append(item.id)}
        func render(_ width:CGFloat, fullscreen:Bool) {
            bar.setFullscreenLayout(fullscreen)
            window.setContentSize(.init(width:width,height:64))
            bar.frame=CGRect(x:0,y:0,width:width,height:64)
            _=bar.renderRail(source,media:nil,availableWidth:width,icon:{_ in nil})
            bar.settle(immediate:true)
            RunLoop.main.run(until:Date().addingTimeInterval(0.06))
            bar.settle(immediate:true)
        }
        func move(_ point:CGPoint) throws {
            let event=try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved,location:bar.convert(point,to:nil),modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0))
            bar.mouseMoved(with:event)
        }
        render(920,fullscreen:true)
        // Nonactivating panels may be ordered on screen while WindowServer's
        // occlusion bit is false. Delivered hover events are the start signal.
        guard window.isVisible,window.occlusionState.contains(.visible),!locked() else {
            throw XCTSkip("Native hover fixture is not actually visible to WindowServer")
        }
        let pointerBefore=NSEvent.mouseLocation
        // The synthetic responder event must not race a physical tracking
        // event. Explicitly detect physical pointer changes or session loss.
        func assertUninterrupted() throws {
            if locked() || !window.isVisible || !window.occlusionState.contains(.visible) {
                throw XCTSkip("Native hover interrupted by lock/occlusion")
            }
            if hypot(NSEvent.mouseLocation.x-pointerBefore.x,NSEvent.mouseLocation.y-pointerBefore.y)>2 {
                throw XCTSkip("Native hover interrupted by physical pointer movement")
            }
        }
        XCTAssertEqual(bar.railItemIDs,source.map(\.id))
        let initial=try XCTUnwrap(bar.membershipFrames[.trash]).minX
        XCTAssertGreaterThan(initial,bar.bounds.maxX)
        // Correctness, not a fixed-time performance assertion: the native
        // screen link may start late when another AppKit test window is
        // retiring. The separate cadence benchmark measures the real delay.
        func waitFor(_ seconds: TimeInterval, _ condition: () -> Bool) throws -> Bool {
            let deadline = Date().addingTimeInterval(seconds)
            while !condition(), Date() < deadline {
                try assertUninterrupted()
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
            try assertUninterrupted()
            return condition()
        }
        try move(CGPoint(x:918,y:32))
        guard try waitFor(1.8,{ (bar.membershipFrames[.trash]?.minX ?? initial) < initial-50 }) else {
            XCTFail("Uninterrupted native hover must advance actual controls; dwell/clock stalled")
            return
        }
        try move(CGPoint(x:460,y:32))
        XCTAssertFalse(bar.edgeScrollInFlight)
        RunLoop.main.run(until:Date().addingTimeInterval(0.08))
        let stopped = try XCTUnwrap(bar.membershipFrames[.trash]).minX
        RunLoop.main.run(until:Date().addingTimeInterval(0.25))
        XCTAssertEqual(try XCTUnwrap(bar.membershipFrames[.trash]).minX,stopped,accuracy:0.5)
        try move(CGPoint(x:918,y:32))
        guard try waitFor(2.6,{bar.membershipFrames[.trash].map{bar.bounds.contains($0)} ?? false}) else {
            XCTFail("Uninterrupted native hover must reach final control")
            return
        }
        let trash=try XCTUnwrap(bar.membershipFrames[.trash])
        XCTAssertTrue(bar.bounds.contains(trash), "The last real control becomes directly clickable")
        let clickPoint=CGPoint(x:trash.midX,y:trash.midY)
        for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
            let event=try XCTUnwrap(NSEvent.mouseEvent(with:type,location:bar.convert(clickPoint,to:nil),modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1))
            if type == .leftMouseDown {bar.mouseDown(with:event)} else {bar.mouseUp(with:event)}
        }
        XCTAssertEqual(selected,[.trash])
        try move(CGPoint(x:2,y:32))
        RunLoop.main.run(until:Date().addingTimeInterval(0.4))
        bar.prepareForScopeChange()
        XCTAssertFalse(bar.edgeScrollInFlight)
        RunLoop.main.run(until:Date().addingTimeInterval(0.04))
        let reset=try XCTUnwrap(bar.membershipFrames[source[0].id]).minX
        RunLoop.main.run(until:Date().addingTimeInterval(0.25))
        XCTAssertEqual(try XCTUnwrap(bar.membershipFrames[source[0].id]).minX,reset,accuracy:0.5)
        render(1704,fullscreen:false)
        XCTAssertEqual(bar.railItemIDs,source.map(\.id))
        XCTAssertTrue(bar.membershipFrames.values.allSatisfy{bar.bounds.contains($0)})
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(bar.membershipFrames[source[0].id]).width,32)
        render(1900,fullscreen:true)
        XCTAssertEqual(try XCTUnwrap(bar.membershipFrames[source[0].id]).width,48,accuracy:0.01)
    }

    @MainActor
    func testDenseNativeRailScrollRenderBudget() throws {
        _=NSApplication.shared
        let bar=SpatialDockBarView(frame:CGRect(x:0,y:0,width:920,height:64))
        defer {bar.releaseResources()}
        let source=rail(60)
        _=bar.renderRail(source,media:nil,availableWidth:920,icon:{_ in nil})
        bar.settle(immediate:true)
        let before=try XCTUnwrap(bar.membershipFrames[.trash]).minX
        // Generate native wheel events without posting to the user's input stream.
        let forward=try XCTUnwrap(CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:2,wheel1:0,wheel2:-12,wheel3:0))
        let backward=try XCTUnwrap(CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:2,wheel1:0,wheel2:12,wheel3:0))
        let events=try [forward,backward].map { try XCTUnwrap(NSEvent(cgEvent:$0)) }
        var times:[Double]=[]
        bar.scrollWheel(with:events[0])
        XCTAssertLessThan(try XCTUnwrap(bar.membershipFrames[.trash]).minX,before)
        for i in 0..<120 {
            let t=CACurrentMediaTime()
            bar.scrollWheel(with:events[i%2])
            times.append((CACurrentMediaTime()-t)*1000)
        }
        let p95=times.sorted()[Int(Double(times.count-1)*0.95)]
        print(String(format:"DENSE_NATIVE_SCROLL_BUDGET p95=%.3fms",p95))
        XCTAssertLessThan(p95,12,"Native view updates must fit within a 60Hz frame")
    }

    /// Native display-link plus actual presentation-frame motion, not merely
    /// the CPU cost of an isolated scrollWheel call. No global input events.
    @MainActor
    func testNativeDenseEdgeHoverCadence() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_EXTENDED_PERF"] == "1",
              #available(macOS 14, *), !FinderMotion.shouldReduceMotion else { throw XCTSkip("Opt-in native dense rail cadence") }
        _=NSApplication.shared
        guard let screen=NSScreen.main else {throw XCTSkip("Need a visible display")}
        let width=min(CGFloat(920),screen.visibleFrame.width-50)
        guard width>=640 else {throw XCTSkip("Need a visible display")}
        let panel=NSPanel(contentRect:CGRect(x:screen.visibleFrame.midX-width/2,y:screen.visibleFrame.midY+100,width:width,height:64),
                          styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false,screen:screen)
        panel.isReleasedWhenClosed=false;panel.hidesOnDeactivate=false;panel.isOpaque=false;panel.backgroundColor = .clear
        panel.level = .statusBar;panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary]
        let bar=SpatialDockBarView(frame:CGRect(x:0,y:0,width:width,height:64))
        panel.contentView=bar;panel.orderFrontRegardless()
        defer {bar.releaseResources();panel.orderOut(nil);panel.close()}
        let source=rail(60)
        let icon=NSImage(systemSymbolName:"app.fill",accessibilityDescription:nil).flatMap(SpatialDockIconRaster.image)
        let track=try XCTUnwrap(SpatialMediaTrack.event(source:.music,title:"Synthetic playback",artist:"Fixture",state:"playing",durationMS:120000,positionMS:16000,now:0))
        let pressure=SpatialDockPressurePresentation.snapshot(.init(cpuPercent:32,memoryPressure:.normal,thermalState:.nominal,memoryPercent:60,gpuPercent:15),signal:nil)
        bar.renderRail(source,media:track,availableWidth:width,activities:[.playing(track),pressure],musicPinned:true,icon:{_ in icon})
        bar.settle(immediate:true)
        RunLoop.main.run(until:Date().addingTimeInterval(0.25))
        let last=try XCTUnwrap(bar.membershipFrames[.trash])
        XCTAssertGreaterThan(last.minX,width)
        let meter=MotionLabFrameMeter()
        var result:MotionLabFrameReport?
        var startX:CGFloat?,currentX:CGFloat?
        var previousChange:Double?,firstChange:Double?,changeIntervals:[Double]=[],steps:[CGFloat]=[]
        var sent=false,stopped=false
        var activeCallbacks=0
        var actionTime:Double=0
        let start=CACurrentMediaTime()
        func move(_ x:CGFloat) {
            if let event=NSEvent.mouseEvent(with:.mouseMoved,location:bar.convert(CGPoint(x:x,y:32),to:nil),
                modifierFlags:[],timestamp:CACurrentMediaTime(),windowNumber:panel.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0) {
                bar.mouseMoved(with:event)
            }
        }
        let duration:Double=5.8
        guard meter.start(view:bar,requestedFPS:min(120,screen.maximumFramesPerSecond),seconds:duration,onSample:{now,_,_ in
            guard let x=bar.membershipFrames[.trash]?.midX else{return}
            if !sent {sent=true;startX=x;currentX=x;actionTime=now;move(width-2);return}
            if firstChange != nil,bar.edgeScrollInFlight {activeCallbacks += 1}
            if let old=currentX,abs(old-x)>0.1 {
                if firstChange == nil {firstChange=now}
                if let previousChange {changeIntervals.append((now-previousChange)*1000)}
                previousChange=now;steps.append(abs(old-x));currentX=x
            }
            if !stopped, now-start>5.0 {stopped=true;move(width/2)}
        },completion:{result=$0}) else {throw XCTSkip("Display link unavailable")}
        defer {meter.stop()}
        let deadline=Date().addingTimeInterval(duration+2)
        while result==nil,Date()<deadline {RunLoop.main.run(until:Date().addingTimeInterval(0.02))}
        let report=try XCTUnwrap(result)
        XCTAssertGreaterThan(report.frames,1)
        let final=try XCTUnwrap(bar.membershipFrames[.trash])
        XCTAssertTrue(bar.bounds.contains(final),"Last real resource is reachable by edge hover")
        XCTAssertGreaterThan((startX ?? 0)-final.midX,1000)
        XCTAssertGreaterThan(changeIntervals.count,30)
        func percentile(_ values:[Double],_ q:Double)->Double {
            guard !values.isEmpty else{return 0}
            let sorted=values.sorted();return sorted[max(0,Int(ceil(Double(sorted.count)*q))-1)]
        }
        let r=try XCTUnwrap(report.resources)
        print(String(format:"DENSE_EDGE_NATIVE target=%dHz callbacks=%.2f/s frameP95=%.2fms max=%.2fms dropped=%d | hoverFirstMotion=%.2fms changes=%d motionP95=%.2fms max=%.2fms stepP95=%.2fpt | CPU=%.2f%% footprint=%.2f->%.2f peak=%.2f MiB",
            report.targetFPS,report.fps,report.p95Milliseconds,report.maxMilliseconds,report.droppedFrames,
            ((firstChange ?? actionTime)-actionTime)*1000,changeIntervals.count,percentile(changeIntervals,0.95),changeIntervals.max() ?? 0,
            percentile(steps.map(Double.init),0.95),r.cpuPercent,r.initialFootprintMiB,r.finalFootprintMiB,r.peakFootprintMiB))
        print(String(format:"DENSE_EDGE_DRIVER activeCallbacks=%d geometryChanges=%d movingRatio=%.3f",activeCallbacks,steps.count,Double(steps.count)/Double(max(1,activeCallbacks))))
        move(width/2)
        XCTAssertFalse(bar.edgeScrollInFlight)
        XCTAssertEqual(bar.railItemIDs,source.map(\.id))
    }

    /// Actual hover driver lifecycle; local fixture only. Verify that a
    /// presentation-frame translation does not re-layout the actual tile.
    @MainActor
    func testDenseEdgeDisplayLinkLifecycleAndReverse() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_EXTENDED_PERF"] == "1",
              #available(macOS 14, *) else { throw XCTSkip("Opt-in native edge driver lifecycle") }
        _=NSApplication.shared
        guard let screen=NSScreen.main else {throw XCTSkip("Need a visible display")}
        let width=min(CGFloat(920),screen.visibleFrame.width-50)
        guard width>=640 else {throw XCTSkip("Need a visible display")}
        let window=NSPanel(contentRect:CGRect(x:screen.visibleFrame.midX-width/2,y:screen.visibleFrame.midY+100,width:width,height:64),
                          styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false,screen:screen)
        window.isReleasedWhenClosed=false;window.hidesOnDeactivate=false;window.level = .statusBar
        window.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary]
        let bar=SpatialDockBarView(frame:CGRect(x:0,y:0,width:width,height:64))
        window.contentView=bar;window.orderFrontRegardless()
        defer {bar.releaseResources();window.orderOut(nil);window.close()}
        let source=rail(60)
        bar.renderRail(source,media:nil,availableWidth:width,icon:{_ in nil})
        bar.settle(immediate:true)
        RunLoop.main.run(until:Date().addingTimeInterval(0.20))
        let trash=try XCTUnwrap(bar.subviews.flatMap(\.subviews).compactMap { $0 as? NSButton }.first { $0.accessibilityLabel()=="Trash" })
        let originalFrame=trash.frame
        func move(_ x: CGFloat) throws {
            let event=try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved,
                    location:bar.convert(CGPoint(x:x,y:32),to:nil),modifierFlags:[],timestamp:CACurrentMediaTime(),
                    windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0))
            bar.mouseMoved(with:event)
        }
        func wait(_ check:()->Bool, seconds:Double=1)->Bool {
            let deadline=Date().addingTimeInterval(seconds)
            while !check(),Date()<deadline {RunLoop.main.run(until:Date().addingTimeInterval(0.02))}
            return check()
        }
        func x()->CGFloat {bar.membershipFrames[.trash]?.midX ?? .greatestFiniteMagnitude}
        let initial=x()
        try move(width-2)
        XCTAssertTrue(bar.edgeScrollInFlight,"Dwell is armed")
        try move(width/2)
        XCTAssertFalse(bar.edgeScrollInFlight,"Leaving before dwell cancels all callbacks")
        RunLoop.main.run(until:Date().addingTimeInterval(0.25))
        XCTAssertEqual(x(),initial,accuracy:0.5)

        try move(width-2)
        XCTAssertTrue(wait {x()<initial-40})
        XCTAssertTrue(bar.edgeScrollInFlight)
        // AppKit bounds translation, not repeated tile origin/width updates.
        XCTAssertEqual(trash.frame,originalFrame)
        if let path=ProcessInfo.processInfo.environment["FINDERX_EDGE_SCROLL_CAPTURE_DIR"] {
            // Capture only the isolated fixture window, never the screen or
            // the user's other apps. This is intentionally outside the timed
            // cadence test because the capture subprocess can block the run loop.
            let directory=URL(fileURLWithPath:path,isDirectory:true)
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
            let capture=Process()
            capture.executableURL=URL(fileURLWithPath:"/usr/sbin/screencapture")
            capture.arguments=["-x","-l","\(window.windowNumber)",directory.appendingPathComponent("dense-edge-mid-scroll.png").path]
            try capture.run()
            capture.waitUntilExit()
            print("DENSE_EDGE_VISUAL_CAPTURE status=\(capture.terminationStatus)")
        }
        // Background metadata refreshes with unchanged IDs (for example
        // window-group/title changes on the same Space) must not stop a
        // stationary edge hover. The settle may rebase the child frames once.
        let renamed=source.enumerated().map { index,item in
            index==0 ? SpatialDockRailItem(id:item.id,section:item.section,title:"Updated fixture",
                isUnifiedApplication:true,unifiedPIDs:item.unifiedPIDs) : item
        }
        let beforeRefresh=x()
        bar.renderRail(renamed,media:nil,availableWidth:width,icon:{_ in nil})
        bar.settle(immediate:true)
        XCTAssertTrue(bar.edgeScrollInFlight,"Content refresh keeps the edge driver")
        XCTAssertTrue(wait {x()<beforeRefresh-20},"No second dwell is required after a title update")
        let beforeReverse=x()
        try move(2)
        XCTAssertTrue(wait {x()>beforeReverse+20},"Reversing directly to the other edge changes velocity immediately")
        XCTAssertTrue(bar.edgeScrollInFlight)
        let converted=bar.convert(trash.frame,from:trash.superview)
        XCTAssertEqual(converted.midX,x(),accuracy:18,"AX/view coordinate conversion remains near the actual presentation")
        try move(width/2)
        XCTAssertFalse(bar.edgeScrollInFlight)
        RunLoop.main.run(until:Date().addingTimeInterval(0.08))
        let stopped=x()
        XCTAssertEqual(bar.convert(trash.frame,from:trash.superview).midX,stopped,accuracy:0.5)
        RunLoop.main.run(until:Date().addingTimeInterval(0.20))
        XCTAssertEqual(x(),stopped,accuracy:0.5)

        try move(width-2)
        XCTAssertTrue(wait {x()<stopped-40})
        window.orderOut(nil)
        XCTAssertTrue(wait { !bar.edgeScrollInFlight },"Hidden windows must invalidate the display link")
        try move(width-2)
        XCTAssertFalse(bar.edgeScrollInFlight,"Synthetic input cannot arm a hidden window")
        window.orderFrontRegardless()
        RunLoop.main.run(until:Date().addingTimeInterval(0.12))
        try move(width-2)
        let beforeRelease=x()
        XCTAssertTrue(wait {x()<beforeRelease-20})
        XCTAssertTrue(bar.edgeScrollInFlight)
        bar.releaseResources()
        XCTAssertFalse(bar.edgeScrollInFlight,"Release invalidates the driver and pending dwell")
    }

    @MainActor
    func testDenseActivityStillExpandsOnHoverWithoutClick() throws {
        _=NSApplication.shared
        let source=rail(9)
        let pressure=SpatialDockPressurePresentation.snapshot(.init(cpuPercent:32,memoryPressure:.normal,thermalState:.nominal,memoryPercent:60,gpuPercent:15),signal:nil)
        let act=[SpatialDockRailSlot(id:.activity(.pressure),section:.activity,width:SpatialDockResourceRingsView.compactWidth)]
        let width=SpatialDockRailLayout.total(SpatialDockRailLayout.slots(items:source,iconSide:32,activitySlots:act))+16
        let window=NSWindow(contentRect:CGRect(x:0,y:0,width:width,height:64),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        let bar=SpatialDockBarView(frame:window.contentView!.bounds)
        window.contentView=bar
        defer {bar.releaseResources();window.close()}
        bar.setFullscreenLayout(true)
        _=bar.renderRail(source,media:nil,availableWidth:width,activities:[pressure],icon:{_ in nil})
        bar.settle(immediate:true)
        let compact=try XCTUnwrap(bar.activityFrames[.pressure])
        let event=try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved,location:bar.convert(CGPoint(x:compact.midX,y:compact.midY),to:nil),modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0))
        bar.mouseMoved(with:event)
        RunLoop.main.run(until:Date().addingTimeInterval(0.35))
        bar.settle(immediate:true)
        XCTAssertEqual(bar.expandedActivityKind,.pressure)
        let expanded=try XCTUnwrap(bar.activityFrames[.pressure])
        XCTAssertEqual(expanded.width,SpatialDockResourceRingsView.expandedWidth,accuracy:0.1)
        XCTAssertTrue(bar.bounds.contains(expanded))
        bar.prepareForScopeChange()
        RunLoop.main.run(until:Date().addingTimeInterval(0.25))
        XCTAssertNil(bar.expandedActivityKind)
        XCTAssertEqual(bar.railItemIDs,source.map(\.id))
    }

    @MainActor
    func testLiveReadOnlyFullscreenFitForCurrentAppsAndDisplay() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_FULLSCREEN_FIT_READ_ONLY"] == "1" else {throw XCTSkip("Opt-in read-only running app/profile layout")}
        let defaults=try XCTUnwrap(UserDefaults(suiteName:"com.local.FinderX"))
        let saved=SpatialDockPinsStore(defaults:defaults).loadOrImport(persist:false)
        let descriptors=NSWorkspace.shared.runningApplications.filter{$0.activationPolicy == .regular && !$0.isTerminated}.map { app in
            SpatialDockAppDescriptor(pid:app.processIdentifier,path:app.bundleURL?.standardizedFileURL.path,title:app.localizedName ?? "Application",bundleID:app.bundleIdentifier)
        }
        let source=SpatialDockRailPolicy.composeUnifiedApplications(pins:saved,applications:descriptors,hideNativeFinder:true)
        let width=try XCTUnwrap(NSScreen.main).frame.width-SpatialDockPanel.shadowPadding*2
        let fit=SpatialDockRailLayout.fitRail(source,availableWidth:width,activitySlots:activities,activityExpansion:SpatialDockResourceRingsView.expandedWidth-SpatialDockResourceRingsView.compactWidth)
        XCTAssertEqual(fit.shown.map(\.id),source.map(\.id))
        print("FULLSCREEN_FIT_READ_ONLY apps=\(descriptors.count) totalEntries=\(source.count) usableWidth=\(width) iconSide=\(fit.iconSide) realControls=\(fit.shown.count) scrollWidth=\(max(0,fit.contentWidth-width))")
    }

    @MainActor
    func testOffscreenNativeFullscreenFitAppearance() throws {
        guard let path=ProcessInfo.processInfo.environment["FINDERX_FULLSCREEN_FIT_CAPTURE_DIR"] else {throw XCTSkip("Opt-in native offscreen screenshot")}
        _=NSApplication.shared
        try FileManager.default.createDirectory(atPath:path,withIntermediateDirectories:true)
        let source=rail(31)
        let track=SpatialMediaTrack.event(source:.music,title:"Example track",artist:"Example artist",state:"playing",durationMS:nil,positionMS:nil,now:0)!
        let pressure=SpatialDockPressurePresentation.snapshot(.init(cpuPercent:32,memoryPressure:.normal,thermalState:.nominal,memoryPercent:60,gpuPercent:15),signal:nil)
        for (width,name) in [(CGFloat(1704),"wide"),(CGFloat(860),"narrow")] {
            let root=NSView(frame:CGRect(x:0,y:0,width:width+24,height:100));root.wantsLayer=true
            root.appearance=NSAppearance(named:.darkAqua);root.layer?.backgroundColor=NSColor(calibratedWhite:0.12,alpha:1).cgColor
            let window=NSWindow(contentRect:root.bounds,styleMask:[.borderless],backing:.buffered,defer:false)
            window.isReleasedWhenClosed=false;window.contentView=root;defer{window.close()}
            let bar=SpatialDockBarView(frame:CGRect(x:12,y:12,width:width,height:64));root.addSubview(bar);defer{bar.releaseResources()}
            bar.setFullscreenLayout(true)
            let artwork:[SpatialDockRailID:CGImage]=Dictionary(uniqueKeysWithValues:source.enumerated().compactMap { index, item in
                let image=NSImage(size:CGSize(width:48,height:48),flipped:false) { rect in
                    NSColor(hue:CGFloat(index%11)/11,saturation:0.72,brightness:0.85,alpha:1).setFill()
                    NSBezierPath(roundedRect:rect.insetBy(dx:3,dy:3),xRadius:11,yRadius:11).fill()
                    let text=String(format:"%02d",index+1) as NSString
                    let attr:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:19,weight:.semibold),.foregroundColor:NSColor.white]
                    let size=text.size(withAttributes:attr)
                    text.draw(at:CGPoint(x:rect.midX-size.width/2,y:rect.midY-size.height/2),withAttributes:attr)
                    return true
                }
                return SpatialDockIconRaster.image(image).map { (item.id,$0) }
            })
            let desired=bar.renderRail(source,media:track,availableWidth:width,activities:[.playing(track),pressure],musicPinned:true,icon:{artwork[$0.id]})
            bar.frame=CGRect(x:(root.bounds.width-desired)/2,y:12,width:desired,height:64);bar.settle(immediate:true);root.layoutSubtreeIfNeeded()
            let rep=try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in:root.bounds));root.cacheDisplay(in:root.bounds,to:rep)
            try XCTUnwrap(rep.representation(using:.png,properties:[:])).write(to:URL(fileURLWithPath:path).appendingPathComponent("fullscreen-fit-\(name).png"))
            XCTAssertEqual(bar.railItemIDs,source.map(\.id))
        }
    }
}

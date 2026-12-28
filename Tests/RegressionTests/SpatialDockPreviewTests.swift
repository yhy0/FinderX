import AppKit
import CoreGraphics
import XCTest
@testable import FinderX

final class SpatialDockPreviewTests:XCTestCase {
    private let display=SpatialDockDisplay(id:1,bounds:CGRect(x:0,y:0,width:1000,height:800))
    private func desktop(_ current:UInt64)->SpatialDockDesktopScope {
        .init(display:1,currentID:current,currentType:0,ordinaryCount:3,ordinaryIDs:[10,20,40],
              allSpaceIDs:[10,20,30,40],fullscreenIDs:[30])
    }
    private func record(_ id:CGWindowID,_ pid:pid_t,full:Bool=false)->SpatialDockWindow {
        .init(id:id,pid:pid,bounds:full ? display.bounds:CGRect(x:70,y:90,width:500,height:400))
    }

    func testPositivePreviewPreservesGlobalFullscreenAndScopedHintsWithoutAuthority() throws {
        let windows=[record(1,1),record(2,2),record(3,3),record(4,7,full:true)]
        let records=Dictionary(uniqueKeysWithValues:windows.map{($0.id,$0)})
        let raw:[CGWindowID:pid_t]=[1:1,2:2,3:3,4:7,5:5]
        let metadata=SpatialDockSpaceScope.WindowMetadata(visible:[2:windows[1],3:windows[2]],records:records,rawOwners:raw)
        let hints=SpatialDockUnlistedEvidence(detached:[5,8],ordinarySpace:[6:20,9:10])
        let orders:[UInt64:[CGWindowID]]=[10:[1,2,5],20:[3,2],30:[4],40:[2]]
        let scope=try XCTUnwrap(SpatialDockSpaceScope.previewScope(desktops:[desktop(20)],displays:[display],pids:[1,2,3,5,6,7,8,9,10],
            orders:orders,metadata:metadata,previousOwners:[:],hints:hints,boundPIDs:[10],
            reverseSpaces:{ $0==2 ? [10,20,40] : [] }))
        XCTAssertEqual(scope.apps[1],[2,3,6,8,10], "Previously detached app now positively remote (5) and retained app on old desktop (9) must not be carried")
        XCTAssertEqual(scope.globalPIDs,[2,10])
        XCTAssertEqual(scope.fullscreenGroups.map(\.pid),[7])
        XCTAssertEqual(scope.windowOwners,[2:1,3:1])
        XCTAssertTrue(scope.unlistedApps.isEmpty,"Visual hints must never authorize app-only reopen")
        let previous=SpatialDockSnapshot(windows:[],blockedDisplays:[],activeSpaceIDs:[1:10],authoritativeSpace:true,
            desktopOrder:[1:[10,20,40]],fullscreenGroups:[.init(pid:7,windows:[windows[3]])],
            globalPIDs:[2,10],unlistedEvidence:hints)
        let result=try XCTUnwrap(SpatialDockWindowIndex.provisionalProjection(scope:scope,metadata:metadata,
            displays:[display],parked:[],previous:previous))
        XCTAssertTrue(result.provisionalSpacePreview)
        XCTAssertFalse(result.authoritativeSpace)
        XCTAssertNil(result.unlistedEvidence)
        XCTAssertTrue(result.unlistedApps.isEmpty)
        XCTAssertEqual(result.windows.map(\.id),[3,2])
        XCTAssertTrue(SpatialDockSpaceTransition.permitsPreview(result,previous:previous,destination:[1:20]))
        XCTAssertFalse(SpatialDockSpaceTransition.permitsPreview(result,previous:previous,destination:[1:40]))
        XCTAssertFalse(SpatialDockSpaceTransition.acceptsAuthoritative(result,previous:previous.activeSpaceIDs))
        var transition=SpatialDockSpaceTransition(startedAt:0)
        XCTAssertFalse(transition.accepts(result,displays:[display],now:1))
        XCTAssertFalse(transition.accepts(result,displays:[display],now:2),
                       "A repeated preview can never become authority through fallback settle")
        XCTAssertTrue(SpatialDockWindowIndex.needsImmediateReconciliation(result,rescanQueued:false))
        var new=result;new.activeSpaceIDs=[1:40]
        XCTAssertTrue(SpatialDockSpaceTransition.permitsPreview(new,previous:previous,destination:[1:40]))
        XCTAssertFalse(SpatialDockSpaceTransition.permitsPreview(new,previous:previous,destination:[1:20]))
        XCTAssertFalse(SpatialDockSpaceTransition.permitsPreview(result,previous:previous,destination:[1:10]))
    }

    func testPreviewAbstainsWhenTopologyIncompleteOrKnownGlobalFullscreenTileWouldDisappear() throws {
        let r=record(1,42)
        let m=SpatialDockSpaceScope.WindowMetadata(visible:[1:r],records:[1:r],rawOwners:[1:42])
        let h=SpatialDockUnlistedEvidence()
        XCTAssertNil(SpatialDockSpaceScope.previewScope(desktops:[desktop(20)],displays:[display],pids:[42],
            orders:[10:[],20:[1],40:[]],metadata:m,previousOwners:[:],hints:h,boundPIDs:[],reverseSpaces:{_ in []}))
        let scope=try XCTUnwrap(SpatialDockSpaceScope.previewScope(desktops:[desktop(20)],displays:[display],pids:[42],
            orders:[10:[],20:[1],30:[],40:[]],metadata:m,previousOwners:[:],hints:h,boundPIDs:[],reverseSpaces:{_ in []}))
        var previous=SpatialDockSnapshot(windows:[],blockedDisplays:[],activeSpaceIDs:[1:10],authoritativeSpace:true,
            desktopOrder:[1:[10,20,40]],globalPIDs:[9],unlistedEvidence:h)
        XCTAssertNil(SpatialDockWindowIndex.provisionalProjection(scope:scope,metadata:m,displays:[display],parked:[],previous:previous))
        previous.globalPIDs=[]
        previous.fullscreenGroups=[.init(pid:8,windows:[])]
        XCTAssertNil(SpatialDockWindowIndex.provisionalProjection(scope:scope,metadata:m,displays:[display],parked:[],previous:previous))
        previous.fullscreenGroups=[]
        previous.desktopOrder=[1:[20,10,40]]
        XCTAssertNil(SpatialDockWindowIndex.provisionalProjection(scope:scope,metadata:m,displays:[display],parked:[],previous:previous))
        previous.desktopOrder=[1:[10,20,40]]
        previous.activeSpaceIDs=[1:20]
        XCTAssertNil(SpatialDockWindowIndex.provisionalProjection(scope:scope,metadata:m,displays:[display],parked:[],previous:previous))
        let blocked=SpatialDockSnapshot(windows:[],blockedDisplays:[1],activeSpaceIDs:[1:10],authoritativeSpace:true,
            desktopOrder:[1:[10,20,40]],unlistedEvidence:h)
        XCTAssertNil(SpatialDockWindowIndex.provisionalProjection(scope:scope,metadata:m,displays:[display],parked:[],previous:blocked))
    }

    func testPreviewCannotInventParkedProxyOrUnlistedAbsenceProof() throws {
        var parked=record(1,42);parked.minimized=true;parked.scopeSpaceID=20;parked.scopeDisplay=1
        let r=record(1,42)
        let m=SpatialDockSpaceScope.WindowMetadata(visible:[1:r],records:[1:r],rawOwners:[1:42])
        let h=SpatialDockUnlistedEvidence(detached:[43])
        let scope=try XCTUnwrap(SpatialDockSpaceScope.previewScope(desktops:[desktop(20)],displays:[display],pids:[42,43],
            orders:[10:[],20:[1],30:[],40:[]],metadata:m,previousOwners:[:],hints:h,boundPIDs:[],reverseSpaces:{_ in []}))
        let previous=SpatialDockSnapshot(windows:[],blockedDisplays:[],activeSpaceIDs:[1:10],authoritativeSpace:true,
            desktopOrder:[1:[10,20,40]],unlistedEvidence:h)
        let preview=try XCTUnwrap(SpatialDockWindowIndex.provisionalProjection(scope:scope,metadata:m,
            displays:[display],parked:[parked],previous:previous))
        XCTAssertTrue(preview.windows.isEmpty)
        XCTAssertEqual(preview.deferredWindowVerificationCount,1)
        XCTAssertEqual(preview.supplementalApps[1],[43])
        XCTAssertFalse(preview.authoritativeSpace)
        XCTAssertTrue(preview.unlistedApps.isEmpty)
    }

    func testSharedSpacePreviewDoesNotDuplicateWindowOrGuessRetainedDisplay() throws {
        let other=SpatialDockDisplay(id:2,bounds:CGRect(x:1000,y:0,width:1000,height:800))
        let shared=SpatialDockDesktopScope(display:2,currentID:20,currentType:0,ordinaryCount:3,
            ordinaryIDs:[10,20,40],allSpaceIDs:[10,20,30,40],fullscreenIDs:[30])
        let r=record(1,42)
        let m=SpatialDockSpaceScope.WindowMetadata(visible:[1:r],records:[1:r],rawOwners:[1:42])
        let hints=SpatialDockUnlistedEvidence(detached:[43],ordinarySpace:[44:20])
        let scope=try XCTUnwrap(SpatialDockSpaceScope.previewScope(desktops:[desktop(20),shared],displays:[display,other],
            pids:[42,43,44],orders:[10:[],20:[1],30:[],40:[]],metadata:m,previousOwners:[:],hints:hints,
            boundPIDs:[],reverseSpaces:{_ in []}))
        XCTAssertEqual(scope.windowOwners,[1:1])
        XCTAssertEqual(scope.apps,[1:[42,43],2:[43]])
        XCTAssertTrue(scope.unlistedApps.isEmpty)
    }

    func testDelayedIdentityWatchCannotInvalidateNewlyObservedPreview() {
        XCTAssertTrue(SpatialDockSpaceTransition.isFreshIdentityObservation(requestedAt:100,latestObservedAt:nil))
        XCTAssertFalse(SpatialDockSpaceTransition.isFreshIdentityObservation(requestedAt:100,latestObservedAt:101))
        XCTAssertTrue(SpatialDockSpaceTransition.isFreshIdentityObservation(requestedAt:101,latestObservedAt:101))
        XCTAssertTrue(SpatialDockSpaceTransition.isFreshIdentityObservation(requestedAt:102,latestObservedAt:101))
    }

    func testPreviewAttemptIsOncePerEpochAndSlowCallsBackOff() {
        var policy=SpatialDockPreviewAttemptPolicy()
        XCTAssertTrue(policy.claim(epoch:1,now:100))
        XCTAssertFalse(policy.claim(epoch:1,now:101))
        XCTAssertFalse(policy.claim(epoch:2,now:101), "A blocked optional probe cannot enqueue another across epochs")
        policy.completed(elapsed:0.005,now:101)
        XCTAssertTrue(policy.claim(epoch:2,now:102))
        policy.completed(elapsed:0.055,now:102)
        XCTAssertFalse(policy.claim(epoch:3,now:103))
        XCTAssertFalse(policy.claim(epoch:4,now:131.99))
        XCTAssertTrue(policy.claim(epoch:4,now:132.01))
        XCTAssertFalse(policy.claim(epoch:4,now:133))
    }

    func testTargetedMetadataRejectsInvalidOrOversizedIDsBeforeNativeCall() {
        XCTAssertNotNil(SpatialDockSpaceScope.metadataForWindowIDs([],regularPIDs:[1]))
        XCTAssertNil(SpatialDockSpaceScope.metadataForWindowIDs([0],regularPIDs:[1]))
        XCTAssertNil(SpatialDockSpaceScope.metadataForWindowIDs(Set((1...513).map(CGWindowID.init)),regularPIDs:[1]))
    }

    func testCompleteInventoryHintsRememberInactiveRetainedSpaceWithoutSharingActionAuthority() throws {
        let owners:[CGWindowID:pid_t]=[1:1,2:2,3:3]
        let hints=try XCTUnwrap(SpatialDockSpaceScope.unlistedEvidence(desktops:[desktop(10)],pids:[1,2,3,4],rawOwners:owners,
            allWorkspaceOrders:[10:[],20:[],30:[],40:[]],reverseSpaces:{ ids in
                switch ids.first {case 1:return [20];case 2:return [];case 3:return [30];default:return nil}
            }))
        XCTAssertEqual(hints.detached,[2,4])
        XCTAssertEqual(hints.ordinarySpace,[1:20])
        XCTAssertEqual(hints.availability(desktops:[desktop(10)]),[1:[2,4]])
        XCTAssertEqual(hints.availability(desktops:[desktop(20)]),[1:[1,2,4]])
        XCTAssertEqual(hints.availability(desktops:[desktop(20)],excluded:[1,2]),[1:[4]])
    }

    #if DEBUG
    @MainActor
    func testLiveNativeControllerPreviewCancellationRecoveryAndInputShield() async throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPACE_PREVIEW_NATIVE"]=="1" else{
            throw XCTSkip("Opt-in isolated native nonactivating Dock controller")
        }
        _=NSApplication.shared
        guard NSScreen.screens.count==1,let screen=NSScreen.screens.first,
              let geometry=SpatialDockController.displayGeometry(screen) else{throw XCTSkip("Single display fixture")}
        let defaults=UserDefaults.standard,domain=UserDefaults.argumentDomain
        let original=defaults.volatileDomain(forName:domain)
        var overrides=original
        overrides[AppSettingsKey.spatialDockEnabled.storageKey]=false
        overrides[AppSettingsKey.spatialDockMode.storageKey]=SpatialDockMode.allDesktops.rawValue
        overrides[AppSettingsKey.spatialDockHidesNativeDock.storageKey]=false
        defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(overrides,forName:domain)
        let pids:[pid_t]=[80001,80002,80003,80004]
        let fixture=SpatialDockController.isolatedPreviewFixture(applications:pids.map{.init(pid:$0,path:nil,title:"Fixture \($0-80000)")})
        defer {
            fixture.stop()
            defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(original,forName:domain)
        }
        let id=geometry.id
        func sample(_ sid:UInt64,_ second:pid_t,preview:Bool=false)->SpatialDockSnapshot {
            let windows=[pids[0],second].map{pid in
                SpatialDockWindow(id:CGWindowID(pid),pid:pid,bounds:CGRect(x:geometry.bounds.minX+100,y:geometry.bounds.minY+100,width:400,height:300),
                                  scopeDisplay:id,scopeSpaceID:sid)
            }
            return .init(windows:windows,blockedDisplays:[],supplementalApps:[id:[pids[0],second]],
                activeSpaceIDs:[id:sid],authoritativeSpace:!preview,desktopOrder:[id:[10,20,40]],
                unlistedEvidence:preview ? nil:.init(),provisionalSpacePreview:preview)
        }
        func state()->(confirmed:UInt64?,presented:UInt64?,visible:Bool,interactive:Bool,ids:[SpatialDockRailID],tile:ObjectIdentifier?) {
            fixture.fixturePreviewState(display:id,pid:pids[0])
        }
        fixture.fixtureCommitPreview(sample(10,pids[1]))
        let initial=state()
        XCTAssertEqual(initial.confirmed,10)
        XCTAssertTrue(initial.visible)
        XCTAssertTrue(initial.interactive)
        let common=try XCTUnwrap(initial.tile)
        fixture.fixtureBeginPreview(destination:[id:20])
        fixture.fixturePresentPreview(sample(20,pids[2],preview:true))
        let staged=state()
        XCTAssertEqual(staged.confirmed,10,"The actual accepted model must not be changed by early pixels")
        XCTAssertEqual(staged.presented,20)
        XCTAssertFalse(staged.interactive)
        XCTAssertTrue(staged.ids.contains(.process(pids[2])))
        XCTAssertEqual(staged.tile,common)
        fixture.fixtureCommitPreview(sample(20,pids[2]))
        XCTAssertEqual(state().confirmed,20)
        XCTAssertNil(state().presented)
        try await Task.sleep(nanoseconds:450_000_000)
        XCTAssertTrue(state().interactive)
        XCTAssertEqual(state().tile,common)
        let bar=try XCTUnwrap(fixture.fixturePreviewBar(display:id))
        var dispatches:[UInt64]=[]
        bar.selectItem={ _,_,_ in
            if let confirmed=state().confirmed { dispatches.append(confirmed) }
        }
        func clickEvent(_ type:NSEvent.EventType)throws->NSEvent {
            let rect=try XCTUnwrap(bar.membershipFrames[.process(pids[0])])
            return try XCTUnwrap(NSEvent.mouseEvent(with:type,
                location:bar.convert(NSPoint(x:rect.midX,y:rect.midY),to:nil),
                modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                windowNumber:bar.window?.windowNumber ?? 0,context:nil,eventNumber:1,clickCount:1,pressure:1))
        }
        // B→C→A: cancel the interim visual and reject stale C completion.
        fixture.fixtureBeginPreview(destination:[id:40])
        fixture.fixturePresentPreview(sample(40,pids[3],preview:true))
        XCTAssertEqual(state().presented,40)
        fixture.fixtureBeginPreview(destination:[id:10])
        fixture.fixturePresentPreview(sample(40,pids[3],preview:true))
        fixture.fixtureCommitPreview(sample(40,pids[3]))
        XCTAssertEqual(state().confirmed,20)
        XCTAssertFalse(state().interactive)
        fixture.fixturePresentPreview(sample(10,pids[1],preview:true))
        XCTAssertEqual(state().presented,10)
        // Exercise the actual responder methods with a delayed queued event
        // while the panel is locked. A release after unlock must not act.
        bar.mouseDown(with:try clickEvent(.leftMouseDown))
        fixture.fixtureCommitPreview(sample(10,pids[1]))
        try await Task.sleep(nanoseconds:450_000_000)
        XCTAssertEqual(state().confirmed,10)
        XCTAssertNil(state().presented)
        XCTAssertTrue(state().interactive)
        XCTAssertEqual(state().tile,common)
        bar.mouseUp(with:try clickEvent(.leftMouseUp))
        XCTAssertTrue(dispatches.isEmpty,"A press starting on provisional content must not dispatch after unlock")
        bar.mouseDown(with:try clickEvent(.leftMouseDown))
        bar.mouseUp(with:try clickEvent(.leftMouseUp))
        XCTAssertEqual(dispatches,[10],"Fresh press dispatches once against the confirmed generation")
        // Existing independent timeout also retires provisional content on
        // repeated failures; the later full confirmation restores input.
        fixture.fixtureBeginPreview(destination:[id:20],at:ProcessInfo.processInfo.systemUptime-2)
        fixture.fixtureExpirePreview()
        XCTAssertFalse(state().visible)
        fixture.fixtureCommitPreview(sample(20,pids[2]))
        try await Task.sleep(nanoseconds:450_000_000)
        XCTAssertTrue(state().visible)
        XCTAssertTrue(state().interactive)
        XCTAssertEqual(state().confirmed,20)
        print("SPACE_PREVIEW_NATIVE staged input shield, stale completion rejected, common tile reused, timeout recovery passed")
    }
    #endif

    @MainActor
    func testLiveReadOnlyTransitionWorkerPreviewAndGenerationCancellation() async throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPACE_PREVIEW_LIVE"]=="1" else {
            throw XCTSkip("Opt-in real transition worker, no real Space action")
        }
        let displays=NSScreen.screens.compactMap{SpatialDockController.displayGeometry($0)}
        let pids=Set(NSWorkspace.shared.runningApplications.filter{!$0.isTerminated && $0.activationPolicy == .regular}.map(\.processIdentifier))
        var previous:SpatialDockSnapshot?
        var produced=0,delivered=0,complete=0,scheduled=0
        let index=SpatialDockWindowIndex()
        for _ in 0..<8 {
            guard let top=SpatialDockSpaceScope.topology(displays:displays),top.allSatisfy(\.isOrdinary),
                  let changed=top.first(where:{$0.ordinaryIDs.count>1}),
                  let alternative=changed.ordinaryIDs.first(where:{$0 != changed.currentID}),
                  let metadata=SpatialDockSpaceScope.windowMetadata(regularPIDs:pids),
                  let scope=SpatialDockSpaceScope.membership(displays:displays,pids:pids,metadata:metadata,
                      knownTopology:top,includeFullscreen:true),scope.unlistedEvidence != nil,
                  var base=SpatialDockWindowIndex.transitionProjection(scope:scope,metadata:metadata,displays:displays,parked:[]) else{continue}
            // Previous identity is simulated; native system remains untouched.
            base.activeSpaceIDs[changed.display]=alternative
            previous=base
            index.invalidate(preserveScopedParked:true)
            var callback:SpatialDockSnapshot?
            var diagnostics:SpatialDockProbeTiming?
            let result:SpatialDockSnapshot?=await withCheckedContinuation { cont in
                index.transitionSnapshot(regularPIDs:pids,displays:displays,diagnostic:{diagnostics=$0},
                    previewBase:base,preview:{sample,_ in callback=sample},completion:{cont.resume(returning:$0)})
            }
            guard let result,let diagnostics,result.activeSpaceIDs==scope.activeIDs else{continue}
            XCTAssertTrue(result.authoritativeSpace)
            XCTAssertFalse(result.provisionalSpacePreview)
            XCTAssertNotNil(diagnostics.membershipDetail)
            complete+=1
            if diagnostics.previewScheduled{scheduled+=1}
            if diagnostics.previewProduced{produced+=1}
            if let callback {
                delivered+=1
                XCTAssertTrue(callback.provisionalSpacePreview)
                XCTAssertFalse(callback.authoritativeSpace)
                XCTAssertEqual(callback.activeSpaceIDs,result.activeSpaceIDs)
                XCTAssertTrue(callback.unlistedApps.isEmpty)
            }
        }
        guard complete>0,let base=previous else {
            throw XCTSkip("Current native desktop topology cannot exercise an ordinary Space preview")
        }
        // The optional lane is now a race, not a prerequisite. A fast exact
        // sample winning every race is healthy; the separate native parity
        // fixture proves the preview projection can produce valid results.
        XCTAssertGreaterThan(scheduled,0,"Actual native topology should exercise the optional scheduler")
        XCTAssertLessThanOrEqual(delivered,scheduled)
        XCTAssertLessThanOrEqual(produced,scheduled)
        index.invalidate(preserveScopedParked:true)
        var stalePreview=false
        var staleDiagnostic:SpatialDockProbeTiming?
        let cancelled:SpatialDockSnapshot?=await withCheckedContinuation { cont in
            index.transitionSnapshot(regularPIDs:pids,displays:displays,diagnostic:{staleDiagnostic=$0},previewBase:base,
                preview:{_,_ in stalePreview=true},completion:{cont.resume(returning:$0)})
            index.invalidate(preserveScopedParked:true)
        }
        XCTAssertNil(cancelled)
        XCTAssertFalse(stalePreview)
        XCTAssertEqual(staleDiagnostic?.stale,true)
        print("SPACE_PREVIEW_WORKER complete=\(complete) produced=\(produced) delivered=\(delivered) cancelled=true")
    }

    #if DEBUG
    @MainActor
    func testLiveBlockedOptionalPreviewDoesNotDelayAuthority() async throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPACE_PREVIEW_LIVE"]=="1" else {
            throw XCTSkip("Opt-in read-only native preview queue isolation")
        }
        _ = NSApplication.shared
        let allDisplays=NSScreen.screens.compactMap{SpatialDockController.displayGeometry($0)}
        guard let allTopology=SpatialDockSpaceScope.topology(displays:allDisplays),
              let ordinary=allTopology.first(where:{$0.isOrdinary && $0.ordinaryIDs.count > 1}),
              let alternative=ordinary.ordinaryIDs.first(where:{$0 != ordinary.currentID}) else {
            throw XCTSkip("No native ordinary multi-Space display")
        }
        // Isolate one ordinary display even if another display is fullscreen.
        // This is a read-only worker fixture, never a production rail snapshot.
        let displays=allDisplays.filter{$0.id==ordinary.display}
        let pids=Set(NSWorkspace.shared.runningApplications.filter{!$0.isTerminated && $0.activationPolicy == .regular}.map(\.processIdentifier))
        guard let top=SpatialDockSpaceScope.topology(displays:displays),
              let metadata=SpatialDockSpaceScope.windowMetadata(regularPIDs:pids),
              let scope=SpatialDockSpaceScope.membership(displays:displays,pids:pids,metadata:metadata,knownTopology:top,includeFullscreen:true),
              scope.unlistedEvidence != nil,
              var base=SpatialDockWindowIndex.transitionProjection(scope:scope,metadata:metadata,displays:displays,parked:[]) else {
            throw XCTSkip("Native scope changed during fixture preparation")
        }
        base.activeSpaceIDs[ordinary.display]=alternative
        let index=SpatialDockWindowIndex()
        let release=DispatchSemaphore(value:0), started=DispatchSemaphore(value:0)
        index.holdPreviewQueueForTesting(release,started:started)
        defer{release.signal()}
        XCTAssertEqual(started.wait(timeout:.now()+1),.success)
        var diagnostic:SpatialDockProbeTiming?
        var latePreview=false
        let blockedStart=ProcessInfo.processInfo.systemUptime
        let result:SpatialDockSnapshot?=await withCheckedContinuation { cont in
            index.transitionSnapshot(regularPIDs:pids,displays:displays,diagnostic:{diagnostic=$0},
                previewBase:base,preview:{_,_ in latePreview=true},completion:{cont.resume(returning:$0)})
        }
        let blockedElapsed=ProcessInfo.processInfo.systemUptime-blockedStart
        release.signal()
        XCTAssertEqual(result?.authoritativeSpace,true)
        XCTAssertEqual(result?.activeSpaceIDs,scope.activeIDs)
        XCTAssertEqual(diagnostic?.previewScheduled,true)
        XCTAssertNil(diagnostic?.preview,"Authority must not join the held optional queue")
        XCTAssertLessThan(blockedElapsed,3.0)
        try await Task.sleep(nanoseconds:100_000_000)
        XCTAssertFalse(latePreview,"A delayed preview must not replace authority")
        print("SPACE_PREVIEW_BLOCKED_AUTHORITY ms=\(Int(blockedElapsed*1000))")
    }
    #endif

    /// Read-only current native topology, no synthetic input or moved user
    /// windows. Compare both actual APIs; topology changes abort a sample.
    @MainActor
    func testLiveReadOnlyPreviewScopeParityAndBudget() async throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPACE_PREVIEW_LIVE"]=="1" else{
            throw XCTSkip("Opt-in read-only native targeted scope")
        }
        let displays=NSScreen.screens.compactMap{SpatialDockController.displayGeometry($0)}
        let pids=Set(NSWorkspace.shared.runningApplications.filter{!$0.isTerminated && $0.activationPolicy == .regular}.map(\.processIdentifier))
        struct Metrics:Sendable {var valid=0;var previewed=0;var stable=0;var parity=0;var times:[Double]=[]}
        let result=await Task.detached(priority:.userInitiated){()->Metrics in
            var metrics=Metrics()
            for _ in 0..<30 {
                autoreleasepool {
                    guard let topology=SpatialDockSpaceScope.topology(displays:displays),topology.allSatisfy(\.isOrdinary),
                          Set(topology.flatMap(\.ordinaryIDs)).count>1,
                          let metadata=SpatialDockSpaceScope.windowMetadata(regularPIDs:pids),
                          let first=SpatialDockSpaceScope.membership(displays:displays,pids:pids,metadata:metadata,knownTopology:topology,includeFullscreen:true),
                          let hints=first.unlistedEvidence else{return}
                    metrics.valid+=1
                    let start=ProcessInfo.processInfo.systemUptime
                    guard let (preview,_)=SpatialDockSpaceScope.previewMembership(displays:displays,pids:pids,topology:topology,
                        previousOwners:[:],hints:hints,shouldContinue:{ProcessInfo.processInfo.systemUptime-start<0.05}) else{return}
                    metrics.previewed+=1
                    metrics.times.append((ProcessInfo.processInfo.systemUptime-start)*1000)
                    guard let laterMeta=SpatialDockSpaceScope.windowMetadata(regularPIDs:pids),
                          let later=SpatialDockSpaceScope.membership(displays:displays,pids:pids,metadata:laterMeta,
                            knownTopology:topology,includeFullscreen:true),first==later else{return}
                    metrics.stable+=1
                    if preview.apps==first.apps && preview.globalPIDs==first.globalPIDs &&
                        preview.windowOwners==first.windowOwners && preview.windowOrderByDisplay==first.windowOrderByDisplay &&
                        Set(preview.fullscreenGroups.map(\.pid))==Set(first.fullscreenGroups.map(\.pid)){
                        metrics.parity+=1
                    }
                }
                try? await Task.sleep(nanoseconds:120_000_000)
            }
            return metrics
        }.value
        guard result.valid>0 else {
            throw XCTSkip("Requires actual multi-Space ordinary desktop; no qualifying native topology")
        }
        XCTAssertGreaterThan(result.previewed,0,"Native targeted metadata entry must work")
        XCTAssertGreaterThan(result.stable,0,"Actual unchanged native evidence must be sampled")
        // A genuinely changed snapshot is excluded rather than called a
        // parity failure; stable samples should retain the same complete tiles.
        XCTAssertEqual(result.stable,result.parity)
        let times=result.times.sorted()
        guard !times.isEmpty else { return } // The assertion above reports the unmet budget; no index crash.
        let p95=times[max(0,Int(ceil(Double(times.count)*0.95))-1)]
        print(String(format:"SPACE_PREVIEW_LIVE valid=%d preview=%d stable=%d parity=%d P95=%.2fms",
            result.valid,result.previewed,result.stable,result.parity,p95))
    }
}

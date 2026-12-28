import AppKit
import CoreGraphics
import XCTest
@testable import FinderX

final class SpatialDockUnifiedModeTests: XCTestCase {
    private let displays=[
        SpatialDockDisplay(id:1,bounds:CGRect(x:0,y:0,width:1000,height:800)),
        SpatialDockDisplay(id:2,bounds:CGRect(x:1000,y:0,width:1000,height:800))
    ]
    private func scope(_ display:CGDirectDisplayID,_ current:UInt64,type:Int=0)->SpatialDockDesktopScope {
        .init(display:display,currentID:current,currentType:type,ordinaryCount:2,
              ordinaryIDs:[UInt64(display)*10+1,UInt64(display)*10+2],
              allSpaceIDs:[UInt64(display)*10+1,UInt64(display)*10+2,UInt64(display)*10+3],
              fullscreenIDs:[UInt64(display)*10+3])
    }
    func testUnifiedTopologyIsNotWindowAuthorityAndKeepsNativeFullscreenSeparate() throws {
        let visible=[SpatialDockWindow(id:41,pid:99,bounds:CGRect(x:30,y:30,width:400,height:300))]
        let sample=try XCTUnwrap(SpatialDockWindowIndex.unifiedTopologyProjection([scope(1,11),scope(2,23,type:4)],displays:displays,visibleWindows:visible))
        XCTAssertTrue(sample.unifiedTopology)
        XCTAssertFalse(sample.authoritativeSpace)
        XCTAssertEqual(sample.activeSpaceIDs,[1:11,2:23])
        XCTAssertEqual(sample.blockedDisplays,[2])
        XCTAssertEqual(sample.fullscreenDisplays,[2])
        XCTAssertEqual(sample.windows,visible)
        XCTAssertTrue(sample.globalPIDs.isEmpty)
        XCTAssertTrue(sample.supplementalApps.isEmpty)
        XCTAssertTrue(sample.fullscreenGroups.isEmpty)
        XCTAssertNil(SpatialDockWindowIndex.unifiedTopologyProjection([scope(1,11)],displays:displays,visibleWindows:visible))
        XCTAssertNil(SpatialDockWindowIndex.unifiedTopologyProjection([scope(1,11),scope(1,12)],displays:displays,visibleWindows:visible))
        let auxiliary=try XCTUnwrap(SpatialDockWindowIndex.unifiedTopologyProjection([scope(1,11),scope(2,23,type:2)],displays:displays,visibleWindows:[]))
        XCTAssertEqual(auxiliary.blockedDisplays,[2])
        XCTAssertTrue(auxiliary.fullscreenDisplays.isEmpty)
    }

    func testUnifiedFullscreenEdgeRevealUsesVerifiedTopologyWithoutExactWindowMembership() throws {
        let sample = try XCTUnwrap(SpatialDockWindowIndex.unifiedTopologyProjection(
            [scope(1,11),scope(2,23,type:4)],displays:displays,visibleWindows:[]))
        XCTAssertFalse(sample.authoritativeSpace, "Unified launcher never claims exact window ownership")
        XCTAssertTrue(sample.unifiedTopology)
        XCTAssertEqual(SpatialDockEdgeRevealPolicy.fullscreenEligible(snapshot: sample, nativeSuppressed: true), [2])
        XCTAssertTrue(SpatialDockEdgeRevealPolicy.fullscreenEligible(snapshot: sample, nativeSuppressed: false).isEmpty)
        let allFullscreen = try XCTUnwrap(SpatialDockWindowIndex.unifiedTopologyProjection(
            [scope(1,13,type:4),scope(2,23,type:4)],displays:displays,visibleWindows:[]))
        XCTAssertEqual(SpatialDockEdgeRevealPolicy.fullscreenEligible(snapshot: allFullscreen, nativeSuppressed: true), [1,2])
        let unknown = try XCTUnwrap(SpatialDockWindowIndex.unifiedTopologyProjection(
            [scope(1,11),scope(2,23,type:2)],displays:displays,visibleWindows:[]))
        XCTAssertTrue(SpatialDockEdgeRevealPolicy.fullscreenEligible(snapshot: unknown, nativeSuppressed: true).isEmpty)
        let ordinary = try XCTUnwrap(SpatialDockWindowIndex.unifiedTopologyProjection(
            [scope(1,11),scope(2,21)],displays:displays,visibleWindows:[]))
        XCTAssertTrue(SpatialDockEdgeRevealPolicy.fullscreenEligible(snapshot: ordinary, nativeSuppressed: true).isEmpty)
        var stale = sample
        stale.provisionalSpacePreview = true
        XCTAssertTrue(SpatialDockEdgeRevealPolicy.fullscreenEligible(snapshot: stale, nativeSuppressed: true).isEmpty)
        stale = sample
        stale.activeSpaceIDs[2] = 0
        XCTAssertTrue(SpatialDockEdgeRevealPolicy.fullscreenEligible(snapshot: stale, nativeSuppressed: true).isEmpty)
        stale.activeSpaceIDs.removeValue(forKey: 2)
        XCTAssertTrue(SpatialDockEdgeRevealPolicy.fullscreenEligible(snapshot: stale, nativeSuppressed: true).isEmpty)
        stale = sample
        stale.unifiedTopology = false
        XCTAssertTrue(SpatialDockEdgeRevealPolicy.fullscreenEligible(snapshot: stale, nativeSuppressed: true).isEmpty)
    }

    func testUnifiedTransitionCommitsTopologyWithoutWaitingForWindowMembership() throws {
        let before=try XCTUnwrap(SpatialDockWindowIndex.unifiedTopologyProjection([scope(1,11),scope(2,21)],displays:displays,visibleWindows:[]))
        let after=try XCTUnwrap(SpatialDockWindowIndex.unifiedTopologyProjection([scope(1,12),scope(2,21)],displays:displays,visibleWindows:[]))
        var transition=SpatialDockSpaceTransition(startedAt:10)
        XCTAssertFalse(SpatialDockSpaceTransition.acceptsAuthoritative(after,previous:before.activeSpaceIDs))
        XCTAssertTrue(transition.acceptsUnifiedTopology(after,previousIDs:before.activeSpaceIDs,displays:displays,now:10.02))
        XCTAssertFalse(SpatialDockSpaceTransition.matchesObservedDestination(before,destination:after.activeSpaceIDs))
        // Duplicate notifications settle without looking at changing window geometry.
        var duplicate=SpatialDockSpaceTransition(startedAt:20)
        XCTAssertFalse(duplicate.acceptsUnifiedTopology(after,previousIDs:after.activeSpaceIDs,displays:displays,now:20.02))
        XCTAssertTrue(duplicate.acceptsUnifiedTopology(after,previousIDs:after.activeSpaceIDs,displays:displays,now:20.30))
    }

    func testUnifiedAppIdentityAndRoutesAreIndependentOfSpace() throws {
        let apps:[SpatialDockAppDescriptor]=[
            .init(pid:77,path:"/Applications/Fixture A.app",title:"A",bundleID:"fixture.a"),
            .init(pid:88,path:"/Applications/Fixture B.app",title:"B",bundleID:"fixture.b"),
            .init(pid:89,path:"/Applications/Fixture B.app",title:"B",bundleID:"fixture.b")
        ]
        let identity=SpatialDockProcessIdentity.kernelStart(seconds:1,microseconds:2)
        let rail=SpatialDockRailPolicy.composeUnifiedApplications(pins:[],applications:apps,identities:[77:identity])
        XCTAssertEqual(rail.map(\.id),[.process(77),.process(88),.trash])
        XCTAssertEqual(rail,SpatialDockRailPolicy.composeUnifiedApplications(pins:[],applications:Array(apps.reversed()),identities:[77:identity]))
        let entry=rail[0]
        XCTAssertTrue(entry.permitsUnifiedPID(77,identity:identity))
        XCTAssertFalse(entry.permitsUnifiedPID(77,identity:.kernelStart(seconds:2,microseconds:2)))
        XCTAssertNil(rail[1].appPID)
        XCTAssertEqual(SpatialDockRailPolicy.unifiedSelection(entry,fullscreenReveal:false,forceMenu:false,ordinaryUnified:true),.openHere)
        XCTAssertEqual(SpatialDockRailPolicy.unifiedSelection(entry,fullscreenReveal:false,forceMenu:true,ordinaryUnified:true),.contextMenu)
        XCTAssertEqual(SpatialDockRailPolicy.unifiedSelection(entry,fullscreenReveal:true,forceMenu:false,ordinaryUnified:true),.nativeOpen)
        XCTAssertEqual(SpatialDockRailPolicy.unifiedSelection(entry,fullscreenReveal:false,forceMenu:false),.ignore)
        XCTAssertFalse(SpatialDockNativeFallbackPolicy.shouldOpen(for:.contextChanged,current:true))
    }

    @MainActor
    func testLiveUnifiedNativeTopologyDoesNotReadExactMembership() async throws {
        guard ProcessInfo.processInfo.environment["FINDERX_UNIFIED_DOCK_LIVE"]=="1" else {throw XCTSkip("Opt-in read-only real unified topology")}
        _=NSApplication.shared
        let displays=NSScreen.screens.compactMap{SpatialDockController.displayGeometry($0)}
        let pids=Set(NSWorkspace.shared.runningApplications.filter{!$0.isTerminated && $0.activationPolicy == .regular}.map(\.processIdentifier))
        guard !displays.isEmpty else{throw XCTSkip("No display")}
        let index=SpatialDockWindowIndex()
        var durations:[Double]=[]
        var fullscreenProofs=0
        for _ in 0..<10 {
            let start=ProcessInfo.processInfo.systemUptime
            let result:SpatialDockSnapshot?=await withCheckedContinuation{cont in
                index.unifiedSnapshot(regularPIDs:pids,displays:displays){cont.resume(returning:$0)}
            }
            guard let sample=result else{continue} // native topology changed during read
            XCTAssertTrue(sample.unifiedTopology)
            XCTAssertFalse(sample.authoritativeSpace)
            XCTAssertTrue(sample.windows.allSatisfy{$0.scopeDisplay==nil && $0.scopeSpaceID==nil})
            XCTAssertEqual(Set(sample.activeSpaceIDs.keys),Set(displays.map(\.id)))
            let expected=sample.fullscreenDisplays
            let reveal=SpatialDockEdgeRevealPolicy.fullscreenEligible(snapshot:sample,nativeSuppressed:true)
            XCTAssertEqual(reveal,expected)
            XCTAssertTrue(SpatialDockEdgeRevealPolicy.fullscreenEligible(snapshot:sample,nativeSuppressed:false).isEmpty)
            fullscreenProofs += expected.count
            durations.append((ProcessInfo.processInfo.systemUptime-start)*1000)
        }
        guard !durations.isEmpty else{throw XCTSkip("Topology changed during every sample")}
        let ordered=durations.sorted()
        print(String(format:"UNIFIED_NATIVE_READ screens=%d samples=%d fullscreenProofs=%d p50=%.2fms max=%.2fms",displays.count,ordered.count,fullscreenProofs,ordered[ordered.count/2],ordered.last!))
    }

    #if DEBUG
    @MainActor
    func testIsolatedNativeUnifiedRailsRemainStableAndRetainActivityThroughSwitch() async throws {
        guard ProcessInfo.processInfo.environment["FINDERX_UNIFIED_DOCK_NATIVE"]=="1" else {throw XCTSkip("Opt-in isolated native Dock panel")}
        _=NSApplication.shared
        let displays=NSScreen.screens.compactMap{SpatialDockController.displayGeometry($0)}
        guard let first=displays.first else {throw XCTSkip("No display")}
        let defaults=UserDefaults.standard,domain=UserDefaults.argumentDomain
        let original=defaults.volatileDomain(forName:domain)
        var overrides=original
        overrides[AppSettingsKey.spatialDockMode.storageKey]=SpatialDockMode.unified.rawValue
        overrides[AppSettingsKey.spatialDockHidesNativeDock.storageKey]=false
        defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(overrides,forName:domain)
        let pids:[pid_t]=[2_000_001,2_000_002,2_000_003]
        let fixture=SpatialDockController.isolatedPreviewFixture(applications:pids.map{.init(pid:$0,path:nil,title:"Fixture \($0)")})
        fixture.fixturePinActivity(.init(kind:.pressure,title:"Fixture CPU",detail:"30%",symbol:"gauge",active:true))
        defer{fixture.stop(); defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(original,forName:domain)}
        let initialIDs=Dictionary(uniqueKeysWithValues:displays.enumerated().map{($0.element.id,UInt64(100+$0.offset))})
        var nextIDs=initialIDs
        nextIDs[first.id]=500
        let initial=SpatialDockSnapshot(windows:[],blockedDisplays:[],activeSpaceIDs:initialIDs,unifiedTopology:true)
        let next=SpatialDockSnapshot(windows:[],blockedDisplays:[],activeSpaceIDs:nextIDs,unifiedTopology:true)
        fixture.fixtureCommitPreview(initial)
        let firstState=fixture.fixturePreviewState(display:first.id,pid:pids[0])
        XCTAssertTrue(firstState.interactive)
        XCTAssertEqual(firstState.ids,pids.map{.process($0)}+[.trash])
        let firstTile=try XCTUnwrap(firstState.tile)
        for display in displays {
            XCTAssertEqual(fixture.fixturePreviewState(display:display.id,pid:pids[0]).ids,firstState.ids)
            XCTAssertTrue(fixture.fixturePreviewBar(display:display.id)?.visibleActivityKinds.contains(.pressure)==true)
        }
        fixture.fixtureBeginPreview(destination:nextIDs)
        XCTAssertFalse(fixture.fixturePreviewState(display:first.id,pid:pids[0]).interactive)
        fixture.fixtureCommitPreview(initial) // stale old destination must not unlock
        XCTAssertFalse(fixture.fixturePreviewState(display:first.id,pid:pids[0]).interactive)
        fixture.fixtureCommitPreview(next)
        let newState=fixture.fixturePreviewState(display:first.id,pid:pids[0])
        XCTAssertEqual(newState.confirmed,500)
        XCTAssertEqual(newState.ids,firstState.ids)
        XCTAssertEqual(newState.tile,firstTile)
        XCTAssertTrue(newState.interactive,"No membership animation input shield in Unified Dock")
        XCTAssertTrue(fixture.fixturePreviewBar(display:first.id)?.visibleActivityKinds.contains(.pressure)==true)
        let bar=try XCTUnwrap(fixture.fixturePreviewBar(display:first.id))
        var selections:[SpatialDockRailPolicy.UnifiedSelection]=[]
        bar.selectItem={entry,_,menu in
            if let route=SpatialDockRailPolicy.unifiedSelection(entry,fullscreenReveal:false,forceMenu:menu,ordinaryUnified:true) {selections.append(route)}
        }
        let rect=try XCTUnwrap(bar.membershipFrames[.process(pids[0])])
        func click(_ type:NSEvent.EventType)throws->NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with:type,location:bar.convert(NSPoint(x:rect.midX,y:rect.midY),to:nil),
                modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:bar.window?.windowNumber ?? 0,
                context:nil,eventNumber:1,clickCount:1,pressure:1))
        }
        bar.mouseDown(with:try click(.leftMouseDown));bar.mouseUp(with:try click(.leftMouseUp))
        XCTAssertEqual(selections,[.openHere])
        // Change the actual settings mode on this isolated controller. The
        // old rail stays visible but input is shielded until a matching model
        // arrives. A late topology-only result cannot become scoped authority.
        overrides[AppSettingsKey.spatialDockMode.storageKey]=SpatialDockMode.allDesktops.rawValue
        defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(overrides,forName:domain)
        fixture.fixtureReconcileScopeMode()
        XCTAssertTrue(fixture.fixturePreviewState(display:first.id,pid:pids[0]).visible)
        XCTAssertFalse(fixture.fixturePreviewState(display:first.id,pid:pids[0]).interactive)
        fixture.fixtureCommitPreview(next)
        XCTAssertFalse(fixture.fixturePreviewState(display:first.id,pid:pids[0]).interactive)
        let firstWindow=SpatialDockWindow(id:41,pid:pids[0],
            bounds:CGRect(x:first.bounds.minX+60,y:first.bounds.minY+60,width:300,height:240),
            scopeDisplay:first.id,scopeSpaceID:500)
        let scoped=SpatialDockSnapshot(windows:[firstWindow],blockedDisplays:[],activeSpaceIDs:nextIDs,authoritativeSpace:true)
        fixture.fixtureCommitPreview(scoped)
        try await Task.sleep(nanoseconds:320_000_000)
        fixture.fixtureCommitPreview(scoped)
        try await Task.sleep(nanoseconds:260_000_000)
        XCTAssertTrue(fixture.fixturePreviewState(display:first.id,pid:pids[0]).interactive)
        XCTAssertEqual(fixture.fixturePreviewState(display:first.id,pid:pids[0]).ids,[.process(pids[0]),.trash])
        overrides[AppSettingsKey.spatialDockMode.storageKey]=SpatialDockMode.unified.rawValue
        defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(overrides,forName:domain)
        fixture.fixtureReconcileScopeMode()
        fixture.fixtureCommitPreview(scoped)
        XCTAssertFalse(fixture.fixturePreviewState(display:first.id,pid:pids[0]).interactive)
        fixture.fixtureCommitPreview(next)
        try await Task.sleep(nanoseconds:320_000_000)
        fixture.fixtureCommitPreview(next)
        XCTAssertTrue(fixture.fixturePreviewState(display:first.id,pid:pids[0]).interactive)
        XCTAssertEqual(fixture.fixturePreviewState(display:first.id,pid:pids[0]).ids,firstState.ids)
        print("UNIFIED_NATIVE_RAIL screens=\(displays.count) stable=true activity=true selection=openHere modeRecovery=true")
    }
    #endif
}

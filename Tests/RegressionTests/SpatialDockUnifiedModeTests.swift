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

    func testDetachedNativeRailRequiresBothMissingVisibilityAndMissingDestination() {
        var queried: [CGWindowID] = []
        let detached = SpatialDockWindowIndex.detachedRailWindows(
            expected: [100:1, 101:1, 102:1, 103:1, 104:2, 105:9],
            visible: [100], topology: [scope(1,11), scope(2,23,type:4)]) { id in
                queried.append(id)
                switch id {
                case 101: return []
                case 102: return [11]
                case 103: return nil
                default: XCTFail("Unexpected reverse query"); return nil
                }
            }
        XCTAssertEqual(detached, [101])
        XCTAssertEqual(Set(queried), [101,102,103])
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
        stale.unifiedGeometryPending = true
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

    func testUnifiedProbeTimingSplitsNativeCallsAndDeliveryDelay() {
        var timing = SpatialDockUnifiedProbeTiming(epoch: 42, submitted: 10, workerStarted: 10.2)
        timing.topology = 0.025; timing.visibleWindows = 0.050; timing.verifyTopology = 0.020; timing.projection = 0.005
        timing.workerFinished = 10.3; timing.delivered = 10.9; timing.result = "ready"
        XCTAssertEqual(Double(timing.queueMs), 200, accuracy: 1)
        XCTAssertEqual(Double(timing.workerMs), 100, accuracy: 1)
        XCTAssertEqual(Double(timing.deliveryMs), 600, accuracy: 1)
        XCTAssertEqual(Double(timing.totalMs), 900, accuracy: 1)
        for field in ["epoch=42","topologyMs=25","visibleWindowsMs=50","verifyTopologyMs=20","projectionMs=5","result=ready","stale=false"] {
            XCTAssertTrue(timing.stages.contains(field), field)
        }
        timing.stale = true
        XCTAssertTrue(timing.stages.contains("stale=true"))
        let failed = SpatialDockUnifiedProbeTiming(epoch: 2, submitted: 1, workerStarted: 2)
        XCTAssertTrue(failed.stages.contains("visibleWindowsMs=na"))
    }

    @MainActor
    func testMainStageTraceIdentifiesActiveAndRecoveredStallsWithoutRetainingUnlimitedHistory() {
        var now: TimeInterval = 10
        let tracker = SpatialDockMainStageTracker(capacity: 2)
        let trace = SpatialDockMainTrace(context: "g30.a39.commit", tracker: tracker, clock: { now })
        trace.advance("renderGeometry")
        now = 10.031; trace.advance("railBuild")
        now = 10.30
        let during = tracker.activeStage(at: now)
        XCTAssertEqual(during?.stage, "railBuild")
        XCTAssertEqual(during?.context, "g30.a39.commit")
        XCTAssertGreaterThan(during?.duration ?? 0, 0.25)
        now = 10.70; trace.advance("inputRestore")
        now = 10.72; trace.finish(); trace.finish()
        XCTAssertNil(tracker.activeStage(at: now))
        let recent = tracker.overlapping(since: 10.1, until: now)
        XCTAssertTrue(recent.contains { $0.stage == "railBuild" })
        XCTAssertTrue(trace.stages.contains("longest=railBuild"))
        XCTAssertTrue(trace.stages.contains("inputRestoreMs="))
        XCTAssertEqual(Double(trace.totalMs), 720, accuracy: 1)
        let id = tracker.begin(context: "fresh", stage: "frameSet", at: 11)
        _ = tracker.end(id, at: 11.2)
        XCTAssertLessThanOrEqual(tracker.overlapping(since: 0, until: 12).count, 2)
        XCTAssertTrue(tracker.overlapping(since: 12, until: 13).isEmpty)
    }

    @MainActor
    func testDockWatchdogCanReadActiveStageWhileMainActorIsBlocked() {
        let tracker = SpatialDockMainStageTracker()
        let trace = SpatialDockMainTrace(context: "fixture", tracker: tracker)
        trace.advance("frameSet")
        let captured = DispatchSemaphore(value: 0)
        // Block only the isolated test process; the watchdog queue still
        // observes the active stage without needing the main actor to respond.
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.12) {
            let active = tracker.activeStage(at: ProcessInfo.processInfo.systemUptime)
            XCTAssertEqual(active?.stage, "frameSet")
            XCTAssertGreaterThanOrEqual(active?.duration ?? 0, 0.10)
            captured.signal()
        }
        XCTAssertEqual(captured.wait(timeout: .now() + 2), .success)
        let start = trace.started
        trace.finish()
        XCTAssertNil(tracker.activeStage(at: ProcessInfo.processInfo.systemUptime))
        XCTAssertTrue(tracker.overlapping(since: start, until: ProcessInfo.processInfo.systemUptime).contains { $0.stage == "frameSet" })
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
            var diagnostic: SpatialDockUnifiedProbeTiming?
            let result:SpatialDockSnapshot?=await withCheckedContinuation{cont in
                index.unifiedSnapshot(regularPIDs:pids,displays:displays,diagnostic:{ diagnostic = $0 }){cont.resume(returning:$0)}
            }
            let timing = try XCTUnwrap(diagnostic)
            XCTAssertGreaterThanOrEqual(timing.workerMs, 0)
            XCTAssertGreaterThanOrEqual(timing.deliveryMs, 0)
            guard let sample=result else{continue} // native topology changed during read
            XCTAssertEqual(timing.result, "ready")
            XCTAssertFalse(timing.stale)
            XCTAssertNotNil(timing.topology); XCTAssertNotNil(timing.visibleWindows)
            XCTAssertNotNil(timing.verifyTopology); XCTAssertNotNil(timing.projection)
            print("UNIFIED_PROBE_STAGES \(timing.stages)")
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
    func testNativeFullscreenPanelReuseCancelsRetreatAnimation() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_UNIFIED_DOCK_NATIVE"] == "1"
            else { throw XCTSkip("Opt-in isolated native Dock panel") }
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let panel = SpatialDockPanel(displayID: try XCTUnwrap(SpatialDockController.displayID(screen)))
        defer { panel.close() }
        let entry = SpatialDockRailItem.dynamic(.init(pid: 2_000_005, windows: []), name: "Fixture")
        panel.setFullscreenReveal(true)
        panel.renderRail([entry], media: nil, on: screen, availableFrame: screen.frame, icon: { _ in nil }, present: false)
        let tile = try XCTUnwrap(panel.bar.membershipObjectID(for: 2_000_005))
        panel.setScopeInteractionEnabled(true)
        panel.showForEdgeDwell()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertTrue(panel.panel.isVisible)
        XCTAssertFalse(panel.panel.ignoresMouseEvents)
        panel.parkForReuse(animated: true)
        XCTAssertTrue(panel.panel.ignoresMouseEvents)
        // Dwell returns while the old exit animation has not completed.
        panel.parkForReuse(animated: false)
        XCTAssertFalse(panel.panel.isVisible)
        panel.renderRail([entry], media: nil, on: screen, availableFrame: screen.frame, icon: { _ in nil }, present: false)
        panel.setScopeInteractionEnabled(true)
        panel.showForEdgeDwell()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        XCTAssertTrue(panel.panel.isVisible, "The previous retreat completion must not hide a reused surface")
        XCTAssertFalse(panel.panel.ignoresMouseEvents)
        XCTAssertEqual(panel.bar.membershipObjectID(for: 2_000_005), tile)
    }

    @MainActor
    func testNativeRailReattachmentPreservesTileAndProvesWindowServerMembership() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_UNIFIED_DOCK_NATIVE"] == "1"
            else { throw XCTSkip("Opt-in isolated native Dock panel") }
        _ = NSApplication.shared
        let screens = NSScreen.screens
        let geometry = screens.compactMap { SpatialDockController.displayGeometry($0) }
        let native = try XCTUnwrap(SpatialDockSpaceScope.topology(displays: geometry))
        let ordinary = native.filter(\.isOrdinary)
        guard !ordinary.isEmpty else { throw XCTSkip("No active ordinary Space") }
        let entry = SpatialDockRailItem.dynamic(.init(pid: 2_000_007, windows: []), name: "Fixture")
        var rails: [SpatialDockPanel] = []
        defer { rails.forEach { $0.close() } }
        func verify(_ rail: SpatialDockPanel, display: SpatialDockDesktopScope) throws {
            let id = try XCTUnwrap(rail.ordinaryNativeWindowID)
            let deadline = ProcessInfo.processInfo.systemUptime + 1
            while ProcessInfo.processInfo.systemUptime < deadline {
                let onScreen = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String:Any]] ?? []
                let visible = onScreen.contains { $0[kCGWindowNumber as String] as? CGWindowID == id }
                let spaces = SpatialDockSpaceScope.spaces(for: [id])
                if visible && spaces?.contains(display.currentID) == true,
                   let spaces, Set(display.ordinaryIDs).isSubset(of: spaces) {
                    print("DOCK_NATIVE_MEMBERSHIP display=\(rail.displayID) id=\(id) ordinarySpaces=\(display.ordinaryIDs.count) attached=true")
                    return
                }
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
            XCTFail("WindowServer does not present ordinary rail on its current Space: \(rail.displayID)")
        }
        for display in ordinary {
            let screen = try XCTUnwrap(screens.first { SpatialDockController.displayID($0) == display.display })
            let rail = SpatialDockPanel(displayID: display.display)
            rails.append(rail)
            rail.renderRail([entry], media: nil, on: screen, availableFrame: screen.frame, icon: { _ in nil })
            try verify(rail, display: display)
            let tile = try XCTUnwrap(rail.bar.membershipObjectID(for: 2_000_007))
            let old = try XCTUnwrap(rail.ordinaryNativeWindowID)
            rail.parkForReuse(animated: false)
            rail.renewNativeSurface()
            rail.renderRail([entry], media: nil, on: screen, availableFrame: screen.frame, icon: { _ in nil })
            rail.setScopeInteractionEnabled(true)
            let renewed = try XCTUnwrap(rail.ordinaryNativeWindowID)
            XCTAssertNotEqual(renewed, old)
            XCTAssertEqual(rail.bar.membershipObjectID(for: 2_000_007), tile)
            try verify(rail, display: display)
            XCTAssertFalse(rail.repairDetachedOrdinaryRail([old], now: 100))
            XCTAssertTrue(rail.repairDetachedOrdinaryRail([renewed], now: 100))
            let repaired = try XCTUnwrap(rail.ordinaryNativeWindowID)
            XCTAssertNotEqual(repaired, renewed)
            XCTAssertFalse(rail.repairDetachedOrdinaryRail([repaired], now: 101))
            XCTAssertEqual(rail.bar.membershipObjectID(for: 2_000_007), tile)
            XCTAssertFalse(rail.panel.ignoresMouseEvents)
            try verify(rail, display: display)
            rail.setFullscreenReveal(true)
            rail.renderRail([entry], media: nil, on: screen, availableFrame: screen.frame, icon: { _ in nil }, present: false)
            rail.setFullscreenReveal(false)
            rail.renderRail([entry], media: nil, on: screen, availableFrame: screen.frame, icon: { _ in nil })
            try verify(rail, display: display)
            XCTAssertEqual(rail.bar.membershipObjectID(for: 2_000_007), tile)
        }
        for rail in rails {
            try verify(rail, display: try XCTUnwrap(ordinary.first { $0.display == rail.displayID }))
        }
    }

    @MainActor
    func testIsolatedNativeUnifiedIdentityAndPanelReuse() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_UNIFIED_DOCK_NATIVE"] == "1"
            else { throw XCTSkip("Opt-in isolated native Dock panel") }
        _ = NSApplication.shared
        let displays = NSScreen.screens.compactMap { SpatialDockController.displayGeometry($0) }
        guard let first = displays.first else { throw XCTSkip("No display") }
        let defaults = UserDefaults.standard, domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        var overrides = original
        overrides[AppSettingsKey.spatialDockMode.storageKey] = SpatialDockMode.unified.rawValue
        overrides[AppSettingsKey.spatialDockHidesNativeDock.storageKey] = false
        defaults.removeVolatileDomain(forName: domain); defaults.setVolatileDomain(overrides, forName: domain)
        let pid: pid_t = 2_000_004
        let fixture = SpatialDockController.isolatedPreviewFixture(applications: [.init(pid: pid, path: nil, title: "Fixture")])
        defer { fixture.stop(); defaults.removeVolatileDomain(forName: domain); defaults.setVolatileDomain(original, forName: domain) }
        let initialIDs = Dictionary(uniqueKeysWithValues: displays.enumerated().map { ($0.element.id, UInt64(100 + $0.offset)) })
        var ids = initialIDs
        func sample(blocked: Set<CGDirectDisplayID> = [], pending: Bool = false) -> SpatialDockSnapshot {
            .init(windows: [], blockedDisplays: blocked, activeSpaceIDs: ids,
                  unifiedTopology: true, unifiedGeometryPending: pending, fullscreenDisplays: blocked)
        }
        fixture.fixtureCommitPreview(sample())
        let originalPanel = try XCTUnwrap(fixture.fixtureActivePanel(display: first.id))
        let tile = try XCTUnwrap(fixture.fixturePreviewState(display: first.id, pid: pid).tile)
        XCTAssertTrue(originalPanel.panel.isVisible)
        ids[first.id] = 900
        fixture.fixtureBeginPreview(destination: ids)
        XCTAssertTrue(originalPanel.panel.ignoresMouseEvents)
        var stale = sample(pending: true); stale.activeSpaceIDs = initialIDs
        fixture.fixtureCommitUnifiedIdentity(stale)
        XCTAssertFalse(fixture.fixtureGeometryPending)
        XCTAssertTrue(originalPanel.panel.ignoresMouseEvents)
        fixture.fixtureCommitUnifiedIdentity(sample(pending: true))
        XCTAssertTrue(fixture.fixtureGeometryPending)
        XCTAssertFalse(originalPanel.panel.ignoresMouseEvents)
        XCTAssertTrue(fixture.fixtureActivePanel(display: first.id) === originalPanel)
        XCTAssertEqual(fixture.fixturePreviewState(display: first.id, pid: pid).tile, tile)
        fixture.fixtureCommitPreview(sample())
        XCTAssertFalse(fixture.fixtureGeometryPending)

        // A subsequent topology event invalidates even an accepted first
        // wave. Fullscreen is never authorized by the geometry-pending path.
        for cycle in 0..<4 {
            ids[first.id] = UInt64(1_000 + 2 * cycle)
            fixture.fixtureBeginPreview(destination: ids)
            fixture.fixtureCommitUnifiedIdentity(sample(blocked: [first.id], pending: true))
            XCTAssertTrue(originalPanel.panel.ignoresMouseEvents)
            fixture.fixtureCommitPreview(sample(blocked: [first.id]))
            XCTAssertNil(fixture.fixtureActivePanel(display: first.id))
            XCTAssertTrue(fixture.fixtureParkedPanel(display: first.id) === originalPanel)
            XCTAssertFalse(originalPanel.panel.isVisible)
            XCTAssertTrue(originalPanel.panel.ignoresMouseEvents)
            ids[first.id] = UInt64(1_001 + 2 * cycle)
            fixture.fixtureBeginPreview(destination: ids)
            fixture.fixtureCommitUnifiedIdentity(sample(pending: true))
            // On a multi-display system the unaffected ordinary rail may
            // already accept input; never present the newly ordinary one yet.
            XCTAssertNil(fixture.fixtureActivePanel(display: first.id))
            XCTAssertTrue(originalPanel.panel.ignoresMouseEvents)
            fixture.fixtureCommitPreview(sample())
            XCTAssertTrue(fixture.fixtureActivePanel(display: first.id) === originalPanel)
            XCTAssertNil(fixture.fixtureParkedPanel(display: first.id))
            XCTAssertFalse(originalPanel.panel.ignoresMouseEvents)
            XCTAssertEqual(fixture.fixturePreviewState(display: first.id, pid: pid).tile, tile)
        }
        fixture.stop()
        XCTAssertNil(originalPanel.panel.contentView, "Stopping destroys parked/active surfaces")
        XCTAssertNil(fixture.fixtureActivePanel(display: first.id))
        XCTAssertNil(fixture.fixtureParkedPanel(display: first.id))
    }

    #endif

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
        var stageReports:[String] = []
        fixture.fixtureMainTraceObserver = { stageReports.append($0) }
        fixture.fixturePinActivity(.init(kind:.pressure,title:"Fixture CPU",detail:"30%",symbol:"gauge",active:true))
        defer{fixture.stop(); defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(original,forName:domain)}
        let initialIDs=Dictionary(uniqueKeysWithValues:displays.enumerated().map{($0.element.id,UInt64(100+$0.offset))})
        var nextIDs=initialIDs
        nextIDs[first.id]=500
        let initial=SpatialDockSnapshot(windows:[],blockedDisplays:[],activeSpaceIDs:initialIDs,unifiedTopology:true)
        let next=SpatialDockSnapshot(windows:[],blockedDisplays:[],activeSpaceIDs:nextIDs,unifiedTopology:true)
        fixture.fixtureCommitPreview(initial)
        let initialTrace = try XCTUnwrap(stageReports.last)
        for field in ["panelCreateMs=", "railBuildMs=", "iconResolveMs=", "frameGeometryMs=", "frameSetMs=", "panelLayoutMs="] {
            XCTAssertTrue(initialTrace.contains(field), field)
        }
        print("UNIFIED_NATIVE_INITIAL_STAGES \(initialTrace)")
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
        let transitionTrace = try XCTUnwrap(stageReports.last(where: { $0.contains(".commit") }))
        for field in ["renderGeometryMs=", "visibleFramesMs=", "displayBoundsMs=", "renderProjectionMs=", "railModelMs=", "panelModeMs=", "railContentMs=", "workAreaMs=", "edgePolicyMs=", "nativeLeaseMs=", "inputRestoreMs="] {
            XCTAssertTrue(transitionTrace.contains(field), field)
        }
        XCTAssertNil(SpatialDockMainStageTracker.shared.activeStage(at: ProcessInfo.processInfo.systemUptime))
        print("UNIFIED_NATIVE_COMMIT_STAGES \(transitionTrace)")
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

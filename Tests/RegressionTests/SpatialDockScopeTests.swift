import AppKit
import CoreGraphics
import ApplicationServices
import XCTest
@testable import FinderX

final class SpatialDockScopeTests:XCTestCase {
    private let one=SpatialDockDisplay(id:1,bounds:CGRect(x:0,y:0,width:1728,height:1117))
    private let two=SpatialDockDisplay(id:2,bounds:CGRect(x:1728,y:0,width:1280,height:900))

    func testSingleOrdinaryDesktopIncludesAllRegularAppsEvenWithoutWindows(){
        let scope=SpatialDockDesktopScope(display:1,currentID:10,currentType:0,ordinaryCount:1)
        XCTAssertEqual(SpatialDockSpaceScope.project(desktops:[scope],displays:[one],pids:[9,2,5],records:[:],workspaceOrders:[:]).apps[1],[2,5,9])
        let full=SpatialDockDesktopScope(display:1,currentID:99,currentType:4,ordinaryCount:1)
        XCTAssertTrue(SpatialDockSpaceScope.project(desktops:[full],displays:[one],pids:[9,2,5],records:[:],workspaceOrders:[:]).apps.isEmpty)
    }

    func testMultipleDesktopMembershipAndCrossDisplayAreConservative(){
        let a=SpatialDockDesktopScope(display:1,currentID:10,currentType:0,ordinaryCount:2)
        let b=SpatialDockDesktopScope(display:2,currentID:20,currentType:0,ordinaryCount:2)
        let records:[CGWindowID:SpatialDockWindow]=[
            11:.init(id:11,pid:1,bounds:CGRect(x:20,y:20,width:500,height:400)),
            12:.init(id:12,pid:2,bounds:CGRect(x:1800,y:20,width:500,height:400)),
            13:.init(id:13,pid:3,bounds:CGRect(x:20,y:20,width:500,height:400)),
            14:.init(id:14,pid:4,bounds:CGRect(x:20,y:20,width:500,height:400)),
            15:.init(id:15,pid:4,bounds:CGRect(x:1800,y:20,width:500,height:400))
        ]
        let scope=SpatialDockSpaceScope.project(desktops:[a,b],displays:[one,two],pids:[1,2,3,4,5],
            records:records,workspaceOrders:[1:[11,14],2:[12,15]])
        XCTAssertEqual(scope.apps[1],[1,4]);XCTAssertEqual(scope.apps[2],[2,4])
        XCTAssertFalse(scope.apps.values.flatMap{$0}.contains(3))
        XCTAssertFalse(scope.apps.values.flatMap{$0}.contains(5))
        var visible=records[11]!;visible.scopeDisplay=1;visible.scopeSpaceID=10
        let groups=SpatialDockPolicy.groups(windows:[visible],displays:[one,two],previousOwners:[:],previousOrder:[1:[4,1]],supplementalApps:scope.apps).groups
        XCTAssertEqual(groups[1]?.map(\.pid),[4,1]);XCTAssertEqual(groups[2]?.map(\.pid),[2,4])
        XCTAssertEqual(groups[1]?.first?.windows,[])
        XCTAssertEqual(groups[1]?.last?.windows,[visible])
    }

    func testAuthoritativeOwnerWinsOverProxyGeometryAndSharedWindowIsNotDuplicated(){
        let a=SpatialDockDesktopScope(display:1,currentID:10,currentType:0,ordinaryCount:2)
        let b=SpatialDockDesktopScope(display:2,currentID:20,currentType:0,ordinaryCount:2)
        let w=SpatialDockWindow(id:71,pid:42,bounds:CGRect(x:1900,y:10,width:200,height:120))
        let s=SpatialDockWindow(id:72,pid:43,bounds:CGRect(x:100,y:10,width:400,height:200))
        let unknown=SpatialDockWindow(id:73,pid:44,bounds:CGRect(x:-5000,y:0,width:200,height:120))
        let scope=SpatialDockSpaceScope.project(desktops:[a,b],displays:[one,two],pids:[42,43,44],
            records:[71:w,72:s,73:unknown],workspaceOrders:[1:[71,72,73,71],2:[72,73]])
        XCTAssertEqual(scope.windowOwners,[71:1,72:1])
        XCTAssertEqual(scope.apps[1],[42,43]);XCTAssertEqual(scope.apps[2],[])
        XCTAssertEqual(scope.windowOrderByDisplay?[1],[71,72])
        var displayed=w;displayed.scopeDisplay=1;displayed.scopeSpaceID=10
        let result=SpatialDockPolicy.groups(windows:[displayed],displays:[one,two],previousOwners:[71:2],previousOrder:[:],supplementalApps:scope.apps)
        XCTAssertEqual(result.owners[71],1)
        XCTAssertEqual(result.groups[1]?.map(\.pid),[42,43]);XCTAssertEqual(result.groups[2],[])
        XCTAssertTrue(scope.permitsParked(displayed,display:1))
        XCTAssertFalse(scope.permitsParked(displayed,display:2))
        displayed.scopeSpaceID=99
        XCTAssertFalse(scope.permitsParked(displayed,display:1))
    }

    func testSharedDesktopAcrossScreensKeepsOnlyOneOwnerForEachWindow(){
        let a=SpatialDockDesktopScope(display:1,currentID:10,currentType:0,ordinaryCount:2)
        let b=SpatialDockDesktopScope(display:2,currentID:10,currentType:0,ordinaryCount:2)
        let first=SpatialDockWindow(id:1,pid:77,bounds:CGRect(x:100,y:100,width:500,height:600))
        let second=SpatialDockWindow(id:2,pid:77,bounds:CGRect(x:1800,y:100,width:400,height:600))
        let spanning=SpatialDockWindow(id:3,pid:88,bounds:CGRect(x:1628,y:100,width:200,height:600))
        let scope=SpatialDockSpaceScope.project(desktops:[a,b],displays:[one,two],pids:[77,88],records:[1:first,2:second,3:spanning],
            workspaceOrders:[1:[1,2,3],2:[1,2,3]],previousOwners:[3:2])
        XCTAssertEqual(scope.windowOwners,[1:1,2:2,3:2])
        XCTAssertEqual(scope.apps,[1:[77],2:[77,88]])
        XCTAssertEqual(scope.assignedIDs(pid:77,display:1),[1])
        XCTAssertEqual(scope.assignedIDs(pid:77,display:2),[2])
        XCTAssertFalse(scope.permitsParked(.init(id:3,pid:88,bounds:spanning.bounds,minimized:true,scopeDisplay:1,scopeSpaceID:10),display:1))
    }

    func testWindowOwnershipProjectionInvariantAcrossUnrelatedProcesses(){
        let screens=[one,two,SpatialDockDisplay(id:3,bounds:CGRect(x:-1280,y:0,width:1280,height:900))]
        let desktops=screens.map{SpatialDockDesktopScope(display:$0.id,currentID:UInt64($0.id)+20,currentType:0,ordinaryCount:3)}
        var seed:UInt64=12345
        func next(_ n:UInt64)->UInt64 {seed=seed &* 6364136223846793005 &+ 1;return (seed>>32)%n}
        for _ in 0..<100 {
            var records:[CGWindowID:SpatialDockWindow]=[:],orders:[CGDirectDisplayID:[CGWindowID]]=[:]
            for index in 1...40 {
                let id=CGWindowID(index),pid=pid_t(next(9)+100)
                let frame=screens[Int(next(3))].bounds
                records[id] = .init(id:id,pid:pid,bounds:CGRect(x:frame.minX+CGFloat(next(300)),y:100,width:500,height:400))
                for display in screens where next(2)==1 {orders[display.id,default:[]].append(id)}
                if next(7)==0 {orders[1,default:[]].append(id);orders[1,default:[]].append(id)}
            }
            let pids=Set(records.values.map(\.pid))
            let scope=SpatialDockSpaceScope.project(desktops:desktops,displays:screens,pids:pids,records:records,workspaceOrders:orders)
            let assigned=scope.windowOrderByDisplay?.values.flatMap{$0} ?? []
            XCTAssertEqual(assigned.count,Set(assigned).count)
            for (id,display) in scope.windowOwners ?? [:] {XCTAssertTrue(orders[display]?.contains(id)==true)}
            let visible=assigned.compactMap {id->SpatialDockWindow? in
                guard var w=records[id],let display=scope.windowOwners?[id] else{return nil}
                w.scopeDisplay=display;w.scopeSpaceID=scope.activeIDs[display];return w
            }
            let groups=SpatialDockPolicy.groups(windows:visible,displays:screens,previousOwners:[:],previousOrder:[:],
                supplementalApps:scope.apps,activeSpaceIDs:scope.activeIDs).groups
            for display in screens {
                XCTAssertEqual(Set(groups[display.id]?.map(\.pid) ?? []),Set(scope.apps[display.id] ?? []))
                XCTAssertTrue((groups[display.id] ?? []).flatMap(\.windows).allSatisfy{scope.windowOwners?[$0.id]==display.id})
            }
        }
    }

    func testSpaceTransitionRejectsDifferentSpaceIDsAndSupplementalMembership(){
        var tx=SpatialDockSpaceTransition(startedAt:0)
        let a=SpatialDockSnapshot(windows:[],blockedDisplays:[],supplementalApps:[1:[1,2]],activeSpaceIDs:[1:10])
        let b=SpatialDockSnapshot(windows:[],blockedDisplays:[],supplementalApps:[1:[2,3]],activeSpaceIDs:[1:11])
        XCTAssertFalse(tx.accepts(a,displays:[one],now:0.15))
        XCTAssertFalse(tx.accepts(b,displays:[one],now:0.35))
        XCTAssertTrue(tx.accepts(b,displays:[one],now:0.51))
    }

    func testWorkspaceWindowsExcludeSharedAuxiliarySurfaces() {
        // A real Stage Manager proxy on desktop A, plus two Electron
        // helper surfaces reverse-reported on both A and B.
        let eligible:[pid_t:[CGWindowID]]=[42:[5054,5057,5058],43:[6100],44:[7100]]
        XCTAssertEqual(SpatialDockSpaceScope.appsForWindows(eligible,ids:[5054,6100]),[42,43])
        XCTAssertEqual(SpatialDockSpaceScope.appsForWindows(eligible,ids:[7100]),[44])
    }

    func testFastTransitionOnlyForVerifiedNewSpace() {
        let fresh=SpatialDockSnapshot(windows:[],blockedDisplays:[],activeSpaceIDs:[1:11],authoritativeSpace:true)
        XCTAssertTrue(SpatialDockSpaceTransition.acceptsAuthoritative(fresh,previous:[1:10]))
        XCTAssertFalse(SpatialDockSpaceTransition.acceptsAuthoritative(fresh,previous:[1:11]))
        XCTAssertFalse(SpatialDockSpaceTransition.acceptsAuthoritative(fresh,previous:nil))
        let fallback=SpatialDockSnapshot(windows:[],blockedDisplays:[],activeSpaceIDs:[1:11])
        XCTAssertFalse(SpatialDockSpaceTransition.acceptsAuthoritative(fallback,previous:[1:10]))
    }

    @MainActor
    func testLiveScopeUsesWindowServerMembershipNotOnlyOnScreen() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_SCOPE_LIVE"]=="1" else{throw XCTSkip("Opt-in read-only actual topology")}
        let displays=NSScreen.screens.compactMap{screen->SpatialDockDisplay? in
            guard let id=SpatialDockController.displayID(screen) else{return nil};return SpatialDockDisplay(id:id,bounds:CGDisplayBounds(id))
        }
        let pids=Set(NSWorkspace.shared.runningApplications.filter{$0.activationPolicy == .regular && !$0.isTerminated}.map(\.processIdentifier))
        let topology=try XCTUnwrap(SpatialDockSpaceScope.topology(displays:displays))
        let start=ProcessInfo.processInfo.systemUptime
        let snapshot=try XCTUnwrap(SpatialDockSpaceScope.membership(displays:displays,pids:pids))
        let duration=(ProcessInfo.processInfo.systemUptime-start)*1000
        let windows=try XCTUnwrap(SpatialDockSpaceScope.windowIDs(regularPIDs:pids))
        let onscreen=try XCTUnwrap(SpatialDockWindowIndex.currentWindows(regularPIDs:pids))
        for desktop in topology {
            for sid in desktop.ordinaryIDs {
                if let list=SpatialDockSpaceScope.workspaceWindows(spaceID:sid) {
                    let members=SpatialDockSpaceScope.appsForWindows(windows,ids:list)
                    if sid==desktop.currentID,desktop.ordinaryCount>1,displays.count==1 {
                        XCTAssertEqual(snapshot.apps[desktop.display],members)
                    }
                    print("SPATIAL_SCOPE_ORDINARY ordinaryCount=\(desktop.ordinaryCount) members=\(members.count) current=\(sid==desktop.currentID)")
                }
            }
        }
        if let owners=snapshot.windowOwners,let orders=snapshot.windowOrderByDisplay {
            XCTAssertEqual(orders.values.flatMap{$0}.count,owners.count)
            for display in displays {
                let ids=orders[display.id] ?? []
                XCTAssertTrue(ids.allSatisfy{owners[$0]==display.id})
            }
        }
        var durations:[Double]=[],reverseDurations:[Double]=[],directMetadata:[Double]=[],reverseMetadata:[Double]=[]
        for _ in 0..<20 {
            let t=ProcessInfo.processInfo.systemUptime
            let metadata=SpatialDockSpaceScope.windowMetadata(regularPIDs:pids)
            _=SpatialDockSpaceScope.membership(displays:displays,pids:pids,metadata:metadata)
            durations.append((ProcessInfo.processInfo.systemUptime-t)*1000)
            let oldStart=ProcessInfo.processInfo.systemUptime
            _=SpatialDockWindowIndex.currentWindows(regularPIDs:pids)
            _=SpatialDockSpaceScope.topology(displays:displays)
            if let ids=SpatialDockSpaceScope.windowIDs(regularPIDs:pids) {
                for windows in ids.values { _=SpatialDockSpaceScope.spaces(for:windows) }
            }
            _=SpatialDockSpaceScope.topology(displays:displays)
            reverseDurations.append((ProcessInfo.processInfo.systemUptime-oldStart)*1000)
            let forwardStart=ProcessInfo.processInfo.systemUptime
            for d in topology where d.isOrdinary {_=SpatialDockSpaceScope.workspaceWindows(spaceID:d.currentID)}
            directMetadata.append((ProcessInfo.processInfo.systemUptime-forwardStart)*1000)
            let reverseStart=ProcessInfo.processInfo.systemUptime
            for ids in windows.values {_=SpatialDockSpaceScope.spaces(for:ids)}
            reverseMetadata.append((ProcessInfo.processInfo.systemUptime-reverseStart)*1000)
            Thread.sleep(forTimeInterval:0.02)
        }
        durations.sort();reverseDurations.sort();directMetadata.sort();reverseMetadata.sort()
        print("SPATIAL_SCOPE_IPC direct_median_ms=\(directMetadata[10]) reverse_median_ms=\(reverseMetadata[10])")
        print("SPATIAL_SCOPE_TIMING new_p50_ms=\(durations[10]) new_p95_ms=\(durations[18]) old_p50_ms=\(reverseDurations[10]) old_p95_ms=\(reverseDurations[18])")
        print("SPATIAL_SCOPE_LIVE screens=\(displays.count) running=\(pids.count) onscreenApps=\(Set(onscreen.map(\.pid)).count) currentMembers=\(snapshot.apps.values.flatMap{$0}.count) blocked=\(snapshot.blocked.count) milliseconds=\(duration)")
        XCTAssertEqual(snapshot.desktops.count,displays.count)
        let worker=SpatialDockWindowIndex(), completed=expectation(description:"background scope snapshot")
        worker.snapshot(regularPIDs:pids,displays:displays){ result in
            XCTAssertNotNil(result)
            XCTAssertFalse(result?.activeSpaceIDs.isEmpty ?? true)
            print("SPATIAL_SCOPE_BACKGROUND ok")
            completed.fulfill()
        }
        wait(for:[completed],timeout:4)
        worker.invalidate()
    }

    @MainActor
    func testLocalWindowActivationNeverUsesBackgroundAX() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_SCOPE_LIVE"]=="1" else{throw XCTSkip("Opt-in local owned AppKit window")}
        _=NSApplication.shared
        let native=NSWindow(contentRect:CGRect(x:260,y:360,width:360,height:240),styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
        native.isReleasedWhenClosed=false;native.title="Finder X self-window fixture"
        native.orderFrontRegardless()
        defer{native.orderOut(nil);native.close()}
        let id=CGWindowID(native.windowNumber),pid=getpid()
        let window=SpatialDockWindow(id:id,pid:pid,bounds:CGRect(x:260,y:360,width:360,height:240))
        let identity=try XCTUnwrap(SpatialDockProcessIdentity.read(NSRunningApplication.current))
        let index=SpatialDockWindowIndex(),token=index.beginInteraction()
        let list=expectation(description:"self choices")
        index.choices(group:SpatialDockAppGroup(pid:pid,windows:[window]),display:1,displays:[one],expectedLaunch:identity,token:token){ rows in
            XCTAssertTrue(Thread.isMainThread);XCTAssertEqual(rows.first?.title,native.title);list.fulfill()
        }
        wait(for:[list],timeout:3)
        let focus=expectation(description:"self native main thread")
        index.perform(window:window,display:1,displays:[one],toggleFocused:false,expectedLaunch:identity,token:token){result in
            XCTAssertTrue(Thread.isMainThread);XCTAssertTrue(result);focus.fulfill()
        }
        wait(for:[focus],timeout:3)
        XCTAssertTrue(native.isVisible)
        index.invalidate()
        print("SPATIAL_SELF_LOCAL_MAINTHREAD true")
    }

    @MainActor
    func testLiveOwnedExternalGroupMinimizeAndRestore() throws {
        guard let raw=ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_GROUP_FIXTURE_PID"],let pid=pid_t(raw),
              let app=NSRunningApplication(processIdentifier:pid),
              app.bundleIdentifier?.hasPrefix("local.finderx.dockfixture.")==true,AXIsProcessTrusted() else{throw XCTSkip("Opt-in disposable external window fixture")}
        let displays=NSScreen.screens.compactMap{screen->SpatialDockDisplay? in
            guard let id=SpatialDockController.displayID(screen) else{return nil};return SpatialDockDisplay(id:id,bounds:CGDisplayBounds(id))
        }
        let identity=try XCTUnwrap(SpatialDockProcessIdentity.read(app))
        let windows=try XCTUnwrap(SpatialDockWindowIndex.currentWindows(regularPIDs:[pid]))
        guard app.isActive,windows.count==2,let first=windows.first,
              let display=SpatialDockPolicy.owner(of:first.bounds,displays:displays) else{throw XCTSkip("Fixture must be foreground with two real windows")}
        let group=SpatialDockAppGroup(pid:pid,windows:windows)
        let handles=try XCTUnwrap(DockWindowActionExecutor.windows(of:DockWindowActionExecutor.makeAXApp(pid)))
        XCTAssertEqual(handles.count,2)
        // Preflight the platform itself. Some Stage Manager configurations
        // accept either native AX setter/button without actually minimizing.
        let firstHandle=try XCTUnwrap(handles.first)
        guard AXUIElementSetAttributeValue(firstHandle,kAXMinimizedAttribute as CFString,kCFBooleanTrue) == .success else {throw XCTSkip("OS rejects native minimize on disposable fixture")}
        let preflight=Date().addingTimeInterval(0.7)
        while DockWindowActionExecutor.minimizedState(firstHandle) != .minimized,Date()<preflight {
            RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        }
        guard DockWindowActionExecutor.minimizedState(firstHandle) == .minimized else {
            throw XCTSkip("OS AX returns success but does not minimize the disposable Stage Manager window (independently reproduced)")
        }
        _=AXUIElementSetAttributeValue(firstHandle,kAXMinimizedAttribute as CFString,kCFBooleanFalse)
        _=app.activate(options:[])
        RunLoop.main.run(until:Date().addingTimeInterval(0.6))
        let index=SpatialDockWindowIndex()
        defer{index.invalidate()}
        let done=expectation(description:"native group minimize")
        index.performEnhancedGroup(group,display:display,displays:displays,behavior:.minimizeWindows,fallbackToHide:false,
            expected:identity,token:index.beginInteraction()){result in
            XCTAssertEqual(result,true);done.fulfill()
        }
        wait(for:[done],timeout:4)
        let limit=Date().addingTimeInterval(1.5)
        while handles.filter({DockWindowActionExecutor.minimizedState($0) == .minimized}).count<2,Date()<limit {
            RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        }
        print("SPATIAL_GROUP_ACTUAL states=\(handles.map{DockWindowActionExecutor.minimizedState($0)}) visible=\(SpatialDockWindowIndex.currentWindows(regularPIDs:[pid])?.count ?? -1)")
        XCTAssertEqual(handles.filter{DockWindowActionExecutor.minimizedState($0) == .minimized}.count,2)
        let snapshotDone=expectation(description:"confirmed ledger")
        var parked:[SpatialDockWindow]=[]
        index.snapshot(regularPIDs:[pid],displays:displays){snapshot in
            parked=snapshot?.windows.filter(\.minimized) ?? [];snapshotDone.fulfill()
        }
        wait(for:[snapshotDone],timeout:4)
        XCTAssertEqual(parked.count,2)
        let restore=expectation(description:"native group restore")
        index.performEnhancedGroup(SpatialDockAppGroup(pid:pid,windows:parked),display:display,displays:displays,behavior:.minimizeWindows,
            fallbackToHide:false,expected:identity,token:index.beginInteraction()){result in
            XCTAssertEqual(result,true);restore.fulfill()
        }
        wait(for:[restore],timeout:4)
        XCTAssertEqual(handles.filter{DockWindowActionExecutor.minimizedState($0) == .visible}.count,2)
        print("SPATIAL_GROUP_QA restored=\(handles.filter{DockWindowActionExecutor.minimizedState($0) == .visible}.count)")
    }

    @MainActor
    func testLiveHiddenFixtureAppCanBeActivatedFromScope() throws {
        guard let raw=ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_HIDDEN_FIXTURE_PID"],let pid=pid_t(raw),
              let app=NSRunningApplication(processIdentifier:pid),
              app.bundleIdentifier?.hasPrefix("local.finderx.dockfixture.")==true else{throw XCTSkip("Opt-in owned fixture only")}
        guard AXIsProcessTrusted() else{throw XCTSkip("Accessibility unavailable")}
        let displays=NSScreen.screens.compactMap {screen->SpatialDockDisplay? in
            guard let id=SpatialDockController.displayID(screen) else{return nil};return SpatialDockDisplay(id:id,bounds:CGDisplayBounds(id))
        }
        let identity=try XCTUnwrap(SpatialDockProcessIdentity.read(app))
        let before=try XCTUnwrap(SpatialDockSpaceScope.membership(displays:displays,pids:[pid]))
        guard let display=before.apps.first(where:{$0.value.contains(pid)})?.key else {
            throw XCTSkip("Fixture is not in an active ordinary desktop (e.g. fullscreen)")
        }
        if !app.hide() {
            let ax=AXUIElementCreateApplication(pid)
            _=AXUIElementSetAttributeValue(ax,kAXHiddenAttribute as CFString,kCFBooleanTrue)
        }
        RunLoop.main.run(until:Date().addingTimeInterval(0.4))
        guard app.isHidden else {throw XCTSkip("Fixture could not be hidden in this session")}
        let scope=try XCTUnwrap(SpatialDockSpaceScope.membership(displays:displays,pids:[pid]))
        XCTAssertTrue(scope.apps[display]?.contains(pid)==true)
        let old=SpatialDockWindowIndex.currentWindows(regularPIDs:[pid]) ?? []
        XCTAssertTrue(old.isEmpty)
        let index=SpatialDockWindowIndex(),token=index.beginInteraction()
        let activated=expectation(description:"hidden app activation")
        index.activateScopedApp(pid:pid,display:display,displays:displays,expectedIdentity:identity,token:token){success in
            XCTAssertTrue(success);activated.fulfill()
        }
        wait(for:[activated],timeout:4)
        let deadline=Date().addingTimeInterval(2)
        while NSWorkspace.shared.frontmostApplication?.processIdentifier != pid && Date()<deadline{
            RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        }
        XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier,pid)
        XCTAssertFalse(app.isHidden)
        index.invalidate()
        print("SPATIAL_SCOPE_HIDDEN_ACTIVATED true")
    }

    @MainActor
    func testLiveHoverNameAnchoredAboveIconAndDismisses() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_SCOPE_LIVE"]=="1" else{throw XCTSkip("Opt-in native hover bubble fixture")}
        _=NSApplication.shared
        let screen=try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let panel=SpatialDockPanel(displayID:try XCTUnwrap(SpatialDockController.displayID(screen)))
        defer{panel.close()}
        let pin=try XCTUnwrap(SpatialDockPin.make(url:URL(fileURLWithPath:"/Applications/Fixture.app"),kind:.application,title:"演示应用"))
        let rail=SpatialDockRailPolicy.compose(pins:[pin],groups:[],applications:[])
        panel.renderRail(rail,media:nil,on:screen,icon:{_ in NSImage(systemSymbolName:"app",accessibilityDescription:nil).flatMap(SpatialDockIconRaster.image)})
        RunLoop.main.run(until:Date().addingTimeInterval(0.2))
        let frame=try XCTUnwrap(panel.bar.membershipFrames[pin.id])
        let p=panel.bar.convert(CGPoint(x:frame.midX,y:frame.midY),to:nil)
        let e=try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved,location:p,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:panel.panel.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0))
        panel.bar.mouseMoved(with:e)
        RunLoop.main.run(until:Date().addingTimeInterval(0.34))
        XCTAssertEqual(panel.bar.visibleHoverTitle,"演示应用")
        let nameFrame=try XCTUnwrap(panel.bar.visibleHoverFrame)
        let iconFrame=try XCTUnwrap(panel.bar.membershipFrames[pin.id])
        let screenIcon=panel.panel.convertToScreen(panel.bar.convert(iconFrame,to:nil))
        XCTAssertGreaterThan(nameFrame.minY,screenIcon.maxY-1)
        XCTAssertEqual(nameFrame.midX,screenIcon.midX,accuracy:12)
        panel.setScopeInteractionEnabled(false)
        XCTAssertNil(panel.bar.visibleHoverTitle)
        print("SPATIAL_HOVER_NAME positioned=true released=true")
    }
}

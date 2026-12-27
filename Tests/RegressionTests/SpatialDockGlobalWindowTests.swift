import XCTest
import AppKit
@testable import FinderX

final class SpatialDockGlobalWindowTests: XCTestCase {
    func testNativeGlobalBindingsOnlyResolveAppsWhenNeeded() {
        var reads=0
        let load:()->[pid_t:String] = { reads += 1;return [41:"COM.TEST.GLOBAL",42:"com.test.local"] }
        XCTAssertEqual(SpatialDockSpaceScope.resolveGlobalBindings(bindings:[:],bundleIDs:load),[])
        XCTAssertEqual(SpatialDockSpaceScope.resolveGlobalBindings(bindings:["com.test.local":"space-uuid"],bundleIDs:load),[])
        XCTAssertEqual(reads,0)
        XCTAssertEqual(SpatialDockSpaceScope.resolveGlobalBindings(bindings:["com.test.global":"AllSpaces","com.test.local":"space-uuid"],bundleIDs:load),[41])
        XCTAssertEqual(reads,1)
        XCTAssertEqual(SpatialDockSpaceScope.resolveGlobalBindings(bindings:["com.test.unknown":"AllSpaces"],bundleIDs:load),[])
        XCTAssertEqual(reads,2)
    }

    func testGlobalTileIsIndependentOfUniqueWindowOwnership() {
        let one = SpatialDockDisplay(id:1,bounds:CGRect(x:0,y:0,width:1000,height:800))
        let two = SpatialDockDisplay(id:2,bounds:CGRect(x:1000,y:0,width:1000,height:800))
        let a = SpatialDockDesktopScope(display:1,currentID:10,currentType:0,ordinaryCount:2,ordinaryIDs:[10,11],allSpaceIDs:[10,11])
        let b = SpatialDockDesktopScope(display:2,currentID:20,currentType:0,ordinaryCount:2,ordinaryIDs:[20,21],allSpaceIDs:[20,21])
        let records: [CGWindowID:SpatialDockWindow] = [
            1: .init(id:1,pid:42,bounds:CGRect(x:50,y:50,width:350,height:250)),
            2: .init(id:2,pid:43,bounds:CGRect(x:60,y:60,width:350,height:250)),
            3: .init(id:3,pid:44,bounds:CGRect(x:70,y:70,width:350,height:250))
        ]
        let ordinary: [UInt64:[CGWindowID]] = [10:[1,2],11:[1],20:[1],21:[1]]
        let ids = SpatialDockSpaceScope.globalWindowIDs(desktops:[a,b],records:records,ordinaryOrders:ordinary) { _ in [10,11,20,21] }
        XCTAssertEqual(ids,[1], "Reverse-only and single-Space forward windows are not global")
        let bound = SpatialDockSpaceScope.globallyBoundPIDs(bindings:["com.test.global":"AllSpaces","com.test.local":"space-uuid"],bundleIDs:[45:"COM.TEST.GLOBAL",46:"com.test.local"])
        XCTAssertEqual(bound,[45])
        let scope = SpatialDockSpaceScope.project(desktops:[a,b],displays:[one,two],pids:[42,43,44,45,46],records:records,
            workspaceOrders:[1:[1,2],2:[1]],globalPIDs:Set([42]).union(bound),globalWindowIDs:ids)
        XCTAssertEqual(scope.apps,[1:[42,43,45],2:[42,45]])
        XCTAssertEqual(scope.windowOwners,[1:1,2:1], "Global tiles never duplicate actual window ownership")
        XCTAssertEqual(scope.assignedIDs(pid:42,display:2),[])
        XCTAssertEqual(scope.globalPIDs,[42,45])
        XCTAssertEqual(scope.globalWindowIDs,[1])
        XCTAssertTrue(SpatialDockSpaceScope.globalWindowIDs(desktops:[a,b],records:records,ordinaryOrders:[10:[1],20:[1]]) { _ in [10,11,20,21] }.isEmpty)
    }

    func testTransitionKeepsExplicitGlobalTileDuringMinimizedReverification() throws {
        let screen = SpatialDockDisplay(id:1,bounds:CGRect(x:0,y:0,width:1000,height:800))
        let desktop = SpatialDockDesktopScope(display:1,currentID:10,currentType:0,ordinaryCount:2,ordinaryIDs:[10,11],allSpaceIDs:[10,11])
        let global = SpatialDockWindow(id:1,pid:42,bounds:CGRect(x:0,y:0,width:200,height:200),minimized:true,scopeDisplay:1,scopeSpaceID:10)
        let local = SpatialDockWindow(id:2,pid:43,bounds:global.bounds,minimized:true,scopeDisplay:1,scopeSpaceID:10)
        let scope = SpatialDockSpaceScope.project(desktops:[desktop],displays:[screen],pids:[42,43],records:[1:global,2:local],
            workspaceOrders:[1:[1,2]],globalPIDs:[42])
        let metadata = SpatialDockSpaceScope.WindowMetadata(ids:[42:[1],43:[2]],visible:[:],records:[1:global,2:local])
        let snapshot = try XCTUnwrap(SpatialDockWindowIndex.transitionProjection(scope:scope,metadata:metadata,displays:[screen],parked:[global,local]))
        XCTAssertEqual(snapshot.supplementalApps,[1:[42]])
        XCTAssertTrue(snapshot.windows.isEmpty)
        XCTAssertEqual(snapshot.globalPIDs,[42])
    }
}

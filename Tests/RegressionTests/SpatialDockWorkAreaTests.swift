import AppKit
import CoreGraphics
import XCTest
@testable import FinderX

final class SpatialDockWorkAreaTests:XCTestCase {
    private let screen=CGRect(x:0,y:0,width:1440,height:900)
    private let visible=CGRect(x:0,y:4,width:1440,height:870)

    func testStableReservationAvoidsDoubleCountingNativeDockAndMagnification() {
        let g=SpatialDockWorkAreaGeometry(displayID:1,screen:screen,visible:visible,quartzScreen:screen,
            dockFrame:CGRect(x:200,y:8,width:1040,height:64),nativeSuppressed:true)
        XCTAssertEqual(g.usableFrame.minY,76)
        XCTAssertEqual(g.usableFrame.maxY,visible.maxY)
        let hover=SpatialDockWorkAreaGeometry(displayID:1,screen:screen,visible:visible,quartzScreen:screen,
            dockFrame:CGRect(x:120,y:8,width:1200,height:124),nativeSuppressed:true)
        XCTAssertEqual(g.usableFrame,hover.usableFrame,"Magnification must not resize user windows")
        let nativeVisible=CGRect(x:0,y:84,width:1440,height:790)
        let withNative=SpatialDockWorkAreaGeometry(displayID:1,screen:screen,visible:nativeVisible,quartzScreen:screen,
            dockFrame:CGRect(x:100,y:92,width:1240,height:64),nativeSuppressed:false)
        XCTAssertEqual(withNative.usableFrame.minY,160)
        XCTAssertEqual(withNative.usableFrame.maxY,nativeVisible.maxY)
        XCTAssertEqual(withNative.usableFrame.height,nativeVisible.height-76)
        let offset=SpatialDockWorkAreaGeometry(displayID:2,
            screen:CGRect(x:-900,y:100,width:900,height:700),
            visible:CGRect(x:-900,y:104,width:900,height:670),quartzScreen:CGRect(x:-900,y:-100,width:900,height:700),
            dockFrame:CGRect(x:-800,y:108,width:700,height:64),nativeSuppressed:true)
        XCTAssertEqual(offset.cocoa(offset.quartz(offset.usableFrame)),offset.usableFrame)
    }

    func testFullHeightTilesKeepSharedHorizontalSeamAndFreeformWindowDoesNotMove() throws {
        let g=SpatialDockWorkAreaGeometry(displayID:1,screen:screen,visible:visible,quartzScreen:screen,
            dockFrame:CGRect(x:100,y:8,width:1240,height:64),nativeSuppressed:true)
        let base=g.quartz(visible),safe=g.quartz(g.usableFrame)
        let left=CGRect(x:0,y:base.minY,width:700,height:base.height)
        let right=CGRect(x:700,y:base.minY,width:740,height:base.height)
        let resizedLeft=try XCTUnwrap(SpatialDockWorkAreaPolicy.adjustedFrame(window:left,geometry:g))
        let resizedRight=try XCTUnwrap(SpatialDockWorkAreaPolicy.adjustedFrame(window:right,geometry:g))
        XCTAssertEqual(resizedLeft.maxX,resizedRight.minX)
        XCTAssertEqual(resizedLeft.minY,left.minY)
        XCTAssertEqual(resizedRight.width,right.width)
        XCTAssertEqual(resizedLeft.maxY,safe.maxY)
        XCTAssertEqual(resizedRight.maxY,safe.maxY)
        let floating=CGRect(x:350,y:base.maxY-240,width:500,height:240)
        XCTAssertNil(SpatialDockWorkAreaPolicy.adjustedFrame(window:floating,geometry:g))
        let partial=CGRect(x:0,y:base.midY,width:700,height:base.height/2)
        XCTAssertEqual(SpatialDockWorkAreaPolicy.adjustedFrame(window:partial,geometry:g)?.minY,partial.minY)
        XCTAssertNil(SpatialDockWorkAreaPolicy.adjustedFrame(window:resizedLeft,geometry:g),"No repeated resize once safe")
    }

    func testRetreatRecognizesBothExposedSplitWindowsButNotHiddenBackground() {
        let g=SpatialDockWorkAreaGeometry(displayID:1,screen:screen,visible:visible,quartzScreen:screen,
            dockFrame:CGRect(x:100,y:8,width:1240,height:64),nativeSuppressed:true)
        let base=g.quartz(visible)
        let left=SpatialDockWindow(id:1,pid:11,bounds:CGRect(x:0,y:base.minY,width:700,height:base.height))
        let right=SpatialDockWindow(id:2,pid:12,bounds:CGRect(x:700,y:base.minY,width:740,height:base.height))
        let behind=SpatialDockWindow(id:3,pid:13,bounds:base)
        let minimized=SpatialDockWindow(id:4,pid:14,bounds:base,minimized:true)
        XCTAssertEqual(SpatialDockWorkAreaPolicy.exposedOverlaps([minimized,left,right,behind],geometry:g).map(\.id),[1,2])
        let safe=g.quartz(g.usableFrame)
        XCTAssertTrue(SpatialDockWorkAreaPolicy.exposedOverlaps([.init(id:5,pid:11,bounds:safe)],geometry:g).isEmpty)
    }

    @MainActor
    func testNativeFixtureBothSplitInputsRemainAboveDock() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_WORKAREA_LIVE"]=="1",
              NSEvent.pressedMouseButtons==0 else {throw XCTSkip("Opt-in disposable native windows")}
        _ = NSApplication.shared
        let screen=try XCTUnwrap(NSScreen.main)
        let id=try XCTUnwrap(SpatialDockController.displayID(screen))
        let displays=NSScreen.screens.compactMap { s in
            SpatialDockController.displayID(s).map { SpatialDockDisplay(id:$0,bounds:CGDisplayBounds($0)) }
        }
        guard let scope=SpatialDockSpaceScope.topology(displays:displays)?.first(where:{$0.display==id && $0.isOrdinary}) else {
            throw XCTSkip("Needs an ordinary native desktop")
        }
        let base=screen.visibleFrame
        let resting=CGRect(x:screen.frame.minX+50,y:screen.frame.minY+8,width:screen.frame.width-100,height:64)
        let geo=SpatialDockWorkAreaGeometry(displayID:id,screen:screen.frame,visible:base,
            quartzScreen:CGDisplayBounds(id),dockFrame:resting,nativeSuppressed:true)
        guard geo.usableFrame.minY>base.minY+4 else {throw XCTSkip("Native work area already reserves enough")}
        let work=SpatialDockWorkArea.shared
        defer {work.clear();work.onGeometryChange=nil}
        var windows:[NSWindow]=[]
        var inputs:[NSTextField]=[]
        defer { for w in windows {w.orderOut(nil);w.close()} }
        let expectedFrames=[CGRect(x:base.minX,y:base.minY,width:floor(base.width/2),height:base.height),
            CGRect(x:base.minX+floor(base.width/2),y:base.minY,width:base.width-floor(base.width/2),height:base.height)]
        for frame in expectedFrames {
            let w=NSWindow(contentRect:frame,styleMask:[.titled,.resizable],backing:.buffered,defer:false)
            w.isReleasedWhenClosed=false
            w.tabbingMode = .disallowed
            // Prevent Stage Manager from rearranging the disposable fixture
            // while the owner keeps working in another application.
            w.level = .floating
            w.collectionBehavior = [.canJoinAllSpaces,.stationary,.ignoresCycle]
            w.minSize = CGSize(width:200,height:200)
            let content=NSView(frame:CGRect(origin:.zero,size:frame.size))
            w.contentView=content
            let field=NSTextField(string:"Synthetic bottom input")
            field.frame=CGRect(x:18,y:12,width:max(80,content.bounds.width-36),height:24)
            field.autoresizingMask=[.width,.maxYMargin]
            content.addSubview(field)
            w.orderFrontRegardless();w.setFrame(frame,display:true,animate:false)
            windows.append(w);inputs.append(field)
        }
        RunLoop.main.run(until:Date().addingTimeInterval(0.10))
        // Order and set after both windows exist; otherwise the native
        // cascade/tab coordinator can shift one window during creation.
        for (w,frame) in zip(windows,expectedFrames) { w.setFrame(frame,display:true,animate:false) }
        RunLoop.main.run(until:Date().addingTimeInterval(0.08))
        guard zip(windows,expectedFrames).allSatisfy({SpatialDockWorkAreaPolicy.near($0.frame,$1)}) else {
            print("SPATIAL_WORKAREA_FIXTURE initialFrames=\(windows.map(\.frame)) requested=\(expectedFrames)")
            throw XCTSkip("Native environment cannot hold the two disposable fixture windows at the requested frames")
        }
        var changed=false
        work.onGeometryChange={changed=true}
        func snapshot()->SpatialDockSnapshot {
            let values=windows.compactMap{ w -> SpatialDockWindow? in
                guard let wid=SpatialDockPolicy.windowID(for:w.windowNumber) else{return nil}
                return SpatialDockWindow(id:wid,pid:getpid(),bounds:geo.quartz(w.frame),scopeDisplay:id,scopeSpaceID:scope.currentID)
            }
            return SpatialDockSnapshot(windows:values,blockedDisplays:[],activeSpaceIDs:[id:scope.currentID],authoritativeSpace:true)
        }
        work.update(snapshot:snapshot(),screenFrames:[(screen,base)],displays:displays,nativeSuppressed:true,dockFrames:[id:resting],foregroundPID:getpid())
        XCTAssertTrue(work.shouldRetreat(displayID:id))
        let deadline=Date().addingTimeInterval(1.0)
        while !changed && Date()<deadline {RunLoop.main.run(until:Date().addingTimeInterval(0.01))}
        XCTAssertTrue(changed)
        for (window,field) in zip(windows,inputs) {
            XCTAssertGreaterThanOrEqual(window.frame.minY,geo.usableFrame.minY-2)
            XCTAssertEqual(window.frame.maxY,base.maxY,accuracy:2)
            let view=try XCTUnwrap(window.contentView)
            view.layoutSubtreeIfNeeded()
            let screenRect=window.convertToScreen(field.convert(field.bounds,to:nil))
            XCTAssertGreaterThan(screenRect.minY,geo.dockFrame.maxY)
            let hit=field.hitTest(NSPoint(x:field.frame.midX,y:field.frame.midY))
            XCTAssertNotNil(hit)
            XCTAssertTrue(window.makeFirstResponder(field))
        }
        XCTAssertEqual(windows[0].frame.maxX,windows[1].frame.minX,accuracy:2)
        work.update(snapshot:snapshot(),screenFrames:[(screen,base)],displays:displays,nativeSuppressed:true,dockFrames:[id:resting],foregroundPID:getpid())
        XCTAssertFalse(work.shouldRetreat(displayID:id))
        print("SPATIAL_WORKAREA_FIXTURE finalFrames=\(windows.map(\.frame)) usable=\(geo.usableFrame) retreat=\(work.shouldRetreat(displayID:id))")
    }
}

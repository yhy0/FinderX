import AppKit
import CoreGraphics
import XCTest
@testable import FinderX

final class SpatialDockHoverStatusTests: XCTestCase {
    private let path = "/Applications/Background Fixture.app"
    private let otherPath = "/Applications/Another Fixture.app"
    private let bundle = "com.local.FinderX.BackgroundFixture"
    private let pid: pid_t = 91234
    private let display: CGDirectDisplayID = 10
    private let otherDisplay: CGDirectDisplayID = 20

    private var app: SpatialDockAppDescriptor {
        .init(pid:pid,path:path,title:"Background Fixture",bundleID:bundle)
    }

    private var pin: SpatialDockPin {
        SpatialDockPin.make(url:URL(fileURLWithPath:path),kind:.application,bundleID:bundle)!
    }

    private func native(_ records: [(String,Bool?)]) -> SpatialDockNativeTileSnapshot {
        .init(records: records.map { .init(path:$0.0,bundleID:bundle,badge:nil,isRunning:$0.1) })
    }

    private func snapshot(evidence: SpatialDockHoverWindowEvidence = .init(),
                          windows: [SpatialDockWindow] = [], authoritative: Bool = true) -> SpatialDockSnapshot {
        .init(windows:windows,blockedDisplays:[],activeSpaceIDs:[display:1,otherDisplay:2],
              authoritativeSpace:authoritative,hoverWindowEvidence:evidence)
    }

    private func scopedEntry(minimized: Bool = false, fullscreen: Bool = false) -> SpatialDockRailItem {
        let window=SpatialDockWindow(id:55,pid:pid,bounds:CGRect(x:20,y:20,width:600,height:400),
                                     minimized:minimized,scopeDisplay:display,scopeSpaceID:1)
        let group=SpatialDockAppGroup(pid:pid,windows:[window],scopeDisplay:display,scopeSpaceID:1)
        return fullscreen
            ? .init(id:.fullscreen(pid),section:.fullscreenWindows,title:"Background Fixture",group:group)
            : .dynamic(group,name:"Background Fixture")
    }

    func testRealLocalMinimizedForegroundFullscreenAndUnknownStatus() {
        let p=pin
        let running = SpatialDockRailItem(id:p.id,section:.pinnedApps,title:p.title,pin:p,runningElsewhere:true)
        func status(_ item: SpatialDockRailItem, foreground: pid_t? = nil,
                    snapshot: SpatialDockSnapshot? = nil) -> SpatialDockHoverStatus? {
            SpatialDockHoverStatusPolicy.resolve(entry:item,applications:[app],snapshot:snapshot,
                                                display:display,foregroundPID:foreground)
        }
        XCTAssertEqual(status(scopedEntry(),foreground:pid),.foreground)
        XCTAssertEqual(status(scopedEntry()),.local)
        XCTAssertEqual(status(scopedEntry(minimized:true),foreground:pid),.minimized)
        XCTAssertEqual(status(scopedEntry(fullscreen:true)),.fullscreen)
        // Existing runningElsewhere is not positive Space evidence.
        XCTAssertEqual(status(running),.running)
        XCTAssertEqual(status(running,snapshot:snapshot(evidence:.init(spacesByPID:[pid:[99]]))),.elsewhere)
        XCTAssertEqual(status(running,snapshot:snapshot(evidence:.init(spacesByPID:[pid:[1]]))),.local)
        XCTAssertEqual(status(running,snapshot:snapshot(evidence:.init(backgroundPIDs:[pid]))),.background)
        XCTAssertEqual(status(running,snapshot:snapshot(evidence:.init(backgroundPIDs:[pid]),authoritative:false)),.running)
        let foregroundBackground = snapshot(evidence:.init(backgroundPIDs:[pid]))
        XCTAssertEqual(status(running,foreground:pid,snapshot:foregroundBackground),.foreground)
        let fresh = SpatialDockRailItem(id:p.id,section:.pinnedApps,title:p.title,pin:p)
        XCTAssertNil(SpatialDockHoverStatusPolicy.resolve(entry:fresh,applications:[],snapshot:nil,
                                                        display:display,foregroundPID:nil))
    }

    func testWindowEvidenceDoesNotMistakeUnknownOrRemoteForBackground() {
        let pids:Set<pid_t> = [pid, pid+1, pid+2, pid+3]
        let remote=SpatialDockWindow(id:1,pid:pid,bounds:CGRect(x:20,y:20,width:600,height:400))
        let offscreen=SpatialDockWindow(id:2,pid:pid+1,bounds:CGRect(x:20,y:20,width:600,height:400))
        let detached=SpatialDockWindow(id:3,pid:pid+2,bounds:CGRect(x:20,y:20,width:600,height:400))
        let records:[CGWindowID:SpatialDockWindow] = [1:remote,2:offscreen,3:detached]
        let orders:[UInt64:[CGWindowID]] = [9:[1]]
        let evidence=SpatialDockHoverWindowEvidence.project(regularPIDs:pids,records:records,
            workspaceOrders:orders,detached:[pid+2],completeMetadata:true)
        XCTAssertEqual(evidence.spacesByPID,[pid:[9]])
        XCTAssertEqual(evidence.backgroundPIDs,[pid+2,pid+3])
        XCTAssertFalse(evidence.backgroundPIDs.contains(pid+1),"Offscreen/minimized/uncertain window is not absence")
        let incomplete=SpatialDockHoverWindowEvidence.project(regularPIDs:pids,records:records,
            workspaceOrders:orders,detached:[pid+2],completeMetadata:false)
        XCTAssertEqual(incomplete.spacesByPID,[pid:[9]])
        XCTAssertTrue(incomplete.backgroundPIDs.isEmpty)
    }

    func testNativeBackgroundAppearancePromotionAndDisappearanceAreExactAndNotPins() throws {
        let available=native([(path,true)])
        let tile=try XCTUnwrap(SpatialDockNativeBackgroundPolicy.project([],applications:[],nativeSnapshot:available).first)
        XCTAssertEqual(tile.id,.nativeBackground(path))
        XCTAssertTrue(tile.nativeBackgroundRunning)
        XCTAssertEqual(tile.indicator,.background)
        XCTAssertNil(tile.pin)
        XCTAssertNil(tile.group)
        XCTAssertNil(tile.appPID)
        XCTAssertNil(tile.attentionOnlyPID)
        XCTAssertEqual(tile.pinCandidate?.path,path)
        XCTAssertTrue(SpatialDockNativeBackgroundPolicy.permitsOpen(tile,applications:[],nativeSnapshot:available))
        XCTAssertEqual(SpatialDockHoverStatusPolicy.resolve(entry:tile,applications:[],snapshot:nil,display:display,
                                                           foregroundPID:nil),.background)
        XCTAssertFalse(SpatialDockNativeBackgroundPolicy.permitsOpen(tile,applications:[app],nativeSnapshot:available))
        XCTAssertTrue(SpatialDockNativeBackgroundPolicy.project([],applications:[app],nativeSnapshot:available).isEmpty)
        XCTAssertTrue(SpatialDockNativeBackgroundPolicy.project([],applications:[],nativeSnapshot:native([(path,false)])).isEmpty)
        XCTAssertFalse(SpatialDockNativeBackgroundPolicy.permitsOpen(tile,applications:[],nativeSnapshot:.empty))
        XCTAssertTrue(SpatialDockNativeBackgroundPolicy.project([],applications:[],nativeSnapshot:native([(path,nil)])).isEmpty)
        XCTAssertTrue(SpatialDockNativeBackgroundPolicy.project([],applications:[],nativeSnapshot:native([(path,true),(path,false)])).isEmpty)

        let pinned=SpatialDockRailItem(id:pin.id,section:.pinnedApps,title:pin.title,pin:pin)
        let projected=SpatialDockNativeBackgroundPolicy.project([pinned],applications:[],nativeSnapshot:available)
        XCTAssertEqual(projected.count,1)
        XCTAssertEqual(projected.first?.id,pin.id)
        XCTAssertEqual(projected.first?.pin,pin)
        XCTAssertTrue(projected[0].nativeBackgroundRunning)
        // Another installation of the same bundle cannot consume the exact native URL.
        let another=SpatialDockAppDescriptor(pid:pid,path:otherPath,title:"Other fixture",bundleID:bundle)
        XCTAssertEqual(SpatialDockNativeBackgroundPolicy.project([],applications:[another],nativeSnapshot:available).first?.id,
                       .nativeBackground(path))
        let unknownPath=SpatialDockAppDescriptor(pid:pid,path:nil,title:"Unknown location",bundleID:bundle)
        XCTAssertTrue(SpatialDockNativeBackgroundPolicy.project([],applications:[unknownPath],nativeSnapshot:available).isEmpty)
        // Existing pin's unambiguous regular-app alias remains owned by that regular app.
        XCTAssertFalse(SpatialDockNativeBackgroundPolicy.project([pinned],applications:[another],
            nativeSnapshot:available)[0].nativeBackgroundRunning)
    }

    @MainActor
    func testOwnedLiveHoverSubtitleGeometryRefreshAndBackgroundDismissal() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_DOCK_HOVER_STATUS_LIVE"] == "1" else {
            throw XCTSkip("Opt-in native AppKit hover status fixture")
        }
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let panel = SpatialDockPanel(displayID:try XCTUnwrap(SpatialDockController.displayID(screen)))
        defer { panel.close() }
        let icon:(SpatialDockRailItem)->CGImage? = { _ in
            NSImage(systemSymbolName:"app.fill",accessibilityDescription:nil).flatMap(SpatialDockIconRaster.image)
        }
        let tile=try XCTUnwrap(SpatialDockNativeBackgroundPolicy.project([],applications:[],nativeSnapshot:native([(path,true)])).first)
        panel.panel.appearance=NSAppearance(named:.darkAqua)
        panel.renderRail([tile],media:nil,on:screen,icon:icon)
        func settle(_ seconds:TimeInterval=0.25) {RunLoop.main.run(until:Date().addingTimeInterval(seconds))}
        func hover(_ id:SpatialDockRailID) throws {
            let frame=try XCTUnwrap(panel.bar.membershipFrames[id])
            let point=panel.bar.convert(CGPoint(x:frame.midX,y:frame.midY),to:nil)
            let event=try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved,location:point,modifierFlags:[],
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:panel.panel.windowNumber,
                context:nil,eventNumber:0,clickCount:0,pressure:0))
            panel.bar.mouseMoved(with:event)
            settle(0.4)
        }
        settle()
        try hover(tile.id)
        XCTAssertEqual(panel.bar.visibleHoverTitle,tile.title)
        XCTAssertEqual(panel.bar.visibleHoverSubtitle,SpatialDockHoverStatus.background.subtitle)
        let frame=try XCTUnwrap(panel.bar.visibleHoverFrame)
        XCTAssertEqual(frame.height,42,accuracy:0.5)
        let labels=try XCTUnwrap(panel.bar.visibleHoverLabelFramesForTesting)
        let subtitleFrame=try XCTUnwrap(labels.1)
        XCTAssertFalse(labels.0.intersects(subtitleFrame))
        XCTAssertGreaterThan(subtitleFrame.width,100)
        let hoveredIcon=try XCTUnwrap(panel.bar.membershipFrames[tile.id])
        let iconFrame=panel.panel.convertToScreen(panel.bar.convert(hoveredIcon,to:nil))
        XCTAssertGreaterThan(frame.minY,iconFrame.maxY-1)
        XCTAssertEqual(frame.midX,iconFrame.midX,accuracy:12)
        XCTAssertFalse(panel.panel.isKeyWindow)

        func screenshot(_ name:String) throws {
            guard let directory=ProcessInfo.processInfo.environment["FINDERX_DOCK_HOVER_STATUS_CAPTURE_DIR"],
                  CGPreflightScreenCaptureAccess() else{return}
            let id=try XCTUnwrap(panel.bar.visibleHoverWindowNumberForTesting)
            try FileManager.default.createDirectory(atPath:directory,withIntermediateDirectories:true)
            let url=URL(fileURLWithPath:directory).appendingPathComponent(name+".png")
            let process=Process()
            process.executableURL=URL(fileURLWithPath:"/usr/sbin/screencapture")
            process.arguments=["-x","-o","-l","\(id)",url.path]
            try process.run();process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus,0)
            XCTAssertNotNil(NSBitmapImageRep(data:try Data(contentsOf:url)))
        }
        try screenshot("background-hover-dark")
        let window=panel.bar.visibleHoverWindowNumberForTesting
        panel.panel.appearance=NSAppearance(named:.aqua)
        panel.bar.refreshVisibleHoverStatus()
        settle()
        try screenshot("background-hover-light")
        XCTAssertEqual(panel.bar.visibleHoverWindowNumberForTesting,window)

        // Membership removal is real disappearance, not a stale name bubble.
        panel.renderRail([],media:nil,on:screen,icon:icon)
        XCTAssertNil(panel.bar.visibleHoverTitle,"The last background tile disappearing must hide its independent tooltip immediately")
        panel.setScopeInteractionEnabled(false)

        // Regular launcher follows live status without a second hover window.
        panel.setScopeInteractionEnabled(true)
        let p=SpatialDockPin.make(url:URL(fileURLWithPath:path),kind:.application,title:"Fixture launcher")!
        let item=SpatialDockRailItem(id:p.id,section:.pinnedApps,title:p.title,pin:p)
        var status:SpatialDockHoverStatus? = .elsewhere
        panel.bar.hoverStatusResolver={_ in status}
        panel.renderRail([item],media:nil,on:screen,icon:icon)
        settle()
        try hover(p.id)
        XCTAssertEqual(panel.bar.visibleHoverSubtitle,SpatialDockHoverStatus.elsewhere.subtitle)
        let activeWindow=panel.bar.visibleHoverWindowNumberForTesting
        status = .minimized
        panel.bar.refreshVisibleHoverStatus()
        XCTAssertEqual(panel.bar.visibleHoverSubtitle,SpatialDockHoverStatus.minimized.subtitle)
        XCTAssertEqual(panel.bar.visibleHoverWindowNumberForTesting,activeWindow)
        status=nil
        panel.bar.refreshVisibleHoverStatus()
        XCTAssertNil(panel.bar.visibleHoverSubtitle)
        XCTAssertEqual(try XCTUnwrap(panel.bar.visibleHoverFrame).height,32,accuracy:0.5)
        XCTAssertEqual(panel.bar.visibleHoverWindowNumberForTesting,activeWindow)
        panel.setScopeInteractionEnabled(false)
        XCTAssertNil(panel.bar.visibleHoverTitle)
        print("SPATIAL_BACKGROUND_HOVER actual window: dark/light, 42pt two-line, live 32pt fallback, nonactivating")
    }
}

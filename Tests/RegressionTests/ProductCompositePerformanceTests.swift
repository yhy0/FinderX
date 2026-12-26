import AppKit
import QuartzCore
import XCTest
@testable import FinderX

/// A same-process composite workload, using real AppKit views and temporary
/// data, not full installed Finder X / WindowServer presented FPS.
/// A long soak is explicit because it keeps the fixture windows alive.
final class ProductCompositePerformanceTests: XCTestCase {
    @MainActor
    func testCompositeDockPetStatusDirectoryAndRecovery() throws {
        try runComposite(includeWorkflows: false)
    }

    #if DEBUG
    @MainActor
    func testConcurrentScansSearchClipboardPresenceAndDesktopMotion() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_WORKFLOW_PERF"] == "1" else {
            throw XCTSkip("Opt-in simultaneous app workflows")
        }
        try runComposite(includeWorkflows: true)
    }
    #endif

    @MainActor
    private func runComposite(includeWorkflows: Bool) throws {
        guard ProcessInfo.processInfo.environment["FINDERX_EXTENDED_PERF"] == "1",
              #available(macOS 14.0,*), !FinderMotion.shouldReduceMotion else { throw XCTSkip("Opt-in safe composite fixture") }
        _=NSApplication.shared
        let screen=try XCTUnwrap(NSScreen.main)
        let frame=screen.visibleFrame
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent("FinderXComposite-\(UUID())",isDirectory:true)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:directory)}
        for i in 0..<2400 {
            try Data("composite fixture\n".utf8).write(to:directory.appendingPathComponent(String(format:"file-%04d.txt",i)))
        }
        let pane=FilePaneViewController(paneIndex:0,initialURL:directory)
        let browserRect=CGRect(x:frame.minX+16,y:frame.minY+105,width:min(950,frame.width-40),height:min(620,frame.height-125))
        let browser=NSPanel(contentRect:browserRect,
                            styleMask:[.titled,.nonactivatingPanel],backing:.buffered,defer:false,screen:screen)
        browser.title="Finder X · composite synthetic browser"
        browser.isReleasedWhenClosed=false
        browser.hidesOnDeactivate=false
        browser.contentViewController=pane
        // Installing a controller adopts its view's initial fitting size, which
        // may be zero before the first layout. Require actual on-screen rows.
        browser.setContentSize(browserRect.size)
        browser.orderFrontRegardless()
        defer {pane.setUpdatesPaused(true);browser.orderOut(nil);browser.contentViewController=nil;browser.close()}
        pane.setBrowsingMode(.list,persist:false)
        pane.setPresentationActive(true)
        pane.view.layoutSubtreeIfNeeded()
        pane.navigate(to:directory)
        func outlineIn(_ view:NSView)->NSOutlineView? {
            if let v=view as? NSOutlineView{return v}
            return view.subviews.lazy.compactMap(outlineIn).first
        }
        let outline=try XCTUnwrap(outlineIn(pane.view))
        let loadStart=CACurrentMediaTime()
        let loadDeadline=Date().addingTimeInterval(8)
        while outline.numberOfRows<2400,Date()<loadDeadline {RunLoop.main.run(until:Date().addingTimeInterval(0.02))}
        guard outline.numberOfRows>=2400 else {
            XCTFail("Real browser did not populate disposable directory: rows=\(outline.numberOfRows), expected 2400")
            return
        }
        print(String(format:"COMPOSITE_DIRECTORY rows=%d postSetupPopulateWait=%.2fms",outline.numberOfRows,(CACurrentMediaTime()-loadStart)*1000))
        let clip=try XCTUnwrap(outline.enclosingScrollView?.contentView)
        let scroll=try XCTUnwrap(outline.enclosingScrollView)
        let visibleRows=outline.rows(in:outline.visibleRect).length
        XCTAssertGreaterThan(visibleRows, 4)
        XCTAssertGreaterThan(clip.bounds.height, 100)
        print("COMPOSITE_VIEW width=\(Int(clip.bounds.width)) height=\(Int(clip.bounds.height)) visibleRows=\(visibleRows)")

        func auxiliary(_ view:NSView,_ title:String,_ origin:CGPoint)->NSPanel {
            let panel=NSPanel(contentRect:CGRect(origin:origin,size:view.frame.size),styleMask:[.titled,.nonactivatingPanel],
                              backing:.buffered,defer:false,screen:screen)
            panel.isReleasedWhenClosed=false;panel.hidesOnDeactivate=false
            panel.title=title;panel.contentView=view;panel.orderFrontRegardless();view.layoutSubtreeIfNeeded()
            return panel
        }
        let pet=PixelPetMotionFixture(theme:.zodiacDragon,style:.inkStorybook,size:CGSize(width:240,height:204))
        let petWindow=auxiliary(pet.view,"Finder X · composite pet",CGPoint(x:frame.maxX-260,y:frame.minY+115))
        defer {pet.stop();pet.releaseContext();petWindow.orderOut(nil);petWindow.contentView=nil;petWindow.close()}
        let status=SystemStatusDashboardView(frame:CGRect(x:0,y:0,width:600,height:440))
        let statusWindow=auxiliary(status,"Finder X · composite synthetic status",CGPoint(x:frame.maxX-610,y:frame.maxY-465))
        defer {status.stopMonitoring();statusWindow.orderOut(nil);statusWindow.contentView=nil;statusWindow.close()}
        var processes: [SystemProcessUsage] = []
        for i in 0..<160 {
            let pid = Int32(500_000 + i)
            let cpu = Double((i * 17) % 105)
            let memory = Int64((i * 13) % 500 + 2) * 1_048_576
            processes.append(SystemProcessUsage(pid: pid, name: "fixture-\(i)",
                                                 executablePath: "/__FinderX_MotionFixture__/NoSuchProcess",
                                                 cpuPercent: cpu, memoryBytes: memory))
        }
        status.renderTableMotionFixture(processes:processes)
        let dock=SpatialDockPanel(displayID:try XCTUnwrap(SpatialDockController.displayID(screen)))
        defer {dock.close()}
        let items=(1...12).map{SpatialDockRailItem.dynamic(.init(pid:pid_t($0+90000),windows:[]),name:"Fixture")}
        let image=NSImage(systemSymbolName:"app.fill",accessibilityDescription:nil).flatMap(SpatialDockIconRaster.image)
        let track=try XCTUnwrap(SpatialMediaTrack.event(source:.music,title:"Fixture",artist:"Fixture",state:"playing",
                                                        durationMS:180000,positionMS:10000,now:ProcessInfo.processInfo.systemUptime))
        #if DEBUG
        let workflows = includeWorkflows ? try ConcurrentWorkflowLoad(directory: directory, screen: screen) : nil
        defer { workflows?.stop() }
        #endif
        let contentOnlyTicks = ProcessInfo.processInfo.environment["FINDERX_COMPOSITE_ACTIVITY_ONLY"] == "1"
        var shortRail = false, desktopChanges = 0, contentOnlyCount = 0
        var desktopMS: [Double] = [], dockMS: [Double] = [], scrollMS: [Double] = []
        var interactionMS: [Double] = [], petMS: [Double] = [], statusMS: [Double] = []
        func renderDock(_ step:Int) {
            let start = CACurrentMediaTime()
            let progress=Double(step%100)/100
            let transfer=SpatialDockActivitySnapshot(kind:.transfer,title:"Transfer",detail:"\(step%100)%",symbol:"arrow.left.arrow.right",progress:progress)
            let nextShort = includeWorkflows && (step / 16) % 2 == 1
            let moved = shortRail != nextShort
            if moved {
                desktopChanges += 1
                dock.setScopeInteractionEnabled(false)
            }
            shortRail = nextShort
            let playback = includeWorkflows ? track.settingPlayback(step % 32 < 24, at: ProcessInfo.processInfo.systemUptime) : track
            let activities: [SpatialDockActivitySnapshot] = [.playing(playback), transfer]
            if contentOnlyTicks, !moved, dock.refreshActivityContent(media: playback, activities: activities, musicPinned: includeWorkflows) {
                contentOnlyCount += 1
            } else {
                dock.renderRail(shortRail ? Array(items.prefix(6)) : items, media:playback, on:screen,
                                activities:activities, musicPinned:includeWorkflows, icon:{_ in image},
                                animatedMembership:moved, desktopMovement:moved ? (shortRail ? .next : .previous) : nil)
            }
            if moved { dock.setScopeInteractionEnabled(true) }
            if moved { desktopMS.append((CACurrentMediaTime() - start) * 1000) }
            else if step > 0 { dockMS.append((CACurrentMediaTime() - start) * 1000) }
        }
        renderDock(0)
        pet.step(0)
        RunLoop.main.run(until:Date().addingTimeInterval(0.6))
        let rate=min(120,screen.maximumFramesPerSecond)
        let requested=Double(ProcessInfo.processInfo.environment["FINDERX_COMPOSITE_SECONDS"] ?? "") ?? 12
        let duration=requested.isFinite ? max(6,min(3600,requested)) : 12
        var petTicks=0,dockTicks=0,statusTicks=0,scrollTicks=0,fileEvents=0
        var oldPet = -1,oldStatus = -1,oldScroll = -1,oldFile = -1
        func sample(_ name:String,seconds:Double,action:@escaping(Double)->Void) throws -> MotionLabFrameReport {
            let meter=MotionLabFrameMeter()
            var report:MotionLabFrameReport?
            let start=CACurrentMediaTime()
            guard meter.start(view:pane.view,requestedFPS:rate,seconds:seconds,onSample:{now,_,_ in action(now-start)},
                              completion:{report=$0}) else {throw XCTSkip("Display link unavailable")}
            defer{meter.stop()}
            let limit=Date().addingTimeInterval(seconds+5)
            while report==nil,Date()<limit {autoreleasepool{RunLoop.main.run(until:Date().addingTimeInterval(0.02))}}
            let r=try XCTUnwrap(report), resource=try XCTUnwrap(r.resources)
            XCTAssertGreaterThan(r.frames,1)
            print(String(format:"COMPOSITE %@ callback/s %.2f P95 %.2fms max %.2fms CPU %.1f%% footprint %.1f->%.1f peak %.1f MiB RSS %.1f idleWake/s %.2f interruptWake/s %.2f",
                         name,r.fps,r.p95Milliseconds,r.maxMilliseconds,resource.cpuPercent,resource.initialFootprintMiB,resource.finalFootprintMiB,
                         resource.peakFootprintMiB,resource.finalRSSMiB,resource.idleWakeupsPerSecond ?? -1,resource.interruptWakeupsPerSecond ?? -1))
            return r
        }
        _ = try sample("baseline-mounted-idle",seconds:3){_ in}
        var writeFailed=false
        var nextFootprint = 5.0
        _ = try sample("combined-scroll-activities-status-file-events",seconds:duration){ elapsed in
            if elapsed >= nextFootprint, let sample = MotionLabResourceSample.read() {
                print(String(format: "COMPOSITE_MEMORY %.1fs footprint %.2f MiB RSS %.2f MiB", elapsed, sample.footprintMiB, sample.rssMiB))
                nextFootprint = elapsed + 15
            }
            #if DEBUG
            if let workflows {
                let start = CACurrentMediaTime()
                workflows.tick(elapsed: elapsed, outline: outline)
                interactionMS.append((CACurrentMediaTime() - start) * 1000)
            }
            #endif
            let petIndex=Int(elapsed*8)
            if oldPet != petIndex {
                oldPet=petIndex
                let start = CACurrentMediaTime()
                pet.step(petIndex,theme:PixelPetTheme.zodiacCases[(petIndex/32)%12],state:.walking)
                petMS.append((CACurrentMediaTime() - start) * 1000)
                petTicks+=1;renderDock(petIndex);dockTicks+=1
            }
            let scrollIndex=Int(elapsed*60)
            if oldScroll != scrollIndex {
                let start = CACurrentMediaTime()
                oldScroll=scrollIndex
                let maxY=max(0,outline.bounds.height-clip.bounds.height)
                let y=maxY*(0.5+0.48*sin(elapsed*0.6))
                clip.scroll(to:CGPoint(x:clip.bounds.minX,y:y))
                scroll.reflectScrolledClipView(clip);scrollTicks+=1
                scrollMS.append((CACurrentMediaTime() - start) * 1000)
            }
            let statusIndex=Int(elapsed*2)
            if oldStatus != statusIndex {
                let start = CACurrentMediaTime()
                oldStatus=statusIndex
                status.sortTableMotionFixture(step:statusIndex);statusTicks+=1
                statusMS.append((CACurrentMediaTime() - start) * 1000)
            }
            let fileIndex=Int(elapsed)
            if oldFile != fileIndex {
                oldFile=fileIndex
                // Write only one owned fixture; exercise real FSEvents /
                // directory refresh concurrent with foreground scroll.
                do { try Data("event \(fileIndex)".utf8).write(to:directory.appendingPathComponent("event.txt"));fileEvents+=1 }
                catch {writeFailed=true}
            }
        }
        XCTAssertFalse(writeFailed)
        XCTAssertGreaterThan(scrollTicks,1);XCTAssertGreaterThan(petTicks,1);XCTAssertGreaterThan(dockTicks,1)
        XCTAssertGreaterThan(statusTicks,1);XCTAssertGreaterThan(fileEvents,1)
        print("COMPOSITE actions pet=\(petTicks) dock=\(dockTicks) status=\(statusTicks) scroll=\(scrollTicks) realFileUpdates=\(fileEvents)")
        if contentOnlyTicks {
            XCTAssertGreaterThan(contentOnlyCount, 1)
            print("COMPOSITE_CONTENT_ONLY updates=\(contentOnlyCount)")
        }
        // Synchronous call time only. Layout, compositing and asynchronous
        // completions can still delay the next display callback.
        for (name, values) in [("dock", dockMS), ("desktop", desktopMS), ("scroll", scrollMS),
                               ("interaction", interactionMS), ("pet", petMS), ("status", statusMS)] where !values.isEmpty {
            let sorted = values.sorted()
            let p95 = sorted[Int(ceil(0.95 * Double(sorted.count))) - 1]
            print(String(format: "COMPOSITE_MAIN %@ n=%d P95 %.3fms max %.3fms over16ms=%d",
                         name, sorted.count, p95, sorted.last ?? 0, sorted.filter { $0 > 16 }.count))
        }
        #if DEBUG
        if let workflows {
            XCTAssertGreaterThan(desktopChanges, 1)
            XCTAssertTrue(dock.bar.hasMediaControls)
            workflows.finish(desktopChanges: desktopChanges)
            workflows.stop()
        }
        #endif
        pet.stop();pet.releaseContext();petWindow.orderOut(nil)
        dock.hide();status.stopMonitoring();statusWindow.orderOut(nil)
        _ = try sample("recovery-browser-only",seconds:4){_ in}
    }
}

import AppKit
import QuartzCore
import XCTest
@testable import FinderX

/// Native nonactivating windows and synthetic material states only. No pet
/// controller, audio taps, global input monitor, user files/preferences, real
/// Dock controller, screen saver installation, or system lock.
final class PetExpandedPerformanceTests: XCTestCase {
    @MainActor
    private func requireScreen() throws -> NSScreen {
        guard ProcessInfo.processInfo.environment["FINDERX_EXTENDED_PERF"] == "1",
              #available(macOS 14.0,*), !FinderMotion.shouldReduceMotion else {
            throw XCTSkip("Opt-in native extended motion fixture")
        }
        _ = NSApplication.shared
        return try XCTUnwrap(NSScreen.main)
    }

    @MainActor
    private func panel(view: NSView, screen: NSScreen, title: String) -> NSPanel {
        let size = view.frame.size
        let p = NSPanel(contentRect: NSRect(x:screen.visibleFrame.midX-size.width/2,
                                            y:screen.visibleFrame.midY-size.height/2,width:size.width,height:size.height),
                        styleMask:[.titled,.nonactivatingPanel],backing:.buffered,defer:false,screen:screen)
        p.title=title
        p.isReleasedWhenClosed=false
        p.hidesOnDeactivate=false
        p.contentView=view
        p.orderFrontRegardless()
        view.layoutSubtreeIfNeeded()
        return p
    }

    @MainActor
    private func measure(_ name: String, view: NSView, screen: NSScreen,
                         seconds: Double, onSample: @escaping (Double)->Void = {_ in}) throws -> MotionLabFrameReport {
        let meter=MotionLabFrameMeter()
        var result: MotionLabFrameReport?
        let start=CACurrentMediaTime()
        guard meter.start(view:view,requestedFPS:min(120,screen.maximumFramesPerSecond),seconds:seconds,
                          onSample:{now,_,_ in onSample(now-start)},completion:{result=$0}) else {
            throw XCTSkip("Native display link unavailable")
        }
        defer { meter.stop() }
        let deadline=Date().addingTimeInterval(seconds+4)
        while result==nil,Date()<deadline {
            autoreleasepool { RunLoop.main.run(until:Date().addingTimeInterval(0.02)) }
        }
        let v=try XCTUnwrap(result)
        XCTAssertGreaterThan(v.frames,1)
        print(String(format:"EXTENDED_PET %@ callback/s %.2f P95 %.2fms max %.2fms CPU %.2f%% footprint %.2f->%.2f peak %.2f MiB",
                     name,v.fps,v.p95Milliseconds,v.maxMilliseconds,v.resources?.cpuPercent ?? 0,
                     v.resources?.initialFootprintMiB ?? 0,v.resources?.finalFootprintMiB ?? 0,v.resources?.peakFootprintMiB ?? 0))
        return v
    }

    @MainActor
    func testAllZodiacNativeRasterAndInkGlassCadence() throws {
        let screen=try requireScreen()
        let fixture=PixelPetMotionFixture(theme:.zodiacRat,style:.inkStorybook,size:CGSize(width:320,height:284))
        let root=NSView(frame:NSRect(origin:.zero,size:fixture.view.frame.size))
        let glass=fixture.makeInkGlassFixture(frame:CGRect(x:92,y:62,width:136,height:36))
        glass.alphaValue=0
        root.addSubview(glass)
        root.addSubview(fixture.view)
        let p=panel(view:root,screen:screen,title:"Finder X · Ink spirit native fixture")
        defer { fixture.stop(); fixture.releaseContext(); p.orderOut(nil); p.contentView=nil; p.close() }
        XCTAssertNil(glass.hitTest(CGPoint(x:12,y:12)))
        var previous: AnyObject?, swaps=0, submitted=0, lastTick = -1
        let report=try measure("all-zodiac-8Hz",view:root,screen:screen,seconds:12) { elapsed in
            let frame=max(0,Int(elapsed*8))
            if frame != lastTick {
                lastTick=frame
                submitted += 1
                let theme=PixelPetTheme.zodiacCases[min(11,frame/8)]
                fixture.step(frame,theme:theme,state:.walking)
            }
            if let raster=fixture.view.layer?.contents as AnyObject?, raster !== previous {
                previous=raster;swaps+=1
            }
        }
        XCTAssertGreaterThan(swaps,0,"Actual CGImage swaps, not callback count")
        XCTAssertGreaterThanOrEqual(submitted,84)
        print("EXTENDED_PET_RASTER all-zodiac submitted=\(submitted) observedSwaps=\(swaps) elapsed=\(report.elapsed)")
        lastTick = -1; submitted=0; swaps=0
        let stage=try measure("ink-stage-24Hz",view:root,screen:screen,seconds:6) { elapsed in
            let frame=max(0,Int(elapsed*24))
            if frame != lastTick {
                lastTick=frame;submitted+=1
                let cycles=[PixelPetTheme.zodiacDragon,.zodiacTiger,.zodiacHorse]
                let theme=cycles[min(cycles.count-1,frame/48)]
                let phase=Double(frame%48)/24
                let state:PixelPetState = phase<1 ? .stageEntrance(progress:phase):.stageExit(progress:phase-1)
                if let ink=InkSpiritStage(state:state) { glass.alphaValue=0.82*(1-ink.reveal) }
                fixture.step(frame,theme:theme,state:state)
            }
            if let raster=fixture.view.layer?.contents as AnyObject?, raster !== previous {
                previous=raster;swaps+=1
            }
        }
        XCTAssertGreaterThan(swaps,0)
        print("EXTENDED_PET_RASTER stage submitted=\(submitted) observedSwaps=\(swaps) elapsed=\(stage.elapsed)")
        glass.removeFromSuperview()
        fixture.stop()
        XCTAssertNil(fixture.view.layer?.contents)
    }

    @MainActor
    func testNativeTwelveActorPetWorldAndRelease() throws {
        let screen=try requireScreen()
        let size=CGSize(width:min(1100,screen.visibleFrame.width-50),height:min(700,screen.visibleFrame.height-85))
        let world=PixelPetWorldCanvasView(frame:CGRect(origin:.zero,size:size),themes:PixelPetTheme.zodiacCases,isPrimary:true,
                                          isScreenSaverMode:true,isPreview:false,onRequestClose:{})
        world.motionFixtureStyle = .inkStorybook
        let p=panel(view:world,screen:screen,title:"Finder X · 12-spirit world fixture")
        defer { world.stopWorld(); p.orderOut(nil); p.contentView=nil; p.close() }
        XCTAssertEqual(world.motionFixtureActorCount,12)
        world.startWorld()
        world.startMotionFixtureCounting()
        let r=try measure("twelve-actor-world",view:world,screen:screen,seconds:8)
        world.stopMotionFixtureCounting()
        let costs=world.motionFixtureDrawCosts.sorted()
        guard !costs.isEmpty else{throw XCTSkip("No actual AppKit draw delivered on this session")}
        let p95=costs[min(costs.count-1,Int(ceil(Double(costs.count)*0.95))-1)]
        let cache=world.motionFixtureCacheBytes
        XCTAssertLessThanOrEqual(cache,40*1024*1024)
        print(String(format:"EXTENDED_PET_WORLD actualDraws=%d drawHz=%.2f drawP95=%.2fms max=%.2fms decodedCacheMiB=%.2f",
                     costs.count,Double(costs.count)/max(r.elapsed,0.001),p95,costs.last ?? 0,Double(cache)/1048576))
        let beforeClose = try XCTUnwrap(MotionLabResourceSample.read())
        world.stopWorld()
        XCTAssertFalse(world.motionFixtureIsRunning)
        XCTAssertEqual(world.motionFixtureCacheBytes,0)
        p.orderOut(nil)
        p.contentView=nil
        RunLoop.main.run(until:Date().addingTimeInterval(3))
        let afterClose = try XCTUnwrap(MotionLabResourceSample.read())
        let recovery = try XCTUnwrap(MotionLabResourceReport.calculate(start:beforeClose,end:afterClose,sampledPeak:beforeClose.footprintMiB))
        print(String(format:"EXTENDED_PET_WORLD_RECOVERY footprint %.2f->%.2f MiB CPU %.2f%% idleWake/s %.2f interruptWake/s %.2f (3s; view still retained)",
                     recovery.initialFootprintMiB,recovery.finalFootprintMiB,recovery.cpuPercent,recovery.idleWakeupsPerSecond ?? -1,
                     recovery.interruptWakeupsPerSecond ?? -1))
    }
}

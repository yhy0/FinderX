import AppKit
import ImageIO
import QuartzCore
import XCTest
@testable import FinderX

#if DEBUG
/// Real shelf panel, service, thumbnail cache/decoder and water-drop overlay.
/// Test data is in-memory with disposable local paths. No real clipboard or
/// drag session is changed; named pasteboards carry synthetic files only.
final class ShelfExpandedPerformanceTests: XCTestCase {
    @MainActor
    private func fixtureImage(width:Int,height:Int) throws -> Data {
        let canvas=try XCTUnwrap(CGContext(data:nil,width:width,height:height,bitsPerComponent:8,
            bytesPerRow:width*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        canvas.setFillColor(CGColor(red:0.88,green:0.88,blue:0.82,alpha:1))
        canvas.fill(CGRect(x:0,y:0,width:width,height:height))
        let d=CGFloat(min(width,height))*0.62
        for i in 0..<min(100,max(1,Int(CGFloat(width)/(d*1.35)))) {
            canvas.setFillColor(CGColor(red:CGFloat(i%5)*0.17,green:0.42,blue:0.67,alpha:1))
            canvas.fillEllipse(in:CGRect(x:CGFloat(i)*d*1.35,y:CGFloat(height)*0.19,width:d,height:d))
        }
        let buffer=NSMutableData()
        let destination=try XCTUnwrap(CGImageDestinationCreateWithData(buffer as CFMutableData,"public.png" as CFString,1,nil))
        CGImageDestinationAddImage(destination,try XCTUnwrap(canvas.makeImage()),nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return buffer as Data
    }

    @MainActor
    private func measure(_ label:String,view:NSView,screen:NSScreen,seconds:Double,
                         interval:Double?=nil,action:((Int)->Void)?=nil) throws {
        let rate=min(120,screen.maximumFramesPerSecond)
        let meter=MotionLabFrameMeter()
        var report:MotionLabFrameReport?
        var costs:[Double]=[]
        var lastAction:Double?
        var step=0
        guard meter.start(view:view,requestedFPS:rate,seconds:seconds,onSample:{now,_,_ in
            guard let action, lastAction==nil || (interval.map {now-(lastAction ?? now)>=$0} ?? false) else{return}
            lastAction=now
            let start=CACurrentMediaTime()
            action(step);step+=1
            costs.append((CACurrentMediaTime()-start)*1000)
        },completion:{report=$0}) else{throw XCTSkip("Display link unavailable")}
        defer {meter.stop()}
        let deadline=Date().addingTimeInterval(seconds+1.7)
        while report==nil && Date()<deadline {autoreleasepool {RunLoop.main.run(until:Date().addingTimeInterval(0.015))}}
        let r=try XCTUnwrap(report)
        XCTAssertGreaterThan(r.frames,1,"Native shelf must actually receive display callbacks")
        let resource=try XCTUnwrap(r.resources)
        costs.sort()
        let p95=costs.isEmpty ? 0:costs[min(costs.count-1,Int(ceil(Double(costs.count)*0.95))-1)]
        print(String(format:"SHELF_EXTENDED %@ target %dHz %.2f callback/s P95 %.2fms max %.2fms drops %d frames %d CPU %.2f%% footprint %.2f -> %.2f peak %.2f MiB RSS %.2f MiB | operations %d P95 %.3fms max %.3fms",
            label,rate,r.fps,r.p95Milliseconds,r.maxMilliseconds,r.droppedFrames,r.frames,
            resource.cpuPercent,resource.initialFootprintMiB,resource.finalFootprintMiB,resource.peakFootprintMiB,
            resource.finalRSSMiB,costs.count,p95,costs.last ?? 0))
    }

    @MainActor
    func testActualShelfPanelShakeDropPreviewDragAndMorph() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_EXTENDED_PERF"]=="1" else{throw XCTSkip("Opt-in real shelf panel with isolated synthetic references")}
        guard #available(macOS 14.0,*),!FinderMotion.shouldReduceMotion else {throw XCTSkip("Display link or motion unavailable")}
        _=NSApplication.shared
        let screen=try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let fm=FileManager.default
        let root=fm.temporaryDirectory.appendingPathComponent("FinderXShelfPerf-\(UUID())",isDirectory:true)
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        defer {try? fm.removeItem(at:root)}
        // Equivalent contents at different paths exercise real identity keys
        // and thumbnail coalescing; image generation is outside measurement.
        let landscape=try fixtureImage(width:1440,height:900)
        let strip=try fixtureImage(width:2048,height:123)
        var images:[URL]=[],other:[URL]=[]
        var originals:[URL:Data]=[:]
        for i in 0..<50 {
            let url=root.appendingPathComponent("synthetic-shelf-\(i).png")
            let bytes=i%3==0 ? strip:landscape
            try bytes.write(to:url);images.append(url);originals[url]=bytes
        }
        for i in 0..<10 {
            let url=root.appendingPathComponent("synthetic-shelf-\(i).txt")
            let bytes=Data("Original fixture \(i)".utf8)
            try bytes.write(to:url);other.append(url);originals[url]=bytes
        }

        let baseline=try XCTUnwrap(MotionLabResourceSample.read())
        let service=try XCTUnwrap(FileShelfService.beginPerformanceFixture(root:root))
        defer {FileShelfService.endPerformanceFixture(service)}
        let shelf=try XCTUnwrap(FileShelfController.beginPerformanceFixture())
        var closed=false
        defer {if !closed {FileShelfController.endPerformanceFixture(shelf)}}
        let dropBoard=NSPasteboard(name:.init("FinderX.ShelfPerformance.\(UUID())"))
        let outBoard=NSPasteboard(name:.init("FinderX.ShelfPerformance.\(UUID())"))
        defer {dropBoard.clearContents();outBoard.clearContents()}
        XCTAssertTrue(service.items.isEmpty)

        // Exercise actual recognizer math at native 120Hz sample cadence,
        // then the shared production recognized-shake callback/armed panel.
        let center=CGPoint(x:screen.visibleFrame.midX,y:screen.visibleFrame.midY)
        let samples=(0..<120).map { i -> (point:CGPoint,time:TimeInterval) in
            let t=Double(i)/120
            return (CGPoint(x:center.x+30*sin(t * .pi*6),y:center.y+23*cos(t * .pi*6)),t)
        }
        let triggerStart=CACurrentMediaTime()
        let trigger=shelf.performanceRecognizeShake(samples)
        let triggerCost=(CACurrentMediaTime()-triggerStart)*1000
        XCTAssertEqual(trigger.hits,1)
        XCTAssertTrue(shelf.isVisible && shelf.performanceIsArmed)
        let armedFrame=try XCTUnwrap(shelf.performancePanelFrame)
        XCTAssertEqual(armedFrame.height,108,accuracy:1)
        print(String(format:"SHELF_EXTENDED SHAKE gesture recognition %.1fms (virtual sample time); actual recognizer + armed window setup %.2fms",
                     (trigger.gestureLatency ?? 0)*1000,triggerCost))
        let view=try XCTUnwrap(shelf.performanceMeterView)
        try measure("armed-native",view:view,screen:screen,seconds:0.9)

        // Only the benchmark named pasteboard is used to drive the real
        // native drop endpoint and merge animation. Mixed images/files.
        let firstBatch=Array(images.prefix(42))+Array(other.prefix(6))
        dropBoard.clearContents()
        XCTAssertTrue(dropBoard.writeObjects(firstBatch.map{$0 as NSURL}))
        var accepted=false
        var directFlightObserved=false
        try measure("multi-file-drop-liquid-merge",view:view,screen:screen,seconds:2.4,action:{_ in
            accepted=shelf.performanceAcceptDrop(dropBoard)
            directFlightObserved=ShelfCaptureOverlayController.shared.performanceActiveFlights>0
        })
        XCTAssertTrue(accepted)
        XCTAssertTrue(directFlightObserved,"Actual water-drop flight should start")
        XCTAssertFalse(shelf.performanceIsArmed)
        XCTAssertEqual(service.count,firstBatch.count)
        XCTAssertEqual(shelf.performanceRowCount,firstBatch.count)
        XCTAssertEqual(ShelfCaptureOverlayController.shared.performanceActiveFlights,0)
        let thumbnailDeadline=Date().addingTimeInterval(1.2)
        shelf.performanceScroll(to:8)
        while shelf.performanceVisibleThumbnailCount==0 && Date()<thumbnailDeadline {
            RunLoop.main.run(until:Date().addingTimeInterval(0.02))
        }
        XCTAssertGreaterThan(shelf.performanceVisibleThumbnailCount,0)
        print("SHELF_EXTENDED first batch rows \(service.count), visible decoded previews \(shelf.performanceVisibleThumbnailCount), direct flight observed \(directFlightObserved)")

        // Scroll through many real rows, warming then evicting the bounded
        // thumbnail cache. This uses actual table view reuse and ImageIO.
        var decodedPeak=0
        try measure("visible-thumbnail-scroll-selection",view:view,screen:screen,seconds:2.7,interval:0.12,action:{step in
            let row=(step*5+7)%service.count
            shelf.performanceScroll(to:row)
            shelf.performanceSelection(IndexSet(integer:row))
            decodedPeak=max(decodedPeak,shelf.performanceVisibleThumbnailCount)
        })
        XCTAssertGreaterThan(decodedPeak,0)

        // Both morphs are the actual live frame spring; use stable root view
        // display link across the collapsed/expanded panel geometries.
        try measure("expanded-to-pill-and-back",view:view,screen:screen,seconds:2.55,interval:0.78,action:{step in
            if step%2==0 {shelf.performanceCollapse()} else {shelf.performanceExpand()}
        })
        if shelf.performanceIsCollapsed {shelf.performanceExpand()}
        let morphDeadline=Date().addingTimeInterval(1.25)
        while shelf.performanceIsMorphing && Date()<morphDeadline {RunLoop.main.run(until:Date().addingTimeInterval(0.015))}
        XCTAssertFalse(shelf.performanceIsCollapsed)

        // Simulated transfer to another app: use the real NSTableView
        // pasteboard writers, serialize to an isolated board and read back.
        // Do not create a drag session or move files on the desktop.
        var writtenPaths=Set<String>()
        try measure("native-drag-out-writer-serialization",view:view,screen:screen,seconds:1.9,interval:0.16,action:{step in
            let begin=(step*3)%(service.count-4)
            let rows=IndexSet(integersIn:begin..<(begin+4))
            let writers=shelf.performanceDragOutWriters(rows)
            outBoard.clearContents()
            if outBoard.writeObjects(writers) {
                let read=(outBoard.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL]) ?? []
                writtenPaths.formUnion(read.map(\.path))
            }
        })
        XCTAssertGreaterThan(writtenPaths.count,4)
        XCTAssertTrue(writtenPaths.isSubset(of:Set(originals.keys.map(\.path))))

        // Exercise the same real source-to-shelf airborne animation used by
        // the batch HUD. Its origin is a controlled Dock-like screen point.
        let airBatch=Array(images.dropFirst(42).prefix(4))
        let origin=CGPoint(x:screen.visibleFrame.midX,y:screen.visibleFrame.minY+70)
        var airAccepted=false
        var airFlightObserved=false
        try measure("hud-airborne-landing",view:view,screen:screen,seconds:2.0,action:{_ in
            airAccepted=ShelfCaptureOverlayController.shared.flyToShelf(urls:airBatch,from:origin)
            airFlightObserved=ShelfCaptureOverlayController.shared.performanceActiveFlights>0
        })
        XCTAssertTrue(airAccepted&&airFlightObserved)
        XCTAssertEqual(service.count,firstBatch.count+airBatch.count)
        XCTAssertEqual(ShelfCaptureOverlayController.shared.performanceActiveFlights,0)

        // The actual Dock provider takes references, unlike the airborne HUD.
        // Test its source-of-truth notification and open against this fixture.
        let provider=SpatialDockTransferShelfProvider()
        var shelfActivity:SpatialDockActivitySnapshot?
        provider.onChange={shelfActivity=$0.first{$0.kind == .shelf}}
        provider.start()
        defer {provider.stop()}
        let dockBatch=Array(images.suffix(4))+Array(other.suffix(4))
        var dockAccepted=false
        try measure("dock-reference-drop-open",view:view,screen:screen,seconds:1.7,action:{_ in
            dockAccepted=provider.acceptFiles(dockBatch)
            provider.open(.shelf)
        })
        XCTAssertTrue(dockAccepted)
        XCTAssertEqual(service.count,60)
        XCTAssertTrue(shelfActivity?.detail.hasPrefix(L("60 项","60 items"))==true)
        XCTAssertTrue(shelfActivity?.compactDetail?.contains(":")==true)
        XCTAssertTrue(shelf.isVisible)
        XCTAssertEqual(ShelfCaptureOverlayController.shared.performanceActiveFlights,0)
        for (url,bytes) in originals {XCTAssertEqual(try Data(contentsOf:url),bytes,"Staging/serialization must never move or modify original files")}

        provider.stop()
        let releaseStart=CACurrentMediaTime()
        FileShelfController.endPerformanceFixture(shelf);closed=true
        RunLoop.main.run(until:Date().addingTimeInterval(0.35))
        XCTAssertFalse(shelf.isVisible)
        XCTAssertEqual(ShelfCaptureOverlayController.shared.performanceActivePanels,0)
        let end=try XCTUnwrap(MotionLabResourceSample.read())
        print(String(format:"SHELF_EXTENDED release %.2fms incl 350ms settle, physical footprint %.2f -> %.2f MiB final RSS %.2f MiB; original bytes verified %d",
                     (CACurrentMediaTime()-releaseStart)*1000,baseline.footprintMiB,end.footprintMiB,end.rssMiB,originals.count))
    }
}
#endif

import AppKit
import QuartzCore
import XCTest
@testable import FinderX

final class SpatialDockFullscreenFitTests: XCTestCase {
    private func rail(_ count:Int) -> [SpatialDockRailItem] {
        var apps: [SpatialDockRailItem] = []
        for index in 0..<count {
            let pid = pid_t(index + 100)
            let section: SpatialDockRailSection = index < 4 ? .pinnedApps : .windows
            let title = "Fixture \(index + 1)"
            let item = SpatialDockRailItem(id: .process(pid), section: section, title: title,
                                           isUnifiedApplication: true, unifiedPIDs: [pid])
            apps.append(item)
        }
        apps.append(SpatialDockRailItem(id: .trash, section: .resources, title: "Trash"))
        return apps
    }
    private let activities = [SpatialDockRailSlot(id:.music,section:.activity,width:172),
                              SpatialDockRailSlot(id:.activity(.pressure),section:.activity,width:52)]

    func testFullscreenFitUsesLargestSafeSizeAndNeverHidesAppsForHoverReservation() {
        let source=rail(31), width:CGFloat=1704
        let fit=SpatialDockRailLayout.fitFullscreen(source,availableWidth:width,activitySlots:activities,activityExpansion:80)
        XCTAssertTrue(fit.overflow.isEmpty)
        XCTAssertEqual(fit.shown.map(\.id),source.map(\.id))
        XCTAssertLessThan(fit.iconSide,48);XCTAssertGreaterThanOrEqual(fit.iconSide,32)
        let slots=SpatialDockRailLayout.slots(items:fit.shown,iconSide:fit.iconSide,activitySlots:activities)
        XCTAssertLessThanOrEqual(SpatialDockRailLayout.total(slots)+16+80,width)
        let next=SpatialDockRailLayout.slots(items:fit.shown,iconSide:fit.iconSide+1,activitySlots:activities)
        XCTAssertGreaterThan(SpatialDockRailLayout.total(next)+16+80,width)
        let compactMin=SpatialDockRailLayout.total(SpatialDockRailLayout.slots(items:source,iconSide:32,activitySlots:activities))+16
        // All fit at the minimum, but the old full expansion pre-reservation
        // would have hidden multiple applications. Prefer the direct tiles.
        let tight=SpatialDockRailLayout.fitFullscreen(source,availableWidth:compactMin,activitySlots:activities,activityExpansion:122)
        XCTAssertTrue(tight.overflow.isEmpty);XCTAssertEqual(tight.iconSide,32);XCTAssertEqual(tight.activityExpansionBudget,0,accuracy:0.01)
        let wide=SpatialDockRailLayout.fitFullscreen(rail(41),availableWidth:4000,activitySlots:activities,activityExpansion:80)
        XCTAssertTrue(wide.overflow.isEmpty);XCTAssertEqual(wide.iconSide,48);XCTAssertGreaterThan(wide.shown.count,32)
    }

    func testOnlyRealOverflowUsesCompactStableButtonAndPreservesEveryEntry() throws {
        let source=rail(45), width:CGFloat=920
        let fit=SpatialDockRailLayout.fitFullscreen(source,availableWidth:width,activitySlots:activities,activityExpansion:80)
        XCTAssertEqual(fit.iconSide,32);XCTAssertFalse(fit.overflow.isEmpty)
        XCTAssertEqual(fit.shown.filter{$0.id == .overflow}.count,1)
        let displayed=fit.shown.filter{$0.id != .overflow}
        XCTAssertEqual(Set(displayed.map(\.id)+fit.overflow.map(\.id)),Set(source.map(\.id)))
        XCTAssertEqual(displayed.count+fit.overflow.count,source.count)
        XCTAssertTrue(displayed.contains{$0.id == .trash})
        let slots=SpatialDockRailLayout.slots(items:fit.shown,iconSide:fit.iconSide,activitySlots:activities)
        XCTAssertLessThanOrEqual(SpatialDockRailLayout.total(slots)+16,width)
        // Adding just one direct item would overflow; no spare displayable tile.
        let oneMore=SpatialDockRailPolicy.bounded(source,capacity:fit.shown.count+1,forceOverflow:true)
        XCTAssertGreaterThan(SpatialDockRailLayout.total(SpatialDockRailLayout.slots(items:oneMore.shown,iconSide:32,activitySlots:activities))+16,width)
        let moreSlot=try XCTUnwrap(slots.first{$0.id == .overflow})
        XCTAssertFalse(moreSlot.magnifies);XCTAssertEqual(moreSlot.width,30)
        let compact=SpatialDockRailLayout.placements(slots,width:width,pointer:nil,reduced:false,preserveEdgePadding:true)
        let more=try XCTUnwrap(compact.first{$0.id == .overflow})
        for pointer in [more.center-20,more.center,more.center+20] {
            let hovered=SpatialDockRailLayout.placements(slots,width:width,pointer:pointer,reduced:false,preserveEdgePadding:true)
            let button=try XCTUnwrap(hovered.first{$0.id == .overflow})
            XCTAssertEqual(button.scale,1);XCTAssertEqual(button.width,30)
            for (left,right) in zip(hovered,hovered.dropFirst()) {
                XCTAssertLessThanOrEqual(left.center+left.width/2+SpatialDockMagnification.gap,right.center-right.width/2+0.01)
            }
            XCTAssertGreaterThanOrEqual(hovered.first!.center-hovered.first!.width/2,11.9)
            XCTAssertLessThanOrEqual(hovered.last!.center+hovered.last!.width/2,width-11.9)
        }
        let two=rail(2)
        let exact=SpatialDockRailLayout.total(SpatialDockRailLayout.slots(items:two,iconSide:32,activitySlots:[]))+16
        let edge=SpatialDockRailLayout.fitFullscreen(two,availableWidth:exact-1,activitySlots:[],activityExpansion:0)
        XCTAssertEqual(edge.overflow.count,1,"Swapping one tile for the smaller overflow is enough")
    }

    func testDenseFullscreenFitAndPointerPlacementBudget() {
        let source=rail(60), width:CGFloat=2820
        var fitTimes:[Double]=[], moveTimes:[Double]=[]
        for i in 0..<300 {
            let t=CACurrentMediaTime()
            let fit=SpatialDockRailLayout.fitFullscreen(source,availableWidth:width,activitySlots:activities,activityExpansion:80)
            fitTimes.append((CACurrentMediaTime()-t)*1000)
            let slots=SpatialDockRailLayout.slots(items:fit.shown,iconSide:fit.iconSide,activitySlots:activities)
            let t2=CACurrentMediaTime()
            let placed=SpatialDockRailLayout.placements(slots,width:width,pointer:CGFloat(i%120)/120*width,reduced:false,preserveEdgePadding:true)
            moveTimes.append((CACurrentMediaTime()-t2)*1000)
            XCTAssertEqual(placed.count,slots.count)
            XCTAssertTrue(placed.allSatisfy{$0.center.isFinite && $0.width.isFinite})
        }
        func p95(_ times:[Double])->Double {let sorted=times.sorted();return sorted[Int(Double(times.count-1)*0.95)]}
        print(String(format:"FULLSCREEN_FIT_BUDGET fitP95=%.3fms pointerP95=%.3fms",p95(fitTimes),p95(moveTimes)))
        XCTAssertLessThan(p95(fitTimes),5)
        XCTAssertLessThan(p95(moveTimes),1)
    }

    @MainActor
    func testActualBarFullscreenWidthRecoveryOverflowClickAndOrdinaryRestoration() throws {
        _=NSApplication.shared
        let bar=SpatialDockBarView(frame:CGRect(x:0,y:0,width:920,height:64))
        let window=NSWindow(contentRect:bar.bounds,styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=bar
        defer {bar.releaseResources();window.close()}
        let source=rail(31)
        var selected:[SpatialDockRailItem]=[], extra:[SpatialDockRailItem]=[]
        bar.selectItem={item,_,_ in selected.append(item)};bar.selectOverflow={items,_ in extra=items}
        func render(_ width:CGFloat, fullscreen:Bool) {
            bar.setFullscreenLayout(fullscreen)
            bar.frame=CGRect(x:0,y:0,width:width,height:64)
            _=bar.renderRail(source,media:nil,availableWidth:width,icon:{_ in nil})
            bar.settle(immediate:true)
        }
        render(920,fullscreen:true)
        let moreFrame=try XCTUnwrap(bar.membershipFrames[.overflow])
        XCTAssertEqual(moreFrame.width,30,accuracy:0.01)
        let more=try XCTUnwrap(bar.subviews.flatMap(\.subviews).compactMap{$0 as? NSButton}.first{$0.accessibilityLabel()?.hasPrefix(L("更多","More"))==true})
        more.performClick(nil)
        XCTAssertFalse(extra.isEmpty);XCTAssertEqual(Set(bar.railItemIDs.filter{$0 != .overflow}+extra.map(\.id)),Set(source.map(\.id)))
        let event=try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved,location:bar.convert(CGPoint(x:moreFrame.midX,y:moreFrame.midY),to:nil),modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0))
        bar.mouseMoved(with:event)
        XCTAssertFalse(bar.magnifying,"Hovering More directly never expands the backing panel")
        XCTAssertEqual(try XCTUnwrap(bar.membershipFrames[.overflow]).width,30,accuracy:0.01)
        render(1704,fullscreen:true)
        XCTAssertFalse(bar.railItemIDs.contains(.overflow));XCTAssertEqual(bar.railItemIDs,source.map(\.id))
        let size=try XCTUnwrap(bar.membershipFrames[source[0].id]).width
        XCTAssertGreaterThanOrEqual(size,32);XCTAssertLessThan(size,48)
        extra=[];more.performClick(nil);XCTAssertTrue(extra.isEmpty,"Retired overflow cannot open stale targets")
        // The same real native buttons are now accessible directly.
        let button=try XCTUnwrap(bar.subviews.flatMap(\.subviews).compactMap{$0 as? NSButton}.first{$0.accessibilityLabel()?.hasPrefix(source[0].title)==true})
        button.performClick(nil);XCTAssertEqual(selected.map(\.id),[source[0].id])
        render(1704,fullscreen:false)
        XCTAssertEqual(try XCTUnwrap(bar.membershipFrames[source[0].id]).width,48,accuracy:0.01,"Ordinary desktop uses its original icon size")
        render(1704,fullscreen:true)
        XCTAssertEqual(bar.railItemIDs,source.map(\.id),"No old overflow on returning to fullscreen")
    }

    @MainActor
    func testLiveReadOnlyFullscreenFitForCurrentAppsAndDisplay() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_FULLSCREEN_FIT_READ_ONLY"] == "1" else {throw XCTSkip("Opt-in read-only running app/profile layout")}
        let defaults=try XCTUnwrap(UserDefaults(suiteName:"com.local.FinderX"))
        let saved=SpatialDockPinsStore(defaults:defaults).loadOrImport(persist:false)
        let descriptors=NSWorkspace.shared.runningApplications.filter{$0.activationPolicy == .regular && !$0.isTerminated}.map { app in
            SpatialDockAppDescriptor(pid:app.processIdentifier,path:app.bundleURL?.standardizedFileURL.path,title:app.localizedName ?? "Application",bundleID:app.bundleIdentifier)
        }
        let source=SpatialDockRailPolicy.composeFullscreenReveal(pins:saved,applications:descriptors,hideNativeFinder:true)
        let width=try XCTUnwrap(NSScreen.main).frame.width-SpatialDockPanel.shadowPadding*2
        let fit=SpatialDockRailLayout.fitFullscreen(source,availableWidth:width,activitySlots:activities,activityExpansion:SpatialDockResourceRingsView.expandedWidth-SpatialDockResourceRingsView.compactWidth)
        XCTAssertEqual(Set(fit.shown.filter{$0.id != .overflow}.map(\.id)+fit.overflow.map(\.id)),Set(source.map(\.id)))
        print("FULLSCREEN_FIT_READ_ONLY apps=\(descriptors.count) totalEntries=\(source.count) usableWidth=\(width) iconSide=\(fit.iconSide) direct=\(fit.shown.filter{$0.id != .overflow}.count) overflow=\(fit.overflow.count)")
    }

    @MainActor
    func testOffscreenNativeFullscreenFitAppearance() throws {
        guard let path=ProcessInfo.processInfo.environment["FINDERX_FULLSCREEN_FIT_CAPTURE_DIR"] else {throw XCTSkip("Opt-in native offscreen screenshot")}
        _=NSApplication.shared
        try FileManager.default.createDirectory(atPath:path,withIntermediateDirectories:true)
        let source=rail(31)
        let track=SpatialMediaTrack.event(source:.music,title:"Example track",artist:"Example artist",state:"playing",durationMS:nil,positionMS:nil,now:0)!
        let pressure=SpatialDockPressurePresentation.snapshot(.init(cpuPercent:32,memoryPressure:.normal,thermalState:.nominal,memoryPercent:60,gpuPercent:15),signal:nil)
        for (width,name) in [(CGFloat(1704),"wide"),(CGFloat(860),"narrow")] {
            let root=NSView(frame:CGRect(x:0,y:0,width:width+24,height:100));root.wantsLayer=true
            root.appearance=NSAppearance(named:.darkAqua);root.layer?.backgroundColor=NSColor(calibratedWhite:0.12,alpha:1).cgColor
            let window=NSWindow(contentRect:root.bounds,styleMask:[.borderless],backing:.buffered,defer:false)
            window.isReleasedWhenClosed=false;window.contentView=root;defer{window.close()}
            let bar=SpatialDockBarView(frame:CGRect(x:12,y:12,width:width,height:64));root.addSubview(bar);defer{bar.releaseResources()}
            bar.setFullscreenLayout(true)
            let artwork:[SpatialDockRailID:CGImage]=Dictionary(uniqueKeysWithValues:source.enumerated().compactMap { index, item in
                let image=NSImage(size:CGSize(width:48,height:48),flipped:false) { rect in
                    NSColor(hue:CGFloat(index%11)/11,saturation:0.72,brightness:0.85,alpha:1).setFill()
                    NSBezierPath(roundedRect:rect.insetBy(dx:3,dy:3),xRadius:11,yRadius:11).fill()
                    let text=String(format:"%02d",index+1) as NSString
                    let attr:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:19,weight:.semibold),.foregroundColor:NSColor.white]
                    let size=text.size(withAttributes:attr)
                    text.draw(at:CGPoint(x:rect.midX-size.width/2,y:rect.midY-size.height/2),withAttributes:attr)
                    return true
                }
                return SpatialDockIconRaster.image(image).map { (item.id,$0) }
            })
            let desired=bar.renderRail(source,media:track,availableWidth:width,activities:[.playing(track),pressure],musicPinned:true,icon:{artwork[$0.id]})
            bar.frame=CGRect(x:(root.bounds.width-desired)/2,y:12,width:desired,height:64);bar.settle(immediate:true);root.layoutSubtreeIfNeeded()
            let rep=try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in:root.bounds));root.cacheDisplay(in:root.bounds,to:rep)
            try XCTUnwrap(rep.representation(using:.png,properties:[:])).write(to:URL(fileURLWithPath:path).appendingPathComponent("fullscreen-fit-\(name).png"))
            if name == "wide" {XCTAssertFalse(bar.railItemIDs.contains(.overflow))} else {XCTAssertTrue(bar.railItemIDs.contains(.overflow))}
        }
    }
}

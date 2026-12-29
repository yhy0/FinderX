import AppKit
import XCTest
@testable import FinderX

final class SpatialDockAttentionTests: XCTestCase {
    private let a = SpatialDockAppDescriptor(pid:111,path:"/Applications/A.app",title:"A",bundleID:"fixture.a")
    private let b = SpatialDockAppDescriptor(pid:222,path:"/Applications/B.app",title:"B",bundleID:"fixture.b")
    private let identity = SpatialDockProcessIdentity.launch(Date(timeIntervalSince1970:123))

    func testProjectionReusesPinnedAndScopedTilesAndRetainsRemoteIdentity() throws {
        let pin=try XCTUnwrap(SpatialDockPin.make(url:URL(fileURLWithPath:a.path!),kind:.application,bundleID:a.bundleID))
        let original=SpatialDockRailPolicy.compose(pins:[pin],groups:[],applications:[a,b])
        let requested=[a.pid:identity,b.pid:identity]
        let result=SpatialDockAttentionPolicy.project(original,apps:[a,b],requested:requested)
        XCTAssertEqual(result.filter(\.requestsAttention).count,2)
        XCTAssertEqual(result.first?.id,pin.id)
        XCTAssertNil(result.first?.attentionOnlyPID)
        let remote=try XCTUnwrap(result.first{$0.id == .process(b.pid)})
        XCTAssertNil(remote.group,"Attention must not invent local window ownership")
        XCTAssertNil(remote.pin,"Attention must not persist a new pin")
        XCTAssertEqual(remote.attentionOnlyPID,b.pid)
        XCTAssertEqual(remote.attentionIdentity,identity)
        XCTAssertEqual(remote.indicator,.elsewhere)
        XCTAssertEqual(SpatialDockAttentionPolicy.project(original,apps:[a,b],requested:[:]),original)
    }

    func testExactPIDAndFullscreenProjectionDoNotCreateDuplicateTile() throws {
        let group=SpatialDockAppGroup(pid:b.pid,windows:[])
        let original=[SpatialDockRailItem.dynamic(group,name:b.title)]
        let result=SpatialDockAttentionPolicy.project(original,apps:[a,b],requested:[b.pid:identity])
        XCTAssertEqual(result.count,1)
        XCTAssertEqual(result[0].group,group)
        XCTAssertTrue(result[0].requestsAttention)
        XCTAssertNil(result[0].attentionOnlyPID)
        let unified=SpatialDockRailPolicy.composeUnifiedApplications(pins:[],applications:[a,b],identities:[a.pid:identity,b.pid:identity])
        let target=SpatialDockAttentionPolicy.project(unified,apps:[a,b],requested:[b.pid:identity])
        XCTAssertEqual(target.map(\.id),unified.map(\.id))
        XCTAssertEqual(target.filter(\.requestsAttention).count,1)
    }

    func testAmbiguousPinDoesNotClaimOtherProcessesAttention() throws {
        let samePath=SpatialDockAppDescriptor(pid:333,path:a.path,title:a.title,bundleID:a.bundleID)
        let pin=try XCTUnwrap(SpatialDockPin.make(url:URL(fileURLWithPath:a.path!),kind:.application,bundleID:a.bundleID))
        let original=SpatialDockRailPolicy.compose(pins:[pin],groups:[],applications:[a,samePath])
        let result=SpatialDockAttentionPolicy.project(original,apps:[a,samePath],requested:[samePath.pid:identity])
        XCTAssertFalse(try XCTUnwrap(result.first{$0.id==pin.id}).requestsAttention)
        XCTAssertEqual(result.first{$0.id == .process(samePath.pid)}?.attentionOnlyPID,samePath.pid)
        XCTAssertEqual(SpatialDockAttentionPolicy.project(original,apps:[a],requested:[samePath.pid:identity]),original)
    }

    #if DEBUG
    @MainActor
    func testAttentionBounceKeyframesLiftAndHitAreaUseOppositeAxes() throws {
        _ = NSApplication.shared
        let bar = SpatialDockBarView(frame:CGRect(x:0,y:0,width:300,height:140))
        defer { bar.releaseResources() }
        let group = SpatialDockAppGroup(pid:a.pid,windows:[])
        let rail = [SpatialDockRailItem.dynamic(group,name:a.title)]
        let attention = SpatialDockAttentionPolicy.project(rail,apps:[a],requested:[a.pid:identity])
        bar.renderRail(attention,media:nil,availableWidth:300,icon:{_ in nil})
        bar.layoutSubtreeIfNeeded()
        let geometry = try XCTUnwrap(bar.attentionGeometryForTesting(.process(a.pid)))
        if FinderMotion.shouldReduceMotion {
            XCTAssertTrue(geometry.keyframes.isEmpty)
            XCTAssertEqual(geometry.peakHit,geometry.base)
        } else {
            // Manually added artwork layers are top-down; AppKit rail hit
            // coordinates are bottom-up. Never bounce towards the bezel.
            XCTAssertEqual(geometry.keyframes,[0,-18,0,-6,0,0])
            XCTAssertEqual(geometry.peakHit.minY,geometry.base.minY,accuracy:0.1)
            XCTAssertEqual(geometry.peakHit.maxY-geometry.base.maxY,18,accuracy:0.1)
        }
        bar.renderRail(rail,media:nil,availableWidth:300,icon:{_ in nil})
        let cancelled=try XCTUnwrap(bar.attentionGeometryForTesting(.process(a.pid)))
        XCTAssertTrue(cancelled.keyframes.isEmpty)
        XCTAssertEqual(cancelled.peakHit,cancelled.base)
    }

    @MainActor
    func testNativeTileBouncePreservesTileAndGlassThenCancels() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_ATTENTION_NATIVE"]=="1" else{throw XCTSkip("Opt-in native nonactivating panel")}
        _=NSApplication.shared
        let screen=try XCTUnwrap(NSScreen.main)
        let id=try XCTUnwrap(SpatialDockController.displayID(screen))
        let panel=SpatialDockPanel(displayID:id)
        defer{panel.close()}
        let group=SpatialDockAppGroup(pid:a.pid,windows:[])
        let rail=[SpatialDockRailItem.dynamic(group,name:a.title)]
        panel.renderRail(rail,media:nil,on:screen,availableFrame:screen.frame,icon:{_ in nil})
        let before=try XCTUnwrap(panel.bar.attentionTileForTesting(.process(a.pid)))
        let resting=panel.restingDockContentFrame
        let attention=SpatialDockAttentionPolicy.project(rail,apps:[a],requested:[a.pid:identity])
        panel.renderRail(attention,media:nil,on:screen,availableFrame:screen.frame,icon:{_ in nil})
        let active=try XCTUnwrap(panel.bar.attentionTileForTesting(.process(a.pid)))
        XCTAssertEqual(before.0,active.0)
        XCTAssertEqual(active.1,!FinderMotion.shouldReduceMotion)
        panel.renderRail(attention,media:nil,on:screen,availableFrame:screen.frame,icon:{_ in nil})
        XCTAssertEqual(panel.bar.attentionTileForTesting(.process(a.pid))?.3,active.3,"Repeated rail refresh cannot restart bounce")
        XCTAssertTrue(active.2?.contains(L("需要注意","Needs attention")) == true)
        XCTAssertEqual(panel.restingDockContentFrame,resting,"Attention extends only transparent backing space")
        XCTAssertEqual(panel.bar.desiredHeight,SpatialDockMagnification.baseHeight+(FinderMotion.shouldReduceMotion ? 0:24))
        if !FinderMotion.shouldReduceMotion {
            // Observe live CA presentation, not merely whether an animation
            // exists. Its click target must extend above, never below.
            let deadline=Date().addingTimeInterval(1.9)
            var sample=try XCTUnwrap(panel.bar.attentionGeometryForTesting(.process(a.pid)))
            while sample.currentArtworkY > -12 && Date()<deadline {
                RunLoop.main.run(until:Date().addingTimeInterval(0.01))
                sample=try XCTUnwrap(panel.bar.attentionGeometryForTesting(.process(a.pid)))
            }
            XCTAssertLessThan(sample.currentArtworkY,-12)
            XCTAssertEqual(sample.currentHit.minY,sample.base.minY,accuracy:0.1)
            XCTAssertGreaterThan(sample.currentHit.maxY-sample.base.maxY,12)
        }
        panel.renderRail(rail,media:nil,on:screen,availableFrame:screen.frame,icon:{_ in nil})
        let canceled=try XCTUnwrap(panel.bar.attentionTileForTesting(.process(a.pid)))
        XCTAssertEqual(canceled.0,before.0)
        XCTAssertFalse(canceled.1)
        XCTAssertEqual(panel.bar.desiredHeight,SpatialDockMagnification.baseHeight)
        print("ATTENTION_NATIVE tileReused=true animation=\(active.1) cancel=true glassRestingUnchanged=true")
        // Window-ID capture of an opaque, disposable fixture only: avoids
        // transparent glass wallpaper sampling and any user's desktop content.
        if ProcessInfo.processInfo.environment["FINDERX_ATTENTION_CAPTURE"]=="1",
           CGPreflightScreenCaptureAccess(), !FinderMotion.shouldReduceMotion {
            let bar=SpatialDockBarView(frame:CGRect(x:0,y:0,width:300,height:140))
            defer { bar.releaseResources() }
            let fixture=NSPanel(contentRect:CGRect(x:screen.frame.midX-150,y:screen.frame.midY-70,width:300,height:140),
                                styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            fixture.isReleasedWhenClosed=false; fixture.isOpaque=true
            fixture.backgroundColor=NSColor(srgbRed:0.22,green:0.22,blue:0.22,alpha:1)
            fixture.hasShadow=false; fixture.ignoresMouseEvents=true
            fixture.level = .floating
            fixture.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.stationary,.ignoresCycle]
            fixture.contentView=bar
            defer { fixture.orderOut(nil);fixture.close() }
            let cg=try XCTUnwrap(CGContext(data:nil,width:80,height:80,bitsPerComponent:8,bytesPerRow:0,
                                          space:CGColorSpace(name:CGColorSpace.sRGB)!,
                                          bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
            cg.setFillColor(red:0.03,green:0.94,blue:0.10,alpha:1)
            cg.fill(CGRect(x:0,y:0,width:80,height:80))
            let icon=try XCTUnwrap(cg.makeImage())
            bar.renderRail(rail,media:nil,availableWidth:300,icon:{_ in icon})
            bar.settle(immediate:true)
            fixture.orderFrontRegardless()
            func captureArtworkScreenY() throws -> CGFloat {
                let file=FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-Attention-"+UUID().uuidString+".png")
                defer { try? FileManager.default.removeItem(at:file) }
                let capture=Process()
                capture.executableURL=URL(fileURLWithPath:"/usr/sbin/screencapture")
                capture.arguments=["-x","-o","-l","\(fixture.windowNumber)",file.path]
                try capture.run(); capture.waitUntilExit()
                XCTAssertEqual(capture.terminationStatus,0)
                let bitmap=try XCTUnwrap(NSBitmapImageRep(data:Data(contentsOf:file)))
                var minY=bitmap.pixelsHigh,maxY=0,count=0
                for y in 0..<bitmap.pixelsHigh {
                    for x in 0..<bitmap.pixelsWide {
                        guard let c=bitmap.colorAt(x:x,y:y)?.usingColorSpace(.sRGB),
                              c.greenComponent>0.70,c.greenComponent-c.redComponent>0.30,c.greenComponent-c.blueComponent>0.30 else {continue}
                        minY=min(minY,y);maxY=max(maxY,y);count+=1
                    }
                }
                guard count>100 else {throw NSError(domain:"FinderX.AttentionFixture",code:1,userInfo:[NSLocalizedDescriptionKey:"Synthetic artwork missing: \(count) green pixels"])}
                let scale=CGFloat(bitmap.pixelsHigh)/fixture.frame.height
                return fixture.frame.maxY-CGFloat(minY+maxY)/2/scale
            }
            RunLoop.main.run(until:Date().addingTimeInterval(0.15))
            let restY=try captureArtworkScreenY()
            bar.renderRail(attention,media:nil,availableWidth:300,icon:{_ in icon})
            bar.settle(immediate:true)
            let deadline=Date().addingTimeInterval(1.9)
            var sample=try XCTUnwrap(bar.attentionGeometryForTesting(.process(a.pid)))
            while sample.currentArtworkY > -15 && Date()<deadline {
                RunLoop.main.run(until:Date().addingTimeInterval(0.01))
                sample=try XCTUnwrap(bar.attentionGeometryForTesting(.process(a.pid)))
            }
            XCTAssertLessThan(sample.currentArtworkY,-15)
            bar.freezeAttentionArtworkForTesting(.process(a.pid))
            RunLoop.main.run(until:Date().addingTimeInterval(0.10))
            let peakY=try captureArtworkScreenY()
            XCTAssertGreaterThan(peakY-restY,10,"Actual native artwork must move UP")
            XCTAssertFalse(fixture.isKeyWindow)
            print("ATTENTION_NATIVE_SCREEN_LIFT_PT \(peakY-restY)")
        }
    }
    #endif
}

#if DEBUG
extension SpatialDockAttentionTests {
    /// Separate disposable AppKit process issues the actual system request;
    /// real LS reader then drives the real isolated Dock controller.
    @MainActor
    func testLiveSystemRequestProjectsAndCancelsWithoutSpaceOrFocusChange() async throws {
        guard ProcessInfo.processInfo.environment["FINDERX_ATTENTION_LIVE"] == "1" else{throw XCTSkip("Opt-in temporary external application")}
        _=NSApplication.shared
        guard NSScreen.screens.count==1,let screen=NSScreen.main,let id=SpatialDockController.displayID(screen),
              let geometry=SpatialDockController.displayGeometry(screen),
              let desktop=SpatialDockSpaceScope.topology(displays:[geometry])?.first,desktop.isOrdinary else{
            throw XCTSkip("Single ordinary display fixture required")
        }
        let originalSpace=desktop.currentID
        let originalFront=NSWorkspace.shared.frontmostApplication?.processIdentifier
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("FinderXAttentionQA-"+UUID().uuidString,isDirectory:true)
        let bundle=root.appendingPathComponent("FinderXAttentionQA.app")
        let executable=bundle.appendingPathComponent("Contents/MacOS/Fixture")
        try FileManager.default.createDirectory(at:executable.deletingLastPathComponent(),withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:root)}
        let bundleID="com.local.FinderX.AttentionQA."+UUID().uuidString
        let info:[String:Any]=["CFBundleIdentifier":bundleID,"CFBundleName":"FinderX Attention QA","CFBundleExecutable":"Fixture","CFBundlePackageType":"APPL"]
        try PropertyListSerialization.data(fromPropertyList:info,format:.xml,options:0).write(to:bundle.appendingPathComponent("Contents/Info.plist"))
        let source=root.appendingPathComponent("Fixture.m")
        try """
        #import <AppKit/AppKit.h>
        int main(int argc, const char **argv) {
          @autoreleasepool {
            if (argc != 2) return 1;
            [NSApplication sharedApplication];
            [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
            [NSApp finishLaunching];
            NSString *root=[NSString stringWithUTF8String:argv[1]];
            NSString *input=[root stringByAppendingPathComponent:@"command"];
            NSString *ready=[root stringByAppendingPathComponent:@"ready"];
            [@"ready" writeToFile:ready atomically:YES encoding:NSUTF8StringEncoding error:NULL];
            __block NSString *prior=@"";
            __block NSInteger request=0;
            NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:25];
            [NSTimer scheduledTimerWithTimeInterval:.025 repeats:YES block:^(NSTimer *timer) {
              if ([deadline timeIntervalSinceNow] < 0) {[NSApp terminate:nil];return;}
              NSString *cmd=[NSString stringWithContentsOfFile:input encoding:NSUTF8StringEncoding error:NULL];
              if (!cmd || [cmd isEqualToString:prior]) return;
              prior=cmd;
              if ([cmd isEqualToString:@"info"]) request=[NSApp requestUserAttention:NSInformationalRequest];
              if ([cmd isEqualToString:@"critical"]) request=[NSApp requestUserAttention:NSCriticalRequest];
              if ([cmd isEqualToString:@"cancel"]) [NSApp cancelUserAttentionRequest:request];
              if ([cmd isEqualToString:@"quit"]) {[NSApp terminate:nil];return;}
            }];
            [NSApp run];
          }
          return 0;
        }
        """.write(to:source,atomically:true,encoding:.utf8)
        func run(_ path:String,_ args:[String]) throws {
            let p=Process();p.executableURL=URL(fileURLWithPath:path);p.arguments=args
            p.standardOutput=FileHandle.nullDevice;p.standardError=FileHandle.nullDevice
            try p.run();p.waitUntilExit();XCTAssertEqual(p.terminationStatus,0)
        }
        try run("/usr/bin/xcrun",["clang","-fobjc-arc","-framework","AppKit",source.path,"-o",executable.path])
        try run("/usr/bin/codesign",["-s","-",bundle.path])
        func command(_ value:String) throws {try value.write(to:root.appendingPathComponent("command"),atomically:true,encoding:.utf8)}
        defer{try? command("quit")}
        try run("/usr/bin/open",["-g","-n",bundle.path,"--args",root.path])
        var live:NSRunningApplication?
        for _ in 0..<40 {
            live=NSRunningApplication.runningApplications(withBundleIdentifier:bundleID).first
            if live != nil,FileManager.default.fileExists(atPath:root.appendingPathComponent("ready").path){break}
            try await Task.sleep(nanoseconds:50_000_000)
        }
        let app=try XCTUnwrap(live)
        let actualIdentity=try XCTUnwrap(SpatialDockProcessIdentity.read(app))
        let pid=app.processIdentifier
        defer{if !app.isTerminated {app.terminate()}}
        guard !app.isActive else {throw XCTSkip("Fixture unexpectedly activated")}
        guard let reader=SpatialDockAttentionReader() else {throw XCTSkip("Private read-only capability unavailable")}
        let defaults=UserDefaults.standard,domain=UserDefaults.argumentDomain
        let original=defaults.volatileDomain(forName:domain)
        var settings=original
        settings[AppSettingsKey.spatialDockEnabled.storageKey]=false
        settings[AppSettingsKey.spatialDockMode.storageKey]=SpatialDockMode.allDesktops.rawValue
        settings[AppSettingsKey.spatialDockHidesNativeDock.storageKey]=false
        defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(settings,forName:domain)
        defer{defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(original,forName:domain)}
        let descriptor=SpatialDockAppDescriptor(pid:pid,path:bundle.path,title:"Attention QA",bundleID:bundleID)
        let controller=SpatialDockController.isolatedPreviewFixture(applications:[descriptor])
        defer{controller.stop()}
        controller.fixtureSetAttentionIdentities([pid:actualIdentity])
        controller.fixtureCommitPreview(.init(windows:[],blockedDisplays:[],supplementalApps:[:],
            activeSpaceIDs:[id:originalSpace],authoritativeSpace:true,desktopOrder:[id:desktop.ordinaryIDs],unlistedEvidence:.init()))
        func read() async -> Bool {
            let result:[pid_t:SpatialDockProcessIdentity]=await withCheckedContinuation { continuation in
                reader.sample([pid:actualIdentity]){continuation.resume(returning:$0)}
            }
            controller.fixtureAcceptAttention(result)
            return result[pid]==actualIdentity
        }
        func waitFor(_ expected:Bool,timeout:Double=2) async throws -> Bool {
            let end=ProcessInfo.processInfo.systemUptime+timeout
            repeat {
                if await read()==expected {return true}
                try await Task.sleep(nanoseconds:75_000_000)
            } while ProcessInfo.processInfo.systemUptime<end
            return false
        }
        let baseline=await read()
        XCTAssertFalse(baseline)
        XCTAssertFalse(controller.fixturePreviewState(display:id,pid:pid).ids.contains(.process(pid)))
        try command("info")
        let infoStart=try await waitFor(true)
        XCTAssertTrue(infoStart)
        XCTAssertTrue(controller.fixturePreviewState(display:id,pid:pid).ids.contains(.process(pid)))
        let motion=controller.fixturePreviewBar(display:id)?.attentionTileForTesting(.process(pid))
        XCTAssertEqual(motion?.1,!FinderMotion.shouldReduceMotion)
        // Simulate a confirmed desktop retarget in the isolated controller;
        // actual user Space is never moved. A reused attention tile must
        // continue the same animation rather than rearming the request.
        if let other=desktop.ordinaryIDs.first(where:{$0 != originalSpace}) {
            controller.fixtureBeginPreview(destination:[id:other])
            controller.fixtureCommitPreview(.init(windows:[],blockedDisplays:[],supplementalApps:[:],
                activeSpaceIDs:[id:other],authoritativeSpace:true,desktopOrder:[id:desktop.ordinaryIDs],unlistedEvidence:.init()))
            XCTAssertEqual(controller.fixturePreviewState(display:id,pid:pid).confirmed,other)
            let after=controller.fixturePreviewBar(display:id)?.attentionTileForTesting(.process(pid))
            XCTAssertEqual(after?.0,motion?.0)
            XCTAssertEqual(after?.3,motion?.3)
            print("ATTENTION_LIVE simulatedGenerationRetarget sameTile=\(after?.0==motion?.0) sameBounce=\(after?.3==motion?.3)")
        }
        let infoEnd=try await waitFor(false)
        XCTAssertTrue(infoEnd)
        XCTAssertFalse(controller.fixturePreviewState(display:id,pid:pid).ids.contains(.process(pid)))
        // Leave the fixture inactive for several seconds; do not replay the
        // informational animation when the native flag has fallen.
        for _ in 0..<10 {
            try await Task.sleep(nanoseconds:250_000_000)
            let replay=await read()
            XCTAssertFalse(replay)
            XCTAssertFalse(controller.fixturePreviewState(display:id,pid:pid).ids.contains(.process(pid)))
        }
        try command("critical")
        let persistent=try await waitFor(true)
        XCTAssertTrue(persistent)
        try await Task.sleep(nanoseconds:1_250_000_000)
        let stillActive=await read()
        XCTAssertTrue(stillActive)
        try command("cancel")
        let canceled=try await waitFor(false)
        XCTAssertTrue(canceled)
        XCTAssertFalse(controller.fixturePreviewState(display:id,pid:pid).ids.contains(.process(pid)))
        try command("info")
        let rearmed=try await waitFor(true)
        XCTAssertTrue(rearmed,"A fresh system request after cancellation is eligible again")
        let naturallyEndedAgain=try await waitFor(false)
        XCTAssertTrue(naturallyEndedAgain)
        let sameSpace=SpatialDockSpaceScope.topology(displays:[geometry])?.first?.currentID==originalSpace
        let sameFront=NSWorkspace.shared.frontmostApplication?.processIdentifier==originalFront
        print("ATTENTION_LIVE info=\(infoStart)/\(infoEnd) critical=\(persistent)/\(stillActive)/\(canceled) spaceUnchanged=\(sameSpace) focusUnchanged=\(sameFront)")
        XCTAssertTrue(sameSpace)
        XCTAssertTrue(sameFront)
    }
}
#endif

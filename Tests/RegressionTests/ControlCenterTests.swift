import AppKit
import QuartzCore
import XCTest
@testable import FinderX

final class ControlCenterTests: XCTestCase {
    func testPhysicalNotchAndExternalPlacementRespectDisplayBounds() throws {
        let screen = CGRect(x:-1728,y:600,width:1728,height:1117)
        let left = CGRect(x:screen.minX,y:screen.maxY-32,width:771,height:32)
        let right = CGRect(x:screen.minX+956,y:screen.maxY-32,width:772,height:32)
        let notch = try XCTUnwrap(IslandNotchGeometry(frame:screen,safeTop:32,left:left,right:right))
        let visible = CGRect(x:screen.minX,y:screen.minY+60,width:screen.width,height:screen.height-92)
        let camera = ControlCenterPlacement.notchRect(screen:screen,notch:notch)
        XCTAssertEqual(camera.minX,left.maxX); XCTAssertEqual(camera.maxX,right.minX)
        let f = ControlCenterPlacement.frame(screen:screen,visible:visible,size:CGSize(width:380,height:295),notch:notch,anchor:nil)
        XCTAssertEqual(f.maxY,camera.minY); XCTAssertEqual(f.midX,camera.midX)
        XCTAssertTrue(visible.contains(f))
        let ext = CGRect(x:0,y:-1080,width:1920,height:1080), extVisible = ext.insetBy(dx:0,dy:30)
        for x in [ext.minX,ext.midX,ext.maxX] {
            let anchor = CGRect(x:x-10,y:extVisible.maxY,width:20,height:24)
            let card = ControlCenterPlacement.frame(screen:ext,visible:extVisible,size:CGSize(width:380,height:400),notch:nil,anchor:anchor)
            XCTAssertTrue(extVisible.contains(card)); XCTAssertEqual(card.maxY,anchor.minY)
        }
    }

    func testHoverDwellLeaveAndDragCancellationPolicy() {
        let target = CGRect(x:100,y:500,width:180,height:32), card = CGRect(x:0,y:200,width:380,height:300)
        let point = CGPoint(x:190,y:520)
        XCTAssertEqual(ControlCenterHoverPolicy.dwell,0.20)
        XCTAssertEqual(ControlCenterHoverPolicy.leaveGrace,0.24)
        for mask in 0..<16 {
            let enabled = mask&1 != 0, inactive = mask&2 != 0, blocked = mask&4 != 0, buttons = mask&8 != 0 ? 1 : 0
            XCTAssertEqual(ControlCenterHoverPolicy.mayOpen(enabled:enabled,inactive:inactive,blocked:blocked,buttons:buttons,target:target,point:point),mask == 1)
        }
        XCTAssertFalse(ControlCenterHoverPolicy.mayOpen(enabled:true,inactive:false,blocked:false,buttons:0,target:nil,point:point))
        for y in stride(from:520,through:240,by:-5) {
            XCTAssertTrue(ControlCenterHoverPolicy.keepsOpen(pinned:false,card:card,notch:target,point:CGPoint(x:190,y:y)))
        }
        XCTAssertFalse(ControlCenterHoverPolicy.keepsOpen(pinned:false,card:card,notch:target,point:CGPoint(x:800,y:400)))
        XCTAssertTrue(ControlCenterHoverPolicy.keepsOpen(pinned:true,card:card,notch:target,point:CGPoint(x:800,y:400)))
    }

    func testDDCLuminanceRequestEncodingAndMalformedResponse() {
        XCTAssertEqual(DisplayBrightnessService.packet(value:nil),[0x82,0x01,0x10,0xac])
        XCTAssertEqual(DisplayBrightnessService.packet(value:75),[0x84,0x03,0x10,0,75,0xe3])
        func reply(max: UInt16, cur: UInt16, code: UInt8 = 0x10, status: UInt8 = 0) -> [UInt8] {
            let p: [UInt8] = [0x6e,0x88,0x02,status,code,0,UInt8(max>>8),UInt8(max&255),UInt8(cur>>8),UInt8(cur&255)]
            return p+[p.reduce(0x50,^)]
        }
        let normal = reply(max:100,cur:75)
        XCTAssertEqual(DisplayBrightnessService.parse(normal)?.current,75)
        XCTAssertEqual(DisplayBrightnessService.parse(normal)?.maximum,100)
        XCTAssertEqual(DisplayBrightnessService.parse(reply(max:250,cur:125))?.maximum,250)
        var alt = normal; alt[1] = 0x51
        XCTAssertEqual(DisplayBrightnessService.parse(alt)?.current,75)
        XCTAssertNil(DisplayBrightnessService.parse(reply(max:0,cur:0)))
        XCTAssertNil(DisplayBrightnessService.parse(reply(max:100,cur:101)))
        XCTAssertNil(DisplayBrightnessService.parse(reply(max:100,cur:75,code:0x12)))
        XCTAssertNil(DisplayBrightnessService.parse(reply(max:100,cur:75,status:1)))
        XCTAssertNil(DisplayBrightnessService.parse([110,128,190,110,128,190,110,128,190,110,128]))
        var invalid = normal; invalid[10] ^= 1
        XCTAssertNil(DisplayBrightnessService.parse(invalid))
    }
    func testDistinctDDCPortsAndNoWritesForStaleUnsupportedOrInvalidDisplay() {
        let first = DisplayBrightnessService.port(framebufferPath:"IOService:/test/dispext0@0/IOMobileFramebufferShim")
        let second = DisplayBrightnessService.port(framebufferPath:"IOService:/test/dispext1@0/IOMobileFramebufferShim")
        XCTAssertEqual(first,"dispext0"); XCTAssertEqual(second,"dispext1")
        XCTAssertTrue(DisplayBrightnessService.matches(port:first!,proxyPath:"IOService:/test/dispext0:dcpav-service-epic:0/DCPAVServiceProxy"))
        XCTAssertFalse(DisplayBrightnessService.matches(port:first!,proxyPath:"IOService:/test/dispext01:dcpav-service-epic:0/DCPAVServiceProxy"))
        XCTAssertFalse(DisplayBrightnessService.matches(port:first!,proxyPath:"IOService:/test/dispext1:dcpav-service-epic:0/DCPAVServiceProxy"))
        let d = DisplayBrightnessService.Display(id:99,name:"Fixture",identity:"a",builtIn:false,level:0.75,route:.ddc(21,"fixture"))
        let unsupported = DisplayBrightnessService.Display(id:100,name:"Fixture",identity:"b",builtIn:false,level:nil,route:nil)
        XCTAssertNil(DisplayBrightnessService.authorizedLevel(d,liveIdentity:"b",requested:0.5))
        XCTAssertNil(DisplayBrightnessService.authorizedLevel(d,liveIdentity:nil,requested:0.5))
        XCTAssertNil(DisplayBrightnessService.authorizedLevel(d,liveIdentity:"a",requested:.nan))
        XCTAssertNil(DisplayBrightnessService.authorizedLevel(unsupported,liveIdentity:"b",requested:0.5))
        XCTAssertEqual(DisplayBrightnessService.authorizedLevel(d,liveIdentity:"a",requested:0),0)
        XCTAssertEqual(DisplayBrightnessService.authorizedLevel(d,liveIdentity:"a",requested:-1),0)
        let native = DisplayBrightnessService.Display(id:101,name:"Native",identity:"c",builtIn:true,level:0.5,route:.native)
        XCTAssertEqual(DisplayBrightnessService.authorizedLevel(native,liveIdentity:"c",requested:0),0.01)
        XCTAssertEqual(DisplayBrightnessService.ddcTarget(level:0,maximum:100),0)
        XCTAssertEqual(DisplayBrightnessService.ddcTarget(level:0,maximum:250),0)
        XCTAssertEqual(DisplayBrightnessService.ddcTarget(level:0.5,maximum:250),125)
        XCTAssertEqual(DisplayBrightnessService.ddcTarget(level:1,maximum:250),250)
        XCTAssertEqual(DisplayBrightnessService.authorizedLevel(d,liveIdentity:"a",requested:2),1)
        XCTAssertEqual(DisplayBrightnessService.authorizedLevel(d,liveIdentity:"a",requested:0.5),0.5)
        let lease = DisplayBrightnessService.WriteLease()
        XCTAssertEqual(DisplayBrightnessService.authorizedLevel(d,liveIdentity:"a",requested:0.5,topology:0,lease:lease),0.5)
        XCTAssertNil(DisplayBrightnessService.authorizedLevel(d,liveIdentity:"a",requested:0.5,topology:1,lease:lease))
        lease.cancel()
        XCTAssertNil(DisplayBrightnessService.authorizedLevel(d,liveIdentity:"a",requested:0.5,topology:0,lease:lease))
    }

    @MainActor
    func testControlCenterDoesNotDiscardOngoingHUDProgress() {
        let hud = DynamicIslandHUD.motionFixture()
        defer { hud.setControlCenterPresented(false,restore:false); hud.dismissMotionFixture() }
        hud.setControlCenterPresented(true)
        hud.presentNotchProgressFixture(fraction:0.42)
        XCTAssertEqual(hud.motionFixtureProgressID,"fixture")
        XCTAssertNil(hud.motionFixturePanel)
        hud.presentMeterMotionFixture(level:0.5)
        XCTAssertEqual(hud.motionFixtureProgressID,"fixture")
        XCTAssertNil(hud.motionFixturePanel)
        hud.finishProgress(id:"fixture",symbol:"checkmark",title:"Finished",allTransfersFinished:true)
        XCTAssertNil(hud.motionFixtureProgressID)
        XCTAssertNil(hud.motionFixturePanel)
        hud.setControlCenterPresented(false,restore:false)
        XCTAssertNil(hud.motionFixturePanel)
    }

    @MainActor
    func testControlCenterNativeContentLayoutAndRecovery() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let builtIn = DisplayBrightnessService.Display(id:1,name:"Built-in Retina Display",identity:"one",builtIn:true,level:1,route:.native)
        let ext = DisplayBrightnessService.Display(id:2,name:"External Display",identity:"two",builtIn:false,level:0.75,route:.ddc(2,"port"))
        let unavailable = DisplayBrightnessService.Display(id:3,name:"Unsupported Monitor",identity:"three",builtIn:false,level:nil,route:nil)
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        for appearance in [NSAppearance.Name.aqua,.darkAqua] {
            let c = FinderXControlCenter()
            let p = try XCTUnwrap(c.presentFixture(screen:screen,notch:nil,appearance:NSAppearance(named:appearance),displays:[builtIn,ext,unavailable]))
            p.contentView?.layoutSubtreeIfNeeded()
            let root = try XCTUnwrap(c.fixtureContent)
            let sliders = all(root).compactMap { $0 as? NSSlider }
            XCTAssertEqual(sliders.count,2)
            XCTAssertEqual(sliders.map(\.doubleValue),[1,0.75])
            for slider in sliders {
                XCTAssertGreaterThanOrEqual(slider.bounds.width,76)
                XCTAssertTrue(root.bounds.insetBy(dx:-1,dy:-1).contains(slider.convert(slider.bounds,to:root)))
            }
            let strings = all(root).compactMap { ($0 as? NSTextField)?.stringValue }
            XCTAssertTrue(strings.contains("100%")); XCTAssertTrue(strings.contains("75%"))
            XCTAssertTrue(strings.contains(L("硬件调节不可用","Hardware control unavailable")))
            XCTAssertGreaterThanOrEqual(p.frame.height,root.fittingSize.height+22)
            XCTAssertLessThanOrEqual(p.frame.width,380)
            #if DEBUG
            let glass = try XCTUnwrap(c.fixtureSurface)
            XCTAssertTrue(glass.testUsesDockGlass)
            XCTAssertTrue(glass.testForegroundSeparateFromNativeGlass)
            if #available(macOS 26,*), NSClassFromString("NSGlassEffectView") != nil { XCTAssertEqual(glass.testNativeStyle,0) }
            #endif
            if let directory = ProcessInfo.processInfo.environment["FINDERX_CONTROL_CAPTURE_DIR"], CGPreflightScreenCaptureAccess(),
               screen.frame.origin == .zero {
                let under = NSPanel(contentRect:p.frame.insetBy(dx:-12,dy:-8),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
                under.isReleasedWhenClosed = false; under.hidesOnDeactivate = false; under.hasShadow = false
                under.ignoresMouseEvents = true; under.level = NSWindow.Level(rawValue:NSWindow.Level.statusBar.rawValue-1)
                under.collectionBehavior = [.canJoinAllSpaces,.stationary]
                let backdrop = NSView(); backdrop.wantsLayer = true; under.contentView = backdrop
                // Only capture the owned card over a controlled, synthetic
                // backdrop. No user windows or wallpaper in these images.
                defer { under.orderOut(nil); under.close() }
                for (name,color) in [("bright",NSColor(srgbRed:0.82,green:0.88,blue:0.95,alpha:1)),
                                     ("dark",NSColor(srgbRed:0.10,green:0.14,blue:0.21,alpha:1))] {
                    backdrop.layer?.backgroundColor = color.cgColor
                    under.orderFrontRegardless(); p.orderFrontRegardless()
                    RunLoop.main.run(until:Date().addingTimeInterval(0.35))
                    // Window ID only: a desktop switch during the fixture
                    // must never capture content belonging to the user.
                    let task = Process(); task.executableURL = URL(fileURLWithPath:"/usr/sbin/screencapture")
                    task.arguments = ["-x","-o","-l","\(p.windowNumber)","\(directory)/control-\(appearance.rawValue)-\(name).png"]
                    try task.run(); task.waitUntilExit(); XCTAssertEqual(task.terminationStatus,0)
                }
            }
            c.close(); XCTAssertFalse(p.isVisible)
            let reopened = try XCTUnwrap(c.presentFixture(screen:screen,notch:nil,appearance:NSAppearance(named:appearance),displays:[ext]))
            XCTAssertEqual(all(try XCTUnwrap(c.fixtureContent)).compactMap { $0 as? NSSlider }.count,1)
            c.close(); XCTAssertFalse(reopened.isVisible)
        }
    }
    @MainActor
    func testManyDisplaysAndMediaExpandWithoutClipping() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let c = FinderXControlCenter()
        let displays = (0..<8).map { DisplayBrightnessService.Display(id:UInt32($0+1),name:"Display \($0+1)",identity:"fixture-\($0)",builtIn:false,level:0.5,route:.native) }
        let p = try XCTUnwrap(c.presentFixture(screen:screen,notch:nil,appearance:nil,displays:displays))
        defer { c.close() }
        let root = try XCTUnwrap(c.fixtureContent)
        func all(_ v:NSView) -> [NSView] { [v]+v.subviews.flatMap(all) }
        XCTAssertEqual(all(root).compactMap{$0 as? NSSlider}.count,8)
        let scroll = try XCTUnwrap(all(root).compactMap{$0 as? NSScrollView}.first)
        XCTAssertLessThanOrEqual(scroll.frame.height,122.5)
        XCTAssertGreaterThan(scroll.documentView?.bounds.height ?? 0,scroll.bounds.height)
        let compact = p.frame.height
        let track = SpatialMediaTrack(source:.music,title:String(repeating:"Long title ",count:12),artist:"Synthetic artist",playing:true,duration:180,position:42,updatedAt:0)
        c.fixtureMedia(track)
        p.contentView?.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(p.frame.height,compact)
        XCTAssertLessThanOrEqual(p.frame.width,380)
        c.fixtureMedia(nil)
        XCTAssertEqual(p.frame.height,compact,accuracy:1)
    }

    @MainActor
    func testControlCenterMediaUsesSharedVinylAndRightAlignedControls() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let c = FinderXControlCenter()
        let displays = [
            DisplayBrightnessService.Display(id:1,name:"External display",identity:"a",builtIn:false,level:0.52,route:.ddc(1,"fixture")),
            DisplayBrightnessService.Display(id:2,name:"Built-in Retina Display",identity:"b",builtIn:true,level:0.78,route:.native)]
        let p = try XCTUnwrap(c.presentFixture(screen:screen,notch:nil,appearance:NSAppearance(named:.aqua),displays:displays))
        defer { c.close() }
        let track = SpatialMediaTrack(source:.qqMusic,title:"示例音乐 · 长标题也不会挤压按钮",artist:"示例艺术家",playing:true,duration:nil,position:nil,updatedAt:ProcessInfo.processInfo.systemUptime)
        c.fixtureMedia(track)
        p.contentView?.layoutSubtreeIfNeeded()
        func descendants(_ v:NSView) -> [NSView] { [v]+v.subviews.flatMap(descendants) }
        let root = try XCTUnwrap(c.fixtureContent)
        let pill = try XCTUnwrap(descendants(root).compactMap{$0 as? SpatialDockMediaPill}.first)
        XCTAssertEqual(pill.bounds.height,56,accuracy:0.5)
        XCTAssertGreaterThan(pill.bounds.width,300)
        let buttons = pill.subviews.compactMap{$0 as? NSButton}.sorted{$0.frame.minX<$1.frame.minX}
        XCTAssertEqual(buttons.count,3)
        XCTAssertGreaterThan(buttons[0].frame.minX,pill.bounds.width-110)
        XCTAssertEqual(buttons[2].frame.maxX,pill.bounds.width-10,accuracy:0.5)
        XCTAssertEqual(buttons[1].frame.width,32)
        for i in 1..<buttons.count { XCTAssertGreaterThanOrEqual(buttons[i].frame.minX-buttons[i-1].frame.maxX,4) }
        let labels = descendants(pill).compactMap{$0 as? NSTextField}
        for label in labels {
            let frame=label.convert(label.bounds,to:pill)
            XCTAssertLessThanOrEqual(frame.maxX,buttons[0].frame.minX-4)
        }
        XCTAssertEqual(pill.toolTip,"\(track.title)\n\(track.artist)")
        XCTAssertTrue(pill.layer?.sublayers?.contains{ ($0 as? CAGradientLayer)?.type == .conic && !$0.isHidden } == true)
        let paused=track.settingPlayback(false,at:ProcessInfo.processInfo.systemUptime)
        c.fixtureMedia(paused)
        XCTAssertTrue(descendants(root).compactMap{$0 as? SpatialDockMediaPill}.first === pill)
        if let directory=ProcessInfo.processInfo.environment["FINDERX_CONTROL_MUSIC_CAPTURE_DIR"],CGPreflightScreenCaptureAccess() {
            p.orderFrontRegardless()
            RunLoop.main.run(until:Date().addingTimeInterval(0.25))
            let task=Process();task.executableURL=URL(fileURLWithPath:"/usr/sbin/screencapture")
            task.arguments=["-x","-o","-l","\(p.windowNumber)","\(directory)/control-music.png"]
            try task.run();task.waitUntilExit();XCTAssertEqual(task.terminationStatus,0)
        }
        c.fixtureMedia(nil)
        XCTAssertTrue(descendants(root).compactMap{$0 as? SpatialDockMediaPill}.isEmpty)
        XCTAssertNil(pill.superview)
    }
    func testDeepDimmingMappingIsContinuousAndRequiresHardwareMinimum() throws {
        let b=DisplayDeepDimmingPolicy.boundary
        for x in stride(from:0.0,through:1.0,by:0.01) {
            let p=try XCTUnwrap(DisplayDeepDimmingPolicy.plan(x,enabled:true))
            XCTAssertGreaterThanOrEqual(p.hardware,0)
            XCTAssertLessThanOrEqual(p.hardware,1)
            XCTAssertLessThanOrEqual(p.shade,0.88)
            XCTAssertEqual(DisplayDeepDimmingPolicy.slider(hardware:p.hardware,shade:p.shade,enabled:true),x,accuracy:0.00001)
            if x<b { XCTAssertEqual(p.hardware,0) } else { XCTAssertEqual(p.shade,0) }
        }
        XCTAssertEqual(DisplayDeepDimmingPolicy.plan(0,enabled:false)?.shade,0)
        XCTAssertEqual(DisplayDeepDimmingPolicy.plan(0,enabled:true)?.shade,0.88)
        XCTAssertEqual(DisplayDeepDimmingPolicy.plan(b,enabled:true)?.shade,0)
        XCTAssertEqual(DisplayDeepDimmingPolicy.validShade(0.88,hardware:0.2),0)
        XCTAssertEqual(DisplayDeepDimmingPolicy.validShade(0.88,hardware:0.01),0.88)
        XCTAssertEqual(DisplayDeepDimmingPolicy.validShade(1,hardware:0),0.88)
        XCTAssertNil(DisplayDeepDimmingPolicy.plan(.nan,enabled:true))
        let external=DisplayBrightnessService.Display(id:1,name:"fixture",identity:"a",builtIn:false,level:0,route:.ddc(1,"a"))
        let builtin=DisplayBrightnessService.Display(id:2,name:"fixture",identity:"b",builtIn:true,level:0.5,route:.native)
        let unsupported=DisplayBrightnessService.Display(id:3,name:"fixture",identity:"c",builtIn:false,level:nil,route:nil)
        XCTAssertTrue(DisplayDeepDimmingPolicy.supports(external))
        XCTAssertFalse(DisplayDeepDimmingPolicy.supports(builtin))
        XCTAssertFalse(DisplayDeepDimmingPolicy.supports(unsupported))
    }
    func testDeepDimmingGateCoalescesDragAndRejectsStaleOrFailedReadbacks() throws {
        let d = DisplayBrightnessService.Display(id: 1, name: "External", identity: "A", builtIn: false, level: 0.6, route: .ddc(1, "A"), topology: 1)
        let changed = DisplayBrightnessService.Display(id: 1, name: "External", identity: "A", builtIn: false, level: 0.6, route: .ddc(1, "A"), topology: 2)
        let other = DisplayBrightnessService.Display(id: 2, name: "External", identity: "B", builtIn: false, level: 0.6, route: .ddc(2, "B"), topology: 1)
        func plan(_ value: Double) -> DisplayDeepDimmingPolicy.Plan { DisplayDeepDimmingPolicy.plan(value, enabled: true)! }
        var gate = DisplayDeepDimmingGate()
        guard case .verify(let first) = gate.update(d, plan: plan(0.10), final: false) else { return XCTFail("Expected initial verification") }
        for i in 0..<500 {
            XCTAssertEqual(gate.update(d, plan: plan(Double(i % 14) / 100), final: false), .waiting)
        }
        XCTAssertEqual(gate.update(d, plan: plan(0.03), final: true), .waiting)
        let verified = try XCTUnwrap(gate.finish(d, ticket: first, readback: 0))
        XCTAssertEqual(verified.shade, plan(0.03).shade, accuracy: 0.00001)
        XCTAssertTrue(verified.final)
        for i in 0..<500 {
            XCTAssertEqual(gate.update(d, plan: plan(Double(i % 14) / 100), final: false), .apply(0))
        }
        XCTAssertEqual(gate.update(d, plan: plan(0.6), final: false), .hardware)
        XCTAssertNil(gate.finish(d, ticket: first, readback: 0))
        guard case .verify(let second) = gate.update(d, plan: plan(0.03), final: false),
              case .verify(let independent) = gate.update(other, plan: plan(0.03), final: true) else { return XCTFail("Expected independent verification") }
        let failed = try XCTUnwrap(gate.finish(d, ticket: second, readback: 0.4))
        XCTAssertEqual(failed.shade, 0)
        XCTAssertFalse(failed.final)
        for _ in 0..<50 { XCTAssertEqual(gate.update(d, plan: plan(0.01), final: false), .waiting) }
        guard case .verify(let retry) = gate.update(d, plan: plan(0.01), final: true) else { return XCTFail("Expected bounded retry on release") }
        let timeout = try XCTUnwrap(gate.finish(d, ticket: retry, readback: nil))
        XCTAssertNil(timeout.hardware)
        XCTAssertEqual(timeout.shade, 0)
        XCTAssertTrue(timeout.final)
        XCTAssertGreaterThan(try XCTUnwrap(gate.finish(other, ticket: independent, readback: 0.01)).shade, 0)
        guard case .verify(let old) = gate.update(d, plan: plan(0.01), final: true),
              case .verify(let fresh) = gate.update(changed, plan: plan(0.01), final: true) else { return XCTFail("Topology change must invalidate proof") }
        XCTAssertNil(gate.finish(d, ticket: old, readback: 0))
        gate.clearAll()
        XCTAssertNil(gate.finish(changed, ticket: fresh, readback: 0))
        gate.restoreExistingShade(d, hardware: 0.3, shade: 0.4)
        guard case .verify = gate.update(d, plan: plan(0.01), final: true) else { return XCTFail("Above-floor snapshot is not proof") }
        gate.clearAll()
        gate.restoreExistingShade(d, hardware: 0, shade: 0.4)
        XCTAssertEqual(gate.update(d, plan: plan(0.01), final: true), .apply(0))
    }

    @MainActor
    func testDeepDimmingRealSliderRequiresReadbackAndRecoversWithoutExtraWrites() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let d = DisplayBrightnessService.Display(id: 1, name: "External", identity: "A", builtIn: false, level: 0.6, route: .ddc(1, "A"), topology: 1)
        typealias Completion = FinderXControlCenter.BrightnessFixtureIO.Completion
        var writes: [(level: Double, verify: Bool, complete: Completion)] = []
        var applied: [(Double, Double)] = []
        var cleared = 0
        var reads = 0
        var current = true
        let io = FinderXControlCenter.BrightnessFixtureIO(
            write: { _, level, verify, complete in writes.append((level, verify, complete)) },
            read: { reads += 1; return [d] },
            applyShade: { _, hardware, shade in applied.append((hardware, shade)); return shade },
            clearShade: { _ in cleared += 1 },
            isCurrent: { _ in current }
        )
        let c = FinderXControlCenter()
        _ = try XCTUnwrap(c.presentFixture(screen: screen, notch: nil, appearance: nil, displays: [d], brightnessIO: io))
        defer { c.close() }
        var slider = try XCTUnwrap(c.fixtureBrightnessSliders.first)
        func move(_ value: Double) {
            slider.doubleValue = value
            XCTAssertTrue(slider.sendAction(slider.action, to: slider.target))
        }
        move(0.10)
        move(0.08)
        move(0.03)
        XCTAssertEqual(writes.count, 1)
        XCTAssertTrue(writes[0].verify)
        XCTAssertEqual(writes[0].level, 0)
        XCTAssertTrue(applied.isEmpty)
        writes[0].complete(0)
        XCTAssertEqual(applied.count, 1)
        XCTAssertEqual(applied[0].0, 0)
        XCTAssertEqual(applied[0].1, DisplayDeepDimmingPolicy.plan(0.03, enabled: true)!.shade, accuracy: 0.00001)
        for i in 0..<100 { move(Double(i % 14) / 100) }
        XCTAssertEqual(writes.count, 1, "No hardware I/O while already in confirmed low range")
        XCTAssertEqual(applied.count, 101)
        let beforeExit = cleared
        move(0.55)
        XCTAssertGreaterThan(cleared, beforeExit)
        XCTAssertEqual(writes.count, 2)
        XCTAssertFalse(writes[1].verify)
        move(0.05)
        XCTAssertEqual(writes.count, 3)
        XCTAssertTrue(writes[2].verify)
        let beforeFailure = applied.count
        writes[1].complete(0.47) // Unverified, stale hardware callback.
        writes[2].complete(0.25) // Monitor did not reach its floor.
        XCTAssertEqual(applied.count, beforeFailure)
        XCTAssertEqual(slider.doubleValue, DisplayDeepDimmingPolicy.slider(hardware: 0.25, shade: 0, enabled: true), accuracy: 0.00001)
        move(0.05)
        XCTAssertEqual(writes.count, 4)
        writes[3].complete(nil)
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(applied.count, beforeFailure)
        slider = try XCTUnwrap(c.fixtureBrightnessSliders.first)
        move(0.05)
        XCTAssertEqual(writes.count, 5)
        move(0.6)
        XCTAssertEqual(writes.count, 6)
        writes[4].complete(0) // Leaving low range invalidates delayed confirmation.
        XCTAssertEqual(applied.count, beforeFailure)
        move(0.04)
        XCTAssertEqual(writes.count, 7)
        current = false
        writes[6].complete(0) // Disconnect / identity invalidation.
        XCTAssertEqual(applied.count, beforeFailure)
        XCTAssertEqual(reads, 2)
        current = true
        slider = try XCTUnwrap(c.fixtureBrightnessSliders.first)
        move(0.04)
        XCTAssertEqual(writes.count, 8)
        c.close()
        writes[7].complete(0) // Closed control center must not recreate a shade.
        XCTAssertEqual(applied.count, beforeFailure)
    }

    @MainActor
    func testDeepDimmingPanelNeverReceivesInputOrCoversRecoveryUI() {
        _ = NSApplication.shared
        let frame=CGRect(x:-800,y:200,width:800,height:600)
        let panel=DisplayDeepDimmingService.makePanel(frame:frame)
        defer { panel.close() }
        XCTAssertEqual(panel.frame,frame)
        XCTAssertTrue(panel.ignoresMouseEvents)
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertLessThan(panel.level.rawValue,NSWindow.Level.mainMenu.rawValue)
        XCTAssertTrue(panel.collectionBehavior.contains(.canJoinAllSpaces))
        XCTAssertTrue(panel.collectionBehavior.contains(.fullScreenAuxiliary))
        XCTAssertFalse(panel.isVisible)
        panel.alphaValue=CGFloat(DisplayDeepDimmingPolicy.maximumShade)
        XCTAssertEqual(panel.alphaValue,0.88,accuracy:0.01)
        // A fake disconnected identity must never create a real shade.
        let fake=DisplayBrightnessService.Display(id:UInt32.max,name:"fixture",identity:"unavailable",builtIn:false,level:0,route:.ddc(1,"a"))
        let service=DisplayDeepDimmingService()
        XCTAssertEqual(service.apply(fake,hardware:0,shade:0.88),0)
        service.clearAll()
        XCTAssertEqual(service.shade(for:fake),0)
        // Live WindowServer QA is opt-in and confined to our own tiny
        // synthetic window, never a real display's full brightness/shade.
        if ProcessInfo.processInfo.environment["FINDERX_DEEP_DIM_NATIVE_QA"] == "1",
           let screen=NSScreen.screens.first {
            let crop=CGRect(x:screen.visibleFrame.midX-40,y:screen.visibleFrame.midY-40,width:80,height:80)
            let base=NSPanel(contentRect:crop,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            base.backgroundColor = .white; base.isReleasedWhenClosed=false
            base.level=NSWindow.Level(rawValue:NSWindow.Level.mainMenu.rawValue-2)
            base.ignoresMouseEvents=true
            let shade=DisplayDeepDimmingService.makePanel(frame:crop)
            shade.alphaValue=0.5
            defer { shade.orderOut(nil);shade.close();base.orderOut(nil);base.close() }
            let front=NSWorkspace.shared.frontmostApplication?.processIdentifier
            base.orderFrontRegardless(); shade.orderFrontRegardless()
            RunLoop.main.run(until:Date().addingTimeInterval(0.12))
            let info=CGWindowListCopyWindowInfo(.optionIncludingWindow,CGWindowID(shade.windowNumber)) as? [[String:Any]]
            XCTAssertTrue(shade.isVisible)
            XCTAssertTrue((info?.first?[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue == true)
            XCTAssertEqual((info?.first?[kCGWindowLayer as String] as? NSNumber)?.intValue,shade.level.rawValue)
            XCTAssertEqual((info?.first?[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? -1,0.5,accuracy:0.02)
            XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier,front)
            shade.orderOut(nil)
            XCTAssertFalse(shade.isVisible)
        }
    }
    @MainActor
    func testNotchPeekUsesActivityOnlyBodyAndSinglePhysicalSilhouette() throws {
        _ = NSApplication.shared
        let view=IslandPeekContentView(frame:CGRect(x:0,y:0,width:256,height:52))
        view.update(track:nil,usage:.init(cpu:35,memory:62,gpu:19))
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.subviews.compactMap{$0 as? SpatialDockResourceRingsView}.count,1)
        let launcher=try XCTUnwrap(view.subviews.compactMap{$0 as? NSButton}.first)
        XCTAssertTrue(view.bounds.contains(launcher.frame))
        var opened=0;view.onOpenControls={opened+=1};launcher.performClick(nil);XCTAssertEqual(opened,1)
        let track=SpatialMediaTrack(source:.qqMusic,title:"示例音乐",artist:"示例艺术家",playing:true,duration:nil,position:nil,updatedAt:ProcessInfo.processInfo.systemUptime)
        view.frame.size=CGSize(width:292,height:58)
        view.update(track:track,usage:.init())
        view.layoutSubtreeIfNeeded()
        let player=try XCTUnwrap(view.subviews.compactMap{$0 as? SpatialDockMediaPill}.first)
        XCTAssertTrue(view.bounds.contains(player.frame))
        XCTAssertEqual(player.layer?.backgroundColor?.alpha,0)
        XCTAssertEqual(player.layer?.borderColor?.alpha,0)
        XCTAssertTrue(launcher.isHidden)
        view.releaseMedia();XCTAssertNil(player.superview)
        guard let dir=ProcessInfo.processInfo.environment["FINDERX_NOTCH_PEEK_CAPTURE_DIR"],
              let screen=NSScreen.screens.first(where:{
                IslandNotchGeometry(frame:$0.frame,safeTop:$0.safeAreaInsets.top,left:$0.auxiliaryTopLeftArea,right:$0.auxiliaryTopRightArea) != nil
              }) else {return}
        let geometry=try XCTUnwrap(IslandNotchGeometry(frame:screen.frame,safeTop:screen.safeAreaInsets.top,left:screen.auxiliaryTopLeftArea,right:screen.auxiliaryTopRightArea))
        let hud=DynamicIslandHUD.motionFixture()
        defer { hud.dismissMotionFixture() }
        let front=NSWorkspace.shared.frontmostApplication?.processIdentifier
        func wait(_ sec:Double=0.36){RunLoop.main.run(until:Date().addingTimeInterval(sec))}
        func capture(_ panel:NSPanel,_ name:String) throws {
            guard CGPreflightScreenCaptureAccess() else{return}
            let task=Process();task.executableURL=URL(fileURLWithPath:"/usr/sbin/screencapture")
            task.arguments=["-x","-o","-l","\(panel.windowNumber)","\(dir)/\(name).png"]
            try task.run();task.waitUntilExit();XCTAssertEqual(task.terminationStatus,0)
        }
        hud.presentNotchPeekFixture(screen:screen,track:track,expanded:false);wait()
        let panel=try XCTUnwrap(hud.motionFixturePanel)
        let windowID=panel.windowNumber
        XCTAssertEqual(panel.frame.maxY,screen.frame.maxY,accuracy:0.5)
        XCTAssertEqual(panel.frame.height,geometry.height,accuracy:1)
        XCTAssertEqual((hud.motionFixtureHeader as? IslandNotchHeaderView)?.fixtureVisibleShoulderSymbols,2)
        try capture(panel,"notch-compact")
        hud.presentNotchPeekFixture(screen:screen,track:track,expanded:true);wait()
        XCTAssertEqual(panel.windowNumber,windowID)
        XCTAssertEqual(panel.frame.maxY,screen.frame.maxY,accuracy:0.5)
        XCTAssertEqual(panel.frame.height,geometry.height+58,accuracy:1)
        XCTAssertFalse(hud.motionFixtureUsesDockGlass)
        let header=try XCTUnwrap(hud.motionFixtureHeader as? IslandNotchHeaderView)
        let path=try XCTUnwrap(header.fixtureSilhouette)
        for y in [57.0,58,59]{XCTAssertTrue(path.contains(CGPoint(x:panel.frame.width/2,y:y)))}
        try capture(panel,"notch-music")
        hud.presentNotchPeekFixture(screen:screen,track:nil,expanded:true);wait()
        XCTAssertEqual(panel.windowNumber,windowID)
        XCTAssertEqual(panel.frame.height,geometry.height+52,accuracy:1)
        try capture(panel,"notch-status")
        XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier,front)
        // Exercise the real dwell/leave state machine with screen-space
        // coordinates, without moving or clicking the user's pointer.
        let inside=CGPoint(x:geometry.center,y:screen.frame.maxY-geometry.height/2)
        let outside=CGPoint(x:screen.frame.minX+10,y:screen.frame.midY)
        hud.updateNotchPeekPointer(inside)
        hud.updateNotchPeekPointer(outside);wait(0.28)
        hud.updateNotchPeekPointer(inside);wait(0.40)
        XCTAssertTrue(panel.isVisible)
        XCTAssertEqual(panel.frame.height,geometry.height+52,accuracy:1)
        hud.updateNotchPeekPointer(outside);wait(0.70)
        XCTAssertFalse(panel.isVisible)
    }
    @MainActor
    func testNotchMusicHoverFoldRetainsActivityAndStopsHiddenMotion() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_NOTCH_QA"] == "1" else {
            throw XCTSkip("Opt-in nonactivating physical notch fixture")
        }
        _ = NSApplication.shared
        guard !IslandPresentationPolicy.supportsNativeIsland(model:IslandPresentationPolicy.hardwareModel),
              let screen=NSScreen.screens.first(where:{
                IslandNotchGeometry(frame:$0.frame,safeTop:$0.safeAreaInsets.top,left:$0.auxiliaryTopLeftArea,right:$0.auxiliaryTopRightArea) != nil
              }) else { throw XCTSkip("Requires physical compatibility notch") }
        let geometry=try XCTUnwrap(IslandNotchGeometry(frame:screen.frame,safeTop:screen.safeAreaInsets.top,
            left:screen.auxiliaryTopLeftArea,right:screen.auxiliaryTopRightArea))
        let hud=DynamicIslandHUD.motionFixture()
        defer { hud.dismissMotionFixture() }
        func track(_ title:String,playing:Bool=true)->SpatialMediaTrack {
            SpatialMediaTrack(source:.qqMusic,title:title,artist:"Synthetic artist",playing:playing,
                              duration:180,position:12,updatedAt:ProcessInfo.processInfo.systemUptime)
        }
        func wait(_ sec:Double){RunLoop.main.run(until:Date().addingTimeInterval(sec))}
        // Coverage of actual animation completion, not a tight timer
        // expectation on the user's busy WindowServer.
        func settle(_ condition: @autoclosure () -> Bool) {
            let deadline=Date().addingTimeInterval(3)
            while !condition(),Date()<deadline {wait(0.04)}
        }
        let inside=CGPoint(x:geometry.center,y:screen.frame.maxY-geometry.height/2)
        let outside=CGPoint(x:screen.frame.minX+10,y:screen.frame.midY)
        hud.presentNotchPeekFixture(screen:screen,track:track("Track A"),expanded:true)
        let panel=try XCTUnwrap(hud.motionFixturePanel)
        let header=try XCTUnwrap(hud.motionFixtureHeader as? IslandNotchHeaderView)
        let windowID=panel.windowNumber
        XCTAssertEqual(header.fixtureAnimatingMediaBars,0)
        hud.updateNotchPeekPointer(outside);wait(1.55)
        XCTAssertTrue(panel.isVisible)
        XCTAssertEqual(panel.windowNumber,windowID)
        XCTAssertEqual(panel.frame.height,geometry.height,accuracy:1)
        XCTAssertEqual(panel.frame.maxY,screen.frame.maxY,accuracy:1)
        XCTAssertTrue(header.fixtureVinylVisible)
        let regions=geometry.shoulders(in:header.bounds.width)
        XCTAssertTrue(regions.left.contains(header.fixtureVinylFrame))
        XCTAssertTrue(header.fixtureWaveFrames.allSatisfy{regions.right.contains($0)})
        XCTAssertEqual(header.fixtureMediaInk?.usingColorSpace(.sRGB),SpatialDockMediaPill.playbackAccent(for:.qqMusic).usingColorSpace(.sRGB))
        XCTAssertEqual(header.fixtureVisibleMediaBars,5)
        XCTAssertEqual(header.fixtureAnimatingMediaBars,FinderMotion.shouldReduceMotion ? 0:5)
        hud.updateNotchPeekTrackFixture(track("Track B"))
        XCTAssertTrue(header.toolTip?.contains("Track B") == true)
        XCTAssertEqual(header.fixtureAnimatingMediaBars,FinderMotion.shouldReduceMotion ? 0:5)
        hud.updateNotchPeekTrackFixture(track("Track B",playing:false))
        XCTAssertTrue(panel.isVisible)
        XCTAssertEqual(header.fixtureAnimatingMediaBars,0)
        XCTAssertEqual(header.fixtureVisibleMediaBars,0)
        hud.updateNotchPeekPointer(inside)
        settle(abs(panel.frame.height-(geometry.height+58))<1)
        XCTAssertEqual(panel.windowNumber,windowID)
        XCTAssertEqual(panel.frame.height,geometry.height+58,accuracy:1)
        hud.updateNotchPeekTrackFixture(track("Track C"));wait(0.05)
        XCTAssertEqual(header.fixtureAnimatingMediaBars,0)
        hud.updateNotchPeekPointer(outside)
        settle(abs(panel.frame.height-geometry.height)<1)
        XCTAssertEqual(panel.frame.height,geometry.height,accuracy:1)
        // A transient system HUD owns the same window and disables the
        // waveform. Track changes during it stay in cache, not on top.
        hud.presentMeterMotionFixture(level:0.42,duration:0.35)
        XCTAssertEqual(hud.motionFixtureMode,"meter")
        XCTAssertEqual(header.fixtureAnimatingMediaBars,0)
        hud.updateNotchPeekTrackFixture(track("New during volume"))
        XCTAssertEqual(hud.motionFixtureMode,"meter")
        settle(hud.motionFixtureMode=="peek")
        XCTAssertEqual(hud.motionFixtureMode,"peek")
        XCTAssertTrue(header.toolTip?.contains("New during volume") == true)
        XCTAssertEqual(panel.windowNumber,windowID)
        XCTAssertEqual(header.fixtureAnimatingMediaBars,FinderMotion.shouldReduceMotion ? 0:5)
        hud.updateNotchPeekTrackFixture(nil);wait(0.05)
        XCTAssertFalse(panel.isVisible)
        XCTAssertEqual(header.fixtureAnimatingMediaBars,0)

        // A real playing track can show briefly after fold even if the Dock
        // already owns music; it must not remain as a second idle component.
        hud.setDockMusicVisible(true)
        hud.presentNotchPeekFixture(screen:screen,track:track("Track D"),expanded:true)
        hud.updateNotchPeekPointer(outside);wait(0.55)
        XCTAssertTrue(panel.isVisible)
        XCTAssertEqual(header.fixtureAnimatingMediaBars,FinderMotion.shouldReduceMotion ? 0:5)
        wait(0.9)
        XCTAssertFalse(panel.isVisible)
        XCTAssertEqual(header.fixtureAnimatingMediaBars,0)
        hud.setDockMusicVisible(false)
        hud.presentNotchPeekFixture(screen:screen,track:track("Track E"),expanded:true)
        hud.updateNotchPeekPointer(outside);wait(0.65)
        XCTAssertTrue(panel.isVisible)
        hud.setDockMusicVisible(true)
        XCTAssertFalse(panel.isVisible)
        XCTAssertEqual(header.fixtureAnimatingMediaBars,0)
        XCTAssertFalse(panel.isKeyWindow)
    }

}

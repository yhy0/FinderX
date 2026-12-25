import AppKit
import QuartzCore
import CoreGraphics
import XCTest
@testable import FinderX

final class SpatialDockEdgeRenderingTests:XCTestCase {
    @MainActor
    func testDockMaterialIsIndependentFromAppAppearanceAndRestPaddingIsSymmetric() throws {
        _=NSApplication.shared
        let defaults=UserDefaults.standard,domain=UserDefaults.argumentDomain
        let original=defaults.volatileDomain(forName:domain)
        defer {defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(original,forName:domain)}
        let dock=FloatingGlassPillView(cornerRadius:20,systemDockMaterial:true)
        for (material,clarity) in [(AppBackgroundMaterial.solid,0.0),(.frostedGlass,0.25),(.liquidGlass,1.0)] {
            var values=original
            values[AppSettingsKey.backgroundMaterial.storageKey]=material.rawValue
            values[AppSettingsKey.glassTranslucency.storageKey]=clarity
            defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(values,forName:domain)
            dock.glassView.applyCurrentSettings()
            XCTAssertEqual(dock.glassView.resolvedMaterial,.liquidGlass)
            XCTAssertEqual(dock.glassView.resolvedClarity,1)
        }
        XCTAssertEqual(SpatialDockMagnification.iconBottom,SpatialDockMagnification.baseHeight-SpatialDockMagnification.iconBottom-SpatialDockMagnification.iconSide,accuracy:0.001)
        XCTAssertLessThanOrEqual(SpatialDockMagnification.dotBottom+4,SpatialDockMagnification.iconBottom-2)
    }

    /// Opt-in real WindowServer screenshot of an isolated white fixture. Only
    /// the controlled white backdrop and fixture Dock are captured; no user windows.
    @MainActor
    func testLiveWindowShadowEdgeComparison() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_DOCK_EDGE_QA"]=="1",
              CGPreflightScreenCaptureAccess() else{throw XCTSkip("Opt-in cropped native visual fixture")}
        _=NSApplication.shared
        guard let screen=NSScreen.main, NSScreen.screens.count==1 else{throw XCTSkip("Single display fixture")}
        let panel=SpatialDockPanel(displayID:try XCTUnwrap(SpatialDockController.displayID(screen)))
        let backdrop=NSPanel(contentRect:screen.frame.insetBy(dx:90,dy:120),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        backdrop.isReleasedWhenClosed=false
        backdrop.level=NSWindow.Level(rawValue:NSWindow.Level.floating.rawValue+3)
        backdrop.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.stationary]
        backdrop.backgroundColor = .white
        if ProcessInfo.processInfo.environment["FINDERX_DOCK_GLASS_QA"]=="1" {
            backdrop.contentView=DockOpticalTestBackdrop(frame:backdrop.contentView?.bounds ?? .zero)
        }
        backdrop.isOpaque=true;backdrop.hasShadow=false;backdrop.ignoresMouseEvents=true
        panel.panel.level=NSWindow.Level(rawValue:NSWindow.Level.floating.rawValue+4)
        panel.panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.stationary]
        panel.panel.appearance=NSAppearance(named:.aqua)
        defer{panel.close();backdrop.orderOut(nil);backdrop.close()}
        let paths=["/System/Applications/App Store.app","/System/Applications/System Settings.app",
                   "/System/Applications/Messages.app","/Applications/Google Chrome.app",
                   "/System/Applications/Utilities/Activity Monitor.app","/System/Applications/Notes.app"]
        let pins=paths.compactMap{SpatialDockPin.make(url:URL(fileURLWithPath:$0),kind:.application)}
        let rail=SpatialDockRailPolicy.compose(pins:pins,groups:[],applications:[],includeTrash:true)
        panel.renderRail(rail,media:nil,on:screen,icon:{ item in
            let image=item.pin.map{NSWorkspace.shared.icon(forFile:$0.path)} ?? NSImage(named:NSImage.trashEmptyName)
            return image.flatMap(SpatialDockIconRaster.image)
        })
        RunLoop.main.run(until:Date().addingTimeInterval(0.16))
        let tile=try XCTUnwrap(panel.bar.membershipFrames[pins[2].id])
        let point=panel.bar.convert(CGPoint(x:tile.midX,y:35),to:nil)
        let event=try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved,location:point,modifierFlags:[],timestamp:CACurrentMediaTime(),windowNumber:panel.panel.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0))
        panel.bar.mouseMoved(with:event)
        RunLoop.main.run(until:Date().addingTimeInterval(0.16))
        // No physical pointer warp; place the isolated fixture over a white card.
        panel.bar.hideHoverName()
        let f=panel.panel.frame
        panel.panel.setFrameOrigin(CGPoint(x:round(screen.frame.midX-f.width/2),y:round(screen.frame.midY-90)))
        backdrop.orderFrontRegardless();panel.panel.orderFrontRegardless()
        RunLoop.main.run(until:Date().addingTimeInterval(0.3))
        let capture=panel.panel.frame.insetBy(dx:-12,dy:-12)
        let region="\(Int(capture.minX)),\(Int(screen.frame.maxY-capture.maxY)),\(Int(capture.width)),\(Int(capture.height))"
        func screenshot(_ name:String) throws {
            let p=Process();p.executableURL=URL(fileURLWithPath:"/usr/sbin/screencapture")
            p.arguments=["-x","-R",region,"/tmp/finderx-edge-\(name).png"]
            try p.run();p.waitUntilExit();XCTAssertEqual(p.terminationStatus,0)
        }
        XCTAssertFalse(panel.panel.hasShadow)
        XCTAssertNil(panel.panel.contentView?.hitTest(CGPoint(x:2,y:2)), "The transparent shadow gutter must not be an icon hit target")
        XCTAssertEqual(panel.bar.frame.minX,SpatialDockPanel.shadowPadding,accuracy:0.5)
        RunLoop.main.run(until:Date().addingTimeInterval(0.22));try screenshot(ProcessInfo.processInfo.environment["FINDERX_DOCK_GLASS_QA"]=="1" ? "clear-glass-light" : "rail-shadow-final")
        panel.panel.appearance=NSAppearance(named:.darkAqua)
        RunLoop.main.run(until:Date().addingTimeInterval(0.25));try screenshot(ProcessInfo.processInfo.environment["FINDERX_DOCK_GLASS_QA"]=="1" ? "clear-glass-dark" : "rail-shadow-dark-final")
        print("SPATIAL_EDGE_QA region=\(region) scale=\(screen.backingScaleFactor)")
    }
}

private final class DockOpticalTestBackdrop:NSView {
    override func draw(_ dirtyRect:NSRect) {
        NSColor.systemTeal.withAlphaComponent(0.60).setFill();bounds.fill()
        let colors:[NSColor]=[.systemBrown,.systemBlue,.systemPurple,.systemPink,.systemTeal]
        let stripe=bounds.width/CGFloat(colors.count)
        for (i,color) in colors.enumerated() {
            color.withAlphaComponent(0.85).setFill()
            CGRect(x:CGFloat(i)*stripe,y:0,width:stripe,height:bounds.height).fill()
        }
        NSColor.white.withAlphaComponent(0.55).setFill()
        CGRect(x:0,y:bounds.midY-16,width:bounds.width,height:32).fill()
    }
}

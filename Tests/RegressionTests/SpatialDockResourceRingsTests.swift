import AppKit
import QuartzCore
import XCTest
@testable import FinderX

final class SpatialDockResourceRingsTests: XCTestCase {
    private func state(cpu: Double, memory: Double?, gpu: Double?, signal: SpatialDockPressurePolicy.Signal? = nil,
                       available: Bool = true) -> SpatialDockActivitySnapshot {
        SpatialDockPressurePresentation.snapshot(.init(cpuPercent: cpu,
            memoryPressure: signal == .memoryCritical ? .critical : signal == .memoryWarning ? .warning : .normal,
            thermalState: signal == .thermalCritical ? .critical : .nominal,
            cpuAvailable: available, memoryPercent: memory, gpuPercent: gpu),signal:signal)
    }

    @MainActor
    func testResourceRingsUseRealValuesStableGeometryContrastAndAccessibleClick() throws {
        _ = NSApplication.shared
        let pill = SpatialDockActivityPill(frame: .zero)
        defer { pill.releaseResources() }
        let ringView = try XCTUnwrap(pill.subviews.compactMap { $0 as? SpatialDockResourceRingsView }.first)
        var opens = 0; pill.onOpen = { opens += 1; return true }
        func layers(_ prefix:String) -> [CAShapeLayer] {
            (ringView.layer?.sublayers ?? []).compactMap { $0 as? CAShapeLayer }.filter { $0.name?.hasPrefix(prefix) == true }
        }
        let labels=ringView.subviews.compactMap { $0 as? NSTextField }
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            pill.appearance = NSAppearance(named:appearance)
            for width in [SpatialDockResourceRingsView.compactWidth, SpatialDockResourceRingsView.expandedWidth] {
                let expanded = width > SpatialDockResourceRingsView.compactWidth
                pill.place(baseCenter:width/2,center:width/2,width:width,immediate:true)
                pill.apply(state(cpu:96,memory:64,gpu:100,signal:.cpu),expanded:expanded)
                XCTAssertFalse(ringView.isHidden)
                XCTAssertTrue(pill.subviews.compactMap{$0 as? NSTextField}.allSatisfy(\.isHidden))
                XCTAssertEqual(labels.map(\.stringValue),["96%","CPU","64%","RAM","100%","GPU"])
                XCTAssertEqual(pill.frame.size,CGSize(width:width,height:44))
                XCTAssertTrue(pill.toolTip?.contains(SpatialDockPressurePolicy.Signal.cpu.detail) == true)
                let accessible=pill.accessibilityLabel() ?? ""
                XCTAssertTrue(accessible.contains("CPU 96%"))
                XCTAssertTrue(accessible.contains(L("内存 64%","Memory 64%")))
                XCTAssertTrue(accessible.contains("GPU 100%"))
                XCTAssertTrue(pill.accessibilityPerformPress())
                let tracks=layers("dock.resource.track."), arcs=layers("dock.resource.arc.")
                XCTAssertEqual(tracks.count,3);XCTAssertEqual(arcs.count,3)
                XCTAssertEqual(arcs.map(\.strokeEnd),[0.96,0.64,1])
                XCTAssertTrue(labels.allSatisfy { $0.isHidden == !expanded }, "Resting ring has no labels; hover reveals precise values")
                if expanded {
                    for label in labels {
                        XCTAssertGreaterThanOrEqual(label.frame.minY,0)
                        XCTAssertLessThanOrEqual(label.frame.maxY,44)
                        XCTAssertLessThanOrEqual(label.intrinsicContentSize.width,label.frame.width+0.5,"\(label.stringValue) fits")
                    }
                }
                let ringBounds=try arcs.map { try XCTUnwrap($0.path).boundingBoxOfPath }
                for b in ringBounds.dropFirst() {
                    XCTAssertEqual(b.midX,ringBounds[0].midX,accuracy:0.01)
                    XCTAssertEqual(b.midY,ringBounds[0].midY,accuracy:0.01)
                }
                XCTAssertGreaterThan(ringBounds[0].width,ringBounds[1].width)
                XCTAssertGreaterThan(ringBounds[1].width,ringBounds[2].width)
                let shell = try XCTUnwrap(pill.layer?.backgroundColor.flatMap(NSColor.init(cgColor:))?.usingColorSpace(.sRGB))
                let behind: CGFloat = appearance == .darkAqua ? 1 : 0
                let a = shell.alphaComponent
                let backdrop = (shell.redComponent*a+behind*(1-a),shell.greenComponent*a+behind*(1-a),shell.blueComponent*a+behind*(1-a))
                func luminance(_ r:CGFloat,_ g:CGFloat,_ b:CGFloat)->CGFloat {
                    func l(_ c:CGFloat)->CGFloat { c<=0.04045 ? c/12.92 : pow((c+0.055)/1.055,2.4) }
                    return 0.2126*l(r)+0.7152*l(g)+0.0722*l(b)
                }
                let bg=luminance(backdrop.0,backdrop.1,backdrop.2)
                let solid = shell.alphaComponent == 1
                for ink in arcs.compactMap({$0.strokeColor.flatMap(NSColor.init(cgColor:))}) {
                    let c=try XCTUnwrap(ink.usingColorSpace(.sRGB))
                    let fg=luminance(c.redComponent,c.greenComponent,c.blueComponent)
                    XCTAssertGreaterThanOrEqual((max(fg,bg)+0.05)/(min(fg,bg)+0.05),solid ? 4.5 : 3.5)
                }
                for ink in labels.compactMap(\.textColor) {
                    let c=try XCTUnwrap(ink.usingColorSpace(.sRGB))
                    let fg=luminance(c.redComponent,c.greenComponent,c.blueComponent)
                    XCTAssertGreaterThanOrEqual((max(fg,bg)+0.05)/(min(fg,bg)+0.05),4.5)
                }
                if expanded {
                    for i in 0..<3 {
                        let value = labels[i*2], caption = labels[i*2+1]
                        XCTAssertEqual(value.frame.midX,caption.frame.midX,accuracy:0.01)
                        XCTAssertGreaterThanOrEqual(caption.frame.minY-value.frame.maxY,1)
                        XCTAssertGreaterThanOrEqual(value.frame.minY,6)
                        XCTAssertGreaterThanOrEqual(44-caption.frame.maxY,7)
                        XCTAssertGreaterThanOrEqual(SpatialDockResourceRingsView.expandedWidth-value.frame.maxX,8)
                    }
                }
                let originalPaths=arcs.map(\.path)
                pill.apply(state(cpu:0,memory:nil,gpu:16),expanded:expanded)
                XCTAssertEqual(labels.map(\.stringValue),["0%","CPU","—","RAM","16%","GPU"])
                XCTAssertNil(tracks[0].lineDashPattern)
                XCTAssertNotNil(tracks[1].lineDashPattern)
                XCTAssertTrue(arcs[0].isHidden);XCTAssertTrue(arcs[1].isHidden);XCTAssertFalse(arcs[2].isHidden)
                let unknownAX=pill.accessibilityLabel() ?? ""
                XCTAssertTrue(unknownAX.contains("CPU 0%")); XCTAssertTrue(unknownAX.contains(L("内存 暂无数据","Memory Unavailable")))
                XCTAssertTrue(unknownAX.contains("GPU 16%"))
                XCTAssertEqual(pill.frame.size,CGSize(width:width,height:44))
                XCTAssertEqual(arcs.map(\.path),originalPaths,"One usage tick does not rebuild ring geometry")
                XCTAssertEqual(arcs[2].strokeEnd,0.16,accuracy:0.001)
                // Missing data recovery and no transport side effects.
                pill.apply(state(cpu:0,memory:0,gpu:nil,available:false),expanded:expanded)
                XCTAssertEqual(labels.map(\.stringValue),["—","CPU","0%","RAM","—","GPU"])
                pill.apply(state(cpu:18,memory:37,gpu:10),expanded:expanded)
                XCTAssertEqual(labels.map(\.stringValue),["18%","CPU","37%","RAM","10%","GPU"])
            }
        }
        XCTAssertEqual(opens,4)
        pill.releaseResources()
        XCTAssertFalse(pill.accessibilityPerformPress())
    }

    @MainActor
    func testCompactResourceRingsAreSquareWithEqualStrokeInsetsAcrossHoverStates() throws {
        _ = NSApplication.shared
        let bar = SpatialDockBarView(frame: CGRect(x: 0, y: 0, width: 900, height: 64))
        defer { bar.releaseResources() }
        let pill = SpatialDockActivityPill(frame: .zero)
        defer { pill.releaseResources() }
        let rings = try XCTUnwrap(pill.subviews.compactMap { $0 as? SpatialDockResourceRingsView }.first)
        let states = [
            state(cpu: 23, memory: 63, gpu: 55),
            state(cpu: 76, memory: 74, gpu: 50, signal: .cpu),
            state(cpu: 100, memory: 99, gpu: 88, signal: .thermalCritical),
            state(cpu: 0, memory: nil, gpu: nil)
        ]
        for fullscreen in [false, true] {
            bar.setFullscreenLayout(fullscreen)
            for item in states {
                bar.renderRail([], media: nil, availableWidth: 900, activities: [item], icon: { _ in nil })
                bar.settle(immediate: true)
                let dockPill = try XCTUnwrap(bar.subviews.flatMap(\.subviews).compactMap { $0 as? SpatialDockActivityPill }.first)
                XCTAssertEqual(dockPill.frame.width, dockPill.frame.height, accuracy: 0.01)
                XCTAssertEqual(bar.activityDesiredWidth, dockPill.frame.height, accuracy: 0.01)

                // Exercise both placement/update orders, then return to compact.
                for (index, expanded) in [false, true, false].enumerated() {
                    let width = expanded ? SpatialDockResourceRingsView.expandedWidth : SpatialDockResourceRingsView.compactWidth
                    if index.isMultiple(of: 2) {
                        pill.place(baseCenter: 120, center: 128, width: width, immediate: true)
                        pill.apply(item, expanded: expanded)
                    } else {
                        pill.apply(item, expanded: expanded)
                        pill.place(baseCenter: 120, center: 128, width: width, immediate: true)
                    }
                    pill.layoutSubtreeIfNeeded()
                    XCTAssertEqual(pill.frame.size, CGSize(width: expanded ? 174 : 44, height: 44))
                    XCTAssertEqual(rings.frame, pill.bounds)
                    let layers = try XCTUnwrap(rings.layer?.sublayers)
                    let outer = layers.compactMap { $0 as? CAShapeLayer }.filter {
                        $0.name == "dock.resource.track.CPU" || $0.name == "dock.resource.arc.CPU"
                    }
                    XCTAssertEqual(outer.count, 2)
                    for layer in outer {
                        let path = try XCTUnwrap(layer.path)
                        let stroke = path.boundingBoxOfPath.insetBy(dx: -layer.lineWidth / 2, dy: -layer.lineWidth / 2)
                            .offsetBy(dx: layer.frame.minX + rings.frame.minX, dy: layer.frame.minY + rings.frame.minY)
                        let left = stroke.minX - pill.bounds.minX
                        let bottom = stroke.minY - pill.bounds.minY
                        let top = pill.bounds.maxY - stroke.maxY
                        XCTAssertEqual(stroke.width, stroke.height, accuracy: 0.01)
                        XCTAssertEqual(left, 5, accuracy: 0.01)
                        XCTAssertEqual(top, left, accuracy: 0.01)
                        XCTAssertEqual(bottom, left, accuracy: 0.01)
                        if !expanded {
                            XCTAssertEqual(pill.bounds.maxX - stroke.maxX, left, accuracy: 0.01)
                        }
                    }
                    if expanded {
                        for label in rings.subviews.compactMap({ $0 as? NSTextField }) {
                            XCTAssertGreaterThan(label.frame.minX, 39)
                        }
                    }
                }
            }
        }
    }

    @MainActor
    func testSharedGlassPaletteContrastAcrossAppearanceAndAccessibilityModes() throws {
        for dark in [false,true] {
            for solid in [false,true] {
                let surface=LiquidGlassTokens.DockActivitySurface(dark:dark,solid:solid)
                let bg=LiquidGlassTokens.DockActivitySurface.luminance(surface.worstBackdrop)
                let p=SpatialDockResourceRingsView.Palette.make(dark:dark,solid:solid)
                XCTAssertEqual(p.shell,surface.shell)
                for ink in p.arcs + [p.warningArc,p.criticalArc] {
                    let fg=LiquidGlassTokens.DockActivitySurface.luminance(ink)
                    XCTAssertGreaterThanOrEqual((max(bg,fg)+0.05)/(min(bg,fg)+0.05),solid ? 4.5 : 3.5)
                    XCTAssertEqual(ink.alphaComponent,1,accuracy:0.01)
                }
                for ink in p.valueInks + [p.warningInk,p.criticalInk,p.label] {
                    let fg=LiquidGlassTokens.DockActivitySurface.luminance(ink)
                    XCTAssertGreaterThanOrEqual((max(bg,fg)+0.05)/(min(bg,fg)+0.05),4.5)
                    XCTAssertEqual(ink.alphaComponent,1,accuracy:0.01)
                }
                let colors = try p.arcs.map { try XCTUnwrap($0.usingColorSpace(.sRGB)) }
                XCTAssertEqual(Set(colors).count,3)
                XCTAssertGreaterThan(colors[0].blueComponent,colors[0].redComponent+0.15)
                XCTAssertGreaterThan(colors[1].greenComponent,colors[1].redComponent+0.15)
                XCTAssertGreaterThan(colors[2].greenComponent,colors[2].blueComponent+0.12)
                XCTAssertEqual(p.valueInks,Array(repeating:surface.primary,count:3))
            }
        }
    }

    @MainActor
    func testPerMetricSeverityChangesIndependentlyAndRecoversWithoutRelayout() throws {
        _ = NSApplication.shared
        let pill=SpatialDockActivityPill(frame:.zero)
        defer { pill.releaseResources() }
        pill.appearance=NSAppearance(named:.aqua)
        pill.place(baseCenter:87,center:87,width:SpatialDockResourceRingsView.expandedWidth,immediate:true)
        let ring=try XCTUnwrap(pill.subviews.compactMap{$0 as? SpatialDockResourceRingsView}.first)
        let arcs=(ring.layer?.sublayers ?? []).compactMap{$0 as? CAShapeLayer}.filter{$0.name?.hasPrefix("dock.resource.arc.") == true}
        let tracks=(ring.layer?.sublayers ?? []).compactMap{$0 as? CAShapeLayer}.filter{$0.name?.hasPrefix("dock.resource.track.") == true}
        let fields=ring.subviews.compactMap{$0 as? NSTextField}
        func update(_ cpu:Double,_ ram:Double?,_ gpu:Double?,_ signal:SpatialDockPressurePolicy.Signal?=nil) {
            pill.apply(state(cpu:cpu,memory:ram,gpu:gpu,signal:signal),expanded:true)
        }
        func expect(_ tones:[SpatialDockResourceRingsView.LoadTone],dark:Bool) {
            let solid=NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            let p=SpatialDockResourceRingsView.Palette.make(dark:dark,solid:solid)
            for (index,tone) in tones.enumerated() {
                XCTAssertEqual(arcs[index].strokeColor,p.ink(index:index,tone:tone,text:false).cgColor)
                XCTAssertEqual(fields[index*2].textColor,p.ink(index:index,tone:tone,text:true))
            }
        }
        update(74,97,79)
        expect([.normal,.normal,.normal],dark:false) // RAM occupancy is not memory pressure
        let geometry=arcs.map(\.path)
        let baselineTracks=tracks.map(\.strokeColor)
        update(75,97,80,.memoryWarning)
        expect([.warning,.warning,.warning],dark:false)
        XCTAssertEqual(tracks.map(\.strokeColor),baselineTracks)
        update(80,40,85,.memoryCritical)
        expect([.critical,.critical,.critical],dark:false)
        XCTAssertEqual(arcs.map(\.path),geometry)
        pill.appearance=NSAppearance(named:.darkAqua)
        expect([.critical,.critical,.critical],dark:true)
        update(40,95,nil)
        expect([.normal,.normal,.unavailable],dark:true)
        XCTAssertNotNil(tracks[2].lineDashPattern)
        update(40,95,0)
        expect([.normal,.normal,.normal],dark:true)
        XCTAssertNil(tracks[2].lineDashPattern)
        XCTAssertTrue(arcs[2].isHidden)
        update(40,95,55)
        expect([.normal,.normal,.normal],dark:true)
        XCTAssertFalse(arcs[2].isHidden)
    }

    @MainActor
    func testPressureRingRailUsesExistingActivityOpenAndStableCompactWidth() throws {
        _ = NSApplication.shared
        let bar=SpatialDockBarView(frame:CGRect(x:0,y:0,width:900,height:64))
        defer { bar.releaseResources() }
        var opened:[SpatialDockActivityKind]=[]
        func render(_ snapshot:SpatialDockActivitySnapshot) {
            bar.renderRail([],media:nil,availableWidth:900,activities:[snapshot],icon:{_ in nil})
            bar.settle(immediate:true)
        }
        render(state(cpu:96,memory:74,gpu:50,signal:.cpu))
        bar.activityOpen={opened.append($0)}
        let pill=try XCTUnwrap(bar.subviews.flatMap(\.subviews).compactMap{$0 as? SpatialDockActivityPill}.first)
        XCTAssertEqual(bar.activityDesiredWidth,SpatialDockResourceRingsView.compactWidth)
        XCTAssertEqual(pill.frame.width,SpatialDockResourceRingsView.compactWidth)
        XCTAssertTrue(pill.accessibilityPerformPress())
        XCTAssertEqual(opened,[.pressure])
        render(state(cpu:21,memory:52,gpu:19))
        XCTAssertEqual(bar.activityDesiredWidth,SpatialDockResourceRingsView.compactWidth)
        XCTAssertTrue(bar.subviews.flatMap(\.subviews).compactMap{$0 as? SpatialDockActivityPill}.first === pill)
        XCTAssertTrue(pill.accessibilityPerformPress())
        XCTAssertEqual(opened,[.pressure,.pressure])
    }

    @MainActor
    func testOffscreenResourceRingsVisualAndUpdateBudget() throws {
        guard let dir=ProcessInfo.processInfo.environment["FINDERX_RESOURCE_RING_CAPTURE_DIR"] else { throw XCTSkip("Opt-in offscreen visual fixture") }
        _=NSApplication.shared
        try FileManager.default.createDirectory(atPath:dir,withIntermediateDirectories:true)
        for mode in [NSAppearance.Name.aqua,.darkAqua] {
            let root=NSView(frame:CGRect(x:0,y:0,width:396,height:145))
            root.wantsLayer=true;root.appearance=NSAppearance(named:mode)
            root.layer?.backgroundColor=NSColor(calibratedWhite:mode == .aqua ? 0.93 : 0.15,alpha:1).cgColor
            let window=NSWindow(contentRect:root.bounds,styleMask:[.borderless],backing:.buffered,defer:false)
            window.isReleasedWhenClosed=false;window.contentView=root;defer{window.close()}
            var pills:[SpatialDockActivityPill]=[]
            defer { for pill in pills { pill.releaseResources() } }
            let states=[state(cpu:23,memory:63,gpu:55),state(cpu:76,memory:84,gpu:82,signal:.memoryWarning),
                        state(cpu:96,memory:99,gpu:88,signal:.memoryCritical),state(cpu:0,memory:40,gpu:nil)]
            let compactHost=NSView(frame:CGRect(x:12,y:77,width:372,height:64));root.addSubview(compactHost)
            for (i,item) in states.enumerated() {
                let pill=SpatialDockActivityPill(frame:.zero);compactHost.addSubview(pill);pills.append(pill)
                let x=26+CGFloat(i)*61
                pill.place(baseCenter:x,center:x,width:SpatialDockResourceRingsView.compactWidth,immediate:true);pill.apply(item,expanded:false)
            }
            let wideHost=NSView(frame:CGRect(x:12,y:9,width:372,height:64));root.addSubview(wideHost)
            for (i,item) in [states[0],state(cpu:76,memory:63,gpu:88)].enumerated() {
                let pill=SpatialDockActivityPill(frame:.zero);wideHost.addSubview(pill);pills.append(pill)
                let x=87+CGFloat(i)*186
                pill.place(baseCenter:x,center:x,width:SpatialDockResourceRingsView.expandedWidth,immediate:true);pill.apply(item,expanded:true)
            }
            root.layoutSubtreeIfNeeded()
            let rep=try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in:root.bounds));root.cacheDisplay(in:root.bounds,to:rep)
            try XCTUnwrap(rep.representation(using:.png,properties:[:])).write(to:URL(fileURLWithPath:dir).appendingPathComponent(mode == .aqua ? "resource-rings-light.png" : "resource-rings-dark.png"))
            var durations:[Double]=[]
            let target=pills[0]
            for i in 0..<250 {
                let sample=state(cpu:Double(i%101),memory:Double((i+20)%101),gpu:Double((i*3)%101))
                let start=CACurrentMediaTime();target.apply(sample,expanded:false);durations.append((CACurrentMediaTime()-start)*1000)
            }
            durations.sort();let p95=durations[Int(Double(durations.count-1)*0.95)]
            XCTAssertLessThan(p95,5,"Resource tick updates three layers and labels, not the rail")
            print(String(format:"DOCK_RESOURCE_RINGS_RENDER %@ p95 %.3fms max %.3fms",mode.rawValue,p95,durations.last ?? 0))
        }
    }

    @MainActor
    func testOffscreenResourceRingsWithinActualDockRail() throws {
        guard let dir=ProcessInfo.processInfo.environment["FINDERX_RESOURCE_RING_CAPTURE_DIR"] else { throw XCTSkip("Opt-in native visual fixture") }
        _ = NSApplication.shared
        let track = SpatialMediaTrack(source:.qqMusic,title:"示例曲目",artist:"示例歌手",playing:false,
            duration:nil,position:nil,updatedAt:ProcessInfo.processInfo.systemUptime)
        for (name, appearance) in [("light",NSAppearance.Name.aqua),("dark",.darkAqua)] {
            let width: CGFloat = 540
            let root = NSView(frame:CGRect(x:0,y:0,width:width,height:90))
            root.wantsLayer=true;root.appearance=NSAppearance(named:appearance)
            let background=CAGradientLayer()
            background.colors = (name == "light" ? [
                NSColor(srgbRed:0.62,green:0.71,blue:0.81,alpha:1), NSColor(srgbRed:0.9,green:0.93,blue:0.97,alpha:1)
            ] : [
                NSColor(srgbRed:0.1,green:0.13,blue:0.19,alpha:1), NSColor(srgbRed:0.27,green:0.31,blue:0.39,alpha:1)
            ]).map(\.cgColor)
            background.startPoint=CGPoint(x:0,y:0.5);background.endPoint=CGPoint(x:1,y:0.5);background.frame=root.bounds
            root.layer?.addSublayer(background)
            let window=NSWindow(contentRect:root.bounds,styleMask:[.borderless],backing:.buffered,defer:false)
            window.isReleasedWhenClosed=false;window.contentView=root
            let bar=SpatialDockBarView(frame:CGRect(x:12,y:12,width:width-24,height:64));root.addSubview(bar)
            defer{bar.releaseResources();window.close()}
            let item=state(cpu:23,memory:63,gpu:55)
            _=bar.renderRail([],media:track,availableWidth:900,activities:[.playing(track),item],musicPinned:true,icon:{_ in nil})
            bar.settle(immediate:true)
            let pill=try XCTUnwrap(bar.subviews.flatMap(\.subviews).compactMap{$0 as? SpatialDockActivityPill}.first)
            let event=try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved,location:bar.convert(CGPoint(x:pill.frame.midX,y:pill.frame.midY),to:nil),modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0))
            bar.mouseMoved(with:event)
            let deadline=Date().addingTimeInterval(1.2)
            while bar.expandedActivityKind != .pressure && Date()<deadline { RunLoop.main.run(until:Date().addingTimeInterval(0.02)) }
            XCTAssertEqual(bar.expandedActivityKind,.pressure)
            bar.settle(immediate:true);root.layoutSubtreeIfNeeded()
            XCTAssertEqual(pill.frame.width,SpatialDockResourceRingsView.expandedWidth)
            let rep=try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in:root.bounds));root.cacheDisplay(in:root.bounds,to:rep)
            try XCTUnwrap(rep.representation(using:.png,properties:[:])).write(to:URL(fileURLWithPath:dir).appendingPathComponent("resource-rail-\(name).png"))
        }
    }

    /// Only a temporary nonactivating controlled backdrop and real Dock
    /// panel; no changes to the running app, system Dock or user playback.
    @MainActor
    func testLiveGlassRailWithBothActivities() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_RESOURCE_RING_LIVE_CAPTURE"] == "1",
              let dir=ProcessInfo.processInfo.environment["FINDERX_RESOURCE_RING_CAPTURE_DIR"],
              CGPreflightScreenCaptureAccess(), let screen=NSScreen.main else { throw XCTSkip("Opt-in WindowServer visual check") }
        let session=CGSessionCopyCurrentDictionary() as? [String:Any] ?? [:]
        guard (session["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue != true else { throw XCTSkip("Display locked") }
        _ = NSApplication.shared
        let frame=CGRect(x:round(screen.frame.midX-370),y:round(screen.frame.midY-92),width:740,height:184)
        let backdrop=NSPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        backdrop.level=NSWindow.Level(rawValue:NSWindow.Level.floating.rawValue+3);backdrop.isOpaque=true
        backdrop.ignoresMouseEvents=true;backdrop.hasShadow=false;backdrop.collectionBehavior=[.canJoinAllSpaces,.stationary,.fullScreenAuxiliary]
        let panel=SpatialDockPanel(displayID:try XCTUnwrap(SpatialDockController.displayID(screen)))
        panel.panel.level=NSWindow.Level(rawValue:NSWindow.Level.floating.rawValue+4)
        panel.panel.ignoresMouseEvents=true;panel.panel.collectionBehavior=[.canJoinAllSpaces,.stationary,.fullScreenAuxiliary]
        defer{panel.close();backdrop.orderOut(nil);backdrop.close()}
        let track=SpatialMediaTrack(source:.qqMusic,title:"示例曲目",artist:"示例歌手",playing:false,duration:nil,position:nil,updatedAt:ProcessInfo.processInfo.systemUptime)
        let pins=["/System/Applications/App Store.app","/System/Applications/Notes.app"].compactMap{SpatialDockPin.make(url:URL(fileURLWithPath:$0),kind:.application)}
        let rail=SpatialDockRailPolicy.compose(pins:pins,groups:[],applications:[],includeTrash:true)
        let item=state(cpu:23,memory:63,gpu:55)
        try FileManager.default.createDirectory(atPath:dir,withIntermediateDirectories:true)
        for (name,appearance,bg) in [
            ("light",NSAppearance.Name.aqua,NSColor(srgbRed:0.69,green:0.76,blue:0.87,alpha:1)),
            ("dark",.darkAqua,NSColor(srgbRed:0.15,green:0.20,blue:0.29,alpha:1))] {
            panel.panel.appearance=NSAppearance(named:appearance)
            backdrop.backgroundColor=bg;backdrop.orderFrontRegardless()
            panel.renderRail(rail,media:track,on:screen,activities:[.playing(track),item],musicPinned:true,icon:{ item in
                (item.pin.map{NSWorkspace.shared.icon(forFile:$0.path)} ?? NSImage(named:NSImage.trashEmptyName)).flatMap(SpatialDockIconRaster.image)
            },present:false)
            let bar=panel.bar
            let pill=try XCTUnwrap(bar.subviews.flatMap(\.subviews).compactMap{$0 as? SpatialDockActivityPill}.first)
            let event=try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved,location:bar.convert(CGPoint(x:pill.frame.midX,y:pill.frame.midY),to:nil),modifierFlags:[],timestamp:0,windowNumber:panel.panel.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0))
            bar.mouseMoved(with:event)
            let deadline=Date().addingTimeInterval(1.2)
            while bar.expandedActivityKind != .pressure && Date()<deadline {RunLoop.main.run(until:Date().addingTimeInterval(0.02))}
            XCTAssertEqual(bar.expandedActivityKind,.pressure)
            bar.settle(immediate:true)
            // The user's preferred vinyl capsule retains its original dark
            // backdrop even in Light appearance; only the pressure UI changes.
            let media=try XCTUnwrap(bar.subviews.flatMap(\.subviews).compactMap{$0 as? SpatialDockMediaPill}.first)
            let mediaBG=try XCTUnwrap(media.layer?.backgroundColor.flatMap(NSColor.init(cgColor:))?.usingColorSpace(.sRGB))
            XCTAssertLessThan(mediaBG.redComponent,0.10)
            let hostedRings=try XCTUnwrap(pill.subviews.compactMap{$0 as? SpatialDockResourceRingsView}.first)
            let hostedLabels=hostedRings.subviews.compactMap{$0 as? NSTextField}
            let surface=LiquidGlassTokens.DockActivitySurface(dark:appearance == .darkAqua,solid:false)
            let bgL=LiquidGlassTokens.DockActivitySurface.luminance(surface.worstBackdrop)
            for field in hostedLabels {
                let fg=LiquidGlassTokens.DockActivitySurface.luminance(try XCTUnwrap(field.textColor))
                XCTAssertGreaterThanOrEqual((max(fg,bgL)+0.05)/(min(fg,bgL)+0.05),4.5,"Appearance must propagate to live ring text")
            }
            let w=panel.panel.frame.width,h=panel.panel.frame.height
            panel.panel.setFrameOrigin(CGPoint(x:round(screen.frame.midX-w/2),y:round(screen.frame.midY-h/2)))
            panel.panel.orderFrontRegardless()
            RunLoop.main.run(until:Date().addingTimeInterval(0.32))
            let crop=panel.panel.frame.insetBy(dx:-6,dy:-4)
            XCTAssertTrue(frame.contains(crop))
            guard frame.contains(crop) else { continue }
            let region="\(Int(crop.minX)),\(Int(screen.frame.maxY-crop.maxY)),\(Int(crop.width)),\(Int(crop.height))"
            let capture=Process();capture.executableURL=URL(fileURLWithPath:"/usr/sbin/screencapture")
            capture.arguments=["-x","-R",region,dir+"/resource-glass-live-\(name).png"]
            try capture.run();capture.waitUntilExit();XCTAssertEqual(capture.terminationStatus,0)
            panel.panel.orderOut(nil)
        }
    }

    #if DEBUG
    func testLiveResourceSamplerRemainsReadOnlyAndMeasuresActualMemoryGPU() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_DOCK_RESOURCE_LIVE"] == "1" else { throw XCTSkip("Opt-in native telemetry reads") }
        let baseline=SystemMonitorService.probePressureSamplingForTesting(iterations:20,includeResourceUsage:false)
        let enriched=SystemMonitorService.probePressureSamplingForTesting(iterations:20,includeResourceUsage:true)
        XCTAssertTrue(baseline.allSatisfy{$0.sample.memoryPercent==nil && $0.sample.gpuPercent==nil})
        XCTAssertFalse(enriched.first?.sample.cpuAvailable ?? true)
        XCTAssertTrue(enriched.dropFirst().contains{$0.sample.cpuAvailable})
        XCTAssertTrue(enriched.contains{$0.sample.memoryPercent != nil})
        XCTAssertTrue(enriched.allSatisfy { item in [item.sample.memoryPercent,item.sample.gpuPercent].compactMap{$0}.allSatisfy{(0...100).contains($0)} })
        func p95(_ values:[Double])->Double { let sorted=values.sorted();return sorted[Int(Double(sorted.count-1)*0.95)] }
        let base=p95(baseline.map(\.milliseconds)),added=p95(enriched.map(\.milliseconds))
        print(String(format:"DOCK_RESOURCE_NATIVE baselineP95=%.3fms resourceP95=%.3fms memorySamples=%d gpuSamples=%d (missing GPU is supported)",
            base,added,enriched.filter{$0.sample.memoryPercent != nil}.count,enriched.filter{$0.sample.gpuPercent != nil}.count))
    }
    #endif
}

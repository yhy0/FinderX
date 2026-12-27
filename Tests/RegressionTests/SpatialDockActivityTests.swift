import AppKit
import CoreGraphics
import QuartzCore
import XCTest
@testable import FinderX

final class SpatialDockActivityTests:XCTestCase {
    private func state(_ kind:SpatialDockActivityKind,active:Bool=true,urgency:Bool=false)->SpatialDockActivitySnapshot {
        .init(kind:kind,title:kind.title,detail:"Fixture detail",symbol:kind.symbol,progress:kind == .transfer ? 0.62:nil,active:active,urgency:urgency)
    }

    func testAutomaticUsesRealActivitiesAndCapsAtTwo() {
        let list=[state(.music),state(.transfer),state(.shelf),state(.calendar,active:false),state(.agent,active:false)]
        let chosen=SpatialDockActivityPolicy.select(list,preferences:.init())
        XCTAssertEqual(chosen.map(\.kind),[.music,.transfer])
        XCTAssertTrue(SpatialDockActivityPolicy.select([state(.agent,active:false)],preferences:.init()).isEmpty)
        let urgent=SpatialDockActivityPolicy.select(list+[state(.pressure,urgency:true)],preferences:.init())
        XCTAssertEqual(Set(urgent.map(\.kind)),[.transfer,.pressure])
        XCTAssertEqual(SpatialDockActivityPolicy.select(list,preferences:.init(),limit:1).map(\.kind),[.transfer])
    }

    func testCompactContentShowsActualMeaningfulDetail() {
        let transfer=SpatialDockActivitySnapshot(kind:.transfer,title:"文件传输",detail:"当前文件 62%",symbol:"arrow.up.arrow.down",progress:0.62)
        let shelf=SpatialDockActivitySnapshot(kind:.shelf,title:"文件暂存架",detail:"3 项",symbol:"tray")
        let calendar=SpatialDockActivitySnapshot(kind:.calendar,title:"日程",detail:"5 分钟后",symbol:"calendar")
        XCTAssertEqual(transfer.compactTitle,transfer.detail)
        XCTAssertTrue(shelf.compactTitle.contains(shelf.detail))
        XCTAssertEqual(calendar.compactTitle,calendar.detail)
        let today = SpatialDockActivitySnapshot.idle(.calendar)
        XCTAssertFalse(today.active)
        XCTAssertNotEqual(today.compactTitle,SpatialDockActivityKind.calendar.title)
        XCTAssertNotNil(today.compactDetail)
    }

    @MainActor
    func testCompactTransferAndPressureLabelsFitInBothLanguages() throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard, domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        defer {
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(original, forName: domain)
        }
        for language in AppLanguage.allCases {
            var overrides = original
            overrides[AppSettingsKey.language.storageKey] = language.rawValue
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(overrides, forName: domain)
            let provider = SpatialDockTransferShelfProvider(center: NotificationCenter(), readTransfer: {
                TransferActivityState(activeCount: 2, processed: 1, total: 3, currentFilePercent: 100,
                                      cancelling: false, waitingForConflict: false)
            }, readShelfCount: { 0 })
            var state: SpatialDockActivitySnapshot?
            provider.onChange = { state = $0.first }
            provider.start()
            let transfer = try XCTUnwrap(state)
            provider.stop()
            let pill = SpatialDockActivityPill(frame: .zero)
            defer { pill.releaseResources() }
            pill.place(baseCenter: 54, center: 54, width: SpatialDockActivityPill.compactWidth, immediate: true)
            let fields = pill.subviews.compactMap { $0 as? NSTextField }
            func visibleText() -> [String] {
                let shown = fields.filter { !$0.isHidden }
                for label in shown {
                    XCTAssertLessThanOrEqual(label.intrinsicContentSize.width, label.bounds.width + 1, label.stringValue)
                }
                return shown.map(\.stringValue)
            }
            pill.apply(transfer, expanded: false)
            XCTAssertEqual(visibleText(), [L("当前文件", "This file"), "100%"])
            pill.place(baseCenter: 98, center: 98, width: SpatialDockActivityPill.expandedWidth, immediate: true)
            pill.apply(transfer, expanded: true)
            XCTAssertEqual(visibleText(), [transfer.title, transfer.detail])
            pill.place(baseCenter:26,center:26,width:SpatialDockResourceRingsView.compactWidth,immediate:true)
            let rings = try XCTUnwrap(pill.subviews.compactMap { $0 as? SpatialDockResourceRingsView }.first)
            let idle = SpatialDockPressurePresentation.snapshot(.init(cpuPercent:21,memoryPressure:.normal,thermalState:.nominal,
                memoryPercent: 52, gpuPercent: 8),signal:nil)
            let updated = SpatialDockPressurePresentation.snapshot(.init(cpuPercent:67,memoryPressure:.warning,thermalState:.fair,
                memoryPercent: 75, gpuPercent: 33),signal:nil)
            func ringNumbers() -> [String] { rings.subviews.compactMap { $0 as? NSTextField }.map(\.stringValue) }
            pill.apply(idle,expanded:false)
            XCTAssertTrue(visibleText().isEmpty, "No repetitive CPU status text")
            XCTAssertTrue(rings.subviews.compactMap{$0 as? NSTextField}.allSatisfy(\.isHidden))
            XCTAssertEqual(ringNumbers(),["21%","CPU","52%","RAM","8%","GPU"])
            let sparkline = try XCTUnwrap(pill.layer?.sublayers?.first(where:{$0.name=="dock.pressureSparkline"}) as? CAShapeLayer)
            XCTAssertTrue(sparkline.isHidden)
            let frame = pill.frame
            pill.apply(updated,expanded:false)
            XCTAssertEqual(ringNumbers(),["67%","CPU","75%","RAM","33%","GPU"])
            XCTAssertEqual(pill.frame,frame)
            XCTAssertFalse(rings.isHidden)
            let arcs = rings.layer?.sublayers?.compactMap { $0 as? CAShapeLayer }.filter { $0.name?.hasPrefix("dock.resource.arc.") == true } ?? []
            XCTAssertEqual(arcs.count,3)
            XCTAssertEqual(arcs[0].strokeEnd,0.67,accuracy:0.001)
            let lower = SpatialDockPressurePresentation.snapshot(.init(cpuPercent:15,memoryPressure:.normal,thermalState:.nominal,
                memoryPercent: 51, gpuPercent: nil),signal:nil)
            pill.apply(lower,expanded:false)
            XCTAssertEqual(ringNumbers(),["15%","CPU","51%","RAM","—","GPU"])
            XCTAssertEqual(pill.frame,frame)
            XCTAssertTrue(arcs[2].isHidden)
            if !FinderMotion.shouldReduceMotion { XCTAssertNotNil(arcs[0].animation(forKey:"dock.resource.end")) }
            let hot = SpatialDockPressurePresentation.snapshot(.init(cpuPercent:100,memoryPressure:.critical,thermalState:.critical,
                memoryPercent:99,gpuPercent:91),signal:.thermalCritical)
            pill.apply(hot,expanded:false)
            XCTAssertTrue(visibleText().isEmpty)
            XCTAssertEqual(ringNumbers(),["100%","CPU","99%","RAM","91%","GPU"])
            XCTAssertTrue(pill.toolTip?.contains(SpatialDockPressurePolicy.Signal.thermalCritical.detail) == true)
            XCTAssertEqual(pill.layer?.borderWidth,1.5)
            pill.place(baseCenter:66,center:66,width:SpatialDockResourceRingsView.expandedWidth,immediate:true)
            pill.apply(hot,expanded:true)
            XCTAssertTrue(rings.subviews.compactMap{$0 as? NSTextField}.allSatisfy{!$0.isHidden})
            XCTAssertTrue(visibleText().isEmpty)
            XCTAssertEqual(ringNumbers(),["100%","CPU","99%","RAM","91%","GPU"])
            pill.place(baseCenter:26,center:26,width:SpatialDockResourceRingsView.compactWidth,immediate:true)
            pill.apply(lower,expanded:false)
            XCTAssertEqual(pill.layer?.borderWidth,0.5)
            var calendar = Calendar(identifier:.gregorian)
            calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT:0))
            let now = try XCTUnwrap(calendar.date(from:DateComponents(year:2026,month:12,day:26)))
            for kind in SpatialDockActivityKind.allCases where kind != .music {
                let idle=SpatialDockActivitySnapshot.idle(kind)
                let width=kind == .pressure ? SpatialDockResourceRingsView.compactWidth : SpatialDockActivityPill.compactWidth
                pill.place(baseCenter:width/2,center:width/2,width:width,immediate:true)
                pill.apply(idle,expanded:false)
                if kind == .pressure {
                    XCTAssertTrue(visibleText().isEmpty)
                    XCTAssertEqual(ringNumbers(),["—","CPU","—","RAM","—","GPU"])
                } else {
                    XCTAssertEqual(visibleText(),[idle.compactTitle,try XCTUnwrap(idle.compactDetail)])
                }
                XCTAssertEqual(pill.frame.size,CGSize(width:width,height:44))
            }
            let shelf = SpatialDockTransferShelfProvider(center:NotificationCenter(),readTransfer:{nil},readShelfCount:{3})
            var shelfSnapshot: SpatialDockActivitySnapshot?
            shelf.onChange = { shelfSnapshot=$0.first(where:{$0.kind == .shelf}) }
            shelf.start()
            let shelfState=try XCTUnwrap(shelfSnapshot)
            shelf.stop()
            // The real bar uses distinct fixed widths for pressure and shelf.
            pill.place(baseCenter:54,center:54,width:SpatialDockActivityPill.compactWidth,immediate:true)
            pill.apply(shelfState,expanded:false)
            XCTAssertEqual(visibleText(),[L("暂存架","File Shelf"),L("3 项","3 items")])
            let countdown=SpatialDockTransferShelfProvider(center:NotificationCenter(),readTransfer:{nil},
                readShelfCount:{3},readShelfCountdown:{.running(3661)})
            var timed:SpatialDockActivitySnapshot?
            countdown.onChange={ timed=$0.first(where:{$0.kind == .shelf}) }
            countdown.start()
            let timedState=try XCTUnwrap(timed)
            countdown.stop()
            pill.apply(timedState,expanded:false)
            XCTAssertEqual(visibleText(),[L("暂存架 · 3","Shelf · 3"),"1:01:01"])
            XCTAssertEqual(pill.frame.size,CGSize(width:108,height:44))
            pill.place(baseCenter:98,center:98,width:196,immediate:true)
            pill.apply(timedState,expanded:true)
            XCTAssertEqual(visibleText(),[timedState.title,timedState.detail])
            pill.place(baseCenter:54,center:54,width:108,immediate:true)
            let agent = SpatialDockActivitySnapshot(kind:.agent,title:L("2 个 AI 应用已打开","2 AI apps open"),
                detail:L("任务状态未知","Task status unknown"),symbol:"sparkles",active:false,
                shortLabel:L("2 个应用","2 AI apps"),compactDetail:L("任务未知","Tasks ?"))
            pill.apply(agent,expanded:false)
            XCTAssertEqual(visibleText(),[agent.compactTitle,try XCTUnwrap(agent.compactDetail)])
            for event: SpatialDockCalendarPolicy.Presentation? in [nil,.upcoming(minutes:15),.upcoming(minutes:1),.underway] {
                let calendar = SpatialDockCalendarPresentation.snapshot(now:now,event:event,calendar:calendar,language:language)
                pill.place(baseCenter:54,center:54,width:SpatialDockActivityPill.compactWidth,immediate:true)
                pill.apply(calendar,expanded:false)
                XCTAssertEqual(visibleText(),[calendar.compactTitle,try XCTUnwrap(calendar.compactDetail)])
                XCTAssertEqual(pill.frame.width,108)
                pill.place(baseCenter:98,center:98,width:SpatialDockActivityPill.expandedWidth,immediate:true)
                pill.apply(calendar,expanded:true)
                XCTAssertEqual(visibleText(),[calendar.title,calendar.detail])
            }
        }
    }

    @MainActor
    func testOptionalPillsMatchMusicContrastAndMaintainGeometryInBothAppearances() throws {
        _ = NSApplication.shared
        let pill=SpatialDockActivityPill(frame:.zero)
        defer { pill.releaseResources() }
        let labels=pill.subviews.compactMap { $0 as? NSTextField }
        let primary=try XCTUnwrap(labels.first),secondary=try XCTUnwrap(labels.last)
        func sRGB(_ color:NSColor?) throws -> NSColor {
            try XCTUnwrap(color.flatMap{$0.usingColorSpace(.sRGB)})
        }
        for appearanceName: NSAppearance.Name in [.aqua,.darkAqua] {
            pill.appearance=NSAppearance(named:appearanceName)
            // Every module shares readable text and a neutral music-style shell.
            // Idle pills contain no decorative image, gradient or graph.
            for kind in SpatialDockActivityKind.allCases where kind != .music {
                let state=SpatialDockActivitySnapshot.idle(kind)
                let width=kind == .pressure ? SpatialDockResourceRingsView.compactWidth : SpatialDockActivityPill.compactWidth
                pill.place(baseCenter:100,center:100,width:width,immediate:true)
                pill.apply(state,expanded:false)
                let mainInk=try sRGB(primary.textColor),secondaryInk=try sRGB(secondary.textColor)
                XCTAssertGreaterThan(mainInk.redComponent,0.95)
                XCTAssertGreaterThan(mainInk.alphaComponent,0.99)
                XCTAssertGreaterThan(secondaryInk.redComponent,0.95)
                XCTAssertGreaterThanOrEqual(secondaryInk.alphaComponent,0.81)
                let shell=try sRGB(pill.layer?.backgroundColor.flatMap(NSColor.init(cgColor:)))
                if kind == .pressure {
                    let surface=LiquidGlassTokens.DockActivitySurface(dark:appearanceName == .darkAqua,solid:shell.alphaComponent == 1)
                    XCTAssertEqual(shell.redComponent,surface.shell.redComponent,accuracy:0.01)
                    XCTAssertEqual(shell.alphaComponent,surface.shell.alphaComponent,accuracy:0.01)
                } else {
                    XCTAssertLessThan(shell.redComponent,0.10)
                    XCTAssertGreaterThan(shell.alphaComponent,0.60)
                }
                XCTAssertFalse(pill.subviews.contains { $0 is NSImageView })
                XCTAssertFalse(pill.layer?.sublayers?.contains { $0 is CAGradientLayer } ?? false)
                let sparkline=try XCTUnwrap(pill.layer?.sublayers?.first { $0.name=="dock.pressureSparkline" } as? CAShapeLayer)
                XCTAssertTrue(sparkline.isHidden)
                XCTAssertNil(sparkline.path)
                if kind == .pressure {
                    XCTAssertTrue(primary.isHidden)
                    XCTAssertTrue(secondary.isHidden)
                    let rings=try XCTUnwrap(pill.subviews.compactMap { $0 as? SpatialDockResourceRingsView }.first)
                    XCTAssertEqual(rings.frame,pill.bounds)
                } else {
                    XCTAssertEqual(primary.frame.minX,12)
                    XCTAssertEqual(primary.frame.width,84)
                }
                let oldFrame=pill.visibleFrame
                pill.apply(state,expanded:true)
                let expandedWidth=kind == .pressure ? SpatialDockResourceRingsView.expandedWidth : SpatialDockActivityPill.expandedWidth
                pill.place(baseCenter:100,center:100,width:expandedWidth,immediate:true)
                pill.animateMorph(from:oldFrame)
                XCTAssertEqual(pill.frame.size,CGSize(width:expandedWidth,height:44))
                XCTAssertEqual(primary.font?.pointSize,13)
                XCTAssertEqual(secondary.font?.pointSize,11)
                if !FinderMotion.shouldReduceMotion {
                    XCTAssertNotNil(pill.layer?.animation(forKey:"dock.morph.bounds.size.width"))
                }
                pill.layer?.removeAllAnimations()
            }
        }
    }

    func testPinIdleHideReplaceAndOrder() {
        var prefs=SpatialDockActivityPreferences()
        XCTAssertTrue(prefs.pin(.calendar));XCTAssertTrue(prefs.pin(.shelf));XCTAssertFalse(prefs.pin(.agent))
        var chosen=SpatialDockActivityPolicy.select([state(.transfer),state(.shelf)],preferences:prefs)
        XCTAssertEqual(chosen.map(\.kind),[.shelf,.calendar])
        XCTAssertFalse(chosen.first(where:{$0.kind == .calendar})!.active)
        XCTAssertTrue(prefs.pin(.agent,replacing:.calendar))
        prefs.move(.agent,before:.shelf)
        chosen=SpatialDockActivityPolicy.select([state(.shelf),state(.agent,active:false),state(.music)],preferences:prefs)
        XCTAssertEqual(chosen.map(\.kind),[.agent,.shelf])
        prefs.hide(.shelf)
        chosen=SpatialDockActivityPolicy.select([state(.shelf),state(.transfer)],preferences:prefs)
        XCTAssertEqual(Set(chosen.map(\.kind)),[.agent,.transfer])
        prefs.show(.shelf);prefs.unpin(.agent)
        XCTAssertEqual(Set(SpatialDockActivityPolicy.select([state(.shelf),state(.transfer)],preferences:prefs).map(\.kind)),[.transfer,.shelf])
    }

    func testPinnedOrderSurvivesDisplayAndActivityChanges() {
        var preferences = SpatialDockActivityPreferences()
        XCTAssertTrue(preferences.pin(.calendar))
        XCTAssertTrue(preferences.pin(.music))
        let snapshots = [state(.pressure, urgency: true), state(.transfer), state(.music)]
        let otherDisplay = SpatialDockActivityPolicy.select(snapshots, preferences: preferences, includeAutomatic: false)
        XCTAssertEqual(otherDisplay.map(\.kind), [.music, .calendar])
        XCTAssertFalse(otherDisplay[1].active)
        XCTAssertEqual(SpatialDockActivityPolicy.select(snapshots, preferences: preferences, limit: 1).map(\.kind), [.music])
        preferences.move(.calendar, before: .music)
        XCTAssertEqual(SpatialDockActivityPolicy.select([], preferences: preferences, limit: 1).map(\.kind), [.calendar])
        preferences.unpin(.music)
        XCTAssertEqual(SpatialDockActivityPolicy.select(snapshots, preferences: preferences, includeAutomatic: false).map(\.kind), [.calendar])
        XCTAssertEqual(SpatialDockActivityPolicy.capacity(width: 319), 0)
        XCTAssertEqual(SpatialDockActivityPolicy.capacity(width: 320), 1)
        XCTAssertEqual(SpatialDockActivityPolicy.capacity(width: 560), 2)
    }

    @MainActor
    func testSettingsPickerPinsReplacesAndReflectsDockMenuChanges() throws {
        _ = NSApplication.shared
        let suite = "FinderX.ActivityPicker." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SpatialDockActivityStore(defaults: defaults)
        let view = SystemEnhancementsSettingsView(activityStore: store)
        func findPicker(_ root: NSView) -> NSPopUpButton? {
            if root.identifier?.rawValue == "spatialDock.activityPicker" { return root as? NSPopUpButton }
            return root.subviews.lazy.compactMap(findPicker).first
        }
        let picker = try XCTUnwrap(findPicker(view.dock))
        // The first row is the pull-down's display title. With just one
        // pin it has the same text as the actual checkable menu item.
        func item(_ kind: SpatialDockActivityKind) throws -> NSMenuItem {
            try XCTUnwrap(picker.menu?.items.dropFirst().first { $0.title == kind.title })
        }
        func choose(_ kind: SpatialDockActivityKind, replacing: SpatialDockActivityKind? = nil) throws {
            let menu = try XCTUnwrap(picker.menu)
            let row = try item(kind)
            if let replacing {
                let sub = try XCTUnwrap(row.submenu)
                let index = try XCTUnwrap(sub.items.firstIndex(where: { $0.title.contains(replacing.title) }))
                sub.performActionForItem(at: index)
            } else {
                menu.performActionForItem(at: menu.index(of: row))
            }
        }
        try choose(.music)
        XCTAssertEqual(store.load().pinned, [.music])
        XCTAssertEqual(try item(.music).state, .on)
        try choose(.calendar)
        try choose(.shelf, replacing: .calendar)
        XCTAssertEqual(store.load().pinned, [.music, .shelf])
        try choose(.music)
        XCTAssertEqual(store.load().pinned, [.shelf])
        var changed = store.load()
        changed.hide(.shelf)
        store.save(changed)
        XCTAssertEqual(try item(.shelf).state, .off)
        try choose(.shelf)
        XCTAssertFalse(store.load().hidden.contains(.shelf))
        XCTAssertEqual(store.load().pinned, [.shelf])
    }

    @MainActor
    func testMusicStyleSettingsAndLegacyPreferences() throws {
        _ = NSApplication.shared
        let defaults=try XCTUnwrap(UserDefaults(suiteName:"FinderX.MusicStyle."+UUID().uuidString))
        defaults.set(Data("{\"pinned\":[\"music\"],\"hidden\":[],\"order\":[\"music\"]}".utf8),forKey:SpatialDockActivityStore.key)
        let store=SpatialDockActivityStore(defaults:defaults)
        defer { defaults.removeObject(forKey:SpatialDockActivityStore.key) }
        XCTAssertEqual(store.load().musicStyle,.automatic)
        XCTAssertTrue(store.load().prefersDetailedMusic)
        let view=SystemEnhancementsSettingsView(activityStore:store)
        func find(_ root:NSView)->NSPopUpButton? {
            if root.identifier?.rawValue == "spatialDock.musicStyle" {return root as? NSPopUpButton}
            return root.subviews.lazy.compactMap(find).first
        }
        let picker=try XCTUnwrap(find(view.dock))
        XCTAssertEqual(picker.numberOfItems,3)
        picker.selectItem(at:1)
        _ = picker.sendAction(picker.action,to:picker.target)
        XCTAssertEqual(store.load().musicStyle,.compact)
        XCTAssertFalse(store.load().prefersDetailedMusic)
        XCTAssertEqual(store.load().pinned,[.music])
        var changed=store.load();changed.unpin(.music);changed.musicStyle = .detailed;store.save(changed)
        XCTAssertEqual(picker.indexOfSelectedItem,2)
        XCTAssertTrue(store.load().prefersDetailedMusic)
        XCTAssertTrue(store.load().pinned.isEmpty)
        changed.musicStyle = .automatic;store.save(changed)
        XCTAssertEqual(picker.indexOfSelectedItem,0)
        XCTAssertFalse(store.load().prefersDetailedMusic)
    }

    @MainActor
    func testPreferencesRoundTripAndMalformedData() throws {
        let suite="FinderX.SpatialDockActivityTests."+UUID().uuidString
        let defaults=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer{defaults.removePersistentDomain(forName:suite)}
        let store=SpatialDockActivityStore(defaults:defaults)
        var prefs=store.load();XCTAssertTrue(prefs.pin(.music));prefs.hide(.pressure);prefs.move(.music,before:.transfer)
        store.save(prefs)
        XCTAssertEqual(store.load(),prefs.normalized())
        defaults.set(Data("invalid".utf8),forKey:SpatialDockActivityStore.key)
        XCTAssertEqual(store.load(),SpatialDockActivityPreferences())
    }

    @MainActor
    func testNativeDualActivityGeometryAndInteraction() throws {
        _=NSApplication.shared
        let screen=try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let panel=SpatialDockPanel(displayID:try XCTUnwrap(SpatialDockController.displayID(screen)))
        defer{panel.close()}
        let groups=(1...4).map{SpatialDockAppGroup(pid:pid_t($0+9000),windows:[])}
        let items=groups.map{SpatialDockRailItem.dynamic($0,name:"Fixture")}
        let track=try XCTUnwrap(SpatialMediaTrack.event(source:.music,title:"Fixture track",artist:"Demo",state:"playing",durationMS:200000,positionMS:5000,now:ProcessInfo.processInfo.systemUptime))
        let snapshots=[SpatialDockActivitySnapshot.playing(track),state(.transfer)]
        panel.renderRail(items,media:track,on:screen,activities:snapshots,icon:{_ in nil})
        RunLoop.main.run(until:Date().addingTimeInterval(0.25))
        XCTAssertEqual(panel.bar.visibleActivityOrder,[.music,.transfer])
        let first=try XCTUnwrap(panel.bar.activityFrames[.music]),second=try XCTUnwrap(panel.bar.activityFrames[.transfer])
        XCTAssertGreaterThanOrEqual(second.minX-first.maxX,7)
        XCTAssertEqual(first.width,108,accuracy:1);XCTAssertEqual(second.width,108,accuracy:1)
        let point=panel.bar.convert(NSPoint(x:second.midX,y:second.midY),to:nil)
        func event(_ type:NSEvent.EventType,point:NSPoint,click:Int=0)throws->NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:CACurrentMediaTime(),windowNumber:panel.panel.windowNumber,context:nil,eventNumber:1,clickCount:click,pressure:1))
        }
        var opened:SpatialDockActivityKind?,menuKind:SpatialDockActivityKind?
        panel.bar.activityOpen={opened=$0};panel.bar.activityMenu={kind,_ in menuKind=kind}
        panel.bar.mouseMoved(with:try event(.mouseMoved,point:point))
        // Wait for the actual presentation geometry rather than assume a
        // 130ms dwell + motion + a loaded compositor finishes in 350ms.
        let deadline=Date().addingTimeInterval(1.2)
        while Date()<deadline && abs((panel.bar.activityFrames[.transfer]?.width ?? 0)-196)>3 {
            RunLoop.main.run(until:Date().addingTimeInterval(0.02))
        }
        let expanded=try XCTUnwrap(panel.bar.activityFrames[.transfer]),other=try XCTUnwrap(panel.bar.activityFrames[.music])
        XCTAssertEqual(expanded.width,196,accuracy:3)
        XCTAssertEqual(other.width,108,accuracy:3)
        XCTAssertGreaterThanOrEqual(expanded.minX-other.maxX,6)
        let selected=panel.bar.convert(NSPoint(x:expanded.midX,y:expanded.midY),to:nil)
        panel.bar.mouseDown(with:try event(.leftMouseDown,point:selected,click:1))
        panel.bar.mouseUp(with:try event(.leftMouseUp,point:selected,click:1))
        XCTAssertEqual(opened,.transfer)
        panel.bar.rightMouseDown(with:try event(.rightMouseDown,point:selected,click:1))
        XCTAssertEqual(menuKind,.transfer)
        panel.renderRail(items,media:nil,on:screen,activities:[state(.shelf)],icon:{_ in nil})
        XCTAssertEqual(panel.bar.visibleActivityKinds,[.shelf])
        XCTAssertFalse(panel.bar.isActivityExpanded)
    }

    @MainActor
    func testContentOnlyActivityRefreshPreservesRailGeometryAndRejectsMembershipChange() throws {
        _ = NSApplication.shared
        let bar = SpatialDockBarView(frame: CGRect(x: 0, y: 0, width: 1000, height: 64))
        defer { bar.releaseResources() }
        let first = SpatialDockRailItem.dynamic(.init(pid: 80001, windows: []), name: "Fixture")
        let second = SpatialDockRailItem.dynamic(.init(pid: 80002, windows: []), name: "Second")
        func transfer(_ progress: Double) -> SpatialDockActivitySnapshot {
            .init(kind: .transfer, title: "Transfer", detail: "File", symbol: "arrow.left.arrow.right", progress: progress)
        }
        bar.renderRail([first], media: nil, availableWidth: 1000, activities: [transfer(0.2)], icon: { _ in nil })
        bar.settle(immediate: true)
        let id = bar.membershipObjectID(for: 80001)
        let before = bar.activityFrame
        let pill = try XCTUnwrap(bar.subviews.flatMap(\.subviews).compactMap { $0 as? SpatialDockActivityPill }.first)
        let labels = pill.subviews.compactMap { $0 as? NSTextField }
        XCTAssertTrue(bar.updateActivityContentIfUnchanged([first], media: nil, availableWidth: 1000,
                                                           requestedActivities: [transfer(0.8)], musicPinned: false))
        XCTAssertEqual(bar.membershipObjectID(for: 80001), id)
        XCTAssertEqual(bar.activityFrame, before)
        XCTAssertTrue(labels.contains { $0.stringValue == "80%" })
        XCTAssertFalse(bar.updateActivityContentIfUnchanged([first, second], media: nil, availableWidth: 1000,
                                                            requestedActivities: [transfer(0.8)], musicPinned: false))
        XCTAssertFalse(bar.updateActivityContentIfUnchanged([first], media: nil, availableWidth: 500,
                                                            requestedActivities: [transfer(0.8)], musicPinned: false))
        XCTAssertFalse(bar.updateActivityContentIfUnchanged([first], media: nil, availableWidth: 1000,
                                                           requestedActivities: [.idle(.calendar)], musicPinned: false))
    }

    @MainActor
    func testNativeContentOnlyRefreshUsesLastFrameAndDoesNotChangeMembership() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_RAIL_LIVE"] == "1" else { throw XCTSkip("Opt-in native panel") }
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let panel = SpatialDockPanel(displayID: try XCTUnwrap(SpatialDockController.displayID(screen)))
        defer { panel.close() }
        let item = SpatialDockRailItem.dynamic(.init(pid: 80001, windows: []), name: "Fixture")
        let transfer = SpatialDockActivitySnapshot(kind: .transfer, title: "Transfer", detail: "File", symbol: "arrow.left.arrow.right", progress: 0.2)
        let next = SpatialDockActivitySnapshot(kind: .transfer, title: "Transfer", detail: "File", symbol: "arrow.left.arrow.right", progress: 0.9)
        XCTAssertNil(panel.activityContentWidth)
        panel.renderRail([item], media: nil, on: screen, activities: [transfer], icon: { _ in nil })
        let initialFrame = panel.panel.frame
        let initialID = panel.bar.membershipObjectID(for: 80001)
        XCTAssertNotNil(panel.activityContentWidth)
        XCTAssertTrue(panel.refreshActivityContent(media: nil, activities: [next], musicPinned: false))
        XCTAssertEqual(panel.panel.frame, initialFrame)
        XCTAssertEqual(panel.bar.membershipObjectID(for: 80001), initialID)
        XCTAssertFalse(panel.refreshActivityContent(media: nil, activities: [.idle(.calendar)], musicPinned: false))
        panel.hide()
        XCTAssertNil(panel.activityContentWidth)
    }

    @MainActor
    func testLiveDualActivityPerformance() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_DOCK_ACTIVITY_PERF"]=="1",
              #available(macOS 14.0,*),!FinderMotion.shouldReduceMotion else{throw XCTSkip("Opt-in native callback / activity progress benchmark")}
        _=NSApplication.shared
        let screen=try XCTUnwrap(NSScreen.main)
        let panel=SpatialDockPanel(displayID:try XCTUnwrap(SpatialDockController.displayID(screen)))
        defer{panel.close()}
        let items=(1...12).map{SpatialDockRailItem.dynamic(.init(pid:pid_t($0+10000),windows:[]),name:"Fixture")}
        let image=NSImage(systemSymbolName:"app.fill",accessibilityDescription:nil).flatMap(SpatialDockIconRaster.image)
        let track=try XCTUnwrap(SpatialMediaTrack.event(source:.music,title:"Fixture",artist:"Demo",state:"playing",durationMS:180000,positionMS:10000,now:ProcessInfo.processInfo.systemUptime))
        func render(_ percent:Double){
            let transfer=SpatialDockActivitySnapshot(kind:.transfer,title:"文件传输",detail:"当前文件 \(Int(percent*100))%",symbol:"arrow.left.arrow.right",progress:percent)
            panel.renderRail(items,media:track,on:screen,activities:[.playing(track),transfer],icon:{_ in image})
        }
        render(0.2)
        let start=CACurrentMediaTime(),meter=MotionLabFrameMeter()
        var report:MotionLabFrameReport?,costs:[Double]=[],lastTick = -1
        guard meter.start(view:panel.bar,requestedFPS:min(120,screen.maximumFramesPerSecond),seconds:4,onSample:{now,_,_ in
            let tick=Int((now-start)*8)
            if tick != lastTick {lastTick=tick;render(min(0.9,0.2+Double(tick)*0.02))}
            let point=CGPoint(x:panel.bar.bounds.width*(0.5+0.42*sin((now-start)*Double.pi*1.3)),y:32)
            if let event=NSEvent.mouseEvent(with:.mouseMoved,location:panel.bar.convert(point,to:nil),modifierFlags:[],timestamp:now,windowNumber:panel.panel.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0){
                let t=CACurrentMediaTime();panel.bar.mouseMoved(with:event);costs.append((CACurrentMediaTime()-t)*1000)
            }
        },completion:{report=$0}) else{throw XCTSkip("Native display link unavailable")}
        defer{meter.stop()}
        let limit=Date().addingTimeInterval(6)
        while report==nil,Date()<limit{autoreleasepool{RunLoop.main.run(until:Date().addingTimeInterval(0.02))}}
        let value=try XCTUnwrap(report);XCTAssertGreaterThan(value.frames,1)
        costs.sort();let p95=costs.isEmpty ? 0:costs[min(costs.count-1,Int(ceil(Double(costs.count)*0.95))-1)]
        print(String(format:"SPATIAL_DUAL_ACTIVITY_PERF %.2f callback/s P95 %.2fms pointer P95 %.3fms CPU %.2f%% footprint %.2f->%.2f MiB updates %d",
            value.fps,value.p95Milliseconds,p95,value.resources?.cpuPercent ?? 0,value.resources?.initialFootprintMiB ?? 0,value.resources?.finalFootprintMiB ?? 0,lastTick))
    }

    /// The real AppKit capsules over an opaque, controlled material card.
    /// Screenshot contains only synthetic activity states, never user content.
    @MainActor
    func testLiveOptionalDataOnlyAppearance() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_DOCK_ACTIVITY_LIVE"]=="1",
            CGPreflightScreenCaptureAccess() else { throw XCTSkip("Opt-in controlled native screenshot") }
        let session=CGSessionCopyCurrentDictionary() as? [String:Any] ?? [:]
        guard (session["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue != true else {
            throw XCTSkip("Mac display is locked; no capture attempted")
        }
        _ = NSApplication.shared
        let screen=try XCTUnwrap(NSScreen.main)
        let size=CGSize(width:620,height:172)
        let rect=CGRect(x:round(screen.frame.midX-size.width/2),y:round(screen.frame.midY-size.height/2),width:size.width,height:size.height)
        let panel=NSPanel(contentRect:rect,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.level=NSWindow.Level(rawValue:NSWindow.Level.floating.rawValue+4)
        panel.appearance=NSAppearance(named:.darkAqua)
        panel.backgroundColor=NSColor(calibratedWhite:0.18,alpha:1)
        panel.isOpaque=true;panel.hasShadow=false;panel.ignoresMouseEvents=true
        panel.collectionBehavior=[.canJoinAllSpaces,.stationary]
        let content=NSView(frame:CGRect(origin:.zero,size:size))
        content.wantsLayer=true
        content.layer?.backgroundColor=NSColor(calibratedWhite:0.18,alpha:1).cgColor
        panel.contentView=content
        let kinds: [SpatialDockActivityKind]=[.calendar,.pressure,.transfer,.shelf,.agent]
        let now=Date()
        let active: [SpatialDockActivitySnapshot] = [
            SpatialDockCalendarPresentation.snapshot(now:now,event:.upcoming(minutes:5)),
            SpatialDockPressurePresentation.snapshot(.init(cpuPercent:37,memoryPressure:.normal,thermalState:.nominal,
                memoryPercent: 64, gpuPercent: 18), signal:nil),
            .init(kind:.transfer,title:L("文件传输","File Transfers"),detail:L("当前文件 62%","Current file 62%"),
                  symbol:"arrow.left.arrow.right",progress:0.62,shortLabel:L("当前文件","This file")),
            .init(kind:.shelf,title:L("文件暂存架","File Shelf"),detail:L("3 项","3 items"),symbol:"tray.full.fill",
                  shortLabel:L("暂存架","File Shelf"),compactDetail:L("3 项","3 items")),
            .init(kind:.agent,title:L("2 个 AI 应用已打开","2 AI apps open"),detail:L("任务状态未知","Task status unknown"),
                  symbol:"sparkles",active:false,shortLabel:L("2 个应用","2 AI apps"),compactDetail:L("任务未知","Tasks ?"))
        ]
        var pills:[SpatialDockActivityPill]=[]
        defer { for pill in pills {pill.releaseResources()};panel.orderOut(nil);panel.close() }
        func row(y:CGFloat,states:[SpatialDockActivitySnapshot],caption:String) {
            let label=NSTextField(labelWithString:caption)
            label.textColor=NSColor.white.withAlphaComponent(0.8);label.font = .systemFont(ofSize:11)
            label.frame=CGRect(x:26,y:y+57,width:size.width-52,height:15)
            content.addSubview(label)
            let host=NSView(frame:CGRect(x:26,y:y,width:size.width-52,height:64))
            content.addSubview(host)
            for (index,state) in states.enumerated() {
                let pill=SpatialDockActivityPill(frame:.zero)
                host.addSubview(pill)
                let center:CGFloat=54+CGFloat(index)*115
                pill.place(baseCenter:center,center:center,width:108,immediate:true)
                pill.apply(state,expanded:false);pills.append(pill)
            }
        }
        row(y:84,states:kinds.map(SpatialDockActivitySnapshot.idle),caption:L("常驻 · 无活动","Pinned · no activity"))
        row(y:8,states:active,caption:L("示例 · 实际状态样式","Fixture · measured/status values"))
        panel.orderFrontRegardless()
        RunLoop.main.run(until:Date().addingTimeInterval(0.25))
        let region="\(Int(rect.minX)),\(Int(screen.frame.maxY-rect.maxY)),\(Int(rect.width)),\(Int(rect.height))"
        let capture=Process();capture.executableURL=URL(fileURLWithPath:"/usr/sbin/screencapture")
        capture.arguments=["-x","-R",region,"/tmp/finderx-dock-data-only-native.png"]
        try capture.run();capture.waitUntilExit()
        guard capture.terminationStatus==0 else{throw XCTSkip("WindowServer capture unavailable")}
        print("SPATIAL_DOCK_DATA_ONLY_QA widgets=\(pills.count) noDecoration=\(pills.allSatisfy{!$0.subviews.contains{$0 is NSImageView}})")
    }

    /// Opt-in real native panel screenshot over a controlled backdrop; no
    /// user content or actual music/transfer commands.
    @MainActor
    func testLiveDualActivityAppearance() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_DOCK_ACTIVITY_LIVE"]=="1",CGPreflightScreenCaptureAccess() else{throw XCTSkip("Opt-in controlled native screenshot")}
        let session=CGSessionCopyCurrentDictionary() as? [String:Any] ?? [:]
        guard (session["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue != true else{throw XCTSkip("Mac display is locked; no capture attempted")}
        _=NSApplication.shared
        let screen=try XCTUnwrap(NSScreen.main)
        let backdrop=NSPanel(contentRect:screen.frame.insetBy(dx:70,dy:100),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        backdrop.level=NSWindow.Level(rawValue:NSWindow.Level.floating.rawValue+3);backdrop.backgroundColor=NSColor(calibratedRed:0.14,green:0.21,blue:0.29,alpha:1)
        backdrop.isOpaque=true;backdrop.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.stationary];backdrop.ignoresMouseEvents=true;backdrop.hasShadow=false
        let panel=SpatialDockPanel(displayID:try XCTUnwrap(SpatialDockController.displayID(screen)))
        panel.panel.level=NSWindow.Level(rawValue:NSWindow.Level.floating.rawValue+4);panel.panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.stationary]
        panel.panel.appearance=NSAppearance(named:.darkAqua)
        defer{panel.close();backdrop.orderOut(nil);backdrop.close()}
        let paths=["/System/Applications/App Store.app","/System/Applications/Notes.app","/System/Applications/System Settings.app","/System/Applications/Messages.app"]
        let pins=paths.compactMap{SpatialDockPin.make(url:URL(fileURLWithPath:$0),kind:.application)}
        let rail=SpatialDockRailPolicy.compose(pins:pins,groups:[],applications:[],includeTrash:true)
        let track=try XCTUnwrap(SpatialMediaTrack.event(source:.music,title:"Demo track",artist:"Fixture artist",state:"playing",durationMS:180000,positionMS:10000,now:ProcessInfo.processInfo.systemUptime))
        let transfer=SpatialDockActivitySnapshot(kind:.transfer,title:"正在传输 2 项",detail:"当前文件 62%",symbol:"arrow.left.arrow.right",progress:0.62)
        panel.renderRail(rail,media:track,on:screen,activities:[.playing(track),transfer],icon: { item in
            (item.pin.map{NSWorkspace.shared.icon(forFile:$0.path)} ?? NSImage(named:NSImage.trashEmptyName)).flatMap(SpatialDockIconRaster.image)
        })
        RunLoop.main.run(until:Date().addingTimeInterval(0.2))
        let w=panel.panel.frame.width,h=panel.panel.frame.height
        panel.panel.setFrameOrigin(CGPoint(x:round(screen.frame.midX-w/2),y:round(screen.frame.midY-h/2)))
        backdrop.orderFrontRegardless();panel.panel.orderFrontRegardless()
        RunLoop.main.run(until:Date().addingTimeInterval(0.25))
        let crop=panel.panel.frame.insetBy(dx:-12,dy:-12)
        let region="\(Int(crop.minX)),\(Int(screen.frame.maxY-crop.maxY)),\(Int(crop.width)),\(Int(crop.height))"
        let capture=Process();capture.executableURL=URL(fileURLWithPath:"/usr/sbin/screencapture")
        capture.arguments=["-x","-R",region,"/tmp/finderx-dock-dual-activity-native.png"]
        try capture.run();capture.waitUntilExit()
        guard capture.terminationStatus==0 else{throw XCTSkip("WindowServer screen capture unavailable in this session; native panel layout is tested separately")}
        print("SPATIAL_DOCK_DUAL_ACTIVITY_QA slots=\(panel.bar.visibleActivityOrder.map(\.rawValue))")
    }
}

import AppKit
import QuartzCore
import XCTest
@testable import FinderX

#if DEBUG
/// Visible opt-in AppKit fixture, not installed Finder X. No actual process/port
/// scans, system media events, transfers, haptics, or preference changes.
final class StatusExpandedPerformanceTests: XCTestCase {
    @MainActor
    private func screen() throws -> NSScreen {
        guard ProcessInfo.processInfo.environment["FINDERX_EXTENDED_PERF"] == "1" else {
            throw XCTSkip("Opt-in expanded performance fixture")
        }
        guard #available(macOS 14.0, *), !FinderMotion.shouldReduceMotion else {
            throw XCTSkip("Display link requires macOS 14+, motion enabled")
        }
        _ = NSApplication.shared
        return try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
    }

    @MainActor
    private func panel(_ view: NSView, screen: NSScreen, title: String) -> NSPanel {
        let w = min(CGFloat(1000),screen.visibleFrame.width-40)
        let h = min(CGFloat(680),screen.visibleFrame.height-80)
        let panel = NSPanel(contentRect: NSRect(x:screen.visibleFrame.midX-w/2,y:screen.visibleFrame.midY-h/2,width:w,height:h),
                            styleMask: [.titled,.nonactivatingPanel], backing:.buffered,defer:false,screen:screen)
        panel.title = title
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.contentView = view
        panel.orderFrontRegardless()
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        return panel
    }

    @MainActor
    private func measure(_ name: String, view: NSView, screen: NSScreen,
                         seconds: Double = 4, interval: Double, action: @escaping (Int)->Void) throws {
        let meter = MotionLabFrameMeter()
        var report: MotionLabFrameReport?
        var setup: [Double] = []
        let rate = min(120,screen.maximumFramesPerSecond)
        let timer = Timer(timeInterval:interval,repeats:true) { _ in
            MainActor.assumeIsolated {
                let t = CACurrentMediaTime()
                action(setup.count + 1)
                view.layoutSubtreeIfNeeded()
                setup.append((CACurrentMediaTime()-t)*1000)
            }
        }
        guard meter.start(view:view,requestedFPS:rate,seconds:seconds,completion:{ report=$0 }) else {
            throw XCTSkip("Display link unavailable")
        }
        defer { timer.invalidate(); meter.stop() }
        RunLoop.main.add(timer,forMode:.common)
        let deadline = Date().addingTimeInterval(seconds+2)
        while report == nil, Date()<deadline { RunLoop.main.run(until:Date().addingTimeInterval(0.02)) }
        let result = try XCTUnwrap(report)
        let resources = try XCTUnwrap(result.resources)
        XCTAssertGreaterThan(result.frames,1)
        XCTAssertGreaterThan(setup.count,1)
        let sorted = setup.sorted()
        let p95 = sorted[max(0,Int(ceil(Double(sorted.count)*0.95))-1)]
        print(String(format:"FinderX extended status %@ target %dHz: %.2f callback fps P95 %.2fms max %.2fms drops %d | actions %d synchronous P95 %.2fms max %.2fms | CPU %.1f%% one core footprint %.1f -> %.1f MiB sampled peak %.1f MiB RSS %.1f MiB",name,rate,result.fps,result.p95Milliseconds,result.maxMilliseconds,result.droppedFrames,setup.count,p95,sorted.last ?? 0,resources.cpuPercent,resources.initialFootprintMiB,resources.finalFootprintMiB,resources.peakFootprintMiB,resources.finalRSSMiB))
    }

    @MainActor
    func testProcessAndPortSortBurst() throws {
        let screen = try screen()
        let view = SystemStatusDashboardView(frame:NSRect(x:0,y:0,width:1000,height:680))
        let p = panel(view,screen:screen,title:"Finder X · Synthetic status tables")
        defer { view.stopMonitoring(); p.orderOut(nil); p.contentView=nil; p.close() }
        // Precomputed explicit fixtures: no real paths, live PIDs or listeners.
        var processes: [SystemProcessUsage] = []
        processes.reserveCapacity(160)
        for i in 0..<160 {
            let pid = Int32(300_000 + i)
            let cpu: Double = Double((i * 17) % 105)
            let megabytes: Int64 = Int64((i * 13) % 500 + 2)
            let bytes: Int64 = megabytes * 1_048_576
            let item = SystemProcessUsage(pid: pid, name: "fixture-process-\(i)",
                                          executablePath: "/__FinderX_MotionFixture__/NoSuchProcess",
                                          cpuPercent: cpu, memoryBytes: bytes)
            processes.append(item)
        }
        var ports: [ListeningPortEntry] = []
        ports.reserveCapacity(320)
        let portPath = "/__FinderX_MotionFixture__/NoSuchPort"
        let portURL = URL(fileURLWithPath: portPath)
        for i in 0..<320 {
            let port: Int = 30_000 + i
            let pid = Int32(400_000 + i)
            let item = ListeningPortEntry(id: "fixture-port-\(i)", port: port,
                                          protocolName: "TCP", bindAddress: "127.0.0.1",
                                          endpointDisplay: "127.0.0.1:\(port)", pid: pid,
                                          processName: "fixture-port-process-\(i)", userName: "fixture",
                                          executablePath: portPath, revealURL: portURL, isSystemCritical: false)
            ports.append(item)
        }
        view.renderTableMotionFixture(processes:processes)
        XCTAssertEqual(view.motionFixtureRowCount,160)
        try measure("process-160-sort-scroll-10Hz",view:view,screen:screen,interval:0.10) { i in
            view.applySearchFilter(i%7==0 ? "fixture-process-1" : "")
            view.sortTableMotionFixture(step:i)
        }
        view.applySearchFilter("")
        view.renderTableMotionFixture(ports:ports)
        XCTAssertEqual(view.motionFixtureRowCount,320)
        try measure("port-320-sort-scroll-10Hz",view:view,screen:screen,interval:0.10) { i in
            view.applySearchFilter(i%7==0 ? "fixture-port-process-1" : "")
            view.sortTableMotionFixture(step:i)
        }
    }

    @MainActor
    func testDynamicIslandHUDMixedEventBurst() throws {
        let screen = try screen()
        let fixture = DynamicIslandHUD.motionFixture()
        fixture.presentMotionFixture(step:0)
        defer { fixture.dismissMotionFixture() }
        let view = try XCTUnwrap(fixture.motionFixtureView)
        RunLoop.main.run(until:Date().addingTimeInterval(0.5))
        // Same capsule, real mode morph/reused meter and progress content.
        // No calls to shared HUD or system service; pending transient dismiss
        // callbacks exercise the real generation/restore branch.
        try measure("HUD-mixed-progress-meter-media-status-20Hz",view:view,screen:screen,seconds:5,interval:0.05) { i in
            fixture.presentMotionFixture(step:i)
        }
        try measure("HUD-transient-expiry-restore-2Hz",view:view,screen:screen,seconds:4,interval:0.5) { i in
            fixture.presentMotionFixture(step:i)
        }
    }

    @MainActor
    func testSettingsNavigationAndSearchWithSyntheticNativeRows() throws {
        let screen = try screen()
        let navigation = SettingsNavigationController()
        let routes = SettingsRoute.allCases
        // Actual navigation controller, shared preference cards/switches, search
        // index and mount animations; not the live SettingsWindowController,
        // which also interrogates system permissions and hardware services.
        for route in routes {
            let stack = navigation.addPage(route)
            for section in 0..<3 {
                stack.addArrangedSubview(SettingsUI.makeSectionHeader("Fixture section \(section)"))
                let rows = (0..<6).map { i in
                    SettingsUI.makeToggleRow(title:"\(route.rawValue) Fixture option \(section)-\(i)",
                                           subtitle:"Synthetic searchable description for layout and navigation",toggle:NSSwitch())
                }
                let card = SettingsUI.makeCard(rows:rows)
                stack.addArrangedSubview(card)
                card.widthAnchor.constraint(equalTo:stack.widthAnchor,constant:-2*SettingsNavigationController.pageHorizontalInset).isActive=true
            }
        }
        navigation.finishSetup()
        let p = panel(navigation.view,screen:screen,title:"Finder X · Synthetic settings navigation")
        defer { p.orderOut(nil); p.contentView=nil; p.close() }
        navigation.setInitialSidebarWidth()
        try measure("settings-19-routes-342-rows-navigation-5Hz",view:navigation.view,screen:screen,interval:0.2) { i in
            navigation.selectPage(routes[i % routes.count])
        }
        try measure("settings-search-type-select-10Hz",view:navigation.view,screen:screen,interval:0.10) { i in
            navigation.search(i%4==0 ? "" : routes[i % routes.count].rawValue+" fixture")
            if i%3==0 && !navigation.searchResultTitles.isEmpty { navigation.selectSearchResult(at:0) }
        }
    }
}
#endif

#if DEBUG
import AppKit
import QuartzCore
import XCTest
@testable import FinderX

/// Actual AgentHubView list, filter, selection, and subtab rendering with
/// synthetic in-memory records and disposable preview files. No real Agent
/// scans/configuration, sessions, export, symlink, deletion or clipboard access.
final class AgentHubExpandedPerformanceTests: XCTestCase {
    @MainActor
    func testNativeAgentHubLargeListsFilteringTabSwitchAndDetail() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_EXTENDED_PERF"] == "1" else {
            throw XCTSkip("Opt-in native Agent Hub synthetic dataset")
        }
        guard #available(macOS 14, *), !FinderMotion.shouldReduceMotion else { throw XCTSkip("Requires display-linked motion") }
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderXAgentHubExpandedFixture-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let before = try XCTUnwrap(MotionLabResourceSample.read())
        let view = try AgentHubView.makePerformanceFixture(root: root)
        defer { view.performanceDispose() }
        let w = min(CGFloat(1080),screen.visibleFrame.width-40)
        let h = min(CGFloat(630),screen.visibleFrame.height-50)
        guard w >= 700,h >= 450 else { throw XCTSkip("Fixture needs sufficient visible window area") }
        let panel = NSPanel(contentRect: NSRect(x:screen.visibleFrame.midX-w/2,y:screen.visibleFrame.midY-h/2,width:w,height:h),
                            styleMask:[.titled,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.title = "Finder X · Synthetic Agent Hub benchmark"
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary]
        panel.contentView = view
        panel.setContentSize(NSSize(width: w, height: h))
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil); panel.contentView = nil; panel.close() }
        func waitForProjection(_ query: String = "", rows: Int) -> Bool {
            let deadline = Date().addingTimeInterval(3)
            repeat {
                let state = view.performanceState
                if !state.filtering, state.appliedPromptQuery == query, state.rows == rows { return true }
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            } while Date() < deadline
            return false
        }
        RunLoop.main.run(until:Date().addingTimeInterval(0.35))
        XCTAssertTrue(waitForProjection(rows: 4000))
        XCTAssertEqual(view.performanceState.rows,4000)
        XCTAssertFalse(view.performanceState.scanning)
        let rate=min(120,screen.maximumFramesPerSecond)
        func p95(_ values:[Double])->Double {
            guard !values.isEmpty else { return 0 }
            let sorted=values.sorted()
            return sorted[max(0,Int(ceil(Double(sorted.count)*0.95))-1)]
        }
        func measure(_ label:String,seconds:Double=3.0,interval:Double=0.12,action:((Int)->Void)?=nil)throws {
            let meter=MotionLabFrameMeter()
            var report:MotionLabFrameReport?
            var operations:[Double]=[]
            var step=0
            let timerTarget=ExpandedPerformanceTimerTarget {
                guard let action else { return }
                let begin=CACurrentMediaTime()
                action(step);step += 1
                operations.append((CACurrentMediaTime()-begin)*1000)
                XCTAssertFalse(view.performanceState.scanning,"Fixture must never invoke a live scan")
            }
            let timer=Timer(timeInterval:interval,target:timerTarget,
                            selector:#selector(ExpandedPerformanceTimerTarget.fire(_:)),userInfo:nil,repeats:true)
            guard meter.start(view:view,requestedFPS:rate,seconds:seconds,completion:{report=$0}) else {
                throw XCTSkip("Display link unavailable")
            }
            if action != nil { RunLoop.main.add(timer,forMode:.common) }
            defer { timer.invalidate();meter.stop() }
            let end=Date().addingTimeInterval(seconds+2)
            while report == nil && Date()<end { RunLoop.main.run(until:Date().addingTimeInterval(0.02)) }
            let result=try XCTUnwrap(report)
            let resources=try XCTUnwrap(result.resources)
            XCTAssertGreaterThan(result.frames,1)
            print(String(format:"AGENT_HUB_EXPANDED %@ %dHz %.2f callbacks/s P95 %.2fms max %.2fms dropped %d | CPU %.2f%% footprint %.2f -> %.2f peak %.2f RSS %.2fMiB | operations %d P95 %.2fms max %.2fms (main process only)",
                         label,rate,result.fps,result.p95Milliseconds,result.maxMilliseconds,result.droppedFrames,
                         resources.cpuPercent,resources.initialFootprintMiB,resources.finalFootprintMiB,
                         resources.peakFootprintMiB,resources.finalRSSMiB,step,p95(operations),operations.max() ?? 0))
        }
        try measure("idle 4000 loaded prompts",seconds:2.2)
        try measure("native large list scrolling",interval:0.045) { step in
            view.performanceScroll(fraction:Double(step % 49)/48)
        }
        XCTAssertGreaterThan(view.performanceState.visibleY,0)
        var previousQuery: String?
        var latencies: [Double] = []
        var commits: [Double] = []
        try measure("4000 prompt substring filters",interval:0.24) { step in
            let state = view.performanceState
            if let previousQuery, state.appliedPromptQuery == previousQuery, !state.filtering {
                XCTAssertEqual(state.rows, 400)
                latencies.append(state.lastFilterLatencyMs)
                commits.append(state.lastCommitMs)
            }
            let query = "fixture-token-\(step%10)"
            previousQuery = query
            view.applySearchFilter(query)
        }
        if let previousQuery {
            XCTAssertTrue(waitForProjection(previousQuery, rows: 400))
            let state = view.performanceState
            latencies.append(state.lastFilterLatencyMs)
            commits.append(state.lastCommitMs)
        }
        XCTAssertGreaterThan(latencies.count, 5, "Most queries must settle within the 240ms stress interval")
        print(String(format: "AGENT_HUB_FILTER_SETTLED n=%d end-to-end P95 %.2fms max %.2fms main commit P95 %.2fms max %.2fms",
                     latencies.count, p95(latencies), latencies.max() ?? 0, p95(commits), commits.max() ?? 0))
        view.applySearchFilter("")
        XCTAssertTrue(waitForProjection(rows: 4000))
        let counts=[4000,640,80,240,600]
        try measure("five actual subtabs with loaded data",seconds:3.4,interval:0.22) { step in
            let tab=(step+1)%5
            view.performanceSwitchTab(tab)
            XCTAssertEqual(view.performanceState.tab,tab)
            XCTAssertEqual(view.performanceState.rows,counts[tab])
        }
        view.performanceSwitchTab(0)
        XCTAssertTrue(waitForProjection(rows: 4000))
        try measure("synthetic markdown detail selection",seconds:3.6,interval:0.58) { step in
            view.performanceSelectRow((step*211)%4000)
            XCTAssertTrue(view.performanceState.detailVisible)
        }
        XCTAssertGreaterThanOrEqual(view.performanceState.selected,0)
        view.performanceDispose()
        RunLoop.main.run(until:Date().addingTimeInterval(0.3))
        XCTAssertEqual(view.performanceState.rows,0)
        XCTAssertFalse(view.performanceState.scanning)
        let after=try XCTUnwrap(MotionLabResourceSample.read())
        print(String(format:"AGENT_HUB_EXPANDED synthetic arrays released footprint %.2f -> %.2fMiB; WebKit helper processes excluded",
                     before.footprintMiB,after.footprintMiB))
    }
}
#endif

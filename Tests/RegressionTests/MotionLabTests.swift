import AppKit
import QuartzCore
import XCTest
@testable import FinderX

final class MotionLabTests: XCTestCase {
    func testFrameMeterReportsObservedCadenceAndPercentile() {
        let result = MotionLabFrameReport.calculate([1, 1.01, 1.02, 1.05, 1.06], targetFPS: 120)
        XCTAssertEqual(result.frames, 5)
        XCTAssertEqual(result.fps, 4.0 / 0.06, accuracy: 0.01)
        XCTAssertEqual(result.p95Milliseconds, 30, accuracy: 0.01)
        XCTAssertEqual(result.maxMilliseconds, 30, accuracy: 0.01)
        XCTAssertEqual(MotionLabFrameReport.calculate([], targetFPS: 60).fps, 0)
    }

    func testResourceReportUsesCumulativeCPUAndSampledFootprint() throws {
        let start = MotionLabResourceSample(time: 10, cpuSeconds: 2, footprintMiB: 120, rssMiB: 200)
        let end = MotionLabResourceSample(time: 14, cpuSeconds: 3, footprintMiB: 130, rssMiB: 210)
        let report = try XCTUnwrap(MotionLabResourceReport.calculate(start: start, end: end, sampledPeak: 175))
        XCTAssertEqual(report.cpuPercent, 25)
        XCTAssertEqual(report.initialFootprintMiB, 120)
        XCTAssertEqual(report.peakFootprintMiB, 175)
        XCTAssertEqual(report.finalFootprintMiB, 130)
        XCTAssertEqual(report.finalRSSMiB, 210)
        XCTAssertNil(MotionLabResourceReport.calculate(start: end, end: start, sampledPeak: 175))
    }

    func testResourceWakeupsUseCumulativeDeltasAndNeverInventMissingData() throws {
        let start = MotionLabResourceSample(time: 10,cpuSeconds: 1,footprintMiB:10,rssMiB:12,
                                            platformIdleWakeups:20,interruptWakeups:100)
        let end = MotionLabResourceSample(time: 12,cpuSeconds: 1.5,footprintMiB:11,rssMiB:13,
                                          platformIdleWakeups:24,interruptWakeups:112)
        let report = try XCTUnwrap(MotionLabResourceReport.calculate(start:start,end:end,sampledPeak:13))
        XCTAssertEqual(report.idleWakeupsPerSecond,2)
        XCTAssertEqual(report.interruptWakeupsPerSecond,6)
        let unavailable = MotionLabResourceSample(time:12,cpuSeconds:1.5,footprintMiB:11,rssMiB:13)
        XCTAssertNil(MotionLabResourceReport.calculate(start:start,end:unavailable,sampledPeak:13)?.idleWakeupsPerSecond)
    }

    @MainActor
    func testTransientSnapshotScaleIsBoundedWithoutUpscaling() {
        XCTAssertEqual(MotionSnapshotCapture.scale(for: 1, size: CGSize(width: 1040, height: 600)), 1)
        XCTAssertEqual(MotionSnapshotCapture.scale(for: 2, size: CGSize(width: 1040, height: 600)), 1.5, accuracy: 0.001)
        XCTAssertEqual(MotionSnapshotCapture.scale(for: 2, size: CGSize(width: 3000, height: 1500)), 1)
    }

    @MainActor
    func testOffscreenWorkspaceKeepsLiveHostsForAllLayouts() throws {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("FinderXLiveGeometry-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let grid = QuadGridViewController(initialLayout: .four, initialPanePaths: Array(repeating: temporary.path, count: 4))
        grid.view.frame = CGRect(x: 0, y: 0, width: 1040, height: 600)
        grid.view.layoutSubtreeIfNeeded()
        let hosts = try grid.panes.map { try XCTUnwrap($0.view.superview) }
        defer { grid.setTabActive(false) }
        for layout in WorkspaceLayout.allCases {
            grid.setLayout(layout)
            XCTAssertEqual(hosts.filter { !$0.isHidden }.count, layout.paneCount)
            XCTAssertFalse(grid.view.subviews.contains { $0 is MotionTransitionShieldView })
            if layout.paneCount > 1 {
                let index = layout.paneCount - 1
                grid.toggleFocusMaximize(paneIndex: index)
                XCTAssertEqual(hosts.filter { !$0.isHidden }.count, 1)
                XCTAssertFalse(hosts[index].isHidden)
                grid.toggleFocusMaximize(paneIndex: index)
                XCTAssertEqual(hosts.filter { !$0.isHidden }.count, layout.paneCount)
            }
            for (idx, pane) in grid.panes.enumerated() { XCTAssertTrue(pane.view.superview === hosts[idx]) }
        }
    }

    @MainActor
    func testWorkspaceDividerGutterCapturesResizeWithoutStealingFileRows() throws {
        _ = NSApplication.shared
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("FinderXDivider-\(UUID())",isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        var paths:[String]=[]
        for idx in 0..<4 {
            let folder=root.appendingPathComponent("Pane-\(idx)",isDirectory:true)
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            try Data("fixture".utf8).write(to:folder.appendingPathComponent("file-\(idx).txt"))
            paths.append(folder.path)
        }
        let grid=QuadGridViewController(initialLayout:.four,initialPanePaths:paths,syncToGlobalStorage:false)
        let win=NSWindow(contentRect:NSRect(x:0,y:0,width:1000,height:650),styleMask:[.titled,.resizable],backing:.buffered,defer:false)
        win.isReleasedWhenClosed=false
        grid.view.frame=CGRect(x:0,y:0,width:1000,height:650)
        win.contentViewController=grid
        win.setContentSize(NSSize(width:1000,height:650))
        grid.view.frame=CGRect(x:0,y:0,width:1000,height:650)
        defer { grid.setTabActive(false);win.contentViewController=nil;win.close() }
        let outer=try XCTUnwrap(grid.view.subviews.compactMap{$0 as? NSSplitView}.first)
        let top=try XCTUnwrap(outer.arrangedSubviews.first as? NSSplitView)
        let bottom=try XCTUnwrap(outer.arrangedSubviews.last as? NSSplitView)
        func settle() { for _ in 0..<4 { grid.view.layoutSubtreeIfNeeded() } }
        for pane in grid.panes {
            pane.setBrowsingMode(.list,persist:false)
            let table=try XCTUnwrap(pane.view.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? NSOutlineView }.first)
            let deadline=Date().addingTimeInterval(3)
            while table.numberOfRows == 0 && Date() < deadline { RunLoop.main.run(until:Date().addingTimeInterval(0.02)) }
            XCTAssertEqual(table.numberOfRows,1)
            if table.numberOfRows > 0 { table.selectRowIndexes(IndexSet(integer:0),byExtendingSelection:false) }
            XCTAssertEqual(pane.selectedFileItems().count,1)
        }
        for layout in [WorkspaceLayout.two, .twoVertical, .three, .four] {
            grid.setLayout(layout);settle()
            RunLoop.main.run(until:Date().addingTimeInterval(0.45));settle()
            for split in [top,outer,bottom] where !split.isHiddenOrHasHiddenAncestor && split.arrangedSubviews.filter({!$0.isHidden}).count == 2 {
                split.setPosition((split.isVertical ? split.bounds.width : split.bounds.height)*0.43,ofDividerAt:0)
                settle()
                let first=split.arrangedSubviews[0].frame
                let second=split.arrangedSubviews[1].frame
                let start=split.isVertical ? min(first.maxX,second.maxX) : min(first.maxY,second.maxY)
                let end=split.isVertical ? max(first.minX,second.minX) : max(first.minY,second.minY)
                XCTAssertEqual(end-start,10,accuracy:0.5)
                let center=(start+end)/2
                print("WORKSPACE_DIVIDER layout=\(layout) vertical=\(split.isVertical) gutter=\(end-start) split=\(split.frame) root=\(grid.view.frame) nativeThickness=\(split.dividerThickness) first=\(first) second=\(second)")
                func hit(_ along:CGFloat)->NSView? {
                    let point=split.isVertical ? NSPoint(x:along,y:split.bounds.midY) : NSPoint(x:split.bounds.width*0.25,y:along)
                    return grid.view.hitTest(split.convert(point,to:grid.view.superview))
                }
                for delta:CGFloat in [-4,-2,0,2,4] { XCTAssertTrue(hit(center+delta) === split,"native divider owns full gutter: \(String(describing:hit(center+delta)))") }
                for outside in [start-3,end+3] {
                    let target=hit(outside)
                    XCTAssertNotNil(target)
                    XCTAssertFalse(target is NSSplitView,"outside gutter remains a file pane")
                    XCTAssertTrue(grid.visiblePanes.contains { pane in target === pane.view || target?.isDescendant(of:pane.view) == true || target === pane.view.superview })
                }
                // Send a complete mouse-down/drag/up to the actual native
                // divider through its hit-test result; no global CGEvents.
                let point=split.isVertical ? NSPoint(x:center+3,y:split.bounds.midY) : NSPoint(x:split.bounds.width*0.25,y:center+3)
                let shifted=split.isVertical ? NSPoint(x:point.x+42,y:point.y) : NSPoint(x:point.x,y:point.y+42)
                let time=ProcessInfo.processInfo.systemUptime
                func event(_ type:NSEvent.EventType,_ position:NSPoint,_ offset:TimeInterval) throws -> NSEvent {
                    try XCTUnwrap(NSEvent.mouseEvent(with:type,location:split.convert(position,to:nil),
                        modifierFlags:[],timestamp:time+offset,windowNumber:win.windowNumber,context:nil,
                        eventNumber:42,clickCount:1,pressure:type == .leftMouseUp ? 0 : 1))
                }
                let selections=grid.panes.map { $0.selectedFileItems().map(\.url) }
                let target=try XCTUnwrap(hit(center+3))
                NSApp.postEvent(try event(.leftMouseUp,shifted,0.02),atStart:true)
                NSApp.postEvent(try event(.leftMouseDragged,shifted,0.01),atStart:true)
                target.mouseDown(with:try event(.leftMouseDown,point,0))
                settle()
                let moved=split.isVertical ? split.arrangedSubviews[0].frame.width : split.arrangedSubviews[0].frame.height
                let prior=split.isVertical ? first.width : first.height
                print("WORKSPACE_DIVIDER_DRAG before=\(prior) after=\(moved)")
                XCTAssertGreaterThan(abs(moved-prior),20,"actual pointer drag adjusts split")
                XCTAssertEqual(grid.panes.map { $0.selectedFileItems().map(\.url) },selections)
                for (idx,path) in paths.enumerated() {
                    XCTAssertTrue(FileManager.default.fileExists(atPath:path+"/file-\(idx).txt"))
                }
            }
            XCTAssertEqual(grid.currentPanePaths,paths)
        }
        grid.setLayout(.one);settle()
        RunLoop.main.run(until:Date().addingTimeInterval(0.45))
        XCTAssertEqual(grid.visiblePanes.count,1)
    }

    @MainActor
    func testTwoVerticalLayoutStacksPanesAndPreservesDirectories() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderXTwoVertical-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let dir0 = root.appendingPathComponent("Top", isDirectory: true)
        let dir1 = root.appendingPathComponent("Bottom", isDirectory: true)
        try FileManager.default.createDirectory(at: dir0, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dir1, withIntermediateDirectories: true)
        let grid = QuadGridViewController(initialLayout: .twoVertical, initialPanePaths: [dir0.path, dir1.path], syncToGlobalStorage: false)
        grid.view.frame = CGRect(x: 0, y: 0, width: 900, height: 640)
        grid.view.layoutSubtreeIfNeeded()
        defer { grid.setTabActive(false) }

        XCTAssertEqual(grid.panes.count, 2)
        XCTAssertEqual(grid.visiblePanes.count, 2)
        let f0 = grid.panes[0].view.convert(grid.panes[0].view.bounds, to: grid.view)
        let f1 = grid.panes[1].view.convert(grid.panes[1].view.bounds, to: grid.view)
        XCTAssertEqual(f0.width, f1.width, accuracy: 1)
        XCTAssertTrue(f0.intersection(f1).isEmpty || f0.intersection(f1).height <= 1)
        XCTAssertNotEqual(f0.midY, f1.midY)

        grid.toggleFocusMaximize(paneIndex: 1)
        XCTAssertEqual(grid.panes.compactMap { $0.view.superview }.filter { !$0.isHidden }.count, 1)
        XCTAssertFalse(try XCTUnwrap(grid.panes[1].view.superview).isHidden)
        grid.toggleFocusMaximize(paneIndex: 1)
        XCTAssertEqual(grid.panes.compactMap { $0.view.superview }.filter { !$0.isHidden }.count, 2)

        grid.setLayout(.two)
        grid.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(grid.panes.count, 2)
        XCTAssertEqual(grid.visiblePanes.map(\.currentDirectory.path), [dir0.path, dir1.path])
        let h0 = grid.panes[0].view.convert(grid.panes[0].view.bounds, to: grid.view)
        let h1 = grid.panes[1].view.convert(grid.panes[1].view.bounds, to: grid.view)
        XCTAssertEqual(h0.height, h1.height, accuracy: 1)
        XCTAssertTrue(h0.intersection(h1).isEmpty || h0.intersection(h1).width <= 1)
    }

    @MainActor
    func testGridAndListShareSelectionIncludingAnExplicitDeselect() throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("example".utf8).write(to: directory.appendingPathComponent("sample.txt"))
        let pane = FilePaneViewController(paneIndex: 0, initialURL: directory)
        defer { pane.setUpdatesPaused(true) }
        pane.view.frame = CGRect(x: 0, y: 0, width: 840, height: 480)
        pane.setBrowsingMode(.list, persist: false)
        pane.view.layoutSubtreeIfNeeded()
        let list = try XCTUnwrap(pane.view.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? NSOutlineView }.first)
        let deadline = Date().addingTimeInterval(3)
        while list.numberOfRows == 0 && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertEqual(list.numberOfRows, 1)
        guard list.numberOfRows == 1 else { return }
        list.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        let url = try XCTUnwrap(pane.selectedFileItems().first?.url)
        pane.setBrowsingMode(.thumbnails, persist: false)
        let grid = try XCTUnwrap(pane.view.subviews.compactMap { $0 as? PaneThumbnailsView }.first)
        XCTAssertEqual(pane.selectedFileItems().map(\.url), [url])
        grid.select([], scrollToSelection: true)
        XCTAssertTrue(pane.selectedFileItems().isEmpty)
        pane.setBrowsingMode(.list, persist: false)
        XCTAssertTrue(pane.selectedFileItems().isEmpty, "The previously selected row must stay deselected")
        pane.setBrowsingMode(.thumbnails, persist: false)
        grid.select([url], scrollToSelection: false)
        pane.setBrowsingMode(.list, persist: false)
        XCTAssertEqual(pane.selectedFileItems().map(\.url), [url])
        list.deselectAll(nil)
        pane.setBrowsingMode(.thumbnails, persist: false)
        XCTAssertTrue(pane.selectedFileItems().isEmpty)
    }

    @MainActor
    func testDirectoryRowsRecycleWithoutCarryingSelectionAcrossScrolls() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for index in 0..<320 {
            try Data().write(to: root.appendingPathComponent("row-\(index).txt"))
        }
        let panel = NSPanel(contentRect: CGRect(x: -10000, y: -10000, width: 780, height: 420),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let pane = FilePaneViewController(paneIndex: 0, initialURL: root)
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.contentViewController = pane
        panel.setContentSize(NSSize(width: 780, height: 420))
        defer {
            pane.setUpdatesPaused(true)
            panel.orderOut(nil)
            panel.contentViewController = nil
            panel.close()
        }
        pane.setBrowsingMode(.list, persist: false)
        panel.orderFrontRegardless()
        pane.view.layoutSubtreeIfNeeded()
        let list = try XCTUnwrap(pane.view.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? NSOutlineView }.first)
        // This test measures row recycling and selection correctness, not
        // directory-load latency. The preceding native window matrix can
        // temporarily occupy the main run loop and metadata workers. Wait
        // for the full real snapshot with a bounded deadline; report the
        // observed load time separately (performance has its own gates).
        let loadStart = ProcessInfo.processInfo.systemUptime
        let deadline = loadStart + 12
        while list.numberOfRows < 320 && ProcessInfo.processInfo.systemUptime < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        let elapsed = ProcessInfo.processInfo.systemUptime - loadStart
        print("MOTION_ROW_RECYCLE_FIXTURE_LOAD elapsed=\(elapsed)s rows=\(list.numberOfRows)")
        guard list.numberOfRows == 320 else { return XCTFail("Directory fixture did not load: \(list.numberOfRows)/320 rows in \(elapsed)s; observed=\(DirectoryContents.shared.isObserved(root))") }
        var identities = Set<ObjectIdentifier>()
        for index in 0..<36 {
            let target = (index * 53) % 310
            list.scrollRowToVisible(target)
            list.selectRowIndexes(IndexSet(integer: target), byExtendingSelection: false)
            list.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            let visible = list.rows(in: list.visibleRect)
            XCTAssertTrue(NSLocationInRange(target, visible))
            for row in visible.location..<NSMaxRange(visible) {
                let view = try XCTUnwrap(list.rowView(atRow: row, makeIfNecessary: true) as? GlassListRowView)
                XCTAssertNotNil(view.identifier)
                XCTAssertEqual(view.isSelected, row == target)
                identities.insert(ObjectIdentifier(view))
            }
        }
        XCTAssertGreaterThan(identities.count, 1)
        XCTAssertLessThan(identities.count, 100, "Detached rows should be reused instead of accumulating on every scroll")
    }

    @MainActor
    func testTransitionShieldBlocksTransparentLiveControlsAndReleasesOnRemoval() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        let live = NSView(frame: root.bounds)
        let button = NSButton(frame: NSRect(x: 20, y: 20, width: 110, height: 28))
        live.addSubview(button)
        root.addSubview(live)
        live.alphaValue = 0
        let point = NSPoint(x: 40, y: 30)
        XCTAssertTrue(root.hitTest(point) === button)
        let shield = MotionTransitionShieldView(frame: root.bounds)
        root.addSubview(shield, positioned: .above, relativeTo: live)
        XCTAssertTrue(root.hitTest(point) === shield)
        shield.removeFromSuperview()
        live.alphaValue = 1
        XCTAssertTrue(root.hitTest(point) === button)
    }
}

/// Opt-in benchmark opens a nonactivating panel containing the *actual* workspace with
/// generated temporary files. It does not use the user's workspace or persist the layout.
/// Run explicitly: FINDERX_MOTION_BENCHMARK=1 swift test --filter MotionWorkspaceBenchmarkTests
final class MotionWorkspaceBenchmarkTests: XCTestCase {
    @MainActor
    func testDisplayLinkCadenceForRealWorkspace() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_MOTION_BENCHMARK"] == "1" else {
            throw XCTSkip("Opt-in visible workspace benchmark")
        }
        guard !FinderMotion.shouldReduceMotion else {
            throw XCTSkip("Reduce Motion is enabled")
        }
        _ = NSApplication.shared
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { throw XCTSkip("No display") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderXMotionBenchmark-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var paths: [String] = []
        for i in 0..<4 {
            let folder = root.appendingPathComponent("Pane-\(i)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for file in 0..<24 {
                try Data("Motion test\n".utf8).write(to: folder.appendingPathComponent("Fixture-\(file).txt"))
            }
            paths.append(folder.path)
        }
        let grid = QuadGridViewController(initialLayout: .one, initialPanePaths: paths, syncToGlobalStorage: false)
        let vf = screen.visibleFrame
        let width = min(1040, vf.width - 24), height = min(600, vf.height - 48)
        let panel = NSPanel(contentRect: NSRect(x: vf.maxX-width-12, y: vf.minY+20, width: width, height: height),
                            styleMask: [.titled,.nonactivatingPanel], backing: .buffered, defer: false, screen: screen)
        panel.title = "Finder X · Workspace benchmark (temporary fixtures)"
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        grid.view.frame = CGRect(x: 0, y: 0, width: width, height: height)
        panel.contentViewController = grid
        panel.orderFrontRegardless()
        grid.view.layoutSubtreeIfNeeded()
        grid.setLayout(.four)
        defer { grid.setTabActive(false); panel.orderOut(nil); panel.close() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.45))
        // Verify the same actual view instances stay mounted; NSSplitView owns only divider geometry.
        let hosts = try grid.panes.map { try XCTUnwrap($0.view.superview) }
        let slots = try XCTUnwrap(grid.view.subviews.compactMap { $0 as? NSSplitView }.first)
        let top = try XCTUnwrap(slots.arrangedSubviews.first as? NSSplitView)
        let canvas = try XCTUnwrap(hosts[0].superview)
        func visibleHosts() -> [NSView] { hosts.filter { !$0.isHidden } }
        func assertLayout() {
            XCTAssertEqual(visibleHosts().count, grid.focusedPaneIndex == nil ? grid.layout.rawValue : 1)
            for host in visibleHosts() {
                XCTAssertGreaterThan(host.frame.width, 10)
                XCTAssertGreaterThan(host.frame.height, 10)
                XCTAssertEqual(host.subviews.first?.frame.size, host.bounds.size)
            }
            for (idx, pane) in grid.panes.enumerated() { XCTAssertTrue(pane.view.superview === hosts[idx]) }
            XCTAssertFalse(grid.view.subviews.contains { $0 is MotionTransitionShieldView })
        }
        assertLayout()
        let fullWidth = canvas.bounds.width
        let original = hosts[0].frame
        top.setPosition(fullWidth * 0.4, ofDividerAt: 0)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        let custom = hosts[0].frame
        XCTAssertNotEqual(original.width, custom.width)
        let dividerPoint = canvas.convert(CGPoint(x: custom.maxX + top.dividerThickness / 2, y: custom.midY), to: grid.view.superview)
        XCTAssertTrue(grid.view.hitTest(dividerPoint) === top, "Pane canvas must pass native divider input through")
        grid.toggleFocusMaximize(paneIndex: 3)
        XCTAssertTrue(grid.view.subviews.contains { $0 is MotionTransitionShieldView })
        XCTAssertNotNil(hosts[3].layer?.animation(forKey: "fx.paneBounds.w"))
        XCTAssertNotNil(hosts[3].layer?.animation(forKey: "fx.paneBounds.h"))
        RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        let incoming = try XCTUnwrap(hosts[3].layer?.presentation())
        let midway = incoming.bounds.size
        XCTAssertGreaterThan(midway.width, 10)
        grid.toggleFocusMaximize(paneIndex: 3)
        let reverseWidth = try XCTUnwrap(hosts[3].layer?.animation(forKey: "fx.paneBounds.w") as? CABasicAnimation)
        let reverseHeight = try XCTUnwrap(hosts[3].layer?.animation(forKey: "fx.paneBounds.h") as? CABasicAnimation)
        let reverseStart = CGSize(width: try XCTUnwrap(reverseWidth.fromValue as? NSNumber).doubleValue,
                              height: try XCTUnwrap(reverseHeight.fromValue as? NSNumber).doubleValue)
        XCTAssertEqual(reverseStart.width, midway.width, accuracy: 24)
        XCTAssertEqual(reverseStart.height, midway.height, accuracy: 24)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        assertLayout()
        XCTAssertEqual(hosts[0].frame.width, custom.width, accuracy: 2)
        // Repeat in one turn before Core Animation has presented the first transaction.
        let settledSize = hosts[3].frame.size
        grid.toggleFocusMaximize(paneIndex: 3)
        grid.toggleFocusMaximize(paneIndex: 3)
        let immediateWidth = try XCTUnwrap(hosts[3].layer?.animation(forKey: "fx.paneBounds.w") as? CABasicAnimation)
        let immediateHeight = try XCTUnwrap(hosts[3].layer?.animation(forKey: "fx.paneBounds.h") as? CABasicAnimation)
        let immediateStart = CGSize(width: try XCTUnwrap(immediateWidth.fromValue as? NSNumber).doubleValue,
                              height: try XCTUnwrap(immediateHeight.fromValue as? NSNumber).doubleValue)
        XCTAssertEqual(immediateStart.width, settledSize.width, accuracy: 24)
        XCTAssertEqual(immediateStart.height, settledSize.height, accuracy: 24)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        assertLayout()
        grid.setLayout(.one)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        assertLayout()
        grid.setLayout(.four)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        assertLayout()
        let levels = Array(Set([min(60,screen.maximumFramesPerSecond), screen.maximumFramesPerSecond])).sorted()
        // Compare idle vs actual transitions under the same workload and screen. A long wall
        // interval overlapping synchronous setup is distinct from a long display timestamp
        // interval while no setup is happening; neither alone proves a GPU bottleneck.
        func measure(rate: Int, name: String, action: ((Int) -> Void)? = nil) throws {
            let meter = MotionLabFrameMeter()
            var result: MotionLabFrameReport?
            var samples: [(wall: Double, display: Double, target: Double)] = []
            var setup: [(start: Double, end: Double)] = []
            var step = 0
            let timer = Timer(timeInterval: 0.52, repeats: true) { _ in
                MainActor.assumeIsolated {
                    guard let action else { return }
                    let before = CACurrentMediaTime()
                    action(step)
                    step += 1
                    setup.append((before, CACurrentMediaTime()))
                }
            }
            guard meter.start(view: grid.view, requestedFPS: rate, seconds: 3.5, onSample: { wall, display, target in
                samples.append((wall,display,target))
            }, completion: { result = $0 }) else { throw XCTSkip("Display link unavailable") }
            RunLoop.main.add(timer, forMode: .common)
            let deadline = Date().addingTimeInterval(5)
            while result == nil, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            timer.invalidate()
            meter.stop()
            let report = try XCTUnwrap(result)
            let resources = try XCTUnwrap(report.resources)
            print(String(format:"FinderX fixture resources %@ %dHz: CPU %.1f%% of one core, footprint start %.1f MiB, sampled peak %.1f MiB, end %.1f MiB, RSS %.1f MiB",name,rate,resources.cpuPercent,resources.initialFootprintMiB,resources.peakFootprintMiB,resources.finalFootprintMiB,resources.finalRSSMiB))
            XCTAssertGreaterThan(report.frames, 1)
            let threshold = 1.5 / Double(rate)
            var lateSetup = 0, lateDuringAnimation = 0, lateOutsideAnimation = 0, lateDisplay = 0
            for (a,b) in zip(samples,samples.dropFirst()) {
                if b.display-a.display > threshold { lateDisplay += 1 }
                guard b.wall-a.wall > threshold else { continue }
                if setup.contains(where: { $0.start < b.wall && $0.end > a.wall }) { lateSetup += 1 }
                else if setup.contains(where: { $0.end < b.wall && $0.end+0.28 > a.wall }) { lateDuringAnimation += 1 }
                else { lateOutsideAnimation += 1 }
            }
            let maxSetup = setup.map { ($0.end-$0.start)*1000 }.max() ?? 0
            print(String(format:"FinderX motion %@ target %d Hz: %.2f fps P95 %.2fms max %.2fms | setup max %.2fms | late intervals setup=%d animate=%d outside=%d display=%d (%d samples)",
                         name,rate,report.fps,report.p95Milliseconds,report.maxMilliseconds,maxSetup,
                         lateSetup,lateDuringAnimation,lateOutsideAnimation,lateDisplay,report.frames))
        }
        for rate in levels {
            try measure(rate: rate,name: "idle")
            try measure(rate: rate,name: "layout-focus") { step in
                switch step % 4 {
                case 0: grid.setLayout(.two)
                case 1: grid.setLayout(.four)
                case 2: grid.toggleFocusMaximize(paneIndex: 0)
                default: grid.toggleFocusMaximize(paneIndex: 0)
                }
            }
            if let focused = grid.focusedPaneIndex { grid.toggleFocusMaximize(paneIndex: focused) }
            grid.setLayout(.four)
            RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        }
        if let rate = levels.last {
            grid.setActivePane(index: 0, focus: false)
            try measure(rate: rate,name: "directory-and-view") { step in
                switch step % 4 {
                case 0: grid.activePane.navigate(to: URL(fileURLWithPath: paths[1]))
                case 1: grid.activePane.setBrowsingMode(.thumbnails,persist:false)
                case 2: grid.activePane.navigate(to: URL(fileURLWithPath: paths[0]))
                default: grid.activePane.setBrowsingMode(.list,persist:false)
                }
            }
        }
    }
}

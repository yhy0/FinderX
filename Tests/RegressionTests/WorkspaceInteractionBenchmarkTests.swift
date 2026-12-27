import AppKit
import QuartzCore
import XCTest
@testable import FinderX

/// Tests the native browser, outline, and docked inspector with a synthetic directory.
/// Does not initialize the full WorkspaceTabHost (that restores the user's session).
/// Run explicitly: FINDERX_PRODUCT_BENCHMARK=1 swift test --filter WorkspaceInteractionBenchmarkTests
final class WorkspaceInteractionBenchmarkTests: XCTestCase {
    @MainActor
    func testNativeBrowserTreeAndInspector() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_PRODUCT_BENCHMARK"] == "1" else {
            throw XCTSkip("Opt-in visible product fixture")
        }
        guard !FinderMotion.shouldReduceMotion else { throw XCTSkip("Reduce Motion enabled") }
        _ = NSApplication.shared
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { throw XCTSkip("No screen") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderXProductBrowser-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let folders = [root.appendingPathComponent("A", isDirectory: true), root.appendingPathComponent("B", isDirectory: true)]
        for url in folders {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            for dir in 0..<10 {
                let sub = url.appendingPathComponent(String(format:"Folder-%02d", dir), isDirectory: true)
                try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
                for item in 0..<24 { try Data("Fixture\n".utf8).write(to: sub.appendingPathComponent("Child-\(item).txt")) }
            }
            for item in 0..<250 { try Data("Finder X fixture\n".utf8).write(to: url.appendingPathComponent(String(format:"Fixture-%03d.txt",item))) }
        }
        let grid = QuadGridViewController(initialLayout: .one, initialPanePaths: Array(repeating: folders[0].path, count: 4))
        let split = NSSplitViewController()
        split.addSplitViewItem(NSSplitViewItem(viewController: grid))
        let inspector = WorkspaceInspector(dockMinimumWidth: 700)
        inspector.attach(to: split)
        grid.onInspectionChanged = { [weak inspector] pane in inspector?.update(for: pane) }
        grid.onActivePaneChanged = { [weak inspector] pane in inspector?.update(for: pane) }
        let vf = screen.visibleFrame
        let size = CGSize(width: min(1040, vf.width - 24), height: min(620, vf.height - 48))
        guard size.width >= 700 else { throw XCTSkip("No room for docked inspector fixture") }
        let panel = NSPanel(contentRect: CGRect(x: vf.maxX - size.width - 12, y: vf.minY + 20, width: size.width, height: size.height),
                            styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false, screen: screen)
        panel.isFloatingPanel = true; panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
        panel.title = "Finder X · browser / inspector benchmark (temporary fixture)"
        panel.contentViewController = split
        panel.orderFrontRegardless()
        defer { grid.setTabActive(false); panel.orderOut(nil); panel.close() }
        split.view.layoutSubtreeIfNeeded()
        let pane = grid.activePane
        pane.setBrowsingMode(.list,persist:false)
        inspector.update(for: pane)
        RunLoop.main.run(until: Date().addingTimeInterval(0.7))
        func findOutline(_ root: NSView) -> NSOutlineView? {
            if let outline = root as? NSOutlineView { return outline }
            return root.subviews.lazy.compactMap(findOutline).first
        }
        let outline = try XCTUnwrap(findOutline(pane.view))
        let loadDeadline = Date().addingTimeInterval(3)
        while outline.numberOfRows < 100, Date() < loadDeadline { RunLoop.main.run(until: Date().addingTimeInterval(0.04)) }
        XCTAssertGreaterThanOrEqual(outline.numberOfRows, 100, "Synthetic directory should be populated")
        let rate = min(120, screen.maximumFramesPerSecond)
        func measure(_ name: String, action: ((Int) -> Void)? = nil) throws {
            let meter = MotionLabFrameMeter()
            var report: MotionLabFrameReport?
            var step = 0
            var costs: [Double] = []
            let timer = Timer(timeInterval: 0.52, repeats: true) { _ in
                MainActor.assumeIsolated {
                    guard let action else { return }
                    let start = CACurrentMediaTime(); action(step); step += 1
                    costs.append((CACurrentMediaTime() - start) * 1000)
                }
            }
            guard meter.start(view: grid.view, requestedFPS: rate, seconds: 3.5, completion: { report = $0 }) else { throw XCTSkip("Display link unavailable") }
            if action != nil { RunLoop.main.add(timer, forMode: .common) }
            defer { timer.invalidate(); meter.stop() }
            let deadline = Date().addingTimeInterval(5)
            while report == nil, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            let sample = try XCTUnwrap(report)
            let resources = try XCTUnwrap(sample.resources)
            let average = costs.isEmpty ? 0 : costs.reduce(0,+)/Double(costs.count)
            XCTAssertGreaterThan(sample.frames, 1)
            print(String(format:"FinderX product %@ %dHz %.2f fps p95 %.2fms max %.2fms | CPU %.1f%% footprint %.1f→%.1f MiB peak %.1f RSS %.1f | action mean %.2fms max %.2fms", name, rate, sample.fps, sample.p95Milliseconds, sample.maxMilliseconds, resources.cpuPercent, resources.initialFootprintMiB, resources.finalFootprintMiB, resources.peakFootprintMiB, resources.finalRSSMiB, average, costs.max() ?? 0))
        }
        try measure("browser-idle")
        try measure("large-directory-list-grid") { step in
            switch step % 4 {
            case 0: pane.navigate(to: folders[1])
            case 1: pane.setBrowsingMode(.thumbnails,persist:false)
            case 2: pane.navigate(to: folders[0])
            default: pane.setBrowsingMode(.list,persist:false)
            }
        }
        pane.setBrowsingMode(.list,persist:false)
        pane.navigate(to: folders[0])
        RunLoop.main.run(until: Date().addingTimeInterval(0.45))
        let folderNode = try XCTUnwrap((0..<outline.numberOfRows).compactMap { outline.item(atRow: $0) as? FileNode }.first { $0.item.isNavigableFolder })
        try measure("outline-disclosure") { step in
            NSAnimationContext.runAnimationGroup { context in
                context.duration = FinderMotion.Duration.standard
                context.timingFunction = FinderMotion.Timing.easeOutExpo
                context.allowsImplicitAnimation = true
                if step % 2 == 0 { outline.animator().expandItem(folderNode) }
                else { outline.animator().collapseItem(folderNode) }
            }
        }
        // Ensure asynchronous disclosure really loads the synthetic children rather
        // than reporting a fast no-op. Re-expand after the timed sequence.
        outline.expandItem(folderNode)
        let childDeadline = Date().addingTimeInterval(3)
        while (folderNode.children?.count ?? 0) < 24, Date() < childDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        }
        XCTAssertEqual(folderNode.children?.count, 24)
        XCTAssertTrue(outline.isItemExpanded(folderNode))
        outline.collapseItem(folderNode)
        #if DEBUG
        var inspectorTimings: [WorkspaceInspector.ToggleTiming] = []
        #endif
        try measure("inspector-dock-toggle") { _ in
            inspector.toggle()
            #if DEBUG
            if let timing = inspector.lastToggleTiming { inspectorTimings.append(timing) }
            #endif
        }
        #if DEBUG
        for (index, timing) in inspectorTimings.enumerated() {
            print(String(format: "INSPECTOR_PHASE action=%d opening=%@ prepare=%.3fms nativePresentation=%.3fms",
                         index, timing.opening ? "yes" : "no", timing.prepareMilliseconds, timing.presentationMilliseconds))
        }
        #endif
        // Six toggles may be interrupted by scheduling. Read the actual dock state, not a guessed parity.
        if split.splitViewItems.last?.isCollapsed == true { inspector.toggle() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        try measure("inspector-selection") { step in
            let row = min(step + 12, max(0, outline.numberOfRows - 1))
            outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        if split.splitViewItems.last?.isCollapsed == false { inspector.toggle() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        try measure("inspector-closed-recovery")
    }

    #if DEBUG
    /// Same native button/split/popover entry as the product, but only a
    /// disposable directory. No real file actions or user settings.
    @MainActor
    func testNativeInspectorWarmReuseSelectionReversalAndCompactFallback() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_PRODUCT_BENCHMARK"] == "1" else {
            throw XCTSkip("Opt-in native inspector fixture")
        }
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let width = min(1040, screen.visibleFrame.width - 36)
        guard width >= 920 else { throw XCTSkip("Need wide and compact fixture sizes") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("FinderXInspectorFixture-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for name in ["Alpha.txt", "Beta.txt", "Gamma.txt"] {
            try Data(name.utf8).write(to: directory.appendingPathComponent(name))
        }
        let grid = QuadGridViewController(initialLayout: .one, initialPanePaths: Array(repeating: directory.path, count: 4))
        let split = NSSplitViewController()
        split.addSplitViewItem(NSSplitViewItem(viewController: grid))
        let inspector = WorkspaceInspector(dockMinimumWidth: 880)
        inspector.attach(to: split)
        let pane = grid.activePane
        grid.onInspectionChanged = { [weak inspector] pane in inspector?.update(for: pane) }
        grid.onActivePaneChanged = { [weak inspector] pane in inspector?.update(for: pane) }
        let panel = NSPanel(contentRect: CGRect(x: screen.visibleFrame.midX - width / 2, y: screen.visibleFrame.midY - 245,
                                                width: width, height: 490),
                            styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false, screen: screen)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.contentViewController = split
        panel.setContentSize(CGSize(width: width, height: 490))
        panel.orderFrontRegardless()
        defer { grid.setTabActive(false); panel.orderOut(nil); panel.close() }
        split.view.layoutSubtreeIfNeeded()
        pane.setBrowsingMode(.list, persist: false)
        inspector.update(for: pane)
        func findOutline(_ view: NSView) -> NSOutlineView? {
            if let outline = view as? NSOutlineView { return outline }
            return view.subviews.lazy.compactMap(findOutline).first
        }
        let outline = try XCTUnwrap(findOutline(pane.view))
        let scrollDeadline = Date().addingTimeInterval(3)
        while outline.numberOfRows < 3, Date() < scrollDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertEqual(outline.numberOfRows, 3)
        outline.deselectAll(nil)
        inspector.update(for: pane)
        func click() { inspector.button.performClick(nil) }
        func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.46)) }
        XCTAssertGreaterThanOrEqual(panel.contentLayoutRect.width, 880)
        let collapsedWidth = split.splitView.subviews.first?.frame.width ?? 0
        XCTAssertGreaterThan(collapsedWidth, 880)
        click()
        let cold = try XCTUnwrap(inspector.lastToggleTiming)
        // Sample both actual NSView geometry and its presentation layer where
        // available; the latter may be ahead of the model while AppKit drives
        // its native split animation. This is not GPU-presented frame timing.
        var boundaryWidths: [CGFloat] = []
        let boundaryDeadline = Date().addingTimeInterval(0.36)
        while Date() < boundaryDeadline {
            if let view = split.splitView.subviews.first {
                boundaryWidths.append(view.layer?.presentation()?.frame.width ?? view.frame.width)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        settle()
        XCTAssertTrue(inspector.fixturePresentation.visible)
        XCTAssertTrue(inspector.fixturePresentation.docked)
        XCTAssertFalse(inspector.fixturePresentation.popover)
        let dockedWidth = split.splitView.subviews.first?.frame.width ?? collapsedWidth
        XCTAssertGreaterThan(collapsedWidth - dockedWidth, 240)
        let intermediate = boundaryWidths.filter { $0 > dockedWidth + 2 && $0 < collapsedWidth - 2 }.count
        print("INSPECTOR_BOUNDARY collapsed=\(collapsedWidth) docked=\(dockedWidth) intermediateSamples=\(intermediate)")
        if !FinderMotion.shouldReduceMotion {
            XCTAssertGreaterThan(intermediate, 0, "Native split boundary must move through intermediate geometry with motion enabled")
        }
        let rebuilds = inspector.fixturePresentation.rebuilds
        XCTAssertGreaterThan(rebuilds, 0)
        XCTAssertTrue(inspector.fixturePresentation.labels.contains(directory.path))
        click(); settle()
        XCTAssertFalse(inspector.fixturePresentation.visible)
        XCTAssertTrue(split.splitViewItems.last?.isCollapsed == true)
        click()
        let warm = try XCTUnwrap(inspector.lastToggleTiming)
        settle()
        XCTAssertEqual(inspector.fixturePresentation.rebuilds, rebuilds, "Unchanged folder projection must not rebuild on warm open")
        XCTAssertTrue(inspector.fixturePresentation.labels.contains(directory.path))
        print(String(format: "INSPECTOR_REUSE cold prepare=%.3fms presentation=%.3fms warm prepare=%.3fms presentation=%.3fms rebuilds=%d",
                     cold.prepareMilliseconds, cold.presentationMilliseconds, warm.prepareMilliseconds, warm.presentationMilliseconds, rebuilds))
        // Changing selection while closed must never show the cached folder
        // or the previously selected file when native presentation reopens.
        click(); settle()
        outline.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        inspector.update(for: pane)
        let first = try XCTUnwrap(pane.selectedFileItems().first)
        click(); settle()
        XCTAssertTrue(inspector.fixturePresentation.labels.contains(first.name))
        click()
        outline.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        inspector.update(for: pane)
        let second = try XCTUnwrap(pane.selectedFileItems().first)
        RunLoop.main.run(until: Date().addingTimeInterval(0.04))
        click(); settle()
        XCTAssertTrue(inspector.fixturePresentation.visible)
        XCTAssertTrue(inspector.fixturePresentation.docked)
        XCTAssertTrue(inspector.fixturePresentation.labels.contains(second.name))
        XCTAssertFalse(inspector.fixturePresentation.labels.contains(first.name))
        // A real resize crosses between the native split item and popover.
        panel.setContentSize(CGSize(width: 760, height: 490))
        inspector.windowResized(); settle()
        XCTAssertTrue(inspector.fixturePresentation.visible)
        XCTAssertTrue(inspector.fixturePresentation.popover)
        XCTAssertTrue(split.splitViewItems.last?.isCollapsed == true)
        XCTAssertTrue(inspector.fixturePresentation.labels.contains(second.name))
        panel.setContentSize(CGSize(width: width, height: 490))
        inspector.windowResized(); settle()
        XCTAssertTrue(inspector.fixturePresentation.visible)
        XCTAssertTrue(inspector.fixturePresentation.docked)
        XCTAssertFalse(inspector.fixturePresentation.popover)
        XCTAssertTrue(inspector.fixturePresentation.labels.contains(second.name))
        click(); settle()
        XCTAssertFalse(inspector.fixturePresentation.visible)
        XCTAssertTrue(split.splitViewItems.last?.isCollapsed == true)
    }
    #endif

}

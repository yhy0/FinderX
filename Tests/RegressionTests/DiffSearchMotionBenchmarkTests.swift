import AppKit
import QuartzCore
import XCTest
@testable import FinderX

/// Opt-in: FINDERX_MOTION_BENCHMARK=1 swift test --filter DiffSearchMotionBenchmarkTests
///
/// Real Folder Diff view, enhanced Spotlight window-action palette (no system-wide file query,
/// no actual window action), production code-preview text renderer, and local services using
/// generated data only. No changes to the installed application or the user's files/settings.
/// Display-link cadence is callback timing, not WindowServer/GPU-presented FPS.
final class DiffSearchMotionBenchmarkTests: XCTestCase {
    @MainActor
    private func screen() throws -> NSScreen {
        guard ProcessInfo.processInfo.environment["FINDERX_MOTION_BENCHMARK"] == "1" else {
            throw XCTSkip("Opt-in visible diff/search/preview benchmark")
        }
        guard !FinderMotion.shouldReduceMotion else { throw XCTSkip("Reduce Motion is enabled") }
        _ = NSApplication.shared
        return try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first, "No display")
    }

    @MainActor
    private func panel(on screen: NSScreen, width: CGFloat = 1040, height: CGFloat = 600) -> NSPanel {
        let vf = screen.visibleFrame
        let w = min(width, vf.width - 24), h = min(height, vf.height - 72)
        let p = NSPanel(contentRect: NSRect(x: vf.maxX - w - 12, y: vf.minY + 20, width: w, height: h),
                        styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false, screen: screen)
        p.title = "Finder X · Disposable diff/search benchmark"
        p.isFloatingPanel = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        return p
    }

    @MainActor
    private func findView<T: NSView>(_ root: NSView, _ type: T.Type, match: (T) -> Bool = { _ in true }) -> T? {
        if let v = root as? T, match(v) { return v }
        for subview in root.subviews {
            if let v = findView(subview, type, match: match) { return v }
        }
        return nil
    }

    @MainActor
    private func wait(seconds: Double, until done: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !done() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return done()
    }

    @MainActor
    private func measure(_ name: String, view: NSView, rate: Int,
                         seconds: Double = 3.0, interval: Double = 0.24,
                         begin: (() -> Void)? = nil, action: ((Int) -> Void)? = nil) throws {
        let meter = MotionLabFrameMeter()
        var report: MotionLabFrameReport?
        var step = 0
        var longestActionMs: Double = 0
        let timer = Timer(timeInterval: interval, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard let action else { return }
                let started = CACurrentMediaTime()
                action(step)
                step += 1
                longestActionMs = max(longestActionMs, (CACurrentMediaTime() - started) * 1000)
            }
        }
        guard meter.start(view: view, requestedFPS: rate, seconds: seconds, completion: { report = $0 }) else {
            throw XCTSkip("Display link unavailable")
        }
        defer { timer.invalidate(); meter.stop() }
        let started = CACurrentMediaTime()
        begin?()
        longestActionMs = max(longestActionMs, (CACurrentMediaTime() - started) * 1000)
        if action != nil { RunLoop.main.add(timer, forMode: .common) }
        XCTAssertTrue(wait(seconds: seconds + 2) { report != nil }, "Measurement timed out")
        let r = try XCTUnwrap(report)
        let res = try XCTUnwrap(r.resources)
        XCTAssertGreaterThan(r.frames, 1)
        print(String(format: "FinderX %@ target %dHz: %.2f fps, P95 %.2fms max %.2fms, CPU %.1f%% of one core, footprint %.1f/%.1f/%.1f MiB start/peak/end, RSS %.1f MiB, max action %.2fms (%d action steps)",
                     name, rate, r.fps, r.p95Milliseconds, r.maxMilliseconds, res.cpuPercent,
                     res.initialFootprintMiB, res.peakFootprintMiB, res.finalFootprintMiB, res.finalRSSMiB,
                     longestActionMs, step))
    }

    @MainActor
    func testDirectoryDiffScanFilterScroll() throws {
        let s = try screen()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderXDiffFixture-\(UUID())", isDirectory: true)
        let left = root.appendingPathComponent("left", isDirectory: true)
        let right = root.appendingPathComponent("right", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for folder in [left, right] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        // 1200 entries in each tree; differing byte lengths avoid timestamp tolerance.
        for i in 0..<1200 {
            let group = i % 8
            let name = "fixture-\(group)-\(i).txt"
            try Data("left\n".utf8).write(to: left.appendingPathComponent(name))
            try Data((i % 3 == 0 ? "left\n" : "changed fixture text\n").utf8).write(to: right.appendingPathComponent(name))
        }
        let vc = DirectoryDiffTabViewController(leftURL: left, rightURL: right)
        let window = panel(on: s)
        window.contentViewController = vc
        window.orderFrontRegardless()
        defer { vc.stopComparison(silent: true); window.orderOut(nil); window.close() }
        let view = vc.view
        view.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(findView(view, NSTableView.self))
        let search = try XCTUnwrap(findView(view, NSSearchField.self))
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))

        let rate = s.maximumFramesPerSecond
        try measure("directory-diff-idle-empty", view: view, rate: rate, seconds: 2)
        let scanStart = CACurrentMediaTime()
        try measure("directory-diff-scan-1200-per-side", view: view, rate: rate, seconds: 3,
                    begin: { vc.runComparison() })
        XCTAssertTrue(wait(seconds: 5) { table.numberOfRows == 800 }, "Expected 800 different fixtures")
        print(String(format: "FinderX directory-diff result observed within %.2fs (includes fixed sample window), %d changed rows", CACurrentMediaTime() - scanStart, table.numberOfRows))
        try measure("directory-diff-filter-scroll-800-diffs", view: view, rate: rate, interval: 0.15, action: { step in
            search.stringValue = step % 2 == 0 ? "fixture-\(step % 8)-" : ""
            vc.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: search))
            if table.numberOfRows > 0 {
                let destination = (step * 37) % table.numberOfRows
                table.selectRowIndexes(IndexSet(integer: destination), byExtendingSelection: false)
                table.scrollRowToVisible(destination)
            }
        })
    }

    @MainActor
    func testSpotlightCapsuleAndCommands() throws {
        let s = try screen()
        // Do not call present()/toggleGlobal(): those prewarm actual installed apps and can
        // initiate broader queries or activate the app. The window-action mode uses only static
        // WindowSnapAction values. No Enter/activation or window action is dispatched.
        let spotlight = SpotlightSearchPanel()
        let vf = s.visibleFrame
        spotlight.setFrameOrigin(NSPoint(x: vf.midX - 390, y: vf.midY + 180))
        let keys = ["FinderX.SpotlightSearch.savedMidX", "FinderX.SpotlightSearch.savedTopY", "FinderX.SpotlightSearch.hasSavedPosition"]
        let defaults = UserDefaults.standard
        let previous = keys.map { defaults.object(forKey: $0) }
        spotlight.orderFrontRegardless()
        defer {
            spotlight.orderOut(nil)
            spotlight.close()
            // Window movement notifications should be suppressed by programmaticFrameUpdateDepth.
            // Restore the test process defaults defensively if any notification escaped.
            for (i, key) in keys.enumerated() {
                if let old = previous[i] { defaults.set(old, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
        let view = try XCTUnwrap(spotlight.contentView)
        view.layoutSubtreeIfNeeded()
        let input = try XCTUnwrap(findView(view, NSTextField.self, match: { $0.delegate === spotlight }))
        let editor = NSTextView(frame: .zero)
        let rate = s.maximumFramesPerSecond
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        try measure("spotlight-collapsed-idle", view: view, rate: rate, seconds: 2)
        var inWindowsMode = false
        try measure("spotlight-capsule-window-actions-morph", view: view, rate: rate, seconds: 3.5, interval: 0.50, action: { _ in
            if !inWindowsMode {
                // Backtab from All => Windows. This invokes the production command handler.
                inWindowsMode = spotlight.control(input, textView: editor, doCommandBy: #selector(NSResponder.insertBacktab(_:)))
                _ = spotlight.control(input, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:)))
            } else {
                spotlight.cancelOperation(nil)
                inWindowsMode = false
            }
        })
        if !inWindowsMode {
            inWindowsMode = spotlight.control(input, textView: editor, doCommandBy: #selector(NSResponder.insertBacktab(_:)))
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        // No text input is sent to this panel at all: even if an external focus event
        // unexpectedly resets its mode, the test cannot trigger any metadata query.
        guard inWindowsMode, spotlight.frame.height > 300, spotlight.isVisible else {
            throw XCTSkip("Could not safely confirm window-actions mode")
        }
        try measure("spotlight-window-actions-keyboard-selection", view: view, rate: rate, interval: 0.13, action: { step in
            let direction = step % 2 == 0 ? #selector(NSResponder.moveDown(_:)) : #selector(NSResponder.moveUp(_:))
            _ = spotlight.control(input, textView: editor, doCommandBy: direction)
        })
        spotlight.cancelOperation(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        XCTAssertLessThan(spotlight.frame.height, 100)
    }

    #if DEBUG
    @MainActor
    func testSpotlightSyntheticFileResultsVirtualized() throws {
        let s = try screen()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderXVirtualSearch-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var files: [FileItem] = []
        for index in 0..<1000 {
            let url = root.appendingPathComponent("synthetic-\(index).txt")
            try Data("fixture".utf8).write(to: url)
            files.append(try XCTUnwrap(FileItem(url: url)))
        }
        let spotlight = SpotlightSearchPanel()
        let vf = s.visibleFrame
        spotlight.setFrameOrigin(NSPoint(x: vf.midX - 390, y: vf.midY + 180))
        spotlight.orderFrontRegardless()
        defer { spotlight.orderOut(nil); spotlight.close() }
        let view = try XCTUnwrap(spotlight.contentView)
        let rate = s.maximumFramesPerSecond
        try measure("spotlight-synthetic-1000-file-results", view: view, rate: rate, seconds: 2,
                    begin: { spotlight.installSyntheticSearchResultsForBenchmark(files) })
        XCTAssertGreaterThan(spotlight.mountedSearchResultCountForBenchmark, 0)
        XCTAssertLessThan(spotlight.mountedSearchResultCountForBenchmark, 40)
        spotlight.selectSyntheticResultForBenchmark(at: 220)
        let selectedID = try XCTUnwrap(spotlight.selectedSearchResultIDForBenchmark)
        let shapeGeneration = spotlight.presentationGenerationForBenchmark
        let expandedFrame = spotlight.frame
        spotlight.installSyntheticSearchResultsForBenchmark(Array(files.reversed()))
        XCTAssertEqual(spotlight.selectedSearchResultIDForBenchmark, selectedID)
        XCTAssertEqual(spotlight.presentationGenerationForBenchmark, shapeGeneration, "Result updates must not restart the capsule morph")
        XCTAssertEqual(spotlight.frame, expandedFrame)
        spotlight.installSyntheticSearchResultsForBenchmark(files.filter { $0.url != files[220].url })
        XCTAssertNil(spotlight.selectedSearchResultIDForBenchmark, "No activation fallback when a selected item disappears")
        spotlight.installSyntheticSearchResultsForBenchmark(files)
        XCTAssertNil(spotlight.selectedSearchResultIDForBenchmark)
        try measure("spotlight-synthetic-1000-file-scroll", view: view, rate: rate, interval: 0.08, action: { step in
            spotlight.selectSyntheticResultForBenchmark(at: (step * 31) % files.count)
        })
        XCTAssertLessThan(spotlight.mountedSearchResultCountForBenchmark, 40)
    }
    #endif

    @MainActor
    func testCodePreviewTextAndFileDiffEngine() throws {
        let s = try screen()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderXPreviewFixture-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let l = root.appendingPathComponent("left.swift"), r = root.appendingPathComponent("right.swift")
        let leftText = (0..<2200).map { "let value\($0) = \($0) // synthetic fixture\n" }.joined()
        let rightText = (0..<2200).map { "let value\($0) = \($0 % 10 == 0 ? $0 + 1 : $0) // synthetic fixture\n" }.joined()
        try Data(leftText.utf8).write(to: l)
        try Data(rightText.utf8).write(to: r)
        let docs = [try XCTUnwrap(try CodeDocument.read(l, language: .swift)),
                    try XCTUnwrap(try CodeDocument.read(r, language: .swift))]
        // Tokenization is a separate service measurement; production computes on a worker,
        // then performs attributed-text rendering on main. Don't block UI artificially here.
        let highlightStart = CACurrentMediaTime()
        let tokens = docs.map { CodeHighlighter.shared.tokens(for: $0) }
        print(String(format: "FinderX code-highlight prepared two 2200-line documents in %.2fms; %d / %d tokens",
                     (CACurrentMediaTime() - highlightStart) * 1000, tokens[0].count, tokens[1].count))
        defer { CodeHighlighter.shared.releaseIdleContext() }
        let scroll = NSTextView.scrollableTextView()
        let textView = try XCTUnwrap(scroll.documentView as? NSTextView)
        CodePreviewText.configure(textView)
        scroll.autohidesScrollers = true
        let window = panel(on: s, width: 760, height: 550)
        window.contentView = scroll
        window.orderFrontRegardless()
        defer { textView.string = ""; window.orderOut(nil); window.close() }
        CodePreviewText.render(docs[0], tokens: tokens[0], in: textView)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        let rate = s.maximumFramesPerSecond
        try measure("code-preview-render-swap-2200-lines", view: scroll, rate: rate, interval: 0.43, action: { step in
            let index = (step + 1) % 2
            CodePreviewText.render(docs[index], tokens: tokens[index], in: textView)
        })
        try measure("code-preview-scroll-2200-lines", view: scroll, rate: rate, interval: 0.065, action: { step in
            // scrollRangeToVisible uses the actual text system/layout, not a drawn placeholder.
            let position = min(textView.string.utf16.count - 1, step * 500)
            textView.scrollRangeToVisible(NSRange(location: max(0, position), length: 0))
        })
        var engineResult: FileDiffResult?
        var engineMs: Double = 0
        try measure("file-diff-engine-2200-lines", view: scroll, rate: rate, seconds: 2.5, begin: {
            Task { @MainActor in
                let start = CACurrentMediaTime()
                engineResult = await FileDiffEngine.compareFiles(leftURL: l, rightURL: r)
                engineMs = (CACurrentMediaTime() - start) * 1000
            }
        })
        XCTAssertTrue(wait(seconds: 5) { engineResult != nil })
        guard let result = engineResult, case .text(let rows, let added, let removed, let modified) = result else {
            XCTFail("Expected text diff"); return
        }
        XCTAssertEqual(modified + added + removed, 220)
        print(String(format: "FinderX text diff engine completion %.2fms, aligned rows %d changed %d", engineMs, rows.count, modified + added + removed))
    }

    /// Larger documents with real incremental-read budgets. Deliberately do
    /// not ask Spotlight to index the user's directory or open a user file.
    @MainActor
    func testLargeSourceAndStructuredPreviewBudget() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_EXTENDED_PERF"] == "1" else {
            throw XCTSkip("Opt-in extended preview workload")
        }
        let screen = try screen()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderXLargePreview-\(UUID())",isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:root)}
        let codeURL=root.appendingPathComponent("large.swift")
        let text=(0..<20_000).map{"let value\($0) = \($0) // bounded preview fixture\n"}.joined()
        try Data(text.utf8).write(to:codeURL)
        let start=CACurrentMediaTime()
        var doc=try XCTUnwrap(try CodeDocument.read(codeURL,language:.swift))
        let first=doc.loadedBytes
        XCTAssertTrue(doc.isTruncated)
        while doc.isTruncated,doc.loadedBytes<Int64(CodeDocument.maximumSourcePreviewBytes) {
            let next=try XCTUnwrap(try CodeDocument.read(codeURL,language:.swift,offset:UInt64(doc.loadedBytes)))
            XCTAssertGreaterThan(next.loadedBytes,doc.loadedBytes)
            doc=try doc.appending(next)
        }
        XCTAssertEqual(doc.text,text)
        print(String(format:"EXTENDED_PREVIEW code file 20000 lines initialBytes=%lld total=%lld incrementalRead=%.2fms",first,doc.loadedBytes,(CACurrentMediaTime()-start)*1000))
        let tokenStart=CACurrentMediaTime()
        let tokens=CodeHighlighter.shared.tokens(for:doc)
        print(String(format:"EXTENDED_PREVIEW code highlight preparation %.2fms tokens=%d",(CACurrentMediaTime()-tokenStart)*1000,tokens.count))
        defer{CodeHighlighter.shared.releaseIdleContext()}
        let scroll=NSTextView.scrollableTextView()
        let textView=try XCTUnwrap(scroll.documentView as? NSTextView)
        CodePreviewText.configure(textView)
        let window=panel(on:screen,width:760,height:550)
        window.contentView=scroll;window.orderFrontRegardless()
        defer{textView.string="";window.orderOut(nil);window.close()}
        try measure("extended-code-20000-line-render",view:scroll,rate:screen.maximumFramesPerSecond,seconds:3,begin:{
            CodePreviewText.render(doc,tokens:tokens,in:textView)
        })
        try measure("extended-code-20000-line-scroll",view:scroll,rate:screen.maximumFramesPerSecond,seconds:4,interval:0.08,action:{ step in
            let length=textView.string.utf16.count
            textView.scrollRangeToVisible(NSRange(location:max(0,min(length-1,step*14_000)),length:0))
        })
        let jsonURL=root.appendingPathComponent("events.jsonl")
        let json=(0..<12_000).map{"{\"id\":\($0),\"level\":\"info\",\"message\":\"fixture event\"}\n"}.joined()
        try Data(json.utf8).write(to:jsonURL)
        let jsonStart=CACurrentMediaTime()
        var state=try XCTUnwrap(JSONLPreview.loadInitial(from:jsonURL))
        while state.totalPhysicalLinesLoaded<JSONLPreview.maximumPreviewRecords {
            let next=try XCTUnwrap(JSONLPreview.loadMore(from:jsonURL,state:state))
            XCTAssertGreaterThan(next.totalPhysicalLinesLoaded,state.totalPhysicalLinesLoaded)
            state=next
        }
        XCTAssertEqual(state.records.count,JSONLPreview.maximumPreviewRecords)
        XCTAssertEqual(state.invalidCount,0)
        XCTAssertTrue(state.document.isTruncated)
        let capped=try XCTUnwrap(JSONLPreview.loadMore(from:jsonURL,state:state))
        XCTAssertEqual(capped.records.count,state.records.count)
        print(String(format:"EXTENDED_PREVIEW JSONL file=12000 records bounded=%d parse=%.2fms",state.records.count,(CACurrentMediaTime()-jsonStart)*1000))
        let markdown=(0..<2500).map{"## Section \($0)\nA fixture paragraph **bold** and inline code.\n\n"}.joined()
        let mdStart=CACurrentMediaTime()
        let page=try XCTUnwrap(MarkdownPreview.page(forMarkdown:markdown,baseDirectory:root))
        print(String(format:"EXTENDED_PREVIEW Markdown 2500 sections HTML bytes=%d render=%.2fms",page.utf8.count,(CACurrentMediaTime()-mdStart)*1000))
    }

    func testRecursiveFilenameSearchService() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_MOTION_BENCHMARK"] == "1" else {
            throw XCTSkip("Opt-in synthetic filename search benchmark")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderXSearchFixture-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for folderIndex in 0..<12 {
            let folder = root.appendingPathComponent("folder-\(folderIndex)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for fileIndex in 0..<200 {
                let word = fileIndex % 10 == 0 ? "match" : "noise"
                try Data().write(to: folder.appendingPathComponent("\(word)-\(fileIndex).txt"))
            }
        }
        let start = CACurrentMediaTime()
        let result = DirectoryNameSearch.scan(in: root, keyword: "match-", types: [], limit: 200, control: FileOperationCancellation())
        XCTAssertEqual(result.matches.count, 200)
        XCTAssertTrue(result.hasMore)
        print(String(format: "FinderX recursive filename search: 2400 synthetic files, first 200 matches in %.2fms (hasMore), no global Spotlight query", (CACurrentMediaTime() - start) * 1000))
        let cancel = FileOperationCancellation()
        cancel.cancel()
        let cancelled = DirectoryNameSearch.scan(in: root, keyword: "match-", types: [], limit: 200, control: cancel)
        XCTAssertTrue(cancelled.matches.isEmpty)
    }
}

#if DEBUG
import AppKit
import CoreGraphics
import ImageIO
import QuartzCore
import XCTest
@testable import FinderX

/// Timer is installed on RunLoop.main only; an Objective-C target avoids
/// capturing AppKit views in Foundation's @Sendable timer block.
@MainActor
final class ExpandedPerformanceTimerTarget: NSObject {
    private let action: @MainActor () -> Void
    init(_ action: @escaping @MainActor () -> Void) {
        self.action = action
        super.init()
    }
    @objc func fire(_ timer: Timer) { action() }
}

/// The actual production bottom drawer, with a disposable SQLite database,
/// real mixed text/image thumbnails, and locally dispatched navigation events.
/// No system clipboard reads/writes, live history, external targets, or paste.
final class ClipboardExpandedPerformanceTests: XCTestCase {
    @MainActor
    func testExpandedNativeClipboardHistorySearchScrollKeyboardAndLifecycle() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_EXTENDED_PERF"] == "1" else {
            throw XCTSkip("Opt-in isolated full native history drawer benchmark")
        }
        guard #available(macOS 14, *), !FinderMotion.shouldReduceMotion,
              let screen = NSScreen.main ?? NSScreen.screens.first else {
            throw XCTSkip("Requires a visible display and motion")
        }
        _ = NSApplication.shared
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("FinderXClipboardExpandedFixture-\(UUID())", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let database = ClipboardDatabase(storageDirectory: root)
        defer { try? fm.removeItem(at: root) }
        let total = 640
        for index in 0..<total {
            let query = "fx-bench-token-\(index % 8)"
            let text = "\(query) synthetic history entry \(index)\n" + String(repeating: "Generated preview only. ", count: 12)
            let kind: ClipboardContentKind = index % 5 == 0 ? .image : .text
            let raw: Data
            if kind == .image {
                let w = 960, h = 640
                let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                    bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                for stripe in 0..<12 {
                    ctx.setFillColor(CGColor(red: CGFloat((stripe * 31 + index) % 255) / 255,
                                             green: CGFloat((stripe * 17 + index * 3) % 255) / 255,
                                             blue: CGFloat((stripe * 13 + index * 7) % 255) / 255, alpha: 1))
                    ctx.fill(CGRect(x: stripe * 80, y: 0, width: 80, height: h))
                }
                let packed = NSMutableData()
                let out = try XCTUnwrap(CGImageDestinationCreateWithData(packed as CFMutableData, "public.png" as CFString, 1, nil))
                CGImageDestinationAddImage(out, try XCTUnwrap(ctx.makeImage()), nil)
                XCTAssertTrue(CGImageDestinationFinalize(out))
                raw = packed as Data
            } else { raw = Data(text.utf8) }
            let payload = ClipboardDatabase.CapturePayload(uniqueHash: "fx-perf-\(index)", kind: kind,
                pasteboardTypeRaw: kind == .image ? NSPasteboard.PasteboardType.png.rawValue : NSPasteboard.PasteboardType.string.rawValue,
                rawData: raw, inlineText: kind == .image ? nil : text,
                previewText: kind == .image ? "\(query) synthetic image \(index)" : text,
                lineCount: kind == .image ? 1 : 2, sourceAppName: "Synthetic Source \(index % 5)",
                sourceBundleID: "invalid.finderx.fixture.\(index % 5)", sourceAppPath: "",
                fileExtension: kind == .image ? "png" : nil)
            XCTAssertNotNil(database.insertCapture(payload))
        }
        XCTAssertEqual(database.countItems(), total)

        let baseline = try XCTUnwrap(MotionLabResourceSample.read())
        let drawer = ClipboardDrawerController.makePerformanceFixture(database: database)
        defer { drawer.performanceDispose(); ClipboardImageThumbnailCache.clear() }
        let rate = min(120, screen.maximumFramesPerSecond)
        func waitUntil(_ label: String, timeout: TimeInterval = 5, _ check: () -> Bool) throws -> Double {
            let start = CACurrentMediaTime(), limit = start + timeout
            while !check() && CACurrentMediaTime() < limit {
                RunLoop.main.run(until: Date().addingTimeInterval(0.012))
            }
            guard check() else { throw NSError(domain: "ClipboardFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "Timed out: \(label)"]) }
            return (CACurrentMediaTime()-start)*1000
        }
        func percentile95(_ values: [Double]) -> Double {
            guard !values.isEmpty else { return 0 }
            let sorted = values.sorted()
            return sorted[max(0, Int(ceil(Double(sorted.count)*0.95))-1)]
        }
        func measure(_ label: String, host: NSView, seconds: Double = 3.0, interval: Double = 0.12,
                     sample: (() -> Void)? = nil, action: ((Int) -> Void)? = nil) throws {
            let meter = MotionLabFrameMeter()
            var report: MotionLabFrameReport?
            var step = 0
            var dispatchTimes: [Double] = []
            let timerTarget = ExpandedPerformanceTimerTarget {
                guard let action else { return }
                let begin = CACurrentMediaTime()
                action(step); step += 1
                dispatchTimes.append((CACurrentMediaTime()-begin)*1000)
            }
            let timer = Timer(timeInterval: interval, target: timerTarget,
                              selector: #selector(ExpandedPerformanceTimerTarget.fire(_:)), userInfo: nil, repeats: true)
            guard meter.start(view: host, requestedFPS: rate, seconds: seconds, onSample: { _,_,_ in sample?() },
                              completion: { report = $0 }) else {
                throw XCTSkip("Display-link sampling unavailable")
            }
            if action != nil { RunLoop.main.add(timer, forMode: .common) }
            defer { timer.invalidate(); meter.stop() }
            _ = try waitUntil(label, timeout: seconds+2) { report != nil }
            let result = try XCTUnwrap(report)
            let resource = try XCTUnwrap(result.resources)
            XCTAssertGreaterThan(result.frames, 1)
            print(String(format:"CLIPBOARD_EXPANDED %@ target %dHz callbacks/s %.2f P95 %.2fms max %.2fms dropped %d | CPU %.2f%% footprint %.2f -> %.2f peak %.2f RSS %.2fMiB | operations %d dispatch P95 %.2fms max %.2fms",
                label,rate,result.fps,result.p95Milliseconds,result.maxMilliseconds,result.droppedFrames,
                resource.cpuPercent,resource.initialFootprintMiB,resource.finalFootprintMiB,resource.peakFootprintMiB,
                resource.finalRSSMiB,step,percentile95(dispatchTimes),dispatchTimes.max() ?? 0))
        }

        // Native controller show: actual NSPanel, glass, collection reuse,
        // async SQL query and card entrance animations.
        let beforeOpen = CACurrentMediaTime()
        drawer.show()
        _ = try waitUntil("first page attached") {
            let state = drawer.performanceState
            return state.windowVisible && !state.loading && state.loaded == 80 && !state.transitionActive
        }
        XCTAssertEqual(drawer.performanceState.total, total)
        XCTAssertGreaterThan(drawer.performanceState.liveCells, 0)
        print(String(format:"CLIPBOARD_EXPANDED cold open including query and transition %.2fms", (CACurrentMediaTime()-beforeOpen)*1000))
        let openTiming = drawer.performanceState
        XCTAssertGreaterThan(openTiming.firstPageReadyMS, 0)
        XCTAssertGreaterThan(openTiming.transitionReadyMS, 0)
        print(String(format:"CLIPBOARD_OPEN_PHASES setup %.2fms (build %.2fms present %.2fms) query incl delivery %.2fms apply %.2fms first-page %.2fms animation-ready %.2fms",
                     openTiming.openSetupMS, openTiming.openBuildMS, openTiming.openPresentationMS,
                     openTiming.queryMS, openTiming.applyMS,
                     openTiming.firstPageReadyMS, openTiming.transitionReadyMS))
        let host = try XCTUnwrap(drawer.performanceHostView)
        try measure("idle visible history", host: host, seconds: 2.2)

        // Fast recent-search changes use actual FinderSearchField's action,
        // 130 ms debounce, background SQLite count/page and collection reload.
        var pending: (String, Double)?
        var searchLatencies: [Double] = []
        try measure("debounced search", host: host, seconds: 3.5, interval: 0.46, sample: {
            let state = drawer.performanceState
            if let current = pending, state.query == current.0, !state.loading && state.total == total/8 {
                XCTAssertEqual(state.loaded, 80)
                searchLatencies.append((CACurrentMediaTime()-current.1)*1000)
                pending = nil
            }
        }, action: { step in
            let query = "fx-bench-token-\(step % 8)"
            pending = (query,CACurrentMediaTime())
            drawer.performanceSearch(query)
        })
        XCTAssertGreaterThanOrEqual(searchLatencies.count, 3)
        print(String(format:"CLIPBOARD_EXPANDED search settled samples %d P95 %.2fms max %.2fms (includes debounce)",
                     searchLatencies.count, percentile95(searchLatencies), searchLatencies.max() ?? 0))
        drawer.performanceKey(53) // Escape clears search through the real key handler.
        _ = try waitUntil("Escape restores full history") {
            let state = drawer.performanceState
            return state.query.isEmpty && !state.loading && state.total == total && state.loaded == 80
        }

        // Native wheel events are constructed locally, not posted globally.
        // The actual horizontal scroll view starts its display-link smoothing,
        // bounds notifications, card recycling, and thumbnail work.
        var wheelEvents = 0
        try measure("continuous wheel and thumbnail reuse", host: host, seconds: 3.0, interval: 0.035, action: { step in
            if drawer.performanceWheel(step % 38 < 30 ? -130 : 65) { wheelEvents += 1 }
        })
        XCTAssertGreaterThan(wheelEvents, 20)
        XCTAssertGreaterThan(drawer.performanceState.scrollX, 0)
        XCTAssertLessThan(drawer.performanceState.liveCells, 50, "Do not instantiate every history card")

        // Pagination is triggered by the real visible-bounds listener near the
        // current page end, not by directly appending fake view models.
        let pageBefore = drawer.performanceState.loaded
        let paginationStart = CACurrentMediaTime()
        let previousIDs = drawer.performanceLoadedEventIDs
        let oldPageEnd = drawer.performanceState.maxScrollX
        drawer.performanceApproachPageBoundary()
        XCTAssertLessThan(drawer.performanceState.scrollX, oldPageEnd - 520,
                          "Start fetching before the old two-card boundary")
        _ = try waitUntil("next SQL page", timeout: 6) { drawer.performanceState.loaded > pageBefore && !drawer.performanceState.loading }
        let paged = drawer.performanceLoadedEventIDs
        XCTAssertEqual(Array(paged.prefix(previousIDs.count)), previousIDs, "Appending preserves established reader identity")
        XCTAssertEqual(Set(paged).count, paged.count, "No duplicate rows at a page boundary")
        print(String(format:"CLIPBOARD_EXPANDED next page %d -> %d, lookahead to SQL/insert %.2fms (query %.2fms apply %.2fms)",
                     pageBefore,drawer.performanceState.loaded,(CACurrentMediaTime()-paginationStart)*1000,
                     drawer.performanceState.pagingQueryMS, drawer.performanceState.pagingApplyMS))

        // Start a native page request, then replace it twice in the same event
        // turn. Only the latest filter may publish; stale offset rows cannot
        // collide with the new first-page selection.
        drawer.performanceApproachPageBoundary()
        drawer.performanceSearch("fx-bench-token-1")
        drawer.performanceSearch("fx-bench-token-2")
        _ = try waitUntil("latest search wins") {
            let state = drawer.performanceState
            return !state.loading && state.query == "fx-bench-token-2" && state.total == total/8
        }
        let expected = database.fetchItems(limit: 80, search: "fx-bench-token-2").map(\.eventID)
        XCTAssertEqual(drawer.performanceLoadedEventIDs, expected)

        // Restore a fresh first page to measure repeated real arrows without
        // hitting any paste/delete/preview path.
        drawer.performanceSearch("fx-bench-token-0")
        _ = try waitUntil("keyboard search page") { !drawer.performanceState.loading }
        drawer.performanceKey(53)
        _ = try waitUntil("keyboard clear query") { !drawer.performanceState.loading && drawer.performanceState.query.isEmpty }
        let selectedBefore = drawer.performanceState.selectedIndex ?? 0
        try measure("keyboard navigation and smooth scroll", host: host, seconds: 3.0, interval: 0.055, action: { _ in
            drawer.performanceKey(124, chars: "\u{F703}", repeated: false)
        })
        XCTAssertGreaterThan(drawer.performanceState.selectedIndex ?? 0, selectedBefore)

        // A stable, tiny noninteractive meter host remains visible across
        // real drawer hide/reopen, so callback metrics are not artificially
        // zero during the intentional hidden interval.
        let safe = screen.visibleFrame
        let meterPanel = NSPanel(contentRect: NSRect(x: safe.maxX-138,y: safe.maxY-58,width:124,height:34),
                                 styleMask: [.borderless,.nonactivatingPanel], backing: .buffered,defer:false)
        meterPanel.level = .floating
        meterPanel.isReleasedWhenClosed = false
        meterPanel.hidesOnDeactivate = false
        meterPanel.ignoresMouseEvents = true
        let meterHost = NSView(frame: NSRect(x:0,y:0,width:124,height:34))
        meterHost.wantsLayer = true
        meterHost.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        meterPanel.contentView = meterHost
        meterPanel.orderFrontRegardless()
        defer { meterPanel.orderOut(nil); meterPanel.close() }

        var lifecycle: (Bool,Double)?
        var opens: [Double] = [], closes: [Double] = []
        try measure("actual hide and reopen", host: meterHost, seconds: 4.0, interval: 0.55, sample: {
            guard let current = lifecycle else { return }
            let state=drawer.performanceState
            if current.0 && state.windowVisible && !state.transitionActive && !state.loading {
                opens.append((CACurrentMediaTime()-current.1)*1000); lifecycle = nil
            } else if !current.0 && !state.windowVisible {
                closes.append((CACurrentMediaTime()-current.1)*1000); lifecycle = nil
            }
        }, action: { _ in
            guard lifecycle == nil else { return }
            let opening = !drawer.isVisible
            lifecycle = (opening,CACurrentMediaTime())
            if opening { drawer.show() } else { drawer.dismiss() }
        })
        XCTAssertGreaterThanOrEqual(opens.count, 2)
        XCTAssertGreaterThanOrEqual(closes.count, 2)
        print(String(format:"CLIPBOARD_EXPANDED lifecycle open %d P95 %.2fms, close %d P95 %.2fms",
                     opens.count,percentile95(opens),closes.count,percentile95(closes)))

        // A hidden drawer cancels both latest search and next page work.
        drawer.performanceSearch("fx-bench-token-3")
        drawer.performanceDispose()
        RunLoop.main.run(until: Date().addingTimeInterval(0.20))
        _ = try waitUntil("window released") { drawer.performanceHostView == nil && drawer.performanceState.loaded == 0 }
        RunLoop.main.run(until:Date().addingTimeInterval(0.35))
        let final = try XCTUnwrap(MotionLabResourceSample.read())
        print(String(format:"CLIPBOARD_EXPANDED after explicit fixture release footprint baseline %.2fMiB -> %.2fMiB (RSS %.2fMiB); actual production timed release is 12s",
                     baseline.footprintMiB, final.footprintMiB, final.rssMiB))
        XCTAssertEqual(database.countItems(),total,"No copy/paste or clipboard-history mutation performed")
    }
}
#endif

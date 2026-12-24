import AppKit
import Foundation
import QuartzCore
import XCTest
@testable import FinderX

/// Opt-in: FINDERX_MOTION_BENCHMARK=1 swift test --filter CleanupMotionBenchmarkTests
/// Uses the real treemap, stat cards and reusable scan-feedback components, but no real
/// cleanup history, installed-app catalog, home directory scan, or trash operation.
final class CleanupMotionBenchmarkTests: XCTestCase {
    @MainActor
    func testNativeCleanupComponentsAndTempSpaceScan() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_MOTION_BENCHMARK"] == "1" else {
            throw XCTSkip("Opt-in visible cleanup benchmark")
        }
        guard !FinderMotion.shouldReduceMotion else { throw XCTSkip("Reduce Motion enabled") }
        _ = NSApplication.shared
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { throw XCTSkip("No display") }
        let target = screen.maximumFramesPerSecond
        let fixture = FileManager.default.temporaryDirectory.appendingPathComponent("FinderXCleanupBench-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fixture) }

        func syntheticEntries(prefix: String, count: Int, seed: Int) -> [DirectorySpaceReport.Entry] {
            (0..<count).map { index in
                DirectorySpaceReport.Entry(
                    url: fixture.appendingPathComponent("\(prefix)-\(index)"),
                    isDirectory: index % 3 != 2, isPackage: false, modified: nil, identity: nil,
                    bytes: Int64((count-index) * (seed + index % 7 + 1)) * 4096
                )
            }.sorted { ($0.bytes ?? 0) > ($1.bytes ?? 0) }
        }
        let parents = syntheticEntries(prefix: "parent", count: 200, seed: 10)
        let children = syntheticEntries(prefix: "child", count: 96, seed: 3)
        let v = screen.visibleFrame
        let w = min(860, v.width-24), h = min(570, v.height-48)
        let host = NSView(frame: NSRect(x: 0, y: 0, width: w, height: h))
        let panel = NSPanel(contentRect: NSRect(x: v.maxX-w-12, y: v.minY+20, width: w, height: h),
                            styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false, screen: screen)
        panel.title = "Finder X · Cleanup motion benchmark (synthetic fixtures)"
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.contentView = host
        let treemap = SpaceTreemapView(frame: NSRect(x: 12, y: 50, width: w-24, height: h-156))
        treemap.autoresizingMask = [.width,.height]
        host.addSubview(treemap)
        let cardStack = NSStackView(frame: NSRect(x: 12, y: h-92, width: w-24, height: 80))
        cardStack.orientation = .horizontal
        cardStack.distribution = .fillEqually
        cardStack.spacing = 8
        cardStack.autoresizingMask = [.width,.minYMargin]
        let cards = ["Folder size", "Files", "Cleanup candidates", "Volume available"].map { SpaceMetricStatCardView(title: $0) }
        for card in cards { cardStack.addArrangedSubview(card) }
        host.addSubview(cardStack)
        let scanMotion = ScanMotionController()
        let bar = scanMotion.attachProgressBar(to: host, edge: .bottom, height: 4, horizontalInset: 12)
        _ = scanMotion.attachAura(to: host, height: 46)
        let spinner = NSProgressIndicator(frame: NSRect(x: w-26, y: 16, width: 16, height: 16))
        host.addSubview(spinner)
        scanMotion.bindSpinner(spinner)
        treemap.update(entries: parents, selectedURLs: [])
        panel.orderFrontRegardless()
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        defer { scanMotion.cancelScan(); panel.orderOut(nil); panel.close() }

        func measure(_ name: String, interval: Double = 0.40, action: ((Int) -> Void)? = nil) throws {
            let meter = MotionLabFrameMeter()
            var report: MotionLabFrameReport?
            var timings: [Double] = []
            var ticks = 0
            let timer = Timer(timeInterval: interval, repeats: true) { _ in
                MainActor.assumeIsolated {
                    guard let action else { return }
                    let start = CACurrentMediaTime()
                    action(ticks)
                    ticks += 1
                    timings.append((CACurrentMediaTime()-start)*1000)
                }
            }
            guard meter.start(view: host, requestedFPS: target, seconds: 3.0, completion: { report = $0 }) else {
                throw XCTSkip("Display-link unavailable")
            }
            if action != nil { RunLoop.main.add(timer, forMode: .common) }
            let deadline = Date().addingTimeInterval(5)
            while report == nil, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            timer.invalidate(); meter.stop()
            let r = try XCTUnwrap(report)
            XCTAssertGreaterThan(r.frames, 1)
            let resources = try XCTUnwrap(r.resources)
            print(String(format: "FinderX cleanup fixture %@ %dHz: %.2f fps P95 %.2fms max %.2fms setup max %.2fms actions %d | CPU %.1f%% footprint %.1f -> %.1f MiB peak %.1f RSS %.1f MiB",
                         name, r.targetFPS, r.fps, r.p95Milliseconds, r.maxMilliseconds, timings.max() ?? 0, ticks,
                         resources.cpuPercent, resources.initialFootprintMiB, resources.finalFootprintMiB, resources.peakFootprintMiB, resources.finalRSSMiB))
        }
        try measure("treemap-idle")
        try measure("treemap-selection", interval: 0.10) { index in
            treemap.updateSelection([parents[index % 48].url])
        }
        let origin = try XCTUnwrap(treemap.tileRect(for: parents[0].url))
        func drill(_ index: Int) {
            treemap.prepareDrillTransition()
            let zoomIn = index % 2 == 0
            treemap.update(entries: zoomIn ? children : parents, selectedURLs: [])
            treemap.animateDrillTransition(fromRect: origin, zoomIn: zoomIn)
        }
        // During a real visible morph, a click must settle the presentation without
        // selecting a different tile underneath it; the next click may act normally.
        var selected = 0
        treemap.onSelect = { _ in selected += 1 }
        drill(0)
        XCTAssertTrue(treemap.hasInFlightDrill)
        let childRect = try XCTUnwrap(treemap.tileRect(for: children[0].url))
        let click = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown,
            location: treemap.convert(CGPoint(x:childRect.midX,y:childRect.midY), to:nil),
            modifierFlags: [], timestamp: CACurrentMediaTime(), windowNumber: panel.windowNumber,
            context:nil,eventNumber:1,clickCount:1,pressure:1))
        treemap.mouseDown(with: click)
        XCTAssertEqual(selected,0)
        XCTAssertFalse(treemap.hasInFlightDrill)
        treemap.mouseDown(with: click)
        XCTAssertEqual(selected,1)
        treemap.update(entries: parents, selectedURLs: [])
        try measure("treemap-drill", interval: 0.42, action: drill)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        treemap.update(entries: parents, selectedURLs: [])
        try measure("treemap-rapid-reversal", interval: 0.15, action: drill)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        treemap.update(entries: parents, selectedURLs: [])

        scanMotion.beginScan(indeterminate: true)
        try measure("scan-feedback-indeterminate", interval: 0.20) { index in
            for (offset, card) in cards.enumerated() {
                card.update(value: "\((index+1)*(offset+1)*127) MB", subtitle: "Streaming progress \(index+1)")
            }
            treemap.scanningStatusText = "Scanning fixture: \(index+1) batches"
        }
        scanMotion.finishScan()
        RunLoop.main.run(until: Date().addingTimeInterval(0.9))
        XCTAssertFalse(scanMotion.isActive)
        XCTAssertTrue(bar.isHidden)
        scanMotion.beginScan(indeterminate: false, initialFraction: 0.01)
        scanMotion.cancelScan()
        XCTAssertFalse(scanMotion.isActive)
        XCTAssertTrue(bar.isHidden)
        try measure("feedback-after-cancel")

        // Real directory scanner, only in our own temporary generated tree. Creation is outside
        // measurement; CPU uses cumulative process ticks over the actual scan, not a 3s idle tail.
        let scanRoot = fixture.appendingPathComponent("scan", isDirectory: true)
        try FileManager.default.createDirectory(at: scanRoot, withIntermediateDirectories: true)
        let payload = Data(repeating: 0x5a, count: 1024)
        let directoryCount = 56, filesPerDirectory = 64
        for i in 0..<directoryCount {
            let dir = scanRoot.appendingPathComponent("d-\(i)", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for j in 0..<filesPerDirectory { try payload.write(to: dir.appendingPathComponent("f-\(j).txt")) }
        }
        let control = FileOperationCancellation()
        defer { control.cancel() }
        var result: DirectorySpaceReport?
        var progressCount = 0
        let start = try XCTUnwrap(MotionLabResourceSample.read())
        var peak = start.footprintMiB
        scanMotion.beginScan(indeterminate: true)
        DirectorySpaceScanner.start(in: scanRoot, control: control, progress: { progress in
            progressCount += 1
            if let m = MotionLabResourceSample.read() { peak = max(peak, m.footprintMiB) }
            cards[0].update(value: FileItem.formattedSize(progress.bytes), subtitle: "Measured allocation")
            cards[1].update(value: "\(progress.files)", subtitle: "Files counted")
            if let snapshot = progress.snapshot { treemap.update(entries: snapshot.ranking(.children).entries, selectedURLs: []) }
        }, completion: { report in
            result = report
            treemap.update(entries: report.ranking(.children).entries, selectedURLs: [])
            scanMotion.finishScan()
        })
        let deadline = Date().addingTimeInterval(15)
        while result == nil, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        guard let report = result else { control.cancel(); XCTFail("Temporary-space scan deadline"); return }
        let end = try XCTUnwrap(MotionLabResourceSample.read())
        let resources = try XCTUnwrap(MotionLabResourceReport.calculate(start: start, end: end, sampledPeak: peak))
        XCTAssertEqual(report.files, directoryCount*filesPerDirectory)
        XCTAssertEqual(report.state, .complete)
        print(String(format:"FinderX cleanup fixture real temporary scan: files %d in %.3fs; CPU avg %.1f%% cumulative %.3fs; progress %d; footprint %.1f -> %.1f MiB peak %.1f RSS %.1f MiB",
                     report.files, end.time-start.time, resources.cpuPercent, end.cpuSeconds-start.cpuSeconds,
                     progressCount, resources.initialFootprintMiB, resources.finalFootprintMiB, resources.peakFootprintMiB, resources.finalRSSMiB))
        // Cancellation gate: a cancelled operation must not emit callbacks or mutate visible UI.
        let cancelled = FileOperationCancellation(); cancelled.cancel()
        var leakedCallbacks = 0
        DirectorySpaceScanner.start(in: scanRoot, control: cancelled, progress: { _ in leakedCallbacks += 1 }, completion: { _ in leakedCallbacks += 1 })
        RunLoop.main.run(until: Date().addingTimeInterval(0.45))
        XCTAssertEqual(leakedCallbacks, 0)
    }
}

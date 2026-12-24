import AppKit
import ImageIO
import QuartzCore
import XCTest
@testable import FinderX

/// Opt-in, synthetic data only. The actual drawer/shelf controllers are global and
/// tied to ClipboardDatabase.shared, FileShelfService.shared and real pasteboards.
/// Instead exercise the production thumbnail/arrival/geometry components with
/// temporary fixtures; these are NOT full controller or end-to-end drag benchmarks.
final class ClipboardMotionBenchmarkTests: XCTestCase {
    @MainActor
    func testSyntheticClipboardAndFileObjectComponents() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_MOTION_BENCHMARK"] == "1" else {
            throw XCTSkip("Opt-in visible component benchmark")
        }
        guard !FinderMotion.shouldReduceMotion else { throw XCTSkip("Reduce Motion is enabled") }
        _ = NSApplication.shared
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { throw XCTSkip("No display") }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("FinderXClipboardMotionFixture-\(UUID())", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let png = root.appendingPathComponent("fixture.png")
        let canvas = try XCTUnwrap(CGContext(data: nil, width: 1440, height: 1000, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for i in 0..<16 {
            canvas.setFillColor(CGColor(red: CGFloat(i) / 16, green: 0.4, blue: 0.6, alpha: 1))
            canvas.fill(CGRect(x: i * 90, y: 0, width: 90, height: 1000))
        }
        let output = try XCTUnwrap(CGImageDestinationCreateWithURL(png as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(output, try XCTUnwrap(canvas.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(output))
        let fixtureText = root.appendingPathComponent("arrival.txt")
        try Data("Synthetic motion fixture".utf8).write(to: fixtureText)
        let fixtureID = UUID().uuidString
        let items: [ClipboardItem] = (0..<80).map { index in
            let id = "\(fixtureID)-\(index)"
            return ClipboardItem(eventID: id, contentID: id, uniqueHash: id, kind: .image,
                pasteboardTypeRaw: NSPasteboard.PasteboardType.png.rawValue,
                storageKind: .file, inlineText: nil, filePath: png.path,
                previewText: "Synthetic image \(index)", ocrText: nil, byteSize: 0, lineCount: 1,
                sourceAppName: "Motion Fixture", sourceBundleID: "", sourceAppPath: "",
                createdAt: Date(), isPinned: false, categoryTag: "")
        }
        defer { ClipboardImageThumbnailCache.clear() }

        let visible = screen.visibleFrame
        let width = min(CGFloat(940), visible.width - 32)
        let height = min(CGFloat(300), visible.height - 48)
        let panel = NSPanel(contentRect: CGRect(x: visible.maxX - width - 16, y: visible.minY + 20,
            width: width, height: height), styleMask: [.titled, .nonactivatingPanel],
            backing: .buffered, defer: false, screen: screen)
        panel.title = "Finder X · Synthetic clipboard/arrival components"
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        let host = NSView(frame: CGRect(x: 0, y: 0, width: width, height: height))
        host.wantsLayer = true
        panel.contentView = host
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil); panel.close() }
        let cardWidth = (width - 50) / 4
        let cards: [NSImageView] = (0..<4).map { index in
            let card = NSImageView(frame: CGRect(x: 10 + CGFloat(index) * (cardWidth + 10), y: 30,
                width: cardWidth, height: height - 60))
            card.wantsLayer = true
            card.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
            card.layer?.cornerRadius = 12
            card.imageScaling = .scaleProportionallyUpOrDown
            host.addSubview(card)
            return card
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))

        func measure(name: String, interval: TimeInterval = 0.13, seconds: Double = 3.1,
                     action: ((Int) -> Void)? = nil) throws {
            let meter = MotionLabFrameMeter()
            var report: MotionLabFrameReport?
            var step = 0
            var maxSetup: Double = 0
            let timer = Timer(timeInterval: interval, repeats: true) { _ in
                MainActor.assumeIsolated {
                    guard let action else { return }
                    let before = CACurrentMediaTime()
                    action(step)
                    step += 1
                    maxSetup = max(maxSetup, (CACurrentMediaTime() - before) * 1000)
                }
            }
            let rate = min(120, screen.maximumFramesPerSecond)
            guard meter.start(view: host, requestedFPS: rate, seconds: seconds, completion: { report = $0 }) else {
                throw XCTSkip("Display link unavailable")
            }
            if action != nil { RunLoop.main.add(timer, forMode: .common) }
            defer { timer.invalidate(); meter.stop() }
            let deadline = Date().addingTimeInterval(seconds + 1.5)
            while report == nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            timer.invalidate()
            let result = try XCTUnwrap(report)
            XCTAssertGreaterThan(result.frames, 1)
            let resources = try XCTUnwrap(result.resources)
            print(String(format: "FinderX Clipboard component %@ target %dHz: %.2f callbacks/s P95 %.2fms max %.2fms | CPU %.1f%% footprint %.1f -> %.1f sampled peak %.1fMiB; setup max %.2fms",
                name, rate, result.fps, result.p95Milliseconds, result.maxMilliseconds,
                resources.cpuPercent, resources.initialFootprintMiB, resources.finalFootprintMiB,
                resources.peakFootprintMiB, maxSetup))
        }

        try measure(name: "idle")
        var renderedIDs = Array(repeating: "", count: 4)
        var decoded = 0
        try measure(name: "thumbnail-decode-and-present") { step in
            for index in cards.indices {
                let item = items[(step * cards.count + index) % items.count]
                renderedIDs[index] = item.contentID
                item.loadThumbnailImageAsync { thumb in
                    if thumb != nil { decoded += 1 }
                    guard renderedIDs[index] == item.contentID else { return }
                    cards[index].image = thumb
                }
            }
        }
        let deadline = Date().addingTimeInterval(1)
        while decoded < 80 && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertGreaterThan(decoded, 0)
        print("FinderX Clipboard synthetic thumbnail completions: \(decoded)")
        ClipboardImageThumbnailCache.clear()
        for card in cards { card.image = nil }
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))

        // Real arrival helper (the file itself is not moved). The separate shape layer
        // exercises the actual liquid geometry but not the global shelf window timer.
        let bridge = CAShapeLayer()
        bridge.fillColor = NSColor.systemBlue.withAlphaComponent(0.22).cgColor
        bridge.strokeColor = NSColor.systemBlue.withAlphaComponent(0.7).cgColor
        bridge.lineWidth = 1
        bridge.frame = host.bounds
        host.layer?.addSublayer(bridge)
        let contact = ShelfLiquidMergeGeometry.Contact(edge: .right,
            anchor: CGPoint(x: width / 2, y: height / 2), radius: 27)
        var generation = 0
        try measure(name: "liquid-contour-60Hz-and-arrival", interval: 1.0 / 60.0) { step in
            let progress = CGFloat(step % 17) / 16
            let contour = ShelfLiquidMergeGeometry.contour(contact: contact, progress: progress)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            bridge.path = contour.fill
            CATransaction.commit()
            if step % 24 == 0 {
                FileObjectMotion.settleArrival(on: cards[generation % cards.count], url: fixtureText)
                generation += 1
            }
        }
        bridge.removeFromSuperlayer()
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        XCTAssertGreaterThan(generation, 0)
    }
}

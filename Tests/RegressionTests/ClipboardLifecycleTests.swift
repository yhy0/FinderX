import AppKit
import ImageIO
import XCTest
@testable import FinderX

final class ClipboardLifecycleTests: XCTestCase {
    @MainActor
    func testSharedPasteboardClockReadsOnceAndSubscribersRemainIndependent() {
        var reads = 0
        var count = 5
        let watcher = PasteboardChangeWatcher(readChangeCount: { reads += 1; return count }, schedulesTimer: false)
        var history: [Int] = []
        var shelf: [Int] = []
        XCTAssertEqual(watcher.subscribe(.history) { history.append($0) }, 5)
        XCTAssertEqual(watcher.subscribe(.shelf) { shelf.append($0) }, 5)
        count = 6
        let before = reads
        watcher.tick()
        XCTAssertEqual(reads - before, 1)
        XCTAssertEqual(history, [6])
        XCTAssertEqual(shelf, [6])
        watcher.unsubscribe(.history)
        count = 7
        watcher.tick()
        XCTAssertEqual(history, [6])
        XCTAssertEqual(shelf, [6, 7])
        watcher.unsubscribe(.shelf)
        let after = reads
        watcher.tick()
        XCTAssertEqual(reads, after)
    }

    func testDrawerPageUsesCoherentFilterAndSourceListInIsolatedDatabase() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderXClipboardDBFixture-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = ClipboardDatabase(storageDirectory: root)
        for index in 0..<24 {
            let source = index.isMultiple(of: 2) ? "Synthetic A" : "Synthetic B"
            let content = index.isMultiple(of: 3) ? "needle \(index)" : "haystack \(index)"
            let payload = ClipboardDatabase.CapturePayload(uniqueHash: "hash-\(index)", kind: .text,
                pasteboardTypeRaw: NSPasteboard.PasteboardType.string.rawValue,
                rawData: Data(content.utf8), inlineText: content, previewText: content, lineCount: 1,
                sourceAppName: source, sourceBundleID: "", sourceAppPath: "", fileExtension: nil)
            XCTAssertNotNil(db.insertCapture(payload))
        }
        let page = await db.drawerPageAsync(limit: 2, kind: .text, pinnedOnly: false, sourceAppName: "Synthetic A", search: "needle")
        XCTAssertEqual(Set(page.sourceApps), Set(["Synthetic A", "Synthetic B"]))
        XCTAssertEqual(page.total, 4)
        XCTAssertEqual(page.items.count, 2)
        XCTAssertTrue(page.items.allSatisfy { $0.sourceAppName == "Synthetic A" && $0.previewText.hasPrefix("needle") })
        let fallback = await db.drawerPageAsync(limit: 24, kind: .text, pinnedOnly: false, sourceAppName: "Removed source", search: nil)
        XCTAssertEqual(fallback.total, 24)
        XCTAssertEqual(fallback.items.count, 24)
    }

    @MainActor
    func testThumbnailSingleFlightAndCancelledSubscriber() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderXThumbnailFixture-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let png = root.appendingPathComponent("fixture.png")
        let context = try XCTUnwrap(CGContext(data: nil, width: 600, height: 600, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.4, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(png as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let id = UUID().uuidString
        let item = ClipboardItem(eventID: id, contentID: id, uniqueHash: id, kind: .image,
            pasteboardTypeRaw: NSPasteboard.PasteboardType.png.rawValue, storageKind: .file,
            inlineText: nil, filePath: png.path, previewText: "Synthetic", ocrText: nil,
            byteSize: 0, lineCount: 1, sourceAppName: "", sourceBundleID: "", sourceAppPath: "",
            createdAt: Date(), isPinned: false, categoryTag: "")
        let loader = ClipboardThumbnailLoader()
        defer { loader.cancelAll(); ClipboardImageThumbnailCache.clear() }
        var cancelled = false
        var delivered: NSImage?
        let cancelledRequest = loader.request(item: item) { _ in cancelled = true }
        let active = loader.request(item: item) { delivered = $0 }
        defer { active.cancel() }
        XCTAssertEqual(loader.decodeStarts, 1)
        XCTAssertEqual(loader.inFlightCount, 1)
        cancelledRequest.cancel()
        let deadline = Date().addingTimeInterval(3.0)
        while delivered == nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        let thumb = try XCTUnwrap(delivered)
        XCTAssertFalse(cancelled)
        XCTAssertLessThanOrEqual(thumb.size.width, 260)
        XCTAssertLessThanOrEqual(thumb.size.height, 260)
        XCTAssertEqual(loader.inFlightCount, 0)
        XCTAssertNotNil(item.cachedThumbnailImage())
    }
}

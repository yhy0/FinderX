import AppKit
import ImageIO
import XCTest
@testable import FinderX

final class ClipboardLifecycleTests: XCTestCase {
    @MainActor
    private func capture(_ board: NSPasteboard, count: Int? = nil, excluding: Set<String> = [],
                         text: Bool = true, images: Bool = true) async -> PasteboardSnapshot? {
        precondition(board.name != .general)
        return await withCheckedContinuation { result in
            PasteboardSnapshot.request(name: board.name, changeCount: count ?? board.changeCount, excluding: excluding,
                includeText: text, includeImages: images, cancellation: FileOperationCancellation()) { snapshot in
                XCTAssertFalse(Thread.isMainThread)
                result.resume(returning: snapshot)
            }
        }
    }

    @MainActor
    func testNamedPasteboardRejectsPrivateAndSupersededItemsAndKeepsShelfTextFree() async throws {
        _ = NSApplication.shared
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.clearContents()
        let marker = "org.nspasteboard.ConcealedType"
        let secret = NSPasteboardItem()
        secret.setString("Synthetic hidden item", forType: .string)
        secret.setData(Data(), forType: .init(marker))
        XCTAssertTrue(board.writeObjects([secret]))
        let old = board.changeCount
        let ignored = await capture(board, excluding: [marker])
        XCTAssertNil(ignored)
        board.clearContents()
        let sample = NSPasteboardItem()
        sample.setString("Synthetic text", forType: .string)
        let rtf = Data("{\\rtf1 Synthetic text}".utf8)
        sample.setData(rtf, forType: .rtf)
        XCTAssertTrue(board.writeObjects([sample]))
        let stale = await capture(board, count: old)
        XCTAssertNil(stale)
        let history = await capture(board)
        XCTAssertEqual(history?.plainString, "Synthetic text")
        XCTAssertEqual(history?.rtfData, rtf)
        let shelf = await capture(board, text: false)
        XCTAssertNil(shelf?.plainString)
        XCTAssertNil(shelf?.rtfData)
        board.clearContents()
        let files = ["A.txt", "B.txt"].map { FileManager.default.temporaryDirectory.appendingPathComponent($0) }
        XCTAssertTrue(board.writeObjects(files as [NSURL]))
        let copied = await capture(board, text: false, images: false)
        XCTAssertEqual(copied?.fileURLs, files.map(\.standardizedFileURL))
        board.clearContents()
        let data = Data([0x89, 0x50, 0x4e, 0x47])
        XCTAssertTrue(board.setData(data, forType: .png))
        let image = await capture(board, text: false)
        let filesOnly = await capture(board, text: false, images: false)
        XCTAssertEqual(image?.pngData, data)
        XCTAssertNil(filesOnly?.pngData)
    }

    @MainActor
    func testStalledProviderCannotInsertAfterMonitorPauses() throws {
        _ = NSApplication.shared
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = ClipboardDatabase(storageDirectory: root)
        let clock = PasteboardChangeWatcher(readChangeCount: { board.changeCount }, schedulesTimer: false)
        let service = ClipboardMonitorService(pasteboard: board, database: db, watcher: clock, stallTimeout: 0)
        let defaults = UserDefaults.standard, domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        var overrides = original
        overrides[AppSettingsKey.clipboardIgnoredApps.storageKey] = try JSONEncoder().encode([ClipboardIgnoredApp]())
        overrides[AppSettingsKey.clipboardSoundEnabled.storageKey] = false
        defaults.removeVolatileDomain(forName: domain)
        defaults.setVolatileDomain(overrides, forName: domain)
        defer {
            service.pause()
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(original, forName: domain)
        }
        // Hold the serial payload queue until the monitor's own watchdog fires.
        let ready = expectation(description: "background read started")
        let released = expectation(description: "old read released")
        let gate = DispatchSemaphore(value: 0)
        board.clearContents()
        XCTAssertTrue(board.setString("Local fixture", forType: .string))
        PasteboardSnapshot.request(name: board.name, changeCount: board.changeCount, excluding: [],
            includeText: true, includeImages: false, cancellation: FileOperationCancellation()) { _ in
            ready.fulfill()
            _ = gate.wait(timeout: .now() + 3)
            released.fulfill()
        }
        wait(for: [ready], timeout: 2)
        service.startListening()
        board.clearContents()
        XCTAssertTrue(board.setString("Cancelled fixture", forType: .string))
        clock.tick()
        clock.tick()
        XCTAssertTrue(service.isPaused)
        XCTAssertNotNil(service.healthWarning)
        gate.signal()
        wait(for: [released], timeout: 2)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(db.countItems(), 0)
    }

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

        // Pagination shares one deterministic ordering even when multiple
        // writes occur in the same millisecond. A cancelled read must not
        // enqueue obsolete work or prevent the next request from completing.
        let first = await db.fetchItemsAsync(limit: 8)
        let second = await db.fetchItemsAsync(limit: 16, offset: 8)
        XCTAssertEqual((first + second).map(\.eventID), fallback.items.map(\.eventID))
        XCTAssertEqual(Set((first + second).map(\.eventID)).count, 24)
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await db.fetchItemsAsync(limit: 8, offset: 8)
        }
        let cancelledItems = await cancelled.value
        XCTAssertTrue(cancelledItems.isEmpty)
        let recovered = await db.fetchItemsAsync(limit: 16, offset: 8)
        XCTAssertEqual(recovered.map(\.eventID), second.map(\.eventID))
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

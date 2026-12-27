import AppKit
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import FinderX

final class ShelfAutoCaptureTests: XCTestCase {
    private func imageData(red: UInt8 = 200, comment: String? = nil, type: UTType = .png,
                           alpha: UInt8 = 255, colorSpace: CFString = CGColorSpace.sRGB, width: Int = 16) throws -> Data {
        let space = try XCTUnwrap(CGColorSpace(name: colorSpace))
        let height = 12
        let pixels = Data((0..<(width * height)).flatMap { _ in [red, UInt8(32), UInt8(90), alpha] })
        let provider = try XCTUnwrap(CGDataProvider(data: pixels as CFData))
        let image = try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                            bytesPerRow: width * 4, space: space,
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        let properties = comment.map { [kCGImagePropertyPNGDictionary: [kCGImagePropertyPNGDescription: $0]] } ?? [:]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    @MainActor
    private func capture(_ service: ShelfAutoCaptureService, png: Data? = nil, tiff: Data? = nil) async -> Bool {
        await withCheckedContinuation { result in
            service.capturePasteboardScreenshotAsync(pngData: png, tiffData: tiff, fallbackFileURL: nil) {
                result.resume(returning: $0)
            }
        }
    }

    @MainActor
    func testClipboardCaptureRejectsExactDuplicatesForActiveLifetimeAndAfterRestart() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ShelfCaptureTest-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        var items: [URL] = []
        var arrivals = 0
        var now = Date()
        let fixture = ShelfAutoCaptureService.CaptureFixture(directory: dir, activeURLs: { items }, deliver: {
            items.append($0); arrivals += 1
        }, now: { now })
        var service = ShelfAutoCaptureService(fixture: fixture)
        let original = try imageData()
        let reencoded = try imageData(comment: "different container metadata")
        let different = try imageData(red: 201)
        XCTAssertNotEqual(original, reencoded)
        XCTAssertTrue(ShelfImageIdentity.make(original).matches(ShelfImageIdentity.make(reencoded)))
        XCTAssertFalse(ShelfImageIdentity.make(original).matches(ShelfImageIdentity.make(different)))

        let first = await capture(service, png: original)
        XCTAssertTrue(first)
        let originalURL = try XCTUnwrap(items.first)
        let duplicate = await capture(service, png: original)
        XCTAssertFalse(duplicate)
        now = now.addingTimeInterval(60) // Beyond the former 8-second cache.
        let laterDuplicate = await capture(service, png: reencoded)
        XCTAssertFalse(laterDuplicate)
        XCTAssertEqual(arrivals, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).count, 1)

        // Active rows survive service/app restart; fixture returns the same
        // rows, including any pinned rows. No recent runtime cache is present.
        service.stop()
        service = ShelfAutoCaptureService(fixture: fixture)
        let restartedDuplicate = await capture(service, png: reencoded)
        XCTAssertFalse(restartedDuplicate)
        let differentCapture = await capture(service, png: different)
        XCTAssertTrue(differentCapture)
        XCTAssertEqual(arrivals, 2)

        // Removing a shelf entry does not delete its durable file. The old
        // artifact must not block intentional recapture after removal.
        items.removeAll { $0 == originalURL }
        let recapture = await capture(service, png: original)
        XCTAssertTrue(recapture)
        XCTAssertTrue(FileManager.default.fileExists(atPath: originalURL.path))
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(arrivals, 3)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).count, 3)
    }

    @MainActor
    func testCaptureReleasesCancelledOrRejectedReservationAndCoalescesConcurrentImageEvents() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ShelfCaptureTest-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        var items: [URL] = []
        var accepts = false
        let fixture = ShelfAutoCaptureService.CaptureFixture(directory: dir, activeURLs: { items }, deliver: {
            if accepts { items.append($0) }
        })
        let service = ShelfAutoCaptureService(fixture: fixture)
        let png = try imageData()
        let rejected = await capture(service, png: png)
        XCTAssertFalse(rejected)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)

        let cancelled = await withCheckedContinuation { result in
            service.capturePasteboardScreenshotAsync(pngData: png, tiffData: nil, fallbackFileURL: nil) {
                result.resume(returning: $0)
            }
            service.stop()
            service.start()
        }
        XCTAssertFalse(cancelled)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)

        accepts = true
        async let a = capture(service, png: png)
        async let b = capture(service, png: png)
        let results = await [a, b]
        XCTAssertEqual(results.filter { $0 }.count, 1)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).count, 1)
        let empty = await capture(service)
        XCTAssertFalse(empty)
    }

    @MainActor
    func testRepeatedNamedPasteboardChangesDoNotDuplicateShelfImage() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ShelfCaptureTest-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        var items: [URL] = []
        var now = Date()
        let clock = PasteboardChangeWatcher(readChangeCount: { board.changeCount }, schedulesTimer: false)
        var finished: ((Bool) -> Void)?
        let service = ShelfAutoCaptureService(fixture: .init(directory: dir, activeURLs: { items },
            deliver: { items.append($0) }, now: { now }, boardName: board.name, watcher: clock,
            onCaptureFinished: { finished?($0) }))
        service.start()
        defer { service.stop() }
        let original = try imageData()
        let reencoded = try imageData(comment: "repeat provider rewrote encoded bytes")
        let different = try imageData(red: 201)
        for (png, expected) in [(original, true), (original, false), (reencoded, false), (different, true)] {
            let event = expectation(description: "pasteboard capture transaction")
            finished = { accepted in XCTAssertEqual(accepted, expected); event.fulfill() }
            board.clearContents()
            XCTAssertTrue(board.setData(png, forType: .png))
            clock.tick()
            await fulfillment(of: [event], timeout: 3)
            now = now.addingTimeInterval(12)
        }
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).count, 2)
    }

    @MainActor
    func testObservedDuplicateCannotResurrectRemovedShelfRow() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ShelfCaptureTest-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        var items: [URL] = []
        let clock = PasteboardChangeWatcher(readChangeCount: { board.changeCount }, schedulesTimer: false)
        var finished: ((Bool) -> Void)?
        let service = ShelfAutoCaptureService(fixture: .init(directory: dir, activeURLs: { items },
            deliver: { items.append($0) }, boardName: board.name, watcher: clock,
            onCaptureFinished: { finished?($0) }))
        service.start()
        defer { service.stop() }
        let original = try imageData()
        for (expected, removeBeforeProviderReturns) in [(true, false), (false, true), (true, false)] {
            let event = expectation(description: "observed pasteboard transaction")
            finished = { accepted in XCTAssertEqual(accepted, expected); event.fulfill() }
            board.clearContents()
            XCTAssertTrue(board.setData(original, forType: .png))
            clock.tick()
            // MainActor has not yielded yet: the provider completion cannot
            // enter the capture path until after the original row is removed.
            if removeBeforeProviderReturns { items.removeAll() }
            await fulfillment(of: [event], timeout: 3)
        }
        XCTAssertEqual(items.count, 1)
        // Original and genuine new generation only; the stale duplicate
        // must not write another managed file.
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).count, 2)
    }

    func testCanonicalBitmapKeepsDistinctAlphaAndDimensions() throws {
        let first = try imageData(alpha: 100)
        let other = try imageData(alpha: 101)
        XCTAssertFalse(ShelfImageIdentity.make(first).matches(ShelfImageIdentity.make(other)))
        let distinctRed = try imageData(red: 201, alpha: 100)
        XCTAssertFalse(ShelfImageIdentity.make(first).matches(ShelfImageIdentity.make(distinctRed)))
        let distinctSize = try imageData(alpha: 100, width: 17)
        XCTAssertFalse(ShelfImageIdentity.make(first).matches(ShelfImageIdentity.make(distinctSize)))

        let p3 = try imageData(colorSpace: CGColorSpace.displayP3)
        let p3Reencoded = try imageData(comment: "metadata variant", colorSpace: CGColorSpace.displayP3)
        let p3Distinct = try imageData(red: 201, colorSpace: CGColorSpace.displayP3)
        XCTAssertNotEqual(p3, p3Reencoded)
        XCTAssertTrue(ShelfImageIdentity.make(p3).matches(ShelfImageIdentity.make(p3Reencoded)))
        XCTAssertFalse(ShelfImageIdentity.make(p3).matches(ShelfImageIdentity.make(p3Distinct)))
        let srgb = try imageData()
        XCTAssertFalse(ShelfImageIdentity.make(p3).matches(ShelfImageIdentity.make(srgb)))
    }
}

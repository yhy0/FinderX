import AppKit
import ImageIO
import XCTest
@testable import FinderX

#if DEBUG
final class ShelfHUDReconciliationTests: XCTestCase {
    @MainActor
    func testHUDMixedModesReuseStatusControlsAndStableMeterGeometry() throws {
        _ = NSApplication.shared
        let fixture = DynamicIslandHUD.motionFixture(useAttachedNotch: false)
        defer { fixture.dismissMotionFixture() }
        fixture.presentStatusToastFixture(title: "Initial", detail: "Details that occupy extra room", duration: 3)
        let first = try XCTUnwrap(fixture.motionFixtureStatusControls)
        XCTAssertEqual(first.title.stringValue, "Initial")
        XCTAssertFalse(first.detail.isHidden)
        fixture.presentMeterMotionFixture(level: 0.1)
        let meter = try XCTUnwrap(fixture.motionFixtureMeter)
        let geometryPasses = fixture.motionFixtureGeometryPasses
        for level in [0.3, 0.5, 0.8, 0.2] {
            fixture.presentMeterMotionFixture(level: level, muted: level < 0.3,
                                              symbol: level > 0.5 ? "speaker.wave.2" : "sun.max")
            XCTAssertTrue(fixture.motionFixtureMeter === meter)
        }
        XCTAssertEqual(fixture.motionFixtureGeometryPasses, geometryPasses, "Value updates do not reconfigure stable window geometry")
        fixture.presentStatusToastFixture(title: "Updated", detail: nil, duration: 3)
        let second = try XCTUnwrap(fixture.motionFixtureStatusControls)
        XCTAssertTrue(second.title === first.title)
        XCTAssertTrue(second.detail === first.detail)
        XCTAssertEqual(second.title.stringValue, "Updated")
        XCTAssertEqual(second.detail.stringValue, "")
        XCTAssertTrue(second.detail.isHidden)
        fixture.presentStatusToastFixture(title: "Restored", detail: "Visible again", duration: 3)
        XCTAssertTrue(fixture.motionFixtureStatusControls?.detail === first.detail)
        XCTAssertEqual(first.detail.stringValue, "Visible again")
        XCTAssertFalse(first.detail.isHidden)
    }

    @MainActor
    func testReversedShelfMorphResumesLatestThumbnailViewport() throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("FinderX-ThumbnailMorph-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let canvas = try XCTUnwrap(CGContext(data: nil, width: 64, height: 32, bitsPerComponent: 8,
            bytesPerRow: 256, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        canvas.setFillColor(CGColor(red: 0.4, green: 0.6, blue: 0.8, alpha: 1))
        canvas.fill(CGRect(x: 0, y: 0, width: 64, height: 32))
        let buffer = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(buffer as CFMutableData,
            "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(canvas.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let image = buffer as Data
        let urls = try (0..<24).map { idx -> URL in
            let url = root.appendingPathComponent("Fixture-\(idx).png")
            try image.write(to: url)
            return url
        }
        let service = try XCTUnwrap(FileShelfService.beginPerformanceFixture(root: root, tableLayoutOnly: true))
        defer { FileShelfService.endPerformanceFixture(service) }
        let shelf = try XCTUnwrap(FileShelfController.beginPerformanceFixture(tableLayoutOnly: true))
        defer { FileShelfController.endPerformanceFixture(shelf) }
        XCTAssertEqual(service.add(urls: urls), urls.count)
        shelf.show()
        shelf.performanceScroll(to: 0)
        shelf.performanceCollapse()
        if shelf.performanceIsMorphing {
            XCTAssertEqual(shelf.performanceDemandedThumbnails, 0)
            XCTAssertLessThanOrEqual(shelf.performancePendingThumbnailJobs, 2)
        }
        shelf.performanceExpand()
        shelf.performanceScroll(to: 18)
        if shelf.performanceIsMorphing {
            XCTAssertEqual(shelf.performanceDemandedThumbnails, 0)
            XCTAssertLessThanOrEqual(shelf.performancePendingThumbnailJobs, 2)
        }
        let settleDeadline = Date().addingTimeInterval(1.5)
        while shelf.performanceIsMorphing && Date() < settleDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertFalse(shelf.performanceIsMorphing)
        XCTAssertFalse(shelf.performanceIsCollapsed)
        // The final viewport can change again after a reversal; it must be
        // satisfied without retaining requests for earlier intermediate rows.
        shelf.performanceScroll(to: 20)
        let readyDeadline = Date().addingTimeInterval(2)
        while (shelf.performanceThumbnailAspect(at: 20) == nil ||
               shelf.performanceVisibleThumbnailCount != shelf.performanceVisibleImageRows) && Date() < readyDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertEqual(try XCTUnwrap(shelf.performanceThumbnailAspect(at: 20)), 2.0, accuracy: 0.1)
        XCTAssertGreaterThan(shelf.performanceVisibleImageRows, 0)
        XCTAssertEqual(shelf.performanceVisibleThumbnailCount, shelf.performanceVisibleImageRows)
        XCTAssertLessThanOrEqual(shelf.performancePendingThumbnailJobs, shelf.performanceDemandedThumbnails + 2)
        XCTAssertEqual(service.count, urls.count)
        for url in urls { XCTAssertEqual(try Data(contentsOf: url), image) }
    }
}
#endif

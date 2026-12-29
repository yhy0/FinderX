import AppKit
import XCTest
@testable import FinderX

#if DEBUG
final class PresentationLifetimeRegressionTests: XCTestCase {
    @MainActor
    private func hiddenPalette() -> SpotlightSearchPanel {
        _ = NSApplication.shared
        let panel = SpotlightSearchPanel()
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        panel.sharingType = .none
        panel.orderFrontRegardless()
        return panel
    }

    @MainActor
    func testSpotlightWindowCommandUsesOnlyCurrentCapturedWindowAndRejectsOldSubmission() throws {
        let panel = hiddenPalette()
        defer { panel.close() }
        let a = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 240, height: 180),
                         styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let b = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 240, height: 180),
                         styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        for window in [a,b] {
            window.isReleasedWhenClosed = false
            window.alphaValue = 0
            window.ignoresMouseEvents = true
            window.orderFrontRegardless()
        }
        defer { a.close(); b.close() }
        var deliveries: [Int] = []
        let consume: (WindowSnapAction, WindowManagementService.CapturedCommandTarget) -> Void = { action, target in
            XCTAssertEqual(action, .leftHalf)
            guard case .native(let captured) = target else { return XCTFail("Fixture may never send an external AX command") }
            deliveries.append(captured.windowNumber)
        }
        panel.captureNativeWindowTargetForAcceptanceTesting(a, delivery: consume)
        panel.submitWindowCommandForAcceptanceTesting(.leftHalf)
        // Do not turn the run loop: this models an older accepted submission
        // that hasn't reached the actor executor before a new presentation.
        panel.orderFrontRegardless()
        panel.captureNativeWindowTargetForAcceptanceTesting(b, delivery: consume)
        panel.submitWindowCommandForAcceptanceTesting(.leftHalf)
        let deadline = Date().addingTimeInterval(1)
        while deliveries.isEmpty && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertEqual(deliveries, [b.windowNumber])
        panel.orderFrontRegardless()
        panel.captureNativeWindowTargetForAcceptanceTesting(nil, delivery: consume)
        panel.submitWindowCommandForAcceptanceTesting(.leftHalf)
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        XCTAssertTrue(panel.isVisible, "Unknown target is rejected without dismissing or falling back")
        XCTAssertEqual(deliveries, [b.windowNumber])
    }

    @MainActor
    func testSpotlightOldDebounceAndOutsideEventCannotInterfereWithNewPresentation() throws {
        let panel = hiddenPalette()
        defer { panel.close() }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-SearchAcceptance-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("fresh-needle.txt")
        try Data("fixture".utf8).write(to: url)
        panel.beginNewLifetimeForAcceptanceTesting()
        panel.startScopedDiskSearchForAcceptanceTesting(root: root, query: "old")
        panel.changeSearchTextForAcceptanceTesting("old-queued")
        let stale = panel.captureLifecycleCallbacksForAcceptanceTesting()
        panel.orderOut(nil)
        let closed = panel.acceptanceSearchGeneration
        stale.debounce()
        stale.outside()
        XCTAssertEqual(panel.acceptanceSearchGeneration, closed)
        XCTAssertFalse(panel.acceptanceSearchBusy)
        panel.orderFrontRegardless()
        panel.beginNewLifetimeForAcceptanceTesting()
        panel.startScopedDiskSearchForAcceptanceTesting(root: root, query: "fresh-needle")
        let current = panel.acceptanceSearchGeneration
        stale.debounce()
        stale.outside()
        XCTAssertTrue(panel.isVisible)
        XCTAssertEqual(panel.acceptanceSearchGeneration, current)
        let deadline = Date().addingTimeInterval(1.5)
        while panel.acceptanceSearchBusy && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertEqual(panel.acceptanceSearchURLs, [url.standardizedFileURL])
    }

    @MainActor
    func testShelfOldHideCompletionCannotDismissNewerPresentationOrTransition() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-ShelfHide-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("isolated.txt")
        try Data("fixture".utf8).write(to: url)
        let service = try XCTUnwrap(FileShelfService.beginPerformanceFixture(root: root, tableLayoutOnly: true))
        defer { FileShelfService.endPerformanceFixture(service) }
        let shelf = try XCTUnwrap(FileShelfController.beginPerformanceFixture(tableLayoutOnly: true))
        defer { FileShelfController.endPerformanceFixture(shelf) }
        XCTAssertEqual(service.add(urls: [url]), 1)
        shelf.show()
        shelf.hide()
        let old = try XCTUnwrap(shelf.captureHideCompletionForTesting())
        shelf.show()
        shelf.hide()
        let current = try XCTUnwrap(shelf.captureHideCompletionForTesting())
        if !FinderMotion.shouldReduceMotion {
            old()
            XCTAssertTrue(shelf.isVisible, "A former hide completion may not close a new hide early")
        }
        shelf.show()
        current()
        old()
        XCTAssertTrue(shelf.isVisible, "No old hide closure may order out the current shelf")
        XCTAssertEqual(service.count, 1)
        XCTAssertEqual(service.items.first?.url.standardizedFileURL, url.standardizedFileURL)
    }
}
#endif

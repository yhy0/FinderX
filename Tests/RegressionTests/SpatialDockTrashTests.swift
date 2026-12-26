import AppKit
import XCTest
@testable import FinderX

final class SpatialDockTrashTests: XCTestCase {
    func testProbeDistinguishesEmptyMetadataHiddenFilesAndMultipleRoots() throws {
        let a = try WorkflowFixtures.root()
        let b = try WorkflowFixtures.root()
        defer { try? FileManager.default.removeItem(at: a); try? FileManager.default.removeItem(at: b) }
        let metadata = a.appendingPathComponent(".DS_Store")
        let hidden = a.appendingPathComponent(".user-file")
        let external = b.appendingPathComponent("fixture")
        XCTAssertEqual(SpatialDockTrashProbe.state(at: a), .empty)
        try Data().write(to: metadata)
        XCTAssertEqual(SpatialDockTrashProbe.state(at: a), .empty)
        try Data().write(to: hidden)
        XCTAssertEqual(SpatialDockTrashProbe.state(at: a), .full)
        try FileManager.default.removeItem(at: hidden)
        XCTAssertEqual(SpatialDockTrashProbe.state(at: a), .empty)
        try Data().write(to: external)
        XCTAssertEqual(SpatialDockTrashState.combined([.empty, SpatialDockTrashProbe.state(at: b)]), .full)
        XCTAssertEqual(SpatialDockTrashProbe.state(at: external), .unknown, "A non-directory cannot prove the Trash is empty")
        XCTAssertEqual(SpatialDockTrashProbe.state(at: a.appendingPathComponent("missing")), .empty)
        XCTAssertEqual(SpatialDockTrashState.combined([.unknown, .full]), .full)
        XCTAssertEqual(SpatialDockTrashState.combined([.empty, .unknown]), .unknown)
        XCTAssertEqual(SpatialDockTrashState.combined([.empty, .empty]), .empty)
    }

    @MainActor
    func testLiveWatcherUpdatesBothWaysWithoutTouchingActualTrash() throws {
        let root = try WorkflowFixtures.root()
        defer { try? FileManager.default.removeItem(at: root) }
        let monitor = SpatialDockTrashMonitor(watchURL: root, probe: { SpatialDockTrashProbe.state(at: root) })
        defer { monitor.stop() }
        var observed: [SpatialDockTrashState] = []
        monitor.onChange = { observed.append(monitor.displayState) }
        func wait(_ state: SpatialDockTrashState) -> Bool {
            let deadline = Date().addingTimeInterval(2)
            while monitor.displayState != state && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
            return monitor.displayState == state
        }
        monitor.start()
        XCTAssertTrue(wait(.empty))
        let file = root.appendingPathComponent("synthetic.txt")
        try Data("fixture".utf8).write(to: file)
        XCTAssertTrue(wait(.full))
        try FileManager.default.removeItem(at: file)
        XCTAssertTrue(wait(.empty))
        XCTAssertEqual(observed, [.empty, .full, .empty])
        monitor.stop()
        XCTAssertEqual(monitor.displayState, .unknown)
    }

    #if DEBUG
    @MainActor
    func testNativeArtworkChangesExistingTileWithoutReplacingGeometry() throws {
        _ = NSApplication.shared
        let bar = SpatialDockBarView(frame: NSRect(x: 0, y: 0, width: 500, height: 100))
        let trash = SpatialDockRailItem(id: .trash, section: .resources, title: "Trash")
        let empty = try XCTUnwrap(SpatialDockTrashArtwork.raster(for: .empty))
        let full = try XCTUnwrap(SpatialDockTrashArtwork.raster(for: .full))
        XCTAssertNotEqual(empty.dataProvider?.data, full.dataProvider?.data, "Actual native assets must differ")
        bar.renderRail([trash], media: nil, availableWidth: 500, icon: { _ in empty })
        bar.layoutSubtreeIfNeeded()
        let identity = try XCTUnwrap(bar.trashTileIdentityForTesting)
        let before = bar.visibleGlassFrame
        XCTAssertTrue(bar.trashPictureForTesting === empty)
        bar.updateTrashPicture(full)
        XCTAssertTrue(bar.trashPictureForTesting === full)
        XCTAssertEqual(bar.trashTileIdentityForTesting, identity)
        XCTAssertEqual(bar.visibleGlassFrame, before)
        bar.renderRail([trash], media: nil, availableWidth: 500, icon: { _ in empty })
        XCTAssertTrue(bar.trashPictureForTesting === empty)
        XCTAssertEqual(bar.trashTileIdentityForTesting, identity)
        XCTAssertEqual(bar.visibleGlassFrame, before)
    }
    #endif
}

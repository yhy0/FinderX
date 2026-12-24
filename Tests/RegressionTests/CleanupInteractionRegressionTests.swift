import AppKit
import Foundation
import XCTest
@testable import FinderX

final class CleanupInteractionRegressionTests: XCTestCase {
    @MainActor
    func testTreemapOtherTileRepresentsListedRemainderAndLayersStayBounded() throws {
        let map = SpaceTreemapView(frame: CGRect(x: 0, y: 0, width: 800, height: 480))
        let entries = (0..<60).map { i in
            DirectorySpaceReport.Entry(url: URL(fileURLWithPath: "/synthetic-fixture/\(i)"), isDirectory: true,
                                       isPackage: false, modified: nil, identity: nil, bytes: 4096)
        }
        map.update(entries: entries, selectedURLs: [])
        XCTAssertEqual(map.renderedTileCount, 48)
        XCTAssertLessThanOrEqual(map.retainedTileLayerCount, 48)
        let other = try XCTUnwrap(map.otherListedTileRect)
        let totalArea = (800.0-8)*(480.0-8)
        XCTAssertEqual(other.width*other.height/totalArea, 13.0/60.0, accuracy: 0.02)
        map.update(entries: Array(entries.prefix(12)), selectedURLs: [])
        XCTAssertNil(map.otherListedTileRect)
        XCTAssertLessThanOrEqual(map.retainedTileLayerCount, 12)
        map.cancelDrillTransition()
        XCTAssertFalse(map.hasInFlightDrill)
    }

    @MainActor
    func testUninstallerReconcilesExplicitChoicesWithoutCheckingNewPaths() {
        func item(_ path: String, _ category: AppAssociatedItem.Category) -> AppAssociatedItem {
            .init(url: URL(fileURLWithPath: "/synthetic-fixture/"+path), category: category, bytes: 100, modified: nil, isDirectory: true)
        }
        let app = item("App.app", .appBundle), cache = item("cache", .caches), hidden = item(".hidden", .homeHidden)
        let newlyFound = item("new", .applicationSupport)
        XCTAssertEqual(AppUninstallerView.reconciledChecks(saved: nil, items: [app,cache,hidden]), [app.id,cache.id])
        XCTAssertEqual(AppUninstallerView.reconciledChecks(saved: [app.id], items: [app,cache,hidden,newlyFound]), [app.id])
        XCTAssertEqual(AppUninstallerView.reconciledChecks(saved: [], items: [app,cache]), [])
        XCTAssertEqual(AppUninstallerView.reconciledChecks(saved: [cache.id], items: [app]), [])
    }

    @MainActor
    func testCachedSpaceDrillIsAsyncAndMostRecentTargetWins() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderXCachedDrill-\(UUID())", isDirectory: true)
        let a = root.appendingPathComponent("A", isDirectory: true)
        let b = root.appendingPathComponent("B", isDirectory: true)
        for dir in [a,b] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data(repeating: 0x41,count:1024).write(to: dir.appendingPathComponent("fixture.txt"))
        }
        defer { try? FileManager.default.removeItem(at: root) }
        let analysis = PaneSpaceAnalysis()
        defer { analysis.stop() }
        func waitUntil(_ predicate: () -> Bool) {
            let deadline = Date().addingTimeInterval(5)
            while !predicate(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        }
        analysis.scan(root)
        waitUntil { !analysis.isScanning && !analysis.isLoadingCachedReport }
        XCTAssertEqual(analysis.report?.root,root.standardizedFileURL)
        let oldRevision = analysis.reportRevision
        analysis.open(a)
        XCTAssertTrue(analysis.isLoadingCachedReport)
        XCTAssertEqual(analysis.report?.root,a.standardizedFileURL)
        analysis.open(b)
        waitUntil { !analysis.isLoadingCachedReport }
        XCTAssertEqual(analysis.report?.root,b.standardizedFileURL)
        XCTAssertEqual(analysis.report?.directFiles.count,1)
        XCTAssertGreaterThan(analysis.reportRevision,oldRevision)
        analysis.open(a)
        analysis.leave(a, discard: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        XCTAssertNil(analysis.report)
    }
}

import AppKit
import XCTest
@testable import FinderX

final class SpatialDockContextMenuTests: XCTestCase {
    func testMenuPopUpPositionCentersAboveIconAndClampsToScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let menuSize = CGSize(width: 240, height: 220)

        // Centered icon above dock: bottom edge should sit cleanly 10pt above anchor.y
        let midAnchor = CGPoint(x: 720, y: 76)
        let midOrigin = SpatialDockContextMenuPosition.popUpTopLeftInScreen(
            anchorInScreen: midAnchor,
            menuSize: menuSize,
            visibleFrame: screen,
            gap: 10,
            margin: 8
        )
        XCTAssertEqual(midOrigin.x, 720 - 120, accuracy: 0.5)
        XCTAssertEqual(midOrigin.y - menuSize.height, 86, accuracy: 0.5)

        // Near left edge: clamps to minX + margin
        let leftOrigin = SpatialDockContextMenuPosition.popUpTopLeftInScreen(
            anchorInScreen: CGPoint(x: 40, y: 76),
            menuSize: menuSize,
            visibleFrame: screen,
            gap: 10,
            margin: 8
        )
        XCTAssertEqual(leftOrigin.x, 8, accuracy: 0.5)

        // Near right edge: clamps so right edge stays inside screen - margin
        let rightOrigin = SpatialDockContextMenuPosition.popUpTopLeftInScreen(
            anchorInScreen: CGPoint(x: 1420, y: 76),
            menuSize: menuSize,
            visibleFrame: screen,
            gap: 10,
            margin: 8
        )
        XCTAssertEqual(rightOrigin.x, 1440 - 8 - 240, accuracy: 0.5)

        // Very tall menu: clamps top edge to visibleFrame.maxY - margin
        let tallOrigin = SpatialDockContextMenuPosition.popUpTopLeftInScreen(
            anchorInScreen: CGPoint(x: 720, y: 76),
            menuSize: CGSize(width: 240, height: 860),
            visibleFrame: screen,
            gap: 10,
            margin: 8
        )
        XCTAssertEqual(tallOrigin.y, 900 - 8, accuracy: 0.5)
    }

    func testRecentDocumentsArchiveParsingPreservesOrderDedupesAndRejectsCorruptData() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SpatialDockRecentTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let fileA = root.appendingPathComponent("Alpha.txt")
        let fileB = root.appendingPathComponent("Beta.md")
        try Data("a".utf8).write(to: fileA)
        try Data("b".utf8).write(to: fileB)

        let bookmarkA = try fileA.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        let bookmarkB = try fileB.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)

        let rootObj: [String: Any] = [
            "items": [
                ["Bookmark": bookmarkA, "Name": "Alpha.txt"],
                ["Bookmark": bookmarkA, "Name": "Alpha-dup.txt"],
                ["Bookmark": bookmarkB, "Name": "Beta.md"]
            ]
        ]
        let archiver = NSKeyedArchiver(requiringSecureCoding: false)
        archiver.encode(rootObj, forKey: NSKeyedArchiveRootObjectKey)
        archiver.finishEncoding()

        let parsed = SpatialDockRecentDocuments.parseArchiveData(archiver.encodedData, limit: 8)
        XCTAssertEqual(parsed.map(\.lastPathComponent), ["Alpha.txt", "Beta.md"])

        let limited = SpatialDockRecentDocuments.parseArchiveData(archiver.encodedData, limit: 1)
        XCTAssertEqual(limited.map(\.lastPathComponent), ["Alpha.txt"])

        XCTAssertTrue(SpatialDockRecentDocuments.parseArchiveData(Data("not a plist".utf8)).isEmpty)
    }

    func testQuickActionTitleClassificationAndSelfDiscovery() {
        XCTAssertEqual(SpatialDockQuickActions.priority(for: "新建窗口"), 0)
        XCTAssertEqual(SpatialDockQuickActions.priority(for: "New Window"), 0)
        XCTAssertEqual(SpatialDockQuickActions.priority(for: "新建无痕式窗口"), 1)
        XCTAssertEqual(SpatialDockQuickActions.priority(for: "New Private Window"), 1)
        XCTAssertEqual(SpatialDockQuickActions.priority(for: "新建标签页"), 2)
        XCTAssertEqual(SpatialDockQuickActions.priority(for: "New Tab"), 2)
        XCTAssertEqual(SpatialDockQuickActions.priority(for: "新建文稿…"), 3)
        XCTAssertNil(SpatialDockQuickActions.priority(for: "打印…"))
        XCTAssertNil(SpatialDockQuickActions.priority(for: "Close Window"))

        let ownActions = SpatialDockQuickActions.discover(pid: getpid())
        XCTAssertEqual(ownActions.map(\.itemTitle), ["newWindow", "newTab"])
    }
}

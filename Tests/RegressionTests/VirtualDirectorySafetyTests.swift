import XCTest
import AppKit
@testable import FinderX

final class VirtualDirectorySafetyTests: XCTestCase {
    @MainActor
    func testRecentsAndTagClearOldSelectionAndRowsBeforeQueryCanFail() throws {
        _ = NSApplication.shared
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-virtual-\(UUID())",isDirectory:true)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        try Data("fixture".utf8).write(to:dir.appendingPathComponent("sample.txt"))
        var starts = 0
        let pane = FilePaneViewController(paneIndex:0,initialURL:dir,virtualQueryStarter:{ _ in
            starts += 1
            return false // Do not initiate a user-home Spotlight search.
        })
        defer { pane.setUpdatesPaused(true) }
        pane.view.frame = CGRect(x:0,y:0,width:840,height:480)
        pane.setBrowsingMode(.list,persist:false)
        pane.view.layoutSubtreeIfNeeded()
        let list = try XCTUnwrap(pane.view.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? NSOutlineView }.first)
        func selectFixture() {
            let deadline = Date().addingTimeInterval(3)
            while list.numberOfRows == 0 && Date() < deadline {
                RunLoop.main.run(until:Date().addingTimeInterval(0.02))
            }
            XCTAssertEqual(list.numberOfRows,1)
            if list.numberOfRows == 1 { list.selectRowIndexes(IndexSet(integer:0),byExtendingSelection:false) }
            XCTAssertEqual(pane.selectedFileItems().count,1)
        }
        func labels(_ view: NSView) -> [String] {
            (view as? NSTextField).map { [$0.stringValue] } ?? view.subviews.flatMap(labels)
        }
        selectFixture()
        pane.showRecents()
        XCTAssertEqual(starts,1)
        XCTAssertEqual(list.numberOfRows,0)
        XCTAssertTrue(pane.selectedFileItems().isEmpty)
        XCTAssertTrue(labels(pane.view).contains(L("无法启动索引查询 · 请刷新重试", "Couldn’t start index query · Refresh to retry")))
        pane.navigate(to:dir)
        selectFixture()
        pane.showFinderTag(FinderTag(name:"Fixture tag",colorIndex:0))
        XCTAssertEqual(starts,2)
        XCTAssertEqual(list.numberOfRows,0)
        XCTAssertTrue(pane.selectedFileItems().isEmpty)
        XCTAssertTrue(labels(pane.view).contains(L("无法启动索引查询 · 请刷新重试", "Couldn’t start index query · Refresh to retry")))
    }
}

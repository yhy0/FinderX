import AppKit
import XCTest
@testable import FinderX

final class MaintenanceColumnFitTests: XCTestCase {
    @MainActor
    func testNarrowNativeTableKeepsTrailingSizeVisibleAndReexpandsName() throws {
        _ = NSApplication.shared
        let table = NSTableView()
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.intercellSpacing = NSSize(width: 6, height: 2)
        for (id, width) in [("check", CGFloat(28)), ("project", 1600), ("meta", 145), ("size", 106)] {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            col.minWidth = id == "project" ? 170 : 10
            col.width = width
            table.addTableColumn(col)
        }
        let fixed:[MaintenanceTableColumnFit.Fixed] = [
            .init(id:"meta",preferred:145,minimum:64), .init(id:"check",preferred:28,minimum:28),
            .init(id:"size",preferred:106,minimum:92)
        ]
        func fit(_ width: CGFloat) throws -> CGFloat {
            MaintenanceTableColumnFit.apply(to: table, viewport: width, primaryID:"project",primaryMinimum:70,fixed:fixed)
            let size = try XCTUnwrap(table.tableColumn(withIdentifier:NSUserInterfaceItemIdentifier("size")))
            XCTAssertGreaterThanOrEqual(size.width, 92)
            let total = table.tableColumns.map(\.width).reduce(0,+) + table.intercellSpacing.width * 3
            XCTAssertLessThanOrEqual(total, width)
            return try XCTUnwrap(table.tableColumn(withIdentifier:NSUserInterfaceItemIdentifier("project"))).width
        }
        let narrow = try fit(360)
        XCTAssertLessThan(narrow, 180)
        let wide = try fit(980)
        XCTAssertGreaterThan(wide, narrow)
        XCTAssertEqual(try fit(360), narrow)
    }
}

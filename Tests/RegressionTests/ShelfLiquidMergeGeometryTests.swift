import XCTest
@testable import FinderX

final class ShelfLiquidMergeGeometryTests: XCTestCase {
    func testContactUsesPhysicalDisplayCoordinatesAndAvoidsScreenClipping() throws {
        let display = CGRect(x: -1440, y: -100, width: 1440, height: 900)
        let shelf = CGRect(x: -1000, y: 180, width: 320, height: 380)
        let left = try XCTUnwrap(ShelfLiquidMergeGeometry.contact(shelf: shelf, display: display,
            origin: CGPoint(x: -1370, y: 380)))
        XCTAssertTrue(left.edge == .left)
        XCTAssertEqual(left.anchor.x, shelf.minX, accuracy: 0.01)
        XCTAssertTrue(display.contains(left.point(outward: left.radius * 2)))
        let docked = CGRect(x: -1435, y: 180, width: 320, height: 380)
        let alternate = try XCTUnwrap(ShelfLiquidMergeGeometry.contact(shelf: docked, display: display,
            origin: CGPoint(x: -1440, y: 380)))
        XCTAssertFalse(alternate.edge == .left)
        XCTAssertTrue(display.contains(alternate.point(outward: alternate.radius * 2)))
    }

    func testBridgeIsAttachedAndItsOpenRimHasNoSeam() {
        for edge in ShelfLiquidMergeGeometry.Edge.allCases {
            let contact = ShelfLiquidMergeGeometry.Contact(edge: edge, anchor: CGPoint(x: 220, y: 150), radius: 27)
            let start = ShelfLiquidMergeGeometry.contour(contact: contact, progress: 0)
            let pull = ShelfLiquidMergeGeometry.contour(contact: contact, progress: 0.35)
            let finish = ShelfLiquidMergeGeometry.contour(contact: contact, progress: 1)
            XCTAssertTrue(start.fill.contains(contact.point(outward: 0.25)))
            XCTAssertTrue(pull.fill.contains(contact.point(outward: 0.25)))
            XCTAssertGreaterThan(pull.neckWidth, start.neckWidth)
            XCTAssertLessThan(pull.bellyRadius, start.bellyRadius)
            XCTAssertEqual(finish.neckWidth, 0, accuracy: 0.001)
            XCTAssertEqual(finish.bellyRadius, 0, accuracy: 0.001)
            var closedFill = 0
            var closedOutline = 0
            pull.fill.applyWithBlock { if $0.pointee.type == .closeSubpath { closedFill += 1 } }
            pull.openOutline.applyWithBlock { if $0.pointee.type == .closeSubpath { closedOutline += 1 } }
            XCTAssertEqual(closedFill, 1)
            XCTAssertEqual(closedOutline, 0)
        }
    }

    func testContourStaysFiniteAndWithinUsableExteriorExtent() {
        let contact = ShelfLiquidMergeGeometry.Contact(edge: .right, anchor: CGPoint(x: 0, y: 0), radius: 25)
        for step in 0...100 {
            let contour = ShelfLiquidMergeGeometry.contour(contact: contact, progress: CGFloat(step) / 100)
            let bounds = contour.fill.boundingBoxOfPath
            if step == 100 { continue }
            XCTAssertTrue(bounds.minX.isFinite && bounds.maxX.isFinite && bounds.minY.isFinite && bounds.maxY.isFinite)
            XCTAssertLessThanOrEqual(bounds.maxX, 50.01)
            XCTAssertGreaterThanOrEqual(bounds.minX, -1.51)
        }
    }
}

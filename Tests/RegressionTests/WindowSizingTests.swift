import XCTest
@testable import FinderX

final class WindowSizingTests: XCTestCase {
    @MainActor
    func testFourPaneFrameFitsTheColumnsAndCentersOnTheDisplay() {
        let screen = CGRect(x: -1485, y: 48, width: 1485, height: 858)
        let frame = MainWindowController.initialFrame(in: screen, layout: .four, rowHeight: 23)

        XCTAssertTrue(screen.contains(frame))
        XCTAssertGreaterThanOrEqual(frame.width, 260 + 2 * FilePaneViewController.preferredListWidth)
        XCTAssertEqual(frame.midX, screen.midX, accuracy: 1)
        XCTAssertEqual(frame.midY, screen.midY, accuracy: 1)
    }

    @MainActor
    func testSmallDisplayCapsBothDimensions() {
        let screen = CGRect(x: 18, y: 32, width: 800, height: 540)
        let frame = MainWindowController.initialFrame(in: screen, layout: .four, rowHeight: 32)

        XCTAssertTrue(screen.contains(frame))
        XCTAssertLessThan(frame.width, screen.width)
        XCTAssertLessThan(frame.height, screen.height)
    }

    @MainActor
    func testTwoPanesUseLessHeightAndLargeDisplaysKeepAMargin() {
        let screen = CGRect(x: 0, y: 48, width: 2560, height: 1440)
        let twoPanes = MainWindowController.initialFrame(in: screen, layout: .two, rowHeight: 23)
        let fourPanes = MainWindowController.initialFrame(in: screen, layout: .four, rowHeight: 23)

        XCTAssertEqual(twoPanes.width, fourPanes.width)
        XCTAssertLessThan(twoPanes.height, fourPanes.height)
        XCTAssertLessThan(fourPanes.width, screen.width * 0.75)
    }
}

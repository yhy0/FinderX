import XCTest
@testable import FinderX

final class WindowSizingTests: XCTestCase {
    @MainActor
    func testFourPaneFrameFitsTheColumnsAndCentersOnTheDisplay() {
        let screen = CGRect(x: -1485, y: 48, width: 1485, height: 858)
        let frame = FileWindowSizing.initialFrame(in: screen, layout: .workspace(.four), rowHeight: 23)

        XCTAssertTrue(screen.contains(frame))
        XCTAssertGreaterThanOrEqual(frame.width, 260 + 2 * FilePaneViewController.preferredListWidth)
        XCTAssertEqual(frame.midX, screen.midX, accuracy: 1)
        XCTAssertEqual(frame.midY, screen.midY, accuracy: 1)
    }

    @MainActor
    func testSmallDisplayCapsBothDimensions() {
        let screen = CGRect(x: 18, y: 32, width: 800, height: 540)
        let frame = FileWindowSizing.initialFrame(in: screen, layout: .workspace(.four), rowHeight: 32)

        XCTAssertTrue(screen.contains(frame))
        XCTAssertLessThan(frame.width, screen.width)
        XCTAssertLessThan(frame.height, screen.height)
    }

    @MainActor
    func testTwoPanesUseLessHeightAndLargeDisplaysKeepAMargin() {
        let screen = CGRect(x: 0, y: 48, width: 2560, height: 1440)
        let twoPanes = FileWindowSizing.initialFrame(in: screen, layout: .workspace(.two), rowHeight: 23)
        let fourPanes = FileWindowSizing.initialFrame(in: screen, layout: .workspace(.four), rowHeight: 23)

        XCTAssertEqual(twoPanes.width, fourPanes.width)
        XCTAssertLessThan(twoPanes.height, fourPanes.height)
        XCTAssertLessThan(fourPanes.width, screen.width * 0.75)
    }

    @MainActor
    func testOnePaneWorkspaceMatchesSinglePaneDimensions() {
        let screen = CGRect(x: 0, y: 48, width: 2560, height: 1440)
        let onePaneWorkspace = FileWindowSizing.initialFrame(in: screen, layout: .workspace(.one), rowHeight: 23)
        let singlePane = FileWindowSizing.initialFrame(in: screen, layout: .singlePane, rowHeight: 23)

        XCTAssertEqual(onePaneWorkspace.size, singlePane.size)
    }

    @MainActor
    func testExternalWindowFitsOnePaneAndKeepsCascadeOnDisplay() {
        let screen = CGRect(x: -1200, y: 32, width: 1200, height: 720)
        let single = FileWindowSizing.initialFrame(in: screen, layout: .singlePane, rowHeight: 23)
        let cascade = FileWindowSizing.initialFrame(in: screen, layout: .singlePane, rowHeight: 23, cascadeIndex: 5)

        XCTAssertGreaterThanOrEqual(single.width, FileWindowSizing.maximumSidebarWidth + FilePaneViewController.preferredListWidth)
        XCTAssertEqual(single.midX, screen.midX, accuracy: 1)
        XCTAssertEqual(single.size, cascade.size)
        XCTAssertGreaterThan(cascade.minX, single.minX)
        XCTAssertTrue(screen.contains(cascade))
    }

    @MainActor
    func testExternalWindowOnCompactDisplayCapsItsPreferredSize() {
        let screen = CGRect(x: 14, y: -500, width: 780, height: 480)
        let frame = FileWindowSizing.initialFrame(in: screen, layout: .singlePane, rowHeight: 32, cascadeIndex: 5)

        XCTAssertTrue(screen.contains(frame))
        XCTAssertLessThan(frame.width, screen.width)
        XCTAssertLessThan(frame.height, screen.height)
    }
}

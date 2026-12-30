#if DEBUG
import AppKit
import XCTest
@testable import FinderX

/// Sorting or filtering the process/port tables must show the new ordering from
/// the top, and a background refresh that keeps a scroll anchor must never scroll
/// past the end of the table (the blank viewport reported after clicking 端口 ↓).
final class SystemStatusScrollBoundsTests: XCTestCase {
    private func port(_ index: Int) -> ListeningPortEntry {
        let number = 4000 + index
        return .init(id: "scroll-fixture-\(index)", port: number, protocolName: "TCP", bindAddress: "127.0.0.1",
                     endpointDisplay: "127.0.0.1:\(number)", pid: Int32(900_000 + index),
                     processName: String(format: "Fixture-%02d", index), userName: "fixture",
                     executablePath: "/__FinderX_Fixture__/missing",
                     revealURL: URL(fileURLWithPath: "/__FinderX_Fixture__/missing"),
                     isSystemCritical: false, startIdentity: .init(seconds: UInt64(index + 1), microseconds: 0, uid: 501))
    }

    private func process(_ index: Int) -> SystemProcessUsage {
        .init(pid: Int32(900_000 + index), name: String(format: "Fixture-%02d", index),
              executablePath: "/__FinderX_Fixture__/missing", cpuPercent: Double(index),
              memoryBytes: Int64(index + 1) * 1024, startIdentity: .init(seconds: UInt64(index + 1), microseconds: 0, uid: 501))
    }

    @MainActor
    private func makeDashboard() -> (SystemStatusDashboardView, NSWindow) {
        _ = NSApplication.shared
        let dashboard = SystemStatusDashboardView(frame: NSRect(x: 0, y: 0, width: 1100, height: 700))
        let window = NSWindow(contentRect: dashboard.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = dashboard
        dashboard.layoutSubtreeIfNeeded()
        return (dashboard, window)
    }

    @MainActor
    private func scroll(_ dashboard: SystemStatusDashboardView, to y: CGFloat) {
        let scroll = dashboard.scrollFixtureScrollView
        let clip = scroll.contentView
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y))
        scroll.reflectScrolledClipView(clip)
        dashboard.layoutSubtreeIfNeeded()
    }

    /// The lowest legal clip origin: the document bottom aligned with the viewport bottom.
    @MainActor
    private func maximumOriginY(_ dashboard: SystemStatusDashboardView) -> CGFloat {
        let clip = dashboard.scrollFixtureScrollView.contentView
        let documentHeight = dashboard.scrollFixtureTable.frame.height
        return max(-clip.contentInsets.top, documentHeight - clip.bounds.height + clip.contentInsets.bottom)
    }

    @MainActor
    private func assertFilledFromTop(_ dashboard: SystemStatusDashboardView, _ message: String,
                                     file: StaticString = #filePath, line: UInt = #line) {
        let clip = dashboard.scrollFixtureScrollView.contentView
        let table = dashboard.scrollFixtureTable
        XCTAssertLessThanOrEqual(clip.bounds.minY, -clip.contentInsets.top + 1, "\(message): not at top", file: file, line: line)
        XCTAssertGreaterThan(table.numberOfRows, 0, "\(message): no rows", file: file, line: line)
        let visible = table.rows(in: table.visibleRect)
        XCTAssertEqual(visible.location, 0, "\(message): first visible row", file: file, line: line)
        // Every viewport pixel below the first row must be covered by rows.
        XCTAssertGreaterThanOrEqual(table.rect(ofRow: visible.location + visible.length - 1).maxY,
                                    clip.bounds.maxY - 1, "\(message): blank gap below rows", file: file, line: line)
    }

    @MainActor
    private func assertWithinBounds(_ dashboard: SystemStatusDashboardView, _ message: String,
                                    file: StaticString = #filePath, line: UInt = #line) {
        let clip = dashboard.scrollFixtureScrollView.contentView
        XCTAssertGreaterThanOrEqual(clip.bounds.minY, -clip.contentInsets.top - 0.5, "\(message): above top", file: file, line: line)
        XCTAssertLessThanOrEqual(clip.bounds.minY, maximumOriginY(dashboard) + 0.5, "\(message): past bottom", file: file, line: line)
        let table = dashboard.scrollFixtureTable
        XCTAssertGreaterThanOrEqual(table.visibleRect.maxY, min(clip.bounds.maxY, table.frame.height) - 1,
                                    "\(message): blank gap", file: file, line: line)
    }

    @MainActor
    func testPortHeaderSortAndFilterReturnToTopWithoutBlankViewport() {
        let (dashboard, window) = makeDashboard()
        defer { dashboard.stopMonitoring(); window.contentView = nil; window.close() }
        let ports = (0..<67).map(port)
        dashboard.renderTableMotionFixture(ports: ports)
        dashboard.layoutSubtreeIfNeeded()
        XCTAssertEqual(dashboard.motionFixturePorts.count, 67)
        let clip = dashboard.scrollFixtureScrollView.contentView
        XCTAssertGreaterThan(dashboard.scrollFixtureTable.frame.height, clip.bounds.height * 2, "Fixture must exceed the viewport")

        // Scroll down, then reverse 端口: the old first row becomes the last row.
        scroll(dashboard, to: 300)
        XCTAssertGreaterThan(clip.bounds.minY, 100)
        dashboard.clickSortHeaderForScrollFixture("ptPort")  // ascending -> descending
        dashboard.layoutSubtreeIfNeeded()
        XCTAssertEqual(dashboard.motionFixturePorts.first?.port, 4066)
        XCTAssertEqual(dashboard.motionFixturePorts.last?.port, 4000)
        assertFilledFromTop(dashboard, "ports descending sort")

        scroll(dashboard, to: 300)
        dashboard.clickSortHeaderForScrollFixture("ptPort")  // descending -> ascending
        dashboard.layoutSubtreeIfNeeded()
        XCTAssertEqual(dashboard.motionFixturePorts.first?.port, 4000)
        assertFilledFromTop(dashboard, "ports ascending sort")

        // Filtering while scrolled down returns to the top of the matches.
        scroll(dashboard, to: 300)
        dashboard.applySearchFilter("401")
        dashboard.layoutSubtreeIfNeeded()
        XCTAssertEqual(dashboard.motionFixturePorts.count, 10)
        XCTAssertGreaterThan(dashboard.scrollFixtureTable.frame.height, clip.bounds.height, "Filtered list should still exceed the viewport")
        assertFilledFromTop(dashboard, "ports filter")
        dashboard.applySearchFilter("")
    }

    @MainActor
    func testProcessHeaderSortAndFilterReturnToTopWithoutBlankViewport() {
        let savedColumn = AppStorage.processSortColumnRaw
        let savedAscending = AppStorage.processSortAscending
        defer {
            AppStorage.defaults.set(savedColumn, forKey: AppStorageKeys.processSortColumn)
            AppStorage.defaults.set(savedAscending, forKey: AppStorageKeys.processSortAscending)
        }
        let (dashboard, window) = makeDashboard()
        defer { dashboard.stopMonitoring(); window.contentView = nil; window.close() }
        dashboard.renderTableMotionFixture(processes: (0..<80).map(process))
        dashboard.layoutSubtreeIfNeeded()
        XCTAssertEqual(dashboard.motionFixtureProcesses.count, 80)
        let clip = dashboard.scrollFixtureScrollView.contentView
        XCTAssertGreaterThan(dashboard.scrollFixtureTable.frame.height, clip.bounds.height * 2, "Fixture must exceed the viewport")

        scroll(dashboard, to: 300)
        dashboard.clickSortHeaderForScrollFixture("pPID")
        dashboard.layoutSubtreeIfNeeded()
        let firstClickDescending = dashboard.motionFixtureProcesses.first!.pid > dashboard.motionFixtureProcesses.last!.pid
        assertFilledFromTop(dashboard, "process PID sort")

        scroll(dashboard, to: 300)
        dashboard.clickSortHeaderForScrollFixture("pPID")
        dashboard.layoutSubtreeIfNeeded()
        XCTAssertEqual(dashboard.motionFixtureProcesses.first!.pid > dashboard.motionFixtureProcesses.last!.pid, !firstClickDescending)
        assertFilledFromTop(dashboard, "process PID reverse sort")

        scroll(dashboard, to: 300)
        dashboard.applySearchFilter("Fixture-1")
        dashboard.layoutSubtreeIfNeeded()
        XCTAssertEqual(dashboard.motionFixtureProcesses.count, 10)
        assertFilledFromTop(dashboard, "process filter")
        dashboard.applySearchFilter("")
    }

    @MainActor
    func testBackgroundRefreshKeepsAnchorButClampsToDocumentBounds() {
        let (dashboard, window) = makeDashboard()
        defer { dashboard.stopMonitoring(); window.contentView = nil; window.close() }
        let ports = (0..<67).map(port)
        dashboard.renderTableMotionFixture(ports: ports)
        dashboard.layoutSubtreeIfNeeded()
        let clip = dashboard.scrollFixtureScrollView.contentView
        let table = dashboard.scrollFixtureTable

        // Anchor on a middle row, slightly below the viewport top.
        let anchorIndex = 30
        let anchorID = dashboard.motionFixturePorts[anchorIndex].id
        let rowRect = table.rect(ofRow: anchorIndex)
        scroll(dashboard, to: rowRect.minY + 3)

        // Refresh that moves the anchored port to the very end: following it
        // unclamped would scroll past the bottom.
        let resorted = ports.map { entry -> ListeningPortEntry in
            guard entry.id == anchorID else { return entry }
            return .init(id: entry.id, port: 99_999, protocolName: entry.protocolName, bindAddress: entry.bindAddress,
                         endpointDisplay: "127.0.0.1:99999", pid: entry.pid, processName: entry.processName,
                         userName: entry.userName, executablePath: entry.executablePath, revealURL: entry.revealURL,
                         isSystemCritical: false, startIdentity: entry.startIdentity)
        }
        dashboard.renderTableMotionFixture(ports: resorted)
        dashboard.layoutSubtreeIfNeeded()
        XCTAssertEqual(dashboard.motionFixturePorts.last?.id, anchorID)
        assertWithinBounds(dashboard, "ports background refresh anchor moved to end")
        XCTAssertEqual(clip.bounds.minY, maximumOriginY(dashboard), accuracy: 1, "Anchor should settle at the bottom edge")

        // Refresh that drops most rows while scrolled near the bottom stays in range.
        scroll(dashboard, to: maximumOriginY(dashboard))
        dashboard.renderTableMotionFixture(ports: Array(resorted.prefix(4)))
        dashboard.layoutSubtreeIfNeeded()
        XCTAssertEqual(dashboard.motionFixturePorts.count, 4)
        assertWithinBounds(dashboard, "ports background refresh shrank list")
    }

    @MainActor
    func testProcessBackgroundRefreshAnchorMovingToEndStaysClamped() {
        let (dashboard, window) = makeDashboard()
        defer { dashboard.stopMonitoring(); window.contentView = nil; window.close() }
        let processes = (0..<80).map(process)
        dashboard.renderTableMotionFixture(processes: processes)
        dashboard.sortTableMotionFixture(step: 0)  // CPU ascending, then scrolls somewhere
        dashboard.layoutSubtreeIfNeeded()
        let clip = dashboard.scrollFixtureScrollView.contentView
        let table = dashboard.scrollFixtureTable
        let anchorIndex = 40
        scroll(dashboard, to: table.rect(ofRow: anchorIndex).minY + 2)
        let topRow = table.rows(in: table.visibleRect).location
        let anchorPID = dashboard.motionFixtureProcesses[topRow].pid

        // Background sample (CPU ascending) where the anchored process becomes the
        // hottest, so it moves to the very end.
        let updated = processes.map { p -> SystemProcessUsage in
            p.pid == anchorPID
                ? .init(pid: p.pid, name: p.name, executablePath: p.executablePath, cpuPercent: 10_000,
                        memoryBytes: p.memoryBytes, startIdentity: p.startIdentity)
                : p
        }
        dashboard.renderTableMotionFixture(processes: updated)
        dashboard.layoutSubtreeIfNeeded()
        XCTAssertEqual(dashboard.motionFixtureProcesses.last?.pid, anchorPID)
        assertWithinBounds(dashboard, "process background refresh anchor moved to end")
        XCTAssertEqual(clip.bounds.minY, maximumOriginY(dashboard), accuracy: 1)

        scroll(dashboard, to: maximumOriginY(dashboard))
        dashboard.renderTableMotionFixture(processes: Array(updated.prefix(3)))
        dashboard.layoutSubtreeIfNeeded()
        assertWithinBounds(dashboard, "process background refresh shrank list")
    }
}
#endif

#if DEBUG
import AppKit
import XCTest
@testable import FinderX

final class HubStatusListProjectionTests: XCTestCase {
    @MainActor
    func testAgentHubPromptIndexReusesExactSearchAndRestoresSelection() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderXAgentHubExpandedFixture-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let view = try AgentHubView.makePerformanceFixture(root: root)
        defer { view.performanceDispose() }
        func settle(_ query: String, _ rows: Int) {
            let deadline = Date().addingTimeInterval(5)
            repeat {
                let state = view.performanceState
                if !state.filtering, state.appliedPromptQuery == query, state.rows == rows { return }
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            } while Date() < deadline
            XCTFail("Query did not settle: \(query)")
        }
        settle("", 4000)
        let bytes = view.performanceState.promptIndexBytes
        XCTAssertGreaterThan(bytes, 0)
        XCTAssertLessThanOrEqual(bytes, 12 * 1024 * 1024)
        print("HUB_SEARCH_INDEX_BUILD bytes=\(bytes) index=\(view.performanceState.lastIndexBuildMs)ms projection=\(view.performanceState.lastProjectionMs)ms commit=\(view.performanceState.lastCommitMs)ms")
        view.performanceSelectRow(15)
        let selected = try XCTUnwrap(view.performanceState.selectionIdentity)
        view.applySearchFilter("GENERATED BENCHMARK TEXT.")
        settle("generated benchmark text.", 4000)
        XCTAssertEqual(view.performanceState.promptIndexBytes, bytes)
        XCTAssertEqual(view.performanceState.selectionIdentity, selected)
        XCTAssertEqual(view.performanceState.lastIndexBuildMs, 0)
        print("HUB_SEARCH_WARM projection=\(view.performanceState.lastProjectionMs)ms commit=\(view.performanceState.lastCommitMs)ms")
        view.applySearchFilter("synthetic project 1599")
        settle("synthetic project 1599", 1)
        XCTAssertEqual(view.performancePromptIDs, ["prompt-1599"])
        XCTAssertEqual(view.performanceState.selected, -1)
        view.applySearchFilter("fixture-token-5")
        settle("fixture-token-5", 400)
        XCTAssertEqual(view.performanceState.selectionIdentity, selected)
        XCTAssertEqual(view.performanceState.promptIndexBytes, bytes)
        view.applySearchFilter("")
        settle("", 4000)
        XCTAssertEqual(view.performanceState.selected, 15)
    }

    private func port(id: String, name: String, start: UInt64) -> ListeningPortEntry {
        .init(id: id, port: 8080, protocolName: "TCP", bindAddress: "127.0.0.1",
              endpointDisplay: "127.0.0.1:8080", pid: 900_000,
              processName: name, userName: "fixture", executablePath: "/__FinderX_Fixture__/missing",
              revealURL: URL(fileURLWithPath: "/__FinderX_Fixture__/missing"),
              isSystemCritical: false, startIdentity: .init(seconds: start, microseconds: 0, uid: 501))
    }

    @MainActor
    func testPortStableTieOrderSelectionAndReusedPIDInvalidation() {
        _ = NSApplication.shared
        let view = SystemStatusDashboardView(frame: NSRect(x: 0, y: 0, width: 1100, height: 700))
        let a = port(id: "a", name: "Fixture", start: 10)
        let b = port(id: "b", name: "Fixture", start: 20)
        let c = port(id: "c", name: "Fixture", start: 30)
        view.renderTableMotionFixture(ports: [c, a, b])
        XCTAssertEqual(view.motionFixturePorts.map(\.id), ["a", "b", "c"])
        view.selectMotionFixtureRow(1)
        XCTAssertEqual(view.selectedMotionFixtureRow, 1)
        view.renderTableMotionFixture(ports: [b, c, a])
        XCTAssertEqual(view.motionFixturePorts.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(view.selectedMotionFixtureRow, 1)
        // Reorder equal-count data by actual table sort, selection follows
        // the original endpoint and its process birth identity.
        let moved = port(id: "b", name: "Zulu", start: 20)
        view.renderTableMotionFixture(ports: [moved, a, c])
        view.sortTableMotionFixture(step: 1)  // process, descending
        XCTAssertEqual(view.motionFixturePorts.first?.id, "b")
        XCTAssertEqual(view.selectedMotionFixtureRow, 0)
        let replacement = port(id: "b", name: "Zulu", start: 21)
        view.renderTableMotionFixture(ports: [replacement, a, c])
        XCTAssertEqual(view.selectedMotionFixtureRow, -1, "A recycled process identity must not inherit selection")
    }

    private func process(_ pid: Int32, cpu: Double, start: UInt64) -> SystemProcessUsage {
        .init(pid: pid, name: "Fixture-\(pid)", executablePath: "/__FinderX_Fixture__/missing",
              cpuPercent: cpu, memoryBytes: 1024, startIdentity: .init(seconds: start, microseconds: 0, uid: 501))
    }

    @MainActor
    func testProcessPositionalRefreshRetainsBirthIdentityThenRejectsReplacement() {
        _ = NSApplication.shared
        let view = SystemStatusDashboardView(frame: NSRect(x: 0, y: 0, width: 1100, height: 700))
        let a = process(900_001, cpu: 10, start: 10)
        let b = process(900_002, cpu: 20, start: 20)
        view.renderTableMotionFixture(processes: [a, b])
        view.sortTableMotionFixture(step: 0)  // CPU ascending
        XCTAssertEqual(view.motionFixtureProcesses.map(\.pid), [a.pid, b.pid])
        view.selectMotionFixtureRow(0)
        let hotter = process(a.pid, cpu: 30, start: 10)
        view.renderTableMotionFixture(processes: [hotter, b])
        XCTAssertEqual(view.motionFixtureProcesses.map(\.pid), [b.pid, a.pid])
        XCTAssertEqual(view.selectedMotionFixtureRow, 1)
        view.renderTableMotionFixture(processes: [process(a.pid, cpu: 30, start: 11), b])
        XCTAssertEqual(view.selectedMotionFixtureRow, -1)
    }
}
#endif

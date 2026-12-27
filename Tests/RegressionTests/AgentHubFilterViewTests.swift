#if DEBUG
import AppKit
import XCTest
@testable import FinderX

/// Production AgentHubView filtering, selection, and editor state with
/// disposable synthetic data; no real session scan, export or file mutation.
final class AgentHubFilterViewTests: XCTestCase {
    @MainActor
    func testLatestFilterWinsAndSelectionRecoversAcrossHideAndTabSwitch() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderXAgentHubExpandedFixture-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let view = try AgentHubView.makePerformanceFixture(root: root)
        defer { view.performanceDispose() }
        func settle(_ query: String, _ rows: Int) -> Bool {
            let deadline = Date().addingTimeInterval(3)
            repeat {
                let state = view.performanceState
                if !state.filtering, state.appliedPromptQuery == query, state.rows == rows { return true }
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            } while Date() < deadline
            return false
        }
        XCTAssertTrue(settle("", 4000))
        view.performanceSelectRow(15)
        let identity = try XCTUnwrap(view.performanceState.selectionIdentity)

        // Real search entry, multiple superseded inputs without pumping the
        // main loop. Only the last query may publish its rows.
        view.applySearchFilter("fixture-token-1")
        view.applySearchFilter("not-a-real-fixture")
        view.applySearchFilter("  FIXTURE-TOKEN-2  ")
        XCTAssertTrue(settle("fixture-token-2", 400))
        XCTAssertTrue(view.performancePromptIDs.allSatisfy { $0.hasSuffix("2") })
        XCTAssertEqual(view.performanceState.selected, -1)

        view.applySearchFilter("not-a-real-fixture")
        XCTAssertTrue(settle("not-a-real-fixture", 0))
        XCTAssertFalse(view.performanceState.detailVisible)

        view.applySearchFilter("")
        XCTAssertTrue(settle("", 4000))
        XCTAssertEqual(view.performanceState.selected, 15)
        XCTAssertEqual(view.performanceState.selectionIdentity, identity)

        // Hide cancels work, and re-entry restores the latest request.
        view.applySearchFilter("fixture-token-3")
        view.setPresentationActive(false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.10))
        XCTAssertFalse(view.performanceState.filtering)
        view.setPresentationActive(true)
        XCTAssertTrue(settle("fixture-token-3", 400))
        XCTAssertTrue(view.performancePromptIDs.allSatisfy { $0.hasSuffix("3") })

        // A late prompt completion must not override another subtab.
        view.applySearchFilter("fixture-token-7")
        view.performanceSwitchTab(1)
        RunLoop.main.run(until: Date().addingTimeInterval(0.10))
        XCTAssertEqual(view.performanceState.tab, 1)
        XCTAssertEqual(view.performanceState.rows, 64)
        view.performanceSwitchTab(0)
        XCTAssertTrue(settle("fixture-token-7", 400))
        XCTAssertTrue(view.performancePromptIDs.allSatisfy { $0.hasSuffix("7") })
        view.applySearchFilter("")
        XCTAssertTrue(settle("", 4000))
        XCTAssertEqual(view.performanceState.selected, 15)
        XCTAssertEqual(view.performanceState.selectionIdentity, identity)
    }

    @MainActor
    func testFilteringNeverDiscardsDirtyEditorEvenWhenSelectedIdentityIsHidden() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderXAgentHubExpandedFixture-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let view = try AgentHubView.makePerformanceFixture(root: root)
        defer { view.performanceClearDraft(); view.performanceDispose() }
        func settle(_ query: String, _ rows: Int) -> Bool {
            let deadline = Date().addingTimeInterval(3)
            repeat {
                let state = view.performanceState
                if !state.filtering, state.appliedPromptQuery == query, state.rows == rows { return true }
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            } while Date() < deadline
            return false
        }
        XCTAssertTrue(settle("", 4000))
        view.performanceSelectRow(15)
        let identity = try XCTUnwrap(view.performanceState.selectionIdentity)
        let draft = "An unsaved disposable regression draft."
        view.performanceMarkDraft(draft)
        view.applySearchFilter("not-a-real-fixture")
        XCTAssertTrue(settle("not-a-real-fixture", 0))
        XCTAssertEqual(view.performanceState.selected, -1)
        XCTAssertTrue(view.performanceState.dirty)
        XCTAssertEqual(view.performanceState.draft, draft)
        XCTAssertEqual(view.performanceState.selectionIdentity, identity)
        view.applySearchFilter("fixture-token-5")
        XCTAssertTrue(settle("fixture-token-5", 400))
        XCTAssertEqual(view.performanceState.selected, 1)
        XCTAssertTrue(view.performanceState.dirty)
        XCTAssertEqual(view.performanceState.draft, draft)
        XCTAssertEqual(view.performanceState.selectionIdentity, identity)
    }
}
#endif

import AppKit
import XCTest
@testable import FinderX

final class TransferOutcomeTests: XCTestCase {
    private func urls(_ n: Int, prefix: String = "fixture") -> [URL] {
        (0..<n).map { URL(fileURLWithPath: "/synthetic/\(prefix)-\($0)") }
    }

    private func returned(_ requested: Int, _ completed: Int, _ skipped: Int = 0, warnings: Int = 0) -> TransferOutcome {
        TransferOutcome(requested: requested, report: FileTransferReport(destinations: urls(completed),
                        skipped: urls(skipped, prefix: "skip"),
                        cleanupWarnings: Array(repeating: "synthetic recovery warning", count: warnings)),
                        termination: .returned)
    }

    func testReturnedResultsNeverTreatSkipsOrWarningsAsGreenSuccess() {
        XCTAssertEqual(returned(4, 4).kind, .complete)
        XCTAssertEqual(returned(4, 0, 4).kind, .skipped)
        XCTAssertEqual(returned(4, 3, 1).kind, .partial)
        XCTAssertEqual(returned(4, 4, warnings: 1).kind, .needsReview)
        let incomplete = returned(4, 2, 1)
        XCTAssertEqual(incomplete.kind, .partial)
        XCTAssertEqual(incomplete.unfinished, 1)
        XCTAssertNotEqual(returned(0, 0).kind, .complete)
    }

    func testCancellationAndFailurePreserveReportCounts() {
        let report = FileTransferReport(destinations: urls(2), skipped: urls(1, prefix: "skip"))
        let cancelled = FileTransferFailure(report: report, pendingSources: urls(2), failedSource: urls(1)[0],
                                           destination: URL(fileURLWithPath: "/synthetic/dest"),
                                           copy: false, cause: CocoaError(.userCancelled))
        let cancel = TransferOutcome(requested: 5, result: .failure(cancelled))
        XCTAssertEqual(cancel.kind, .cancelled)
        XCTAssertEqual(cancel.completed, 2)
        XCTAssertEqual(cancel.skipped, 1)
        XCTAssertEqual(cancel.unfinished, 2)
        let failure = FileTransferFailure(report: report, pendingSources: urls(2), failedSource: urls(1)[0],
                                         destination: URL(fileURLWithPath: "/synthetic/dest"),
                                         copy: false, cause: CocoaError(.fileWriteNoPermission))
        let failed = TransferOutcome(requested: 5, result: .failure(failure))
        XCTAssertEqual(failed.kind, .failed)
        XCTAssertEqual(failed.completed, 2)
        XCTAssertEqual(TransferOutcome(requested: 1, result: .failure(CocoaError(.userCancelled))).kind, .cancelled)
    }

    func testBatchResultIsOrderIndependentAndRetainsEarlierFailures() {
        let outcomes = [
            returned(3, 3),
            returned(2, 1, 1),
            TransferOutcome(requested: 4, report: FileTransferReport(destinations: urls(1)), termination: .failed),
            returned(2, 2, warnings: 1),
            TransferOutcome(requested: 2, report: FileTransferReport(), termination: .cancelled)
        ]
        var a = TransferBatchOutcome(), b = TransferBatchOutcome()
        outcomes.forEach { a.record($0) }
        outcomes.reversed().forEach { b.record($0) }
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.kind, .failed)
        XCTAssertEqual(a.tasks, 5)
        XCTAssertEqual(a.requested, 13)
        XCTAssertEqual(a.completed, 7)
        XCTAssertEqual(a.skipped, 1)
        XCTAssertEqual(a.unfinished, 5)
        XCTAssertEqual(a.warningCount, 1)
        XCTAssertEqual(a.failedTasks, 1)
        XCTAssertEqual(a.cancelledTasks, 1)
        var mixed = TransferBatchOutcome()
        mixed.record(outcomes[4])
        mixed.record(outcomes[0])
        XCTAssertEqual(mixed.kind, .partial)
        var allSkipped = TransferBatchOutcome()
        allSkipped.record(returned(1, 0, 1))
        allSkipped.record(returned(2, 0, 2))
        XCTAssertEqual(allSkipped.kind, .skipped)
    }

    @MainActor func testActualTransferRowShowsPartialAndWarningTextWithoutCompletionGlow() {
        _ = NSApplication.shared
        let request = FileTransferRequest(urls: urls(4), destination: URL(fileURLWithPath: "/synthetic/out"), copy: true)
        let row = TransferWindowController.Row(request: request)
        let report = FileTransferReport(destinations: urls(2), skipped: urls(2, prefix: "skip"),
                                        cleanupWarnings: ["synthetic recovery warning"])
        let result: Result<FileTransferReport, Error> = .success(report)
        row.finish(result, outcome: TransferOutcome(requested: 4, result: result))
        XCTAssertTrue(row.finished)
        XCTAssertTrue(row.meter.isHidden)
        let receipt = row.detail.attributedStringValue
        let statusInk = receipt.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        let bodyInk = receipt.attribute(.foregroundColor, at: receipt.length - 1, effectiveRange: nil) as? NSColor
        XCTAssertNotNil(statusInk)
        XCTAssertEqual(bodyInk, LiquidGlassTokens.readableSecondaryText)
        XCTAssertNotEqual(statusInk, bodyInk)
        XCTAssertTrue(row.detail.stringValue.contains("2/4"))
        XCTAssertTrue(row.detail.stringValue.contains("synthetic recovery warning"))
        XCTAssertTrue(row.detail.stringValue.contains("skip-0"))
    }
}

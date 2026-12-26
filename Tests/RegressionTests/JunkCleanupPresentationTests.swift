import AppKit
import XCTest
@testable import FinderX

final class JunkCleanupPresentationTests: XCTestCase {
    private func result(completed: Int = 1, partial: Int = 0, skipped: Int = 0, failed: Int = 0,
                        interrupted: Int = 0, noChange: Int = 0, verificationLimited: Int = 0,
                        cancelled: Bool = false, attempted: Int = 1, total: Int = 1,
                        before: Int64? = 1000, after: Int64? = 1000, trashed: Int64 = 4096,
                        removed: Int64 = 80, cli: Int = 0) -> JunkCleanupPresentationResult {
        JunkCleanupPresentationResult(total: total, completed: completed, partial: partial,
            skipped: skipped, failed: failed, interrupted: interrupted, noChange: noChange,
            verificationLimited: verificationLimited, attempted: attempted, cancelled: cancelled,
            trashedBytes: trashed, removedBytes: removed, cliCompleted: cli,
            beforeAvailable: before, afterAvailable: after)
    }
    @MainActor
    func testMilestoneSupportSheetBuildsAndLaysOutNativeStack() throws {
        _ = NSApplication.shared
        let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
                            styleMask: [.titled], backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        defer { host.close() }

        // Execute the actual post-cleanup constructor, without cleaning real files,
        // showing a modal prompt, or changing the user's support preferences.
        let totals: [Int64] = [CleanupSupportPromptPolicy.minimumCumulativeBytes, 4 * 1024 * 1024 * 1024]
        for total in totals {
            let controller = CleanupSupportSheetController(hostWindow: host, totalFreedBytes: total,
                totalCleanupCount: CleanupSupportPromptPolicy.minimumCleanups)
            let panel = controller.sheetPanel
            defer { panel.close() }
            let content = try XCTUnwrap(panel.contentView)
            content.layoutSubtreeIfNeeded()
            func stacks(in view: NSView) -> [NSStackView] {
                ((view as? NSStackView).map { [$0] } ?? []) + view.subviews.flatMap { stacks(in: $0) }
            }
            // Find the actual four-label hero stack, then assert its intended
            // spacing is still present after AppKit lays out the sheet.
            let hero = try XCTUnwrap(stacks(in: content).first { stack in
                stack.arrangedSubviews.count == 4
                    && stack.arrangedSubviews.allSatisfy { $0 is NSTextField }
                    && (stack.arrangedSubviews[1] as? NSTextField)?.stringValue == FileItem.formattedSize(total)
            })
            XCTAssertEqual(hero.customSpacing(after: hero.arrangedSubviews[1]), 14)
            XCTAssertEqual(hero.spacing, 8)
            XCTAssertFalse(hero.isHidden)
            XCTAssertTrue(hero.arrangedSubviews.allSatisfy { $0.superview != nil })
            XCTAssertGreaterThan(hero.fittingSize.height, 0)
        }
    }

    func testCompletionFeedbackKeepsDiagnosticAccountingOutOfUI() {
        let success = result(before: 1000, after: 1100, trashed: 4096, removed: 0)
        XCTAssertEqual(success.feedbackText, L("清理完成 · 已处理 1 项", "Cleanup complete · 1 processed"))
        XCTAssertFalse(success.feedbackText.contains("\n"))
        XCTAssertEqual(success.estimatedProcessedText, FileItem.formattedSize(4096))
        XCTAssertEqual(success.estimatedProcessedCaption, L("处理量（估算）", "Processed size (est.)"))
        for field in ["completed=1", "partial=0", "skipped=0", "failed=0", "interrupted=0",
                      "unattempted=0", "trashedEstimatedBytes=4096", "permanentlyRemovedEstimatedBytes=0",
                      "cliCompleted=0", "homeVolumeAvailableBefore=1000", "homeVolumeAvailableAfter=1100",
                      "observedDelta=100"] {
            XCTAssertTrue(success.diagnosticSummary.contains(field), field)
            XCTAssertFalse(success.feedbackText.contains(field), field)
        }
        XCTAssertTrue(result(before: nil).diagnosticSummary.contains("observedDelta=unknown"))
    }

    func testCompletionFeedbackPreservesExceptionsAndUnknownSize() {
        XCTAssertEqual(result(completed: 0, noChange: 1).feedbackText, L("无需清理", "Nothing to clean"))
        XCTAssertEqual(result(completed: 0, skipped: 1).feedbackText,
                       L("清理结束 · 1 项需检查", "Cleanup finished · 1 need review"))
        let cancelled = result(completed: 1, cancelled: true, attempted: 1, total: 2)
        XCTAssertEqual(cancelled.feedbackText, L("已取消清理 · 已完成 1 项", "Cleanup cancelled · 1 completed"))
        XCTAssertTrue(cancelled.diagnosticSummary.contains("unattempted=1"))
        XCTAssertEqual(result(completed: 0, partial: 1, verificationLimited: 1).feedbackText,
                       L("清理结束 · 部分共享文件无法确认", "Cleanup finished · Some shared files could not be verified"))
        let cli = result(trashed: 0, removed: 0, cli: 1)
        XCTAssertEqual(cli.estimatedProcessedText, "—")
        XCTAssertEqual(cli.estimatedProcessedCaption, L("处理量未测量", "Processed size unknown"))
    }

    func testCapacityIsObservedRatherThanInflatedByProcessedBytes() {
        XCTAssertEqual(result().observedDelta, 0)
        XCTAssertEqual(result(before: 1000, after: 900).observedDelta, -100)
        XCTAssertEqual(result(before: 1000, after: 1100).observedDelta, 100)
        XCTAssertNil(result(before: nil, after: 4000).observedDelta)
        XCTAssertNil(result(before: 4000, after: nil).observedDelta)
        XCTAssertEqual(result(before: 0, after: 1).observedDelta, 1)
    }
    func testOnlyEveryConfirmedTargetSucceeds() {
        XCTAssertTrue(result().allSucceeded)
        XCTAssertFalse(result(completed: 0, partial: 1).allSucceeded)
        XCTAssertFalse(result(completed: 0, skipped: 1).allSucceeded)
        XCTAssertFalse(result(completed: 0, failed: 1).allSucceeded)
        XCTAssertFalse(result(completed: 0, noChange: 1).allSucceeded)
        XCTAssertFalse(result(completed: 0, partial: 1, verificationLimited: 1).allSucceeded)
        XCTAssertFalse(result(cancelled: true).allSucceeded)
        XCTAssertFalse(result(completed: 0, interrupted: 1, cancelled: true, total: 2).allSucceeded)
        XCTAssertEqual(result(completed: 0, interrupted: 1, cancelled: true, total: 2).unattempted, 1)
    }
}

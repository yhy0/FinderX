import Foundation
import XCTest
@testable import FinderX

final class DirectorySyncSafetyTests: XCTestCase {
    private func fixture() throws -> (URL, URL, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-SyncGuard-\(UUID())", isDirectory: true)
        let left = root.appendingPathComponent("left", isDirectory: true), right = root.appendingPathComponent("right", isDirectory: true)
        try FileManager.default.createDirectory(at: left, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: right, withIntermediateDirectories: true)
        return (root, left, right)
    }

    private func put(_ text: String, _ root: URL, _ name: String) throws {
        try Data(text.utf8).write(to: root.appendingPathComponent(name))
    }

    private func plan(_ left: URL, _ right: URL, mode: DirectorySyncMode) async throws -> SyncActionPlan {
        let summary = await DirectoryDiffService.compare(leftRoot: left, rightRoot: right, options: DirectoryDiffOptions())
        XCTAssertTrue(summary.canSynchronize)
        return DirectoryDiffService.buildSyncPlan(entries: summary.entries, leftRoot: left, rightRoot: right, mode: mode,
                                                  leftSnapshot: summary.leftRootSnapshot, rightSnapshot: summary.rightRootSnapshot)
    }

    func testSingleFileOverwriteRejectsStaleDestinationAndSupportsSameParent() async throws {
        let (root, left, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let a = left.appendingPathComponent("a"), b = left.appendingPathComponent("b")
        try put("source", left, "a")
        try put("destination", left, "b")
        let source = try ComparedDiffFile(a), stale = try ComparedDiffFile(b)
        try put("new destination", left, "b")
        do {
            try await DirectoryDiffService.overwriteComparedFile(source: source, destination: stale)
            XCTFail("stale destination accepted")
        } catch {}
        XCTAssertEqual(try String(contentsOf: b, encoding: .utf8), "new destination")
        try await DirectoryDiffService.overwriteComparedFile(source: source, destination: ComparedDiffFile(b))
        XCTAssertEqual(try String(contentsOf: b, encoding: .utf8), "source")
        XCTAssertEqual(try String(contentsOf: a, encoding: .utf8), "source")
    }

    func testAllFourStrategiesAndActualMergeUpdate() async throws {
        let (root, left, right) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try put("left", left, "left-only")
        try put("right", right, "right-only")
        try put("older", right, "changed")
        try put("newer content", left, "changed")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -100)], ofItemAtPath: right.appendingPathComponent("changed").path)
        let a = try await plan(left, right, mode: .leftToRightUpdate)
        let b = try await plan(left, right, mode: .rightToLeftUpdate)
        let m = try await plan(left, right, mode: .leftToRightMirror)
        let both = try await plan(left, right, mode: .twoWayMerge)
        XCTAssertEqual(a.copyToRightCount, 2)
        XCTAssertEqual(b.copyToLeftCount, 1)
        XCTAssertEqual(m.copyToRightCount, 2)
        XCTAssertEqual(m.trashCount, 1)
        XCTAssertEqual(both.copyToRightCount, 2)
        XCTAssertEqual(both.copyToLeftCount, 1)
        let report = await DirectoryDiffService.executeSyncPlan(both, trash: { _ in throw CocoaError(.fileWriteUnknown) })
        XCTAssertEqual(report.succeededCount, 3, report.firstError ?? "")
        XCTAssertEqual(report.failedCount, 0)
        XCTAssertEqual(try String(contentsOf: right.appendingPathComponent("changed"), encoding: .utf8), "newer content")
        XCTAssertEqual(try String(contentsOf: left.appendingPathComponent("right-only"), encoding: .utf8), "right")
        XCTAssertEqual(try String(contentsOf: right.appendingPathComponent("left-only"), encoding: .utf8), "left")
    }

    func testStaleDestinationAndNewDestinationAreNeverOverwritten() async throws {
        let (root, left, right) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try put("new content", left, "new")
        try put("replacement", left, "existing")
        try put("old", right, "existing")
        let sync = try await plan(left, right, mode: .leftToRightMirror)
        try put("created after confirmation", right, "new")
        try put("edited after comparison", right, "existing")
        let report = await DirectoryDiffService.executeSyncPlan(sync, trash: { _ in throw CocoaError(.fileWriteUnknown) })
        XCTAssertEqual(report.succeededCount, 0)
        XCTAssertEqual(report.failedCount, 2)
        XCTAssertEqual(try String(contentsOf: right.appendingPathComponent("new"), encoding: .utf8), "created after confirmation")
        XCTAssertEqual(try String(contentsOf: right.appendingPathComponent("existing"), encoding: .utf8), "edited after comparison")
    }

    func testAncestorSymlinkAndChangedRootAreRejected() async throws {
        let (root, left, right) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let lsub = left.appendingPathComponent("folder", isDirectory: true)
        let rsub = right.appendingPathComponent("folder", isDirectory: true)
        let outside = root.appendingPathComponent("outside", isDirectory: true)
        for folder in [lsub, rsub, outside] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try put("source", lsub, "item")
        try put("outside protected", outside, "item")
        let sync = try await plan(left, right, mode: .leftToRightUpdate)
        try FileManager.default.removeItem(at: rsub)
        try FileManager.default.createSymbolicLink(at: rsub, withDestinationURL: outside)
        let report = await DirectoryDiffService.executeSyncPlan(sync)
        XCTAssertEqual(report.succeededCount, 0)
        XCTAssertEqual(report.failedCount, 1)
        XCTAssertEqual(try String(contentsOf: outside.appendingPathComponent("item"), encoding: .utf8), "outside protected")
        let old = root.appendingPathComponent("old-right")
        try FileManager.default.moveItem(at: right, to: old)
        try FileManager.default.createSymbolicLink(at: right, withDestinationURL: outside)
        let changed = await DirectoryDiffService.executeSyncPlan(sync)
        XCTAssertEqual(changed.succeededCount, 0)
        XCTAssertEqual(changed.failedCount, 1)
        XCTAssertEqual(try String(contentsOf: outside.appendingPathComponent("item"), encoding: .utf8), "outside protected")
    }

    func testMirrorProtectsIgnoredContentAndNeverUsesRealTrash() async throws {
        let (root, left, right) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let extra = right.appendingPathComponent("extra", isDirectory: true)
        try FileManager.default.createDirectory(at: extra, withIntermediateDirectories: true)
        try put("reviewed", extra, "visible")
        try put("unreviewed", extra, ".hidden")
        let sync = try await plan(left, right, mode: .leftToRightMirror)
        XCTAssertEqual(sync.trashCount, 2)
        let report = await DirectoryDiffService.executeSyncPlan(sync, trash: { staged in
            // Injection only moves/deletes a synthetic verified staging item, never system Trash.
            try FileManager.default.removeItem(at: staged)
        })
        XCTAssertEqual(report.succeededCount, 1)
        XCTAssertEqual(report.failedCount, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: extra.appendingPathComponent("visible").path))
        XCTAssertEqual(try String(contentsOf: extra.appendingPathComponent(".hidden"), encoding: .utf8), "unreviewed")
    }

    func testNoOpTrashProviderRestoresOriginal() async throws {
        let (root, left, right) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try put("protected", right, "extra")
        let sync = try await plan(left, right, mode: .leftToRightMirror)
        let result = await DirectoryDiffService.executeSyncPlan(sync, trash: { _ in })
        XCTAssertEqual(result.succeededCount, 0)
        XCTAssertEqual(result.failedCount, 1)
        XCTAssertEqual(try String(contentsOf: right.appendingPathComponent("extra"), encoding: .utf8), "protected")
    }

    func testSyncCancellationBeforeWork() async throws {
        let (root, left, right) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try put("source", left, "file")
        let sync = try await plan(left, right, mode: .leftToRightUpdate)
        let caller = Task {
            while !Task.isCancelled { await Task.yield() }
            return await DirectoryDiffService.executeSyncPlan(sync)
        }
        caller.cancel()
        let result = await caller.value
        XCTAssertTrue(result.cancelled)
        XCTAssertEqual(result.cancelledCount, 1)
        XCTAssertEqual(result.succeededCount, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: right.appendingPathComponent("file").path))
    }
}

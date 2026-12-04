import Foundation
import XCTest
@testable import FinderX

final class FileWorkflowTests: XCTestCase {
    func testCopyProgressCanCancelBeforePublishing() throws {
        try withDirectories { source, destination in
            let item = source.appendingPathComponent("large.bin")
            try Data(repeating: 42, count: 12 * 1024 * 1024).write(to: item)
            let control = FileOperationCancellation()
            var copied: Int64 = 0
            XCTAssertThrowsError(try FileTransfer.perform(
                FileTransferRequest(urls: [item], destination: destination, copy: true),
                control: control, resolveConflict: { _ in .keepBoth },
                progress: { update in
                    if update.bytes > 0 {
                        copied = update.bytes
                        XCTAssertEqual(update.totalBytes, 12 * 1024 * 1024)
                        XCTAssertEqual(update.currentFile, "large.bin")
                        control.cancel()
                    }
                }
            )) {
                XCTAssertTrue(($0 as? FileTransferFailure)?.isCancelled == true)
            }
            XCTAssertGreaterThan(copied, 0)
            XCTAssertLessThan(copied, 12 * 1024 * 1024)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), [])
            XCTAssertTrue(FileManager.default.fileExists(atPath: item.path))
        }
    }

    func testConflictChoicesPreserveExistingEntriesIncludingDanglingLinks() throws {
        try withDirectories { source, destination in
            let skip = source.appendingPathComponent("skip.txt")
            let keep = source.appendingPathComponent("keep.txt")
            let oldSkip = destination.appendingPathComponent("skip.txt")
            let oldKeep = destination.appendingPathComponent("keep.txt")
            try Data("source".utf8).write(to: skip)
            try Data("another".utf8).write(to: keep)
            try Data("original".utf8).write(to: oldSkip)
            let missing = destination.appendingPathComponent("missing")
            try FileManager.default.createSymbolicLink(at: oldKeep, withDestinationURL: missing)
            let report = try FileTransfer.perform(
                FileTransferRequest(urls: [skip, keep], destination: destination, copy: false),
                control: FileOperationCancellation(), resolveConflict: {
                    $0.source == skip ? .skip : .keepBoth
                }, progress: { _ in }
            )
            XCTAssertEqual(report.skipped, [skip])
            XCTAssertEqual(report.destinations.map(\.lastPathComponent), ["keep (2).txt"])
            XCTAssertEqual(try String(contentsOf: oldSkip, encoding: .utf8), "original")
            XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: oldKeep.path), missing.path)
            XCTAssertTrue(FileManager.default.fileExists(atPath: skip.path))
            let change = try XCTUnwrap(report.moves.first)
            XCTAssertFalse(FileManager.default.fileExists(atPath: change.original.path))
            _ = try FileTransfer.move(change.current, identity: change.identity, to: change.original,
                                      control: FileOperationCancellation(), warning: { XCTFail($0) }, progress: { _, _, _ in })
            XCTAssertEqual(try String(contentsOf: keep, encoding: .utf8), "another")
        }
    }

    func testDirectoryCopyPreservesDanglingSymlinksAndNestedContents() throws {
        try withDirectories { source, destination in
            let folder = source.appendingPathComponent("Tree", isDirectory: true)
            let child = folder.appendingPathComponent("Subfolder", isDirectory: true)
            try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
            let link = child.appendingPathComponent("link")
            try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "missing")
            try Data("nested".utf8).write(to: child.appendingPathComponent("data.txt"))
            let outputs = try FileOperations.transfer(urls: [folder], to: destination, copy: true)
            let copiedChild = try XCTUnwrap(outputs.first).appendingPathComponent("Subfolder")
            XCTAssertEqual(try String(contentsOf: copiedChild.appendingPathComponent("data.txt"), encoding: .utf8), "nested")
            XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: copiedChild.appendingPathComponent("link").path), "missing")
        }
    }

    func testBatchPreviewRejectsCollisionsThenCommitsAndUndoesRenameChain() throws {
        try withDirectories { source, _ in
            let first = source.appendingPathComponent("a.txt")
            let second = source.appendingPathComponent("aa.txt")
            let occupied = source.appendingPathComponent("aaa.txt")
            try Data("first".utf8).write(to: first)
            try Data("second".utf8).write(to: second)
            try Data("occupied".utf8).write(to: occupied)
            let items = [first, second].map { BatchRenameItem(url: $0, isDirectory: false) }
            let options = BatchRenameOptions(mode: .prefix, text: "a")
            let blocked = BatchRenamePlan(items: items, options: options)
            XCTAssertFalse(blocked.canApply)
            XCTAssertNotNil(blocked.rows[1].issue)
            XCTAssertTrue(try blocked.apply().isEmpty)
            XCTAssertEqual(try String(contentsOf: occupied, encoding: .utf8), "occupied")
            try FileManager.default.removeItem(at: occupied)

            let plan = BatchRenamePlan(items: items, options: options)
            XCTAssertTrue(plan.canApply)
            let changes = try plan.apply()
            XCTAssertEqual(changes.map(\.current.lastPathComponent), ["aa.txt", "aaa.txt"])
            XCTAssertEqual(try String(contentsOf: second, encoding: .utf8), "first")
            XCTAssertEqual(try String(contentsOf: occupied, encoding: .utf8), "second")

            // An external file in the old location must survive a rejected undo.
            try Data("new".utf8).write(to: first)
            XCTAssertThrowsError(try BatchRenamePlan.relocate(changes))
            XCTAssertEqual(try String(contentsOf: first, encoding: .utf8), "new")
            try FileManager.default.removeItem(at: first)
            _ = try BatchRenamePlan.relocate(changes)
            XCTAssertEqual(try String(contentsOf: first, encoding: .utf8), "first")
            XCTAssertEqual(try String(contentsOf: second, encoding: .utf8), "second")
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: source.path).sorted(), ["a.txt", "aa.txt"])
        }
    }

    func testNumberingKeepsFileExtensionsAndTreatsDottedFoldersAsNames() throws {
        try withDirectories { source, _ in
            let file = source.appendingPathComponent("report.md")
            let folder = source.appendingPathComponent("version.one")
            let options = BatchRenameOptions(mode: .number, text: "item-", start: 9, digits: 3)
            XCTAssertEqual(options.filename(at: 0, for: file, isDirectory: false), "item-009.md")
            XCTAssertEqual(options.filename(at: 1, for: folder, isDirectory: true), "item-010")
        }
    }

    func testDirectoryScanFindsNestedNamesWithoutSpotlightAndSignalsMoreResults() throws {
        try withDirectories { source, _ in
            let folder = source.appendingPathComponent("Nested", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            for name in ["Café.md", "Cafe.txt", "unrelated.txt"] {
                try Data().write(to: folder.appendingPathComponent(name))
            }
            let first = DirectoryNameSearch.scan(in: source, keyword: "cafe", types: [], limit: 1,
                                                 control: FileOperationCancellation())
            XCTAssertEqual(first.matches.count, 1)
            XCTAssertTrue(first.hasMore)
            let full = DirectoryNameSearch.scan(in: source, keyword: "cafe", types: [], limit: 10,
                                                control: FileOperationCancellation())
            XCTAssertEqual(Set(full.matches.map(\.lastPathComponent)), ["Café.md", "Cafe.txt"])
            XCTAssertFalse(full.hasMore)
            XCTAssertEqual(full.unreadable, 0)
        }
    }

    private func withDirectories(_ action: (URL, URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source", isDirectory: true)
        let destination = root.appendingPathComponent("destination", isDirectory: true)
        for directory in [source, destination] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try action(source, destination)
    }
}

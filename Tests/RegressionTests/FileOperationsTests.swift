import AppKit
import XCTest
@testable import FinderX

final class FileOperationsTests: XCTestCase {
    func testCreateRefusesOccupiedNamesAndPreservesExistingItems() throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let existing = root.appendingPathComponent("existing.txt")
        let original = Data("original contents".utf8)
        try original.write(to: existing)
        let folder = try makeDirectory(in: root)
        let link = root.appendingPathComponent("link.txt")
        let missingTarget = root.appendingPathComponent("missing.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: missingTarget)

        for (template, url) in [(NewFileTemplate.plainText, existing), (.folder, folder), (.plainText, link)] {
            XCTAssertThrowsError(try FileOperations.createItem(template: template, in: root, customName: url.lastPathComponent)) {
                XCTAssertEqual(($0 as? CocoaError)?.code, .fileWriteFileExists)
                XCTAssertTrue($0.localizedDescription.contains(url.lastPathComponent))
            }
        }
        XCTAssertEqual(try Data(contentsOf: existing), original)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), missingTarget.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: missingTarget.path))

        let created = try FileOperations.createItem(template: .markdown, in: root, customName: "  笔记.md  ")
        XCTAssertEqual(created.lastPathComponent, "笔记.md")
        XCTAssertEqual(try String(contentsOf: created, encoding: .utf8), NewFileTemplate.markdown.defaultContent)
    }

    func testCreateRejectsPathsAndEmptyNames() throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = try makeDirectory(in: root)
        let outside = root.appendingPathComponent("outside.txt")
        for name in ["", "  ", ".", "..", "../outside.txt", outside.path, "sub/name.txt", "null\0.txt"] {
            XCTAssertThrowsError(try FileOperations.createItem(template: .plainText, in: directory, customName: name))
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [directory.lastPathComponent])
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    func testPartialMoveReportsResultsAndRefreshesBothDirectories() throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeDirectory(in: root)
        let destination = try makeDirectory(in: root)
        let first = source.appendingPathComponent("first.txt")
        let missing = source.appendingPathComponent("missing.txt")
        let last = source.appendingPathComponent("last.txt")
        let existing = destination.appendingPathComponent(first.lastPathComponent)
        try Data("first".utf8).write(to: first)
        try Data("last".utf8).write(to: last)
        try Data("original".utf8).write(to: existing)

        let sourceRefresh = expectation(description: "Source directory refresh")
        let destinationRefresh = expectation(description: "Destination directory refresh")
        let observer = NotificationCenter.default.addObserver(forName: .directoryContentsDidChange, object: nil, queue: nil) { note in
            guard let url = note.object as? URL else { return }
            switch url.path {
            case source.path: sourceRefresh.fulfill()
            case destination.path: destinationRefresh.fulfill()
            default: break
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        XCTAssertThrowsError(try FileOperations.transfer(urls: [first, missing, last], to: destination, copy: false)) { error in
            guard let failure = error as? FileTransferFailure else { return XCTFail("Expected a file transfer failure") }
            XCTAssertEqual(failure.completedURLs.map(\.lastPathComponent), ["first (2).txt"])
            XCTAssertEqual(failure.failedSource, missing)
            XCTAssertEqual(failure.pendingSources, [missing, last])
            XCTAssertTrue(failure.localizedDescription.contains(missing.lastPathComponent))
            XCTAssertTrue(failure.localizedDescription.contains(destination.path))
        }
        wait(for: [sourceRefresh, destinationRefresh], timeout: 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: last.path))
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "original")
        XCTAssertEqual(try String(contentsOf: destination.appendingPathComponent("first (2).txt"), encoding: .utf8), "first")
    }

    @MainActor
    func testCutPasteRetryOnlyMovesPendingItems() async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let clipboard = FileClipboard(pasteboard: pasteboard)
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeDirectory(in: root)
        let destination = try makeDirectory(in: root)
        let first = source.appendingPathComponent("first.txt")
        let second = source.appendingPathComponent("second.txt")
        let last = source.appendingPathComponent("last.txt")
        try Data("first".utf8).write(to: first)
        try Data("last".utf8).write(to: last)
        clipboard.cut(urls: [first, second, last])

        let request = try XCTUnwrap(FileOperations.pasteRequest(into: destination, clipboard: clipboard))
        let firstTransfer = expectation(description: "Partial cut completes")
        XCTAssertTrue(FileOperations.runTransfer(request, onProgress: { _ in }) { result in
            if case .success = result { XCTFail("The missing item should fail the cut") }
            firstTransfer.fulfill()
        })
        XCTAssertFalse(FileOperations.runTransfer(request, onProgress: { _ in }) { _ in
            XCTFail("The same cut should not be moved twice")
        })
        await fulfillment(of: [firstTransfer], timeout: 4)
        XCTAssertFalse(clipboard.isCut(first))
        XCTAssertTrue(clipboard.isCut(last))
        XCTAssertEqual(clipboard.pasteboardPayload()?.urls.map(\.path), [second.path, last.path])

        try Data("second".utf8).write(to: second)
        let retry = try XCTUnwrap(FileOperations.pasteRequest(into: destination, clipboard: clipboard))
        let retryFinished = expectation(description: "Pending cut completes")
        XCTAssertTrue(FileOperations.runTransfer(retry, onProgress: { _ in }) { result in
            XCTAssertEqual(try? result.get().destinations.map(\.lastPathComponent), ["second.txt", "last.txt"])
            retryFinished.fulfill()
        })
        await fulfillment(of: [retryFinished], timeout: 4)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path).sorted(), ["first.txt", "last.txt", "second.txt"])
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: source.path).isEmpty)
        XCTAssertTrue(clipboard.cutURLs.isEmpty)
    }

    @MainActor
    func testBackgroundMovePreservesANewerCutAndSignalsWhenIdle() async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let clipboard = FileClipboard(pasteboard: pasteboard)
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let destination = try makeDirectory(in: root)
        let first = root.appendingPathComponent("first.txt")
        let next = root.appendingPathComponent("next.txt")
        try Data("first".utf8).write(to: first)
        try Data("next".utf8).write(to: next)
        clipboard.cut(urls: [first])

        let request = try XCTUnwrap(FileOperations.pasteRequest(into: destination, clipboard: clipboard))
        let completed = expectation(description: "Move completes")
        let idle = expectation(description: "Background transfers finish")
        XCTAssertTrue(FileOperations.runTransfer(request, onProgress: { _ in }) { result in
            XCTAssertEqual(try? result.get().destinations.map(\.lastPathComponent), ["first.txt"])
            completed.fulfill()
        })
        XCTAssertTrue(FileOperations.waitForTransfers { idle.fulfill() })
        clipboard.cut(urls: [next])

        await fulfillment(of: [completed, idle], timeout: 4, enforceOrder: true)
        XCTAssertTrue(clipboard.isCut(next))
        XCTAssertEqual(clipboard.pasteboardPayload()?.urls.map(\.path), [next.path])
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
    }

    func testConflictReplaceOverwritesExistingOnCopyAndMove() throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeDirectory(in: root)
        let destination = try makeDirectory(in: root)

        let copySrc = source.appendingPathComponent("report.txt")
        let copyDst = destination.appendingPathComponent("report.txt")
        try Data("new copy".utf8).write(to: copySrc)
        try Data("old copy".utf8).write(to: copyDst)

        let copyReport = try FileTransfer.perform(
            FileTransferRequest(urls: [copySrc], destination: destination, copy: true),
            control: FileOperationCancellation(),
            resolveConflict: { _ in .replace },
            progress: { _ in }
        )
        XCTAssertEqual(copyReport.destinations.map(\.lastPathComponent), ["report.txt"])
        XCTAssertEqual(try String(contentsOf: copyDst, encoding: .utf8), "new copy")
        XCTAssertEqual(try String(contentsOf: copySrc, encoding: .utf8), "new copy")

        let moveSrc = source.appendingPathComponent("notes.txt")
        let moveDst = destination.appendingPathComponent("notes.txt")
        try Data("new move".utf8).write(to: moveSrc)
        try Data("old move".utf8).write(to: moveDst)

        let moveReport = try FileTransfer.perform(
            FileTransferRequest(urls: [moveSrc], destination: destination, copy: false),
            control: FileOperationCancellation(),
            resolveConflict: { _ in .replace },
            progress: { _ in }
        )
        XCTAssertEqual(moveReport.destinations.map(\.lastPathComponent), ["notes.txt"])
        XCTAssertEqual(try String(contentsOf: moveDst, encoding: .utf8), "new move")
        XCTAssertFalse(FileManager.default.fileExists(atPath: moveSrc.path))
    }

    private func makeDirectory(in parent: URL = FileManager.default.temporaryDirectory) throws -> URL {
        let url = parent.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }
}

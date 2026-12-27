import XCTest
import Foundation
@testable import FinderX

final class FileRemovalSafetyTests: XCTestCase {
    private func withFixture(_ body: (URL, URL, [URL]) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-removal-\(UUID())", isDirectory:true)
        let source = root.appendingPathComponent("source",isDirectory:true)
        let trash = root.appendingPathComponent("fixture-trash",isDirectory:true)
        try FileManager.default.createDirectory(at: source,withIntermediateDirectories:true)
        try FileManager.default.createDirectory(at: trash,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let urls = ["a.txt","b.txt","c.txt"].map { source.appendingPathComponent($0) }
        for url in urls { try Data(url.lastPathComponent.utf8).write(to:url) }
        try body(source,trash,urls)
    }

    func testPartialTrashKeepsExactUndoReceiptAndPublishesSuccessAndFailure() throws {
        try withFixture { source,trash,urls in
            let targets = try urls.map { try FileRemovalTarget(url:$0) }
            var attempted: [URL] = []
            var notified: Set<URL> = []
            let report = FileOperations.remove(targets,mode:.trash,trash:{ original in
                attempted.append(original)
                if original == urls[1] { throw CocoaError(.fileWriteNoPermission) }
                let result = trash.appendingPathComponent(original.lastPathComponent)
                try FileManager.default.moveItem(at:original,to:result)
                return result
            },notify:{ notified.insert($0) })
            XCTAssertEqual(report.completed,[urls[0]])
            XCTAssertEqual(report.failed,urls[1])
            XCTAssertEqual(report.unattempted,[urls[2]])
            XCTAssertEqual(attempted,Array(urls.prefix(2)))
            XCTAssertEqual(notified,[source.standardizedFileURL])
            XCTAssertTrue(report.needsReview)
            let change = try XCTUnwrap(report.trashChanges.first)
            XCTAssertEqual(change.original,urls[0])
            XCTAssertNoThrow(try change.validate())
            // Restore only the receipt returned by the actual operation.
            _ = try FileTransfer.move(change.current,identity:change.identity,to:change.original,
                control:FileOperationCancellation(),warning:{ _ in },progress:{ _,_,_ in })
            XCTAssertTrue(urls.allSatisfy { FileManager.default.fileExists(atPath:$0.path) })
            XCTAssertTrue(FileManager.default.fileExists(atPath:urls[1].path))
            XCTAssertTrue(FileManager.default.fileExists(atPath:urls[2].path))
        }
    }

    func testConfirmationRejectsSamePathReplacementBeforeEitherProviderRuns() throws {
        try withFixture { _,trash,urls in
            let targets = try urls.map { try FileRemovalTarget(url:$0) }
            try FileManager.default.moveItem(at:urls[0],to:trash.appendingPathComponent("original"))
            try Data("replacement".utf8).write(to:urls[0])
            for mode: FileRemovalMode in [.trash,.permanent] {
                var mutated = false
                let report = FileOperations.remove(targets,mode:mode,trash:{ _ in
                    mutated = true; return nil
                },permanent:{ _ in mutated = true },notify:{ _ in })
                XCTAssertFalse(mutated)
                XCTAssertEqual(report.failed,urls[0])
                XCTAssertEqual(report.unattempted,Array(urls.dropFirst()))
                XCTAssertTrue(report.completed.isEmpty)
                XCTAssertEqual(try String(contentsOf:urls[0],encoding:.utf8),"replacement")
            }
        }
    }

    func testPermanentPartialFailureAndCancellationReportUnattemptedSuffix() throws {
        try withFixture { source,_,urls in
            let targets = try urls.map { try FileRemovalTarget(url:$0) }
            var notified = Set<URL>()
            let report = FileOperations.remove(targets,mode:.permanent,permanent:{ original in
                if original == urls[1] { throw CocoaError(.fileWriteNoPermission) }
                try FileManager.default.removeItem(at:original)
            },notify:{ notified.insert($0) })
            XCTAssertEqual(report.completed,[urls[0]])
            XCTAssertEqual(report.failed,urls[1]); XCTAssertEqual(report.unattempted,[urls[2]])
            XCTAssertEqual(notified,[source.standardizedFileURL])
            XCTAssertTrue(report.trashChanges.isEmpty)
            let control = FileOperationCancellation()
            control.cancel()
            let cancelled = FileOperations.remove(Array(targets.dropFirst()),mode:.permanent,control:control,permanent:{ _ in XCTFail("Cancelled target mutated") },notify:{ _ in XCTFail("Nothing attempted") })
            XCTAssertTrue(cancelled.cancelled)
            XCTAssertNil(cancelled.failed)
            XCTAssertEqual(cancelled.unattempted,Array(urls.dropFirst()))
            XCTAssertFalse(FileManager.default.fileExists(atPath:urls[0].path))
            XCTAssertTrue(FileManager.default.fileExists(atPath:urls[1].path))
            XCTAssertTrue(FileManager.default.fileExists(atPath:urls[2].path))
        }
    }

    func testCancellationAfterFirstSuccessfulTrashKeepsReceiptAndDoesNotTouchRemaining() throws {
        try withFixture { _,trash,urls in
            let targets = try urls.map { try FileRemovalTarget(url:$0) }
            let control = FileOperationCancellation()
            let report = FileOperations.remove(targets,mode:.trash,control:control,trash:{ original in
                let destination = trash.appendingPathComponent(original.lastPathComponent)
                try FileManager.default.moveItem(at:original,to:destination)
                control.cancel()
                return destination
            },notify:{ _ in })
            XCTAssertTrue(report.cancelled)
            XCTAssertEqual(report.completed,[urls[0]])
            XCTAssertEqual(report.trashChanges.map(\.original),[urls[0]])
            XCTAssertNil(report.failed)
            XCTAssertEqual(report.unattempted,Array(urls.dropFirst()))
            XCTAssertTrue(urls.dropFirst().allSatisfy { FileManager.default.fileExists(atPath:$0.path) })
        }
    }

    func testMissingUndoReceiptIsReviewNotFalseGreenOrRetry() throws {
        try withFixture { _,trash,urls in
            let target = try FileRemovalTarget(url:urls[0])
            let missing = FileOperations.remove([target],mode:.trash,trash:{ original in
                try FileManager.default.moveItem(at:original,to:trash.appendingPathComponent(original.lastPathComponent))
                return nil
            },notify:{ _ in })
            XCTAssertEqual(missing.completed,[urls[0]])
            XCTAssertTrue(missing.trashChanges.isEmpty)
            XCTAssertTrue(missing.needsReview)
            XCTAssertEqual(missing.warnings.count,1)
            XCTAssertTrue(missing.unattempted.isEmpty)
        }
    }

    func testSymlinkReceiptRestoresLinkNotTargetAndNoOpProviderIsRejected() throws {
        try withFixture { source,trash,urls in
            let link=source.appendingPathComponent("link")
            try FileManager.default.createSymbolicLink(at:link,withDestinationURL:urls[0])
            let target = try FileRemovalTarget(url:link)
            let noOp = FileOperations.remove([target],mode:.trash,trash:{ $0 },notify:{ _ in })
            XCTAssertEqual(noOp.failed,link)
            XCTAssertTrue(noOp.completed.isEmpty)
            let report = FileOperations.remove([target],mode:.trash,trash:{ original in
                let result=trash.appendingPathComponent("link")
                try FileManager.default.moveItem(at:original,to:result); return result
            },notify:{ _ in })
            XCTAssertTrue(report.isComplete)
            XCTAssertEqual(report.completed,[link])
            XCTAssertFalse(report.removedPaths.contains(urls[0].path))
            XCTAssertEqual(report.trashChanges.first?.identity,target.identity)
            XCTAssertTrue(FileManager.default.fileExists(atPath:urls[0].path))
        }
    }
}

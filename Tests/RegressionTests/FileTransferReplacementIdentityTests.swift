import Foundation
import XCTest
@testable import FinderX

final class FileTransferReplacementIdentityTests: XCTestCase {
    private func withFixture(_ body: (URL, URL, URL) throws -> Void) throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("FXReplaceIdentity-\(UUID())", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let sourceDir = root.appendingPathComponent("source", isDirectory: true)
        let destinationDir = root.appendingPathComponent("destination", isDirectory: true)
        try fm.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: destinationDir, withIntermediateDirectories: true)
        let source = sourceDir.appendingPathComponent("item.txt")
        let target = destinationDir.appendingPathComponent("item.txt")
        try Data("source".utf8).write(to: source)
        try Data("approved-A".utf8).write(to: target)
        try body(source, target, destinationDir)
        XCTAssertFalse(try fm.contentsOfDirectory(atPath: destinationDir.path).contains {
            $0.hasPrefix(".FinderX-")
        }, "A rejected replacement must not leave a staged copy")
    }

    func testCopyAndMoveRejectReplacementCreatedWhileConfirmationIsOpen() throws {
        for copy in [true, false] {
            try withFixture { source, target, destination in
                let saved = destination.appendingPathComponent("prior.txt")
                var prompts = 0
                let sourceIdentity = try FileIdentity(source)
                XCTAssertThrowsError(try FileTransfer.perform(
                    .init(urls: [source], destination: destination, copy: copy),
                    control: .init(), resolveConflict: { conflict in
                        prompts += 1
                        XCTAssertEqual(conflict.destination, target)
                        do {
                            try FileManager.default.moveItem(at: target, to: saved)
                            try Data("unapproved-B".utf8).write(to: target)
                        } catch { XCTFail(error.localizedDescription); return .cancel }
                        return .replace
                    }, progress: { _ in }
                )) { error in
                    let failure = error as? FileTransferFailure
                    XCTAssertEqual(failure?.report.destinations.count, 0)
                    XCTAssertEqual(failure?.pendingSources, [source])
                }
                XCTAssertEqual(prompts, 1)
                XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "unapproved-B")
                XCTAssertEqual(try String(contentsOf: saved, encoding: .utf8), "approved-A")
                XCTAssertEqual(try FileIdentity(source), sourceIdentity)
                XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "source")
            }
        }
    }

    func testSameIdentityButEditedDestinationRequiresFreshAuthorization() throws {
        try withFixture { source, target, destination in
            let identity = try FileIdentity(target)
            XCTAssertThrowsError(try FileTransfer.perform(
                .init(urls: [source], destination: destination, copy: true), control: .init(),
                resolveConflict: { _ in
                    do {
                        let handle = try FileHandle(forWritingTo: target)
                        try handle.seekToEnd()
                        try handle.write(contentsOf: Data("+edit".utf8))
                        try handle.close()
                    } catch { XCTFail(error.localizedDescription); return .cancel }
                    return .replace
                }, progress: { _ in }
            ))
            XCTAssertEqual(try FileIdentity(target), identity)
            XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "approved-A+edit")
            XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "source")
        }
    }

    func testReplacementDuringStagedCopyPreservesBothObjectsAndSource() throws {
        try withFixture { source, target, destination in
            let payload = Data(repeating: 42, count: 12 * 1024 * 1024)
            try payload.write(to: source)
            let saved = destination.appendingPathComponent("prior.txt")
            var replaced = false
            XCTAssertThrowsError(try FileTransfer.perform(
                .init(urls: [source], destination: destination, copy: true), control: .init(),
                resolveConflict: { _ in .replace }, progress: { update in
                    guard update.bytes > 0, !replaced else { return }
                    replaced = true
                    do {
                        try FileManager.default.moveItem(at: target, to: saved)
                        try Data("later-B".utf8).write(to: target)
                    } catch { XCTFail(error.localizedDescription) }
                }
            ))
            XCTAssertTrue(replaced, "The copy must cross the real progress callback")
            XCTAssertEqual(try Data(contentsOf: source), payload)
            XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "later-B")
            XCTAssertEqual(try String(contentsOf: saved, encoding: .utf8), "approved-A")
        }
    }

    func testDirectoryReplacementStillPublishesWhenIdentityAndVersionAreUnchanged() throws {
        try withFixture { source, target, destination in
            let fm = FileManager.default
            try fm.removeItem(at: source)
            try fm.removeItem(at: target)
            try fm.createDirectory(at: source, withIntermediateDirectories: false)
            try fm.createDirectory(at: target, withIntermediateDirectories: false)
            try Data("new".utf8).write(to: source.appendingPathComponent("new"))
            try Data("old".utf8).write(to: target.appendingPathComponent("old"))
            let report = try FileTransfer.perform(.init(urls: [source], destination: destination, copy: true),
                control: .init(), resolveConflict: { _ in .replace }, progress: { _ in })
            XCTAssertEqual(report.destinations.map(\.path), [target.path])
            XCTAssertTrue(report.cleanupWarnings.isEmpty)
            XCTAssertEqual(try String(contentsOf: target.appendingPathComponent("new"), encoding: .utf8), "new")
            XCTAssertFalse(fm.fileExists(atPath: target.appendingPathComponent("old").path))
        }
    }
}

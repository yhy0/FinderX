import Darwin
import Foundation
import XCTest
@testable import FinderX

final class JunkCleanupFreshAuthorizationTests: XCTestCase {
    private let fm = FileManager.default

    private func temporaryRoot() throws -> URL {
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("fx-junk-auth-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private var idle: JunkCleanupScanner.RunningAppSnapshot {
        .init(bundleIDs: ["org.example.other"], lowerNames: ["other"], displayNameByToken: [:])
    }

    func testOrdinaryGuardedBatchRechecksEachTargetAndFailsClosedOnUnknown() throws {
        let root = try temporaryRoot()
        defer { try? fm.removeItem(at: root) }
        let active = JunkCleanupScanner.RunningAppSnapshot(bundleIDs: ["com.example.browser"],
            lowerNames: ["examplebrowser"], displayNameByToken: ["com.example.browser": "Browser"])
        let payloads = try ["first", "second"].map { name -> JunkItem in
            let url = root.appendingPathComponent(name)
            try Data("fixture".utf8).write(to: url)
            return JunkItem(id: name, category: .browserCaches, name: name, detail: "", url: url,
                bytes: 7, fileCount: 1, safety: .safe, defaultSelected: true, emptiesContentsDirectly: false,
                modified: nil, cleanupStrategy: .trashURL,
                fileIdentity: JunkCleanupScanner.captureFileIdentity(at: url.path),
                runningGuardTokens: ["com.example.browser", "examplebrowser"])
        }
        var calls = 0
        var running = idle
        func validate(_ item: JunkItem, unknown: Bool = false) -> JunkPreCleanValidationResult {
            JunkCleanupScanner.validateWithCurrentOwners(item: item, control: .init(), home: root.path) {
                calls += 1
                return unknown ? nil : (running, ["/bin/sleep"])
            }
        }
        guard case .ok = validate(payloads[0]) else { return XCTFail("First target's owner was idle") }
        // Owner starts while the first batch action is in progress.
        running = active
        guard case .skipped = validate(payloads[1]) else { return XCTFail("Newly running owner must block the second target") }
        running = idle
        guard case .skipped = validate(payloads[1], unknown: true) else { return XCTFail("Unknown ownership cannot authorize deletion") }
        guard case .ok = validate(payloads[1]) else { return XCTFail("Explicit recovery once owner exits") }
        XCTAssertEqual(calls, 4)
        XCTAssertTrue(payloads.allSatisfy { fm.fileExists(atPath: $0.url.path) })
        let cancelled = FileOperationCancellation()
        cancelled.cancel()
        guard case .skipped = JunkCleanupScanner.validateWithCurrentOwners(item: payloads[0], control: cancelled, home: root.path, owners: {
            XCTFail("Cancelled action must not query owners")
            return (self.idle, ["/bin/sleep"])
        }) else { return XCTFail("Cancellation must stop validation") }
    }

    private func untouchedFile(_ name: String, under directory: URL, old: Date) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try Data(repeating: 42, count: 4096).write(to: url)
        try fm.setAttributes([.creationDate: old, .modificationDate: old], ofItemAtPath: url.path)
        return url
    }

    func testMailScanManifestRejectsEditedReplacedMissingAndIneligibleMembers() throws {
        let root = try temporaryRoot()
        defer { try? fm.removeItem(at: root) }
        let mail = root.appendingPathComponent("Library/Mail Downloads", isDirectory: true)
        try fm.createDirectory(at: mail, withIntermediateDirectories: true)
        let old = Date(timeIntervalSinceNow: -60 * 86400)
        let untouched = try untouchedFile("untouched.bin", under: mail, old: old)
        let edited = try untouchedFile("edited.bin", under: mail, old: old)
        let replaced = try untouchedFile("replaced.bin", under: mail, old: old)
        let missing = try untouchedFile("missing.bin", under: mail, old: old)
        let sub = mail.appendingPathComponent("sub", isDirectory: true)
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        let ineligible = try untouchedFile("parent-changed.bin", under: sub, old: old)
        try fm.setAttributes([.modificationDate: old], ofItemAtPath: sub.path)
        let members = JunkCleanupScanner.collectUntouchedOldMailDownloadMembers(home: root.path, olderThanDays: 30)
        XCTAssertEqual(Set(members.map(\.url)), Set([untouched, edited, replaced, missing, ineligible]))

        // Same-size edit with the old mtime restored must still fail the
        // ctime/version check. Atomic replacement must fail inode/birth.
        try Data(repeating: 17, count: 4096).write(to: edited)
        try fm.setAttributes([.modificationDate: old], ofItemAtPath: edited.path)
        let preserved = root.appendingPathComponent("preserved-original.bin")
        try fm.moveItem(at: replaced, to: preserved)
        _ = try untouchedFile("replaced.bin", under: mail, old: old)
        try fm.removeItem(at: missing)
        try fm.setAttributes([.modificationDate: Date()], ofItemAtPath: sub.path)

        let holding = root.appendingPathComponent("fixture-trash", isDirectory: true)
        try fm.createDirectory(at: holding, withIntermediateDirectories: true)
        var moved: [URL] = []
        let result = JunkCleanupScanner.cleanFileList(members, control: .init()) { url in
            moved.append(url)
            try self.fm.moveItem(at: url, to: holding.appendingPathComponent(url.lastPathComponent))
        }
        XCTAssertEqual(moved, [untouched])
        XCTAssertEqual(result.deletedCount, 1)
        XCTAssertEqual(result.failedCount, 0)
        XCTAssertEqual(Set(result.skipped), Set([edited, replaced, missing, ineligible]))
        XCTAssertEqual(Set(result.remaining.map(\.url)), Set([edited, replaced, missing, ineligible]))
        XCTAssertFalse(fm.fileExists(atPath: untouched.path))
        XCTAssertTrue(fm.fileExists(atPath: holding.appendingPathComponent(untouched.lastPathComponent).path))
        XCTAssertTrue([edited, replaced, preserved, ineligible].allSatisfy { fm.fileExists(atPath: $0.path) })
    }

    func testMailSiblingMovesDoNotInvalidateOurOwnParentMutationAndCancellationRetainsManifest() throws {
        let root = try temporaryRoot()
        defer { try? fm.removeItem(at: root) }
        let attachmentFolder = root.appendingPathComponent("Library/Mail Downloads/sub", isDirectory: true)
        try fm.createDirectory(at: attachmentFolder, withIntermediateDirectories: true)
        let old = Date(timeIntervalSinceNow: -60 * 86400)
        _ = try untouchedFile("a", under: attachmentFolder, old: old)
        _ = try untouchedFile("b", under: attachmentFolder, old: old)
        try fm.setAttributes([.modificationDate: old], ofItemAtPath: attachmentFolder.path)
        let members = JunkCleanupScanner.collectUntouchedOldMailDownloadMembers(home: root.path, olderThanDays: 30)
        XCTAssertEqual(members.count, 2)
        let control = FileOperationCancellation()
        control.cancel()
        let cancelled = JunkCleanupScanner.cleanFileList(members, control: control) { _ in XCTFail("Must not mutate cancelled selection") }
        XCTAssertEqual(cancelled.remaining, members)
        XCTAssertEqual(cancelled.deletedCount, 0)
        let result = JunkCleanupScanner.cleanFileList(members, control: .init()) { url in
            try self.fm.moveItem(at: url, to: root.appendingPathComponent("held-" + url.lastPathComponent))
        }
        XCTAssertEqual(result.deletedCount, 2)
        XCTAssertTrue(result.remaining.isEmpty)
        XCTAssertTrue(result.skipped.isEmpty)
    }
}

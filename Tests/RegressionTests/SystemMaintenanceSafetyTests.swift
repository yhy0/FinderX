import Darwin
import Foundation
import XCTest
@testable import FinderX

final class SystemMaintenanceSafetyTests: XCTestCase {
    private let corrupt = MaintenanceProcessResult(exitCode: 1, output: "Unexpected character x at line 1", completion: .exited)
    private let good = MaintenanceProcessResult(exitCode: 0, output: "OK", completion: .exited)
    private func fixture(_ use: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-MaintenanceTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try use(root)
    }
    private func write(_ name: String, to root: URL, data: Data = Data("<?xml version=\"1.0\"?><plist version=\"1.0\"><dict><key>broken</key></plist>".utf8)) throws -> URL {
        let url = root.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    func testProcessFailuresAndAmbiguousNonzeroAreNeverCorruptEvidence() {
        let failures: [MaintenanceProcessResult] = [
            .init(exitCode: -1, output: "Unexpected character x at line 1", completion: .timedOut),
            .init(exitCode: 1, output: "Unexpected character x at line 1", completion: .launchFailed),
            .init(exitCode: 1, output: "Unexpected character x at line 1", completion: .signalled),
            .init(exitCode: 1, output: "Operation not permitted; malformed", completion: .exited),
            .init(exitCode: 1, output: "Permission denied", completion: .exited),
            .init(exitCode: 1, output: "Could not open file", completion: .exited),
            .init(exitCode: 1, output: "Unknown diagnostic", completion: .exited),
            .init(exitCode: 2, output: "Unexpected character x at line 1", completion: .exited)
        ]
        for failure in failures { XCTAssertFalse(SystemMaintenanceService.hasExplicitPlistParseError(failure)) }
        XCTAssertTrue(SystemMaintenanceService.hasExplicitPlistParseError(corrupt))
        XCTAssertFalse(SystemMaintenanceService.hasExplicitPlistParseError(good))
        XCTAssertFalse(SystemMaintenanceService.hasExplicitPlistParseError(.init(exitCode: 1, output: "/tmp/malformed plist.plist: unknown error", completion: .exited), path: "/tmp/malformed plist.plist"))
    }

    func testAuditRequiresTwoParsersAndNeverChangesFiles() throws {
        try fixture { root in
            let candidate = try write("com.fixture.corrupt.plist", to: root)
            let timeout = try write("com.fixture.timeout.plist", to: root)
            let permission = try write("com.fixture.permission.plist", to: root)
            let ambiguous = try write("com.fixture.unknown.plist", to: root)
            let validData = try PropertyListSerialization.data(fromPropertyList: ["answer": 42], format: .binary, options: 0)
            let valid = try write("com.fixture.valid.plist", to: root, data: validData)
            let conflict = try write("com.fixture.conflict.plist", to: root, data: validData)
            let apple = try write("com.apple.protect.plist", to: root)
            let symlink = root.appendingPathComponent("com.fixture.link.plist")
            try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: candidate)
            var linted = Set<String>()
            let result = SystemMaintenanceService.auditPlists(in: root) { url in
                linted.insert(url.lastPathComponent)
                // Directory enumeration canonicalizes /var to /private/var on macOS.
                // Use unique fixture names for fake outcomes rather than URL spelling.
                switch url.lastPathComponent {
                case timeout.lastPathComponent: return .init(exitCode: -1, output: "Timed out", completion: .timedOut)
                case permission.lastPathComponent: return .init(exitCode: 1, output: "Operation not permitted", completion: .exited)
                case ambiguous.lastPathComponent: return .init(exitCode: 1, output: "Unknown error", completion: .exited)
                case valid.lastPathComponent: return good
                default: return corrupt
                }
            }
            XCTAssertEqual(result.plistCandidates.map { $0.url.lastPathComponent }, [candidate.lastPathComponent])
            XCTAssertEqual(result.outcome, .partial)
            XCTAssertFalse(linted.contains(apple.lastPathComponent))
            XCTAssertFalse(linted.contains(symlink.lastPathComponent))
            for url in [candidate, timeout, permission, ambiguous, valid, conflict, apple, symlink] {
                XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
            }
        }
    }

    func testConfirmedSelectionRefusesChangedAndRepairedFilesAndFailures() throws {
        try fixture { root in
            let keep = try write("com.fixture.keep.plist", to: root)
            let edit = try write("com.fixture.edit.plist", to: root)
            let timeout = try write("com.fixture.timeout.plist", to: root)
            let approved = try write("com.fixture.approved.plist", to: root)
            let running = try write("com.fixture.running.plist", to: root)
            let report = SystemMaintenanceService.auditPlists(in: root) { _ in corrupt }
            XCTAssertEqual(report.plistCandidates.count, 5)
            let selected = report.plistCandidates.filter { $0.url.lastPathComponent != keep.lastPathComponent }
            var moved: [URL] = []
            let no = SystemMaintenanceService.repairConfirmedPlists(selected, in: root, runner: { _ in corrupt }, trash: { url, _, _ in moved.append(url) }, explicitlyConfirmed: false)
            XCTAssertEqual(no.outcome, .skipped); XCTAssertTrue(moved.isEmpty)
            try Data("changed since audit".utf8).write(to: edit)
            let result = SystemMaintenanceService.repairConfirmedPlists(selected, in: root,
                runner: { url in url.lastPathComponent == timeout.lastPathComponent ? .init(exitCode: -1, output: "Timed out", completion: .timedOut) : corrupt },
                isRunningApp: { $0.lastPathComponent == running.lastPathComponent }, trash: { url, _, _ in moved.append(url) }, explicitlyConfirmed: true)
            XCTAssertEqual(moved.map(\.lastPathComponent), [approved.lastPathComponent])
            XCTAssertEqual(result.outcome, .partial)
            XCTAssertTrue(FileManager.default.fileExists(atPath: keep.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: edit.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: timeout.path))
        }
    }

    func testPrivateStagePublishesOnlyMatchingFileAndRestoresOnFailure() throws {
        try fixture { root in
            let original = try write("com.fixture.original.plist", to: root)
            let stamp = try XCTUnwrap(MaintenanceFileStamp.read(original, kind: S_IFREG))
            let bytes = try Data(contentsOf: original)
            let fakeTrash = root.appendingPathComponent("fake-trash")
            try FileManager.default.createDirectory(at: fakeTrash, withIntermediateDirectories: false)
            // No-op publisher must be treated as failure and restored.
            XCTAssertThrowsError(try SystemMaintenanceService.stageConfirmedPreference(original, stamp: stamp, publish: { _ in }))
            XCTAssertEqual(try Data(contentsOf: original), bytes)
            let latest = try XCTUnwrap(MaintenanceFileStamp.read(original, kind: S_IFREG))
            try SystemMaintenanceService.stageConfirmedPreference(original, stamp: latest) { staged in
                XCTAssertEqual(staged.lastPathComponent, original.lastPathComponent)
                try FileManager.default.moveItem(at: staged, to: fakeTrash.appendingPathComponent(staged.lastPathComponent))
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: original.path))
            XCTAssertEqual(try Data(contentsOf: fakeTrash.appendingPathComponent(original.lastPathComponent)),bytes)
            XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix(".finderx-plist-review-") })
        }
    }

    func testPrivateStageDoesNotPublishRacedReplacement() throws {
        try fixture { root in
            let original = try write("com.fixture.race.plist", to: root)
            let old = try XCTUnwrap(MaintenanceFileStamp.read(original, kind: S_IFREG))
            let replacement = Data("replacement must survive".utf8)
            try replacement.write(to: original, options: .atomic)
            var called = false
            XCTAssertThrowsError(try SystemMaintenanceService.stageConfirmedPreference(original, stamp: old) { _ in called = true })
            XCTAssertFalse(called)
            XCTAssertEqual(try Data(contentsOf: original),replacement)
        }
    }
}

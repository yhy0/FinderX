import Foundation
import XCTest
@testable import FinderX

final class DirectorySpaceScannerTests: XCTestCase {
    func testRecursionRanksDirectChildrenAndFindsOnlyEvidenceBackedCandidates() throws {
        try withFixture { root in
            let downloads = root.appendingPathComponent("Downloads", isDirectory: true)
            let project = root.appendingPathComponent("Swift Project", isDirectory: true)
            let output = project.appendingPathComponent(".build", isDirectory: true)
            let archivalFolder = root.appendingPathComponent("Archive/target", isDirectory: true)
            for directory in [downloads, output, archivalFolder] {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            try file(at: project.appendingPathComponent("Package.swift"), bytes: 1024)
            let old = downloads.appendingPathComponent("old.dmg")
            let recent = downloads.appendingPathComponent("today.dmg")
            let dependency = output.appendingPathComponent("output.o")
            let archive = archivalFolder.appendingPathComponent("important-backup.bin")
            try file(at: old, bytes: 72 * 1024, age: 100)
            try file(at: recent, bytes: 4 * 1024)
            try file(at: dependency, bytes: 20 * 1024)
            try file(at: archive, bytes: 12 * 1024, age: 120)
            let link = root.appendingPathComponent("link")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: downloads)

            let report = DirectorySpaceScanner.scan(root, downloads: downloads)
            XCTAssertEqual(report.state, .complete)
            XCTAssertEqual(report.files, 5)
            let rank = report.ranking(.children).entries
            XCTAssertEqual(rank.map(\.url.lastPathComponent), ["Downloads", "Swift Project", "Archive"])
            XCTAssertEqual(rank.compactMap(\.bytes).reduce(0, +), report.bytes)
            XCTAssertEqual(report.ranking(.largeFiles).entries.first?.url.lastPathComponent, old.lastPathComponent)
            XCTAssertEqual(report.ranking(.oldDownloads).entries.map(\.url.lastPathComponent), ["old.dmg"])
            XCTAssertEqual(report.ranking(.installers).entries.map(\.url.lastPathComponent), ["old.dmg"])
            XCTAssertEqual(report.ranking(.buildProducts).entries.map(\.url.lastPathComponent), [".build"])
            XCTAssertNotNil(report.ranking(.oldDownloads).entries.first?.availableItem)
        }
    }

    func testBoundedAndUnreadableScansReportIncompleteMeasurements() throws {
        try withFixture { root in
            let directory = root.appendingPathComponent("blocked", isDirectory: true)
            let fileURL = root.appendingPathComponent("readable.txt")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            try file(at: directory.appendingPathComponent("secret.txt"), bytes: 4096)
            try file(at: fileURL, bytes: 8192)
            let limited = DirectorySpaceScanner.scan(root, entryLimit: 1)
            XCTAssertEqual(limited.state, .partial)
            XCTAssertEqual(DirectorySpaceScanner.scan(fileURL).state, .unavailable)
            let missing = root.appendingPathComponent("missing", isDirectory: true)
            XCTAssertEqual(DirectorySpaceScanner.scan(missing).state, .unavailable)

            if getuid() != 0 {
                try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: directory.path)
                defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) }
                let report = DirectorySpaceScanner.scan(root)
                XCTAssertEqual(report.state, .partial)
                XCTAssertGreaterThan(report.errors, 0)
                XCTAssertEqual(report.files, 1)
                XCTAssertEqual(DirectorySpaceScanner.scan(directory).state, .unavailable)
            }
        }
    }

    func testRankingLimitsRowsButKeepsCountsAndRejectsReplacedFiles() throws {
        try withFixture { root in
            for index in 0..<205 {
                try file(at: root.appendingPathComponent(String(format: "item-%03d.txt", index)), bytes: 2048)
            }
            let report = DirectorySpaceScanner.scan(root)
            let ranking = report.ranking(.children)
            XCTAssertEqual(ranking.count, 205)
            XCTAssertEqual(ranking.entries.count, 200)
            let measured = try XCTUnwrap(ranking.entries.first)
            XCTAssertNotNil(measured.availableItem)
            let replacement = root.appendingPathComponent("replacement.txt")
            try file(at: replacement, bytes: 2048)
            try FileManager.default.removeItem(at: measured.url)
            try FileManager.default.moveItem(at: replacement, to: measured.url)
            XCTAssertNil(measured.availableItem)
        }
    }

    func testExpandedBuildProductsAndProjectActivityClassification() throws {
        try withFixture { root in
            let web = root.appendingPathComponent("WebApp", isDirectory: true)
            let nextDir = web.appendingPathComponent(".next", isDirectory: true)
            let py = root.appendingPathComponent("PyTool", isDirectory: true)
            let venvDir = py.appendingPathComponent(".venv", isDirectory: true)
            for dir in [nextDir, venvDir] {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            try file(at: web.appendingPathComponent("package.json"), bytes: 256, age: 1)
            try file(at: nextDir.appendingPathComponent("chunk.js"), bytes: 16 * 1024, age: 1)
            try file(at: py.appendingPathComponent("pyproject.toml"), bytes: 256, age: 45)
            try file(at: venvDir.appendingPathComponent("site.py"), bytes: 8 * 1024, age: 45)

            let report = DirectorySpaceScanner.scan(root, activeProjectDays: 14)
            let builds = report.ranking(.buildProducts).entries
            XCTAssertEqual(Set(builds.map(\.url.lastPathComponent)), [".next", ".venv"])
            XCTAssertEqual(builds.first(where: { $0.url.lastPathComponent == ".next" })?.projectActivity, .active)
            XCTAssertEqual(builds.first(where: { $0.url.lastPathComponent == ".venv" })?.projectActivity, .idle)
        }
    }

    func testRemoveTrashedPersistsAcrossLiveUpdatesAndRemovesFromAllRankings() throws {
        try withFixture { root in
            let downloads = root.appendingPathComponent("Downloads", isDirectory: true)
            try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
            let oldInstaller = downloads.appendingPathComponent("LegacyInstaller.dmg")
            let keptFile = downloads.appendingPathComponent("KeepMe.bin")
            try file(at: oldInstaller, bytes: 64 * 1024, age: 120)
            try file(at: keptFile, bytes: 16 * 1024, age: 120)

            let report = DirectorySpaceScanner.scan(root, downloads: downloads)
            let tree = try XCTUnwrap(report.treeIndex)
            XCTAssertTrue(report.ranking(.largeFiles).entries.contains(where: { $0.url.lastPathComponent == "LegacyInstaller.dmg" }))
            XCTAssertTrue(report.ranking(.oldDownloads).entries.contains(where: { $0.url.lastPathComponent == "LegacyInstaller.dmg" }))
            XCTAssertTrue(report.ranking(.installers).entries.contains(where: { $0.url.lastPathComponent == "LegacyInstaller.dmg" }))

            let preResolved = DirectorySpaceReport.canonicalRemovalPaths(for: [oldInstaller])
            try FileManager.default.removeItem(at: oldInstaller)
            tree.removeTrashed(urls: [oldInstaller], preResolvedPaths: preResolved)

            // Simulate a late live-ranking snapshot carrying stale pre-trash entries.
            tree.updateLiveRankings(
                largeFiles: report.ranking(.largeFiles).entries,
                oldDownloads: report.ranking(.oldDownloads).entries,
                installers: report.ranking(.installers).entries,
                buildProducts: report.ranking(.buildProducts).entries
            )

            let updated = try XCTUnwrap(tree.report(for: root, captureIdentity: true))
            XCTAssertFalse(updated.ranking(.largeFiles).entries.contains(where: { $0.url.lastPathComponent == "LegacyInstaller.dmg" }))
            XCTAssertFalse(updated.ranking(.oldDownloads).entries.contains(where: { $0.url.lastPathComponent == "LegacyInstaller.dmg" }))
            XCTAssertFalse(updated.ranking(.installers).entries.contains(where: { $0.url.lastPathComponent == "LegacyInstaller.dmg" }))
            XCTAssertTrue(updated.ranking(.largeFiles).entries.contains(where: { $0.url.lastPathComponent == "KeepMe.bin" }))
        }
    }

    func testDirectFilesArePreservedInRootAndSubtreeReports() throws {
        try withFixture { root in
            let sub = root.appendingPathComponent("Subfolder", isDirectory: true)
            try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
            let rootFile = root.appendingPathComponent("notes.txt")
            let subFile = sub.appendingPathComponent("video.mp4")
            try file(at: rootFile, bytes: 4096)
            try file(at: subFile, bytes: 32 * 1024)

            let report = DirectorySpaceScanner.scan(root)
            XCTAssertEqual(report.directFiles.map(\.url.lastPathComponent), ["notes.txt"])
            let tree = try XCTUnwrap(report.treeIndex)
            let subReport = try XCTUnwrap(tree.report(for: sub, captureIdentity: true))
            XCTAssertEqual(subReport.directFiles.map(\.url.lastPathComponent), ["video.mp4"])
            XCTAssertTrue(subReport.ranking(.children).entries.contains(where: { !$0.isDirectory && $0.url.lastPathComponent == "video.mp4" }))
        }
    }

    private func file(at url: URL, bytes: Int, age: Double = 0) throws {
        try Data(repeating: 51, count: bytes).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age * 86_400)], ofItemAtPath: url.path)
    }

    private func withFixture(_ action: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try action(root)
    }
    func testDetailedAnalysisExcludesOnlyRealTrashRootsAndNeverCountsTheirContents() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderXTrashScope-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = [".Trash/old.zip", ".Trashes/501/old.dmg", "ordinary/Trash/keep.zip", "ordinary/.Trash/keep.dmg", "ordinary/.Trashes/also-keep.bin"]
        for name in paths {
            let file = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 5, count: 8192).write(to: file)
        }
        let policy = SpaceAnalysisTrashExclusion(home: root, volume: root)
        let report = DirectorySpaceScanner.scan(root, trashExclusion: policy)
        XCTAssertTrue(report.excludedTrash)
        XCTAssertEqual(report.files, 3)
        XCTAssertEqual(Set(report.ranking(.largeFiles).entries.map { $0.url.lastPathComponent }), Set(["keep.zip", "keep.dmg", "also-keep.bin"]))
        XCTAssertFalse(report.ranking(.children).entries.contains { [".Trash", ".Trashes"].contains($0.url.lastPathComponent) })
        XCTAssertNil(report.treeIndex?.report(for: root.appendingPathComponent(".Trash")))
        let inside = DirectorySpaceScanner.scan(root.appendingPathComponent(".Trashes/501"), trashExclusion: policy)
        XCTAssertEqual(inside.state, .unavailable)
        XCTAssertEqual(inside.files, 0)
        // Folder-size-only calculations still mean actual directory contents;
        // detailed Space Analysis's excluded total is never seeded as exact.
        let size = DirectorySpaceScanner.scan(root, detailed: false, trashExclusion: policy)
        XCTAssertEqual(size.files, 5)
    }

}


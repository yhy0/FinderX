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


    func testCompactIndexBudgetOmitsNoDirectorySilentlyOnCachedDrill() throws {
        try withFixture { root in
            // User's symptom: an exactly measured hidden folder, but after
            // the parent scan ran out of tree slots, only .DS_Store appeared.
            let local = root.appendingPathComponent(".local", isDirectory: true)
            let share = local.appendingPathComponent("share", isDirectory: true)
            let bin = local.appendingPathComponent("bin", isDirectory: true)
            for dir in [share, bin] {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            try file(at: share.appendingPathComponent("big.bin"), bytes: 128 * 1024)
            try file(at: bin.appendingPathComponent("tool"), bytes: 32 * 1024)
            try file(at: local.appendingPathComponent(".DS_Store"), bytes: 4096)
            let parent = DirectorySpaceScanner.scan(root, indexNodeLimit: 2, indexShallowReserve: 1)
            XCTAssertEqual(parent.state, .complete)
            let localEntry = try XCTUnwrap(parent.ranking(.children).entries.first)
            XCTAssertEqual(localEntry.url.lastPathComponent, ".local")
            XCTAssertEqual(localEntry.bytes, parent.bytes)
            XCTAssertGreaterThan(parent.bytes, 128 * 1024)
            let tree = try XCTUnwrap(parent.treeIndex)
            XCTAssertNil(tree.report(for: local), "Accurate aggregate is NOT a complete direct-child list")
            // The ordinary scoped scan fallback immediately recovers every
            // direct folder and the same total without a full parent rescan.
            let scoped = DirectorySpaceScanner.scan(local)
            XCTAssertEqual(scoped.bytes, parent.bytes)
            XCTAssertEqual(scoped.files, parent.files)
            XCTAssertEqual(Set(scoped.ranking(.children).entries.map(\.url.lastPathComponent)), Set(["share", "bin", ".DS_Store"]))
            let drilled = try XCTUnwrap(scoped.treeIndex?.report(for: local))
            XCTAssertTrue(drilled.ranking(.children).entries.contains { $0.url.lastPathComponent == "share" && $0.isDirectory })
            XCTAssertEqual(drilled.ranking(.children).entries.compactMap(\.bytes).reduce(0,+), scoped.bytes)
        }
    }

    func testRootIndexCapRetainsOriginalCompletePrimaryRanking() throws {
        try withFixture { root in
            for (name, size) in [("first", 8), ("second", 16), ("third", 32)] {
                let directory = root.appendingPathComponent(name)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try file(at: directory.appendingPathComponent("payload"), bytes: size * 1024)
            }
            let report = DirectorySpaceScanner.scan(root, indexNodeLimit: 1, indexShallowReserve: 0)
            XCTAssertEqual(report.state, .complete)
            XCTAssertEqual(report.files, 3)
            XCTAssertEqual(report.ranking(.children).count, 3)
            XCTAssertEqual(report.ranking(.children).entries.compactMap(\.bytes).reduce(0,+), report.bytes)
            XCTAssertNil(report.treeIndex?.report(for: root),
                         "Root cached report must decline; original primary report is the full fallback")
        }
    }

    func testIncompleteEnumerationDoesNotFinalizeUnvisitedCachedChildrenAsComplete() throws {
        try withFixture { root in
            let nested = root.appendingPathComponent("branch/nested", isDirectory: true)
            try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
            try file(at: nested.appendingPathComponent("payload.bin"), bytes: 64 * 1024)
            // root's branch and branch's nested directory are indexed, then
            // the entry limit interrupts enumeration before the payload.
            let partial = DirectorySpaceScanner.scan(root, entryLimit: 3)
            XCTAssertEqual(partial.state, .partial)
            let report = try XCTUnwrap(partial.treeIndex?.report(for: nested))
            XCTAssertEqual(report.state, .partial, "Finalizing an entry-limited scan must not imply subtree completion")
            let resumed = DirectorySpaceScanner.scan(nested)
            XCTAssertEqual(resumed.state, .complete)
            XCTAssertEqual(resumed.files, 1)
            XCTAssertGreaterThan(resumed.bytes, 0)
        }
    }

    func testDeepBranchCannotConsumeReservedShallowSiblingSlots() throws {
        try withFixture { root in
            let first = root.appendingPathComponent("first/child", isDirectory: true)
            let later = root.appendingPathComponent("later/visible", isDirectory: true)
            for dir in [first.appendingPathComponent("deep"), later] {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            let canonical = root.resolvingSymlinksInPath().standardizedFileURL
            let tree = SpaceSubtreeIndex(rootPath: canonical.path, maximumNodes: 6, shallowReserve: 2)
            let rootChildren = ["first","later"].map { name in
                (path: canonical.appendingPathComponent(name).path, name: name, isPackage: false, modifiedSec: Int64(0))
            }
            let ids = tree.registerRoot(modifiedSec: 0, childDirs: rootChildren, bytes: 0, files: 0, errors: 0, excludedVolumes: 0)
            let early = try XCTUnwrap(tree.addChildNode(parentIndex: ids[0], path: first.path,
                name: "child", isPackage: false, modifiedSec: 0, depth: 2))
            XCTAssertNil(tree.addChildNode(parentIndex: early, path: first.appendingPathComponent("deep").path,
                name: "deep", isPackage: false, modifiedSec: 0, depth: 3))
            XCTAssertNotNil(tree.addChildNode(parentIndex: ids[1], path: later.path,
                name: "visible", isPackage: false, modifiedSec: 0, depth: 2))
            tree.finalize(rootState: .complete, largeFiles: [], oldDownloads: [], installers: [], buildProducts: [])
            XCTAssertNil(tree.report(for: first), "The actual depth-limited branch must fall back")
            let sibling = try XCTUnwrap(tree.report(for: later.deletingLastPathComponent()))
            XCTAssertEqual(sibling.ranking(.children).entries.map(\.url.lastPathComponent), ["visible"])
        }
    }

    func testDepthLimitAndPackageGranularityDoNotFakeCompleteDrill() throws {
        try withFixture { root in
            var parent = root
            var boundary: URL?
            for level in 1...12 {
                parent = parent.appendingPathComponent("dir-\(level)", isDirectory: true)
                if level == SpaceSubtreeIndex.maxIndexedDepth { boundary = parent }
            }
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            try file(at: parent.appendingPathComponent("payload.bin"), bytes: 32 * 1024)
            let container = root.appendingPathComponent("apps")
            let package = container.appendingPathComponent("Example.app")
            let packageContents = package.appendingPathComponent("Contents", isDirectory: true)
            try FileManager.default.createDirectory(at: packageContents, withIntermediateDirectories: true)
            try file(at: packageContents.appendingPathComponent("binary"), bytes: 48 * 1024)
            let report = DirectorySpaceScanner.scan(root)
            let tree = try XCTUnwrap(report.treeIndex)
            let boundaryURL = try XCTUnwrap(boundary)
            XCTAssertNil(tree.report(for: boundaryURL))
            let visibleParent = try XCTUnwrap(tree.report(for: boundaryURL.deletingLastPathComponent()))
            XCTAssertEqual(visibleParent.ranking(.children).entries.first?.bytes, 32 * 1024)
            let appContainer = try XCTUnwrap(tree.report(for: container))
            XCTAssertTrue(appContainer.ranking(.children).entries.contains {
                $0.url.lastPathComponent == "Example.app" && $0.isPackage && $0.bytes == 48 * 1024
            })
            XCTAssertNil(tree.report(for: package), "Private package descendants are not represented")
        }
    }

    #if DEBUG
    @MainActor
    func testIndexedDrillFallbackStillStartsWithDuplicateVerificationInFlight() throws {
        try withFixture { fixture in
            let root = fixture.resolvingSymlinksInPath().standardizedFileURL
            let local = root.appendingPathComponent(".local", isDirectory: true)
            let share = local.appendingPathComponent("share", isDirectory: true)
            try FileManager.default.createDirectory(at: share, withIntermediateDirectories: true)
            try file(at: share.appendingPathComponent("big.bin"), bytes: 64 * 1024)
            try file(at: local.appendingPathComponent(".DS_Store"), bytes: 4096)
            let scanned = DirectorySpaceScanner.scan(root, indexNodeLimit: 2, indexShallowReserve: 1)
            let tree = try XCTUnwrap(scanned.treeIndex)
            let coordinator = PaneSpaceAnalysis()
            defer { coordinator.leave(local, discard: true) }
            coordinator.installCachedTreeFixture(tree, root: root, duplicateInFlight: true)
            XCTAssertTrue(coordinator.isVerifyingDuplicates)
            coordinator.open(local)
            let deadline = Date().addingTimeInterval(8)
            while (coordinator.isScanning || coordinator.isLoadingCachedReport || coordinator.scanRoot != local)
                && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
            XCTAssertEqual(coordinator.scanRoot, local, "Cached omission should trigger an actual scoped scan")
            XCTAssertFalse(coordinator.isVerifyingDuplicates, "Obsolete duplicate work must not block drill recovery")
            XCTAssertFalse(coordinator.isScanning)
            let materialized = try XCTUnwrap(coordinator.report)
            XCTAssertEqual(materialized.bytes, scanned.bytes)
            XCTAssertEqual(materialized.state, .complete)
            XCTAssertEqual(Set(materialized.ranking(.children).entries.map(\.url.lastPathComponent)), Set(["share", ".DS_Store"]))
        }
    }
    #endif

    func testLiveLocalDirectoryReadOnlyInspection() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPACE_LOCAL_READ_ONLY"] == "1" else {
            throw XCTSkip("Opt-in real metadata-only .local inspection")
        }
        let local = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local", isDirectory: true)
        guard FileManager.default.fileExists(atPath: local.path) else { throw XCTSkip("No local directory") }
        let direct = DirectorySpaceScanner.scan(local)
        XCTAssertNotEqual(direct.state, .unavailable)
        let cached = try XCTUnwrap(direct.treeIndex?.report(for: local))
        XCTAssertEqual(cached.bytes, direct.bytes)
        XCTAssertEqual(cached.files, direct.files)
        let share = try XCTUnwrap(cached.ranking(.children).entries.first(where: { $0.url.lastPathComponent == "share" }))
        XCTAssertTrue(share.isDirectory)
        XCTAssertGreaterThan(share.bytes ?? 0, 0)
        print("SPACE_LOCAL_READ_ONLY bytes=\(cached.bytes) files=\(cached.files) children=\(cached.ranking(.children).count) shareBytes=\(share.bytes ?? 0)")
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


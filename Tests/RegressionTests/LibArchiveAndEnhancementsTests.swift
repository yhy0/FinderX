import XCTest
@testable import FinderX

final class LibArchiveAndEnhancementsTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FinderX-LibArchiveTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testEncryptedZipRoundTripInspectAndPartialExtract() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let srcDir = root.appendingPathComponent("payload", isDirectory: true)
        let subDir = srcDir.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        try Data("hello secret".utf8).write(to: srcDir.appendingPathComponent("a.txt"))
        try Data("nested secret".utf8).write(to: subDir.appendingPathComponent("b.txt"))

        let archiveURL = root.appendingPathComponent("secret.zip")
        try LibArchiveEngine.createEncryptedZip(
            sources: [srcDir],
            root: root,
            explicitEntries: nil,
            archiveURL: archiveURL,
            level: .balanced,
            flags: [],
            password: "correct-password-123",
            progress: Progress(),
            onBytes: { _ in }
        )

        XCTAssertTrue(LibArchiveEngine.canRead(archiveURL))

        // Inspect with candidate password list (wrong password first, correct password second)
        let inspection = try LibArchiveEngine.inspect(
            archiveURL: archiveURL,
            candidatePasswords: ["wrong-pw", "correct-password-123"]
        )
        XCTAssertTrue(inspection.hasEncryptedEntries)
        XCTAssertEqual(inspection.matchedPassword, "correct-password-123")
        let entryPaths = Set(inspection.entries.map(\.path))
        XCTAssertTrue(entryPaths.contains("payload/a.txt"))
        XCTAssertTrue(entryPaths.contains("payload/nested/b.txt"))

        // Wrong password must fail extraction with password error
        let badExtractDir = root.appendingPathComponent("bad-out", isDirectory: true)
        try FileManager.default.createDirectory(at: badExtractDir, withIntermediateDirectories: true)
        XCTAssertThrowsError(try LibArchiveEngine.extract(
            archiveURL: archiveURL,
            to: badExtractDir,
            candidatePasswords: ["definitely-wrong"]
        )) { error in
            XCTAssertTrue(LibArchiveEngine.isPasswordError(error))
        }

        // Partial extraction with password book auto-try
        let partialOut = root.appendingPathComponent("partial-out", isDirectory: true)
        try FileManager.default.createDirectory(at: partialOut, withIntermediateDirectories: true)
        let partialResult = try LibArchiveEngine.extract(
            archiveURL: archiveURL,
            to: partialOut,
            candidatePasswords: ["wrong-1", "correct-password-123"],
            selectedEntryPaths: ["payload/nested/b.txt"]
        )
        XCTAssertEqual(partialResult.matchedPassword, "correct-password-123")
        XCTAssertFalse(FileManager.default.fileExists(atPath: partialOut.appendingPathComponent("payload/a.txt").path))
        let extractedText = try String(contentsOf: partialOut.appendingPathComponent("payload/nested/b.txt"), encoding: .utf8)
        XCTAssertEqual(extractedText, "nested secret")

        // On-demand single file drag-out extraction strips ancestor archive folders
        let draggedFile = root.appendingPathComponent("b.txt")
        let fileDragResult = try LibArchiveEngine.extractItem(
            archiveURL: archiveURL,
            entryPath: "payload/nested/b.txt",
            isDirectory: false,
            to: draggedFile,
            candidatePasswords: ["wrong-1", "correct-password-123"]
        )
        XCTAssertEqual(fileDragResult.extractedCount, 1)
        XCTAssertEqual(try String(contentsOf: draggedFile, encoding: .utf8), "nested secret")

        // On-demand subfolder drag-out extraction strips outer folder prefix
        let draggedFolder = root.appendingPathComponent("nested", isDirectory: true)
        let folderDragResult = try LibArchiveEngine.extractItem(
            archiveURL: archiveURL,
            entryPath: "payload/nested",
            isDirectory: true,
            to: draggedFolder,
            candidatePasswords: ["correct-password-123"]
        )
        XCTAssertGreaterThanOrEqual(folderDragResult.extractedCount, 1)
        XCTAssertEqual(try String(contentsOf: draggedFolder.appendingPathComponent("b.txt"), encoding: .utf8), "nested secret")

        // Open-interception policy respects previewOnOpen setting
        let archiveItem = try XCTUnwrap(FileItem(url: archiveURL))
        let previewEnabled = ArchiveSettings.defaults(for: .extract)
        XCTAssertTrue(previewEnabled.flags.includes(.previewOnOpen))
        let shouldPreviewEnabled = await MainActor.run {
            FileActions.shouldPreviewArchiveOnOpen(archiveItem, settings: previewEnabled)
        }
        XCTAssertTrue(shouldPreviewEnabled)

        var previewDisabledMutable = previewEnabled
        previewDisabledMutable.flags.set(.previewOnOpen, enabled: false)
        let previewDisabled = previewDisabledMutable
        let shouldPreviewDisabled = await MainActor.run {
            FileActions.shouldPreviewArchiveOnOpen(archiveItem, settings: previewDisabled)
        }
        XCTAssertFalse(shouldPreviewDisabled)
    }

    func testUnsafeArchivePathsAreRejected() {
        XCTAssertThrowsError(try LibArchiveEngine.validateSafeRelativePath("../escape.txt"))
        XCTAssertThrowsError(try LibArchiveEngine.validateSafeRelativePath("a/../../escape.txt"))
        XCTAssertThrowsError(try LibArchiveEngine.validateSafeRelativePath("/etc/passwd"))
        XCTAssertNoThrow(try LibArchiveEngine.validateSafeRelativePath("folder/sub/file.txt"))
    }

    func testPasswordListParsingAndCandidateOrdering() {
        let parsed = ArchivePasswords.parsePasswordList(from: "  alpha \n\nbeta\nalpha\n gamma ")
        XCTAssertEqual(parsed, ["alpha", "beta", "gamma"])

        let candidates = ArchivePasswords.candidatePasswords(
            prioritized: "manual",
            book: ["book1", "manual", "book2"],
            autoTryBook: true
        )
        XCTAssertEqual(candidates, ["manual", "book1", "book2"])

        let manualOnly = ArchivePasswords.candidatePasswords(
            prioritized: "manual",
            book: ["book1"],
            autoTryBook: false
        )
        XCTAssertEqual(manualOnly, ["manual"])
    }

    func testFolderSizeCalculatorBoundedConcurrencyAndCancelAll() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let calculator = FolderSizeCalculator(cacheLifetime: 30, maxConcurrentOperations: 2)
        XCTAssertEqual(calculator.maxConcurrentOperations, 2)

        try Data(count: 64).write(to: dir.appendingPathComponent("sample.bin"))
        let exp = expectation(description: "size calculated")
        calculator.calculateSize(for: dir) { _, bytes in
            XCTAssertEqual(bytes, 64)
            exp.fulfill()
        }
        wait(for: [exp], timeout: 5)
        XCTAssertEqual(calculator.cachedSize(for: dir), 64)

        calculator.cancelAll()
        XCTAssertNil(calculator.cachedSize(for: dir))
    }

    func testSidebarFavoritesAddRemoveAndToggle() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let suiteName = "FinderX.SidebarFavoritesTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertFalse(SidebarViewController.isFavorite(dir, defaults: defaults))
        XCTAssertTrue(SidebarViewController.toggleFavorite(dir, defaults: defaults))
        XCTAssertTrue(SidebarViewController.isFavorite(dir, defaults: defaults))
        XCTAssertFalse(SidebarViewController.toggleFavorite(dir, defaults: defaults))
        XCTAssertFalse(SidebarViewController.isFavorite(dir, defaults: defaults))
    }
}

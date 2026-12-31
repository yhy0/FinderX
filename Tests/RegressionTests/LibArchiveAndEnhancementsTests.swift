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

    func testLegacyGB18030ZipInspectExtractAndSingleItemExtract() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let gb18030Encoding = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
        )

        // Unit check for decoder helper (UTF-8 vs GB18030)
        let utf8Sample = Array("搜一搜公众号物料/测试.pdf".utf8)
        XCTAssertEqual(LibArchiveEngine.decodeArchivePathBytes(utf8Sample), "搜一搜公众号物料/测试.pdf")
        let gbkName1 = "搜一搜公众号推广物料-pdf/搜一搜示例.txt"
        let gbkName2 = "字体（编辑前请安装字体）/说明.txt"
        let gbkBytes1 = Array(try XCTUnwrap(gbkName1.data(using: gb18030Encoding)))
        let gbkBytes2 = Array(try XCTUnwrap(gbkName2.data(using: gb18030Encoding)))
        XCTAssertNil(String(bytes: gbkBytes1, encoding: .utf8))
        XCTAssertEqual(LibArchiveEngine.decodeArchivePathBytes(gbkBytes1), gbkName1)
        XCTAssertEqual(LibArchiveEngine.decodeArchivePathBytes(gbkBytes2), gbkName2)

        // Build a minimal valid ZIP (stored, general purpose bit 11 = 0) with raw GB18030 filenames
        let zipURL = root.appendingPathComponent("windows_gbk.zip")
        try makeStoredZip(
            entries: [
                (nameBytes: gbkBytes1, data: Data("hello gbk 1".utf8)),
                (nameBytes: gbkBytes2, data: Data("hello gbk 2".utf8))
            ],
            to: zipURL
        )

        // 1. Inspect should decode Chinese names cleanly without EILSEQ / mojibake
        let inspection = try LibArchiveEngine.inspect(archiveURL: zipURL)
        let inspectedPaths = Set(inspection.entries.map(\.path))
        XCTAssertEqual(inspectedPaths, [gbkName1, gbkName2])

        // 2. Full extract should write valid UTF-8 paths onto APFS
        let outDir = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let extractResult = try LibArchiveEngine.extract(archiveURL: zipURL, to: outDir)
        XCTAssertEqual(extractResult.extractedCount, 2)
        XCTAssertEqual(
            try String(contentsOf: outDir.appendingPathComponent(gbkName1), encoding: .utf8),
            "hello gbk 1"
        )
        XCTAssertEqual(
            try String(contentsOf: outDir.appendingPathComponent(gbkName2), encoding: .utf8),
            "hello gbk 2"
        )

        // 3. Single-item drag-out extract should match decoded Chinese entryPath
        let singleOut = root.appendingPathComponent("说明.txt")
        let itemResult = try LibArchiveEngine.extractItem(
            archiveURL: zipURL,
            entryPath: gbkName2,
            isDirectory: false,
            to: singleOut
        )
        XCTAssertEqual(itemResult.extractedCount, 1)
        XCTAssertEqual(try String(contentsOf: singleOut, encoding: .utf8), "hello gbk 2")
    }

    private func makeStoredZip(entries: [(nameBytes: [UInt8], data: Data)], to url: URL) throws {
        func appendLE16(_ data: inout Data, _ value: UInt16) {
            var v = value.littleEndian
            withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
        }
        func appendLE32(_ data: inout Data, _ value: UInt32) {
            var v = value.littleEndian
            withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
        }
        func crc32(_ bytes: Data) -> UInt32 {
            var crc: UInt32 = 0xFFFF_FFFF
            for b in bytes {
                crc ^= UInt32(b)
                for _ in 0..<8 {
                    crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB8_8320 : (crc >> 1)
                }
            }
            return ~crc
        }

        var archive = Data()
        var centralDir = Data()

        for entry in entries {
            let localOffset = UInt32(archive.count)
            let crc = crc32(entry.data)
            let size = UInt32(entry.data.count)
            let nameLen = UInt16(entry.nameBytes.count)

            // Local file header (flag = 0x0000: UTF-8 bit 11 intentionally unset)
            appendLE32(&archive, 0x0403_4B50)
            appendLE16(&archive, 20)
            appendLE16(&archive, 0)
            appendLE16(&archive, 0) // store
            appendLE16(&archive, 0)
            appendLE16(&archive, 0)
            appendLE32(&archive, crc)
            appendLE32(&archive, size)
            appendLE32(&archive, size)
            appendLE16(&archive, nameLen)
            appendLE16(&archive, 0)
            archive.append(contentsOf: entry.nameBytes)
            archive.append(entry.data)

            // Central directory header
            appendLE32(&centralDir, 0x0201_4B50)
            appendLE16(&centralDir, 20)
            appendLE16(&centralDir, 20)
            appendLE16(&centralDir, 0)
            appendLE16(&centralDir, 0)
            appendLE16(&centralDir, 0)
            appendLE16(&centralDir, 0)
            appendLE32(&centralDir, crc)
            appendLE32(&centralDir, size)
            appendLE32(&centralDir, size)
            appendLE16(&centralDir, nameLen)
            appendLE16(&centralDir, 0)
            appendLE16(&centralDir, 0)
            appendLE16(&centralDir, 0)
            appendLE16(&centralDir, 0)
            appendLE32(&centralDir, 0)
            appendLE32(&centralDir, localOffset)
            centralDir.append(contentsOf: entry.nameBytes)
        }

        let cdOffset = UInt32(archive.count)
        let cdSize = UInt32(centralDir.count)
        archive.append(centralDir)

        // End of central directory
        appendLE32(&archive, 0x0605_4B50)
        appendLE16(&archive, 0)
        appendLE16(&archive, 0)
        appendLE16(&archive, UInt16(entries.count))
        appendLE16(&archive, UInt16(entries.count))
        appendLE32(&archive, cdSize)
        appendLE32(&archive, cdOffset)
        appendLE16(&archive, 0)

        try archive.write(to: url)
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

    func testSidebarCloudStorageDeduplicatesSymlinksAndDisambiguatesNames() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default

        let realSynology = root.appendingPathComponent("SynologyDrive-Primary")
        let linkSynology = root.appendingPathComponent("SynologyDrive-Legacy")
        let googleDrive = root.appendingPathComponent("GoogleDrive-user@example.com")
        let icloudBackup = root.appendingPathComponent("iCloud云盘-iCloudDrive (Backup)")
        try fm.createDirectory(at: realSynology, withIntermediateDirectories: true)
        try fm.createDirectory(at: googleDrive, withIntermediateDirectories: true)
        try fm.createDirectory(at: icloudBackup, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: linkSynology, withDestinationURL: realSynology)

        let entries = SidebarViewController.resolveCloudStorageEntries(
            in: root,
            existingPaths: [],
            existingNormalizedTitles: ["icloud云盘"]
        )
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries.map(\.title), [
            "GoogleDrive",
            "SynologyDrive",
            "iCloud云盘 (iCloudDrive (Backup))"
        ])
        XCTAssertTrue(entries.contains { $0.url.lastPathComponent == "SynologyDrive-Primary" })
    }

    func testSidebarHiddenLocationsPersistence() throws {
        let suiteName = "FinderX.SidebarHiddenLocationsTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let pathKey = "/tmp/example-volume"
        XCTAssertTrue(SidebarViewController.hiddenLocationKeys(defaults: defaults).isEmpty)
        SidebarViewController.hideLocation(key: pathKey, defaults: defaults)
        SidebarViewController.hideLocation(key: SidebarViewController.hiddenAirDropKey, defaults: defaults)
        SidebarViewController.hideLocation(key: SidebarViewController.hiddenTrashKey, defaults: defaults)
        XCTAssertEqual(
            SidebarViewController.hiddenLocationKeys(defaults: defaults),
            [pathKey, SidebarViewController.hiddenAirDropKey, SidebarViewController.hiddenTrashKey]
        )
        SidebarViewController.unhideLocation(key: SidebarViewController.hiddenAirDropKey, defaults: defaults)
        XCTAssertFalse(SidebarViewController.hiddenLocationKeys(defaults: defaults).contains(SidebarViewController.hiddenAirDropKey))
        SidebarViewController.restoreAllHiddenLocations(defaults: defaults)
        XCTAssertTrue(SidebarViewController.hiddenLocationKeys(defaults: defaults).isEmpty)
    }


    func testFileItemCloudSyncStatusResolution() {
        XCTAssertEqual(FileItem.resolveCloudSyncStatus(
            isUbiquitous: false, isExcluded: false, downloadingStatus: .current,
            isDownloading: false, isUploading: false, isUploaded: true, hasError: false
        ), .none)
        XCTAssertEqual(FileItem.resolveCloudSyncStatus(
            isUbiquitous: true, isExcluded: true, downloadingStatus: .current,
            isDownloading: false, isUploading: false, isUploaded: true, hasError: false
        ), .excluded)
        XCTAssertEqual(FileItem.resolveCloudSyncStatus(
            isUbiquitous: false, isExcluded: true, downloadingStatus: nil,
            isDownloading: false, isUploading: false, isUploaded: nil, hasError: false
        ), .excluded)
        XCTAssertEqual(FileItem.resolveCloudSyncStatus(
            isUbiquitous: true, isExcluded: false, downloadingStatus: .current,
            isDownloading: false, isUploading: false, isUploaded: true, hasError: false,
            isDirectory: true, isRecursivelyDownloaded: false
        ), .cloudOnly)
        XCTAssertEqual(FileItem.resolveCloudSyncStatus(
            isUbiquitous: true, isExcluded: false, downloadingStatus: .current,
            isDownloading: false, isUploading: false, isUploaded: true, hasError: false,
            isDirectory: true, isRecursivelyDownloaded: true
        ), .synced)
        XCTAssertEqual(FileItem.resolveCloudSyncStatus(
            isUbiquitous: true, isExcluded: false, downloadingStatus: .current,
            isDownloading: false, isUploading: false, isUploaded: true, hasError: false,
            isDirectory: true, isRecursivelyDownloaded: nil
        ), .none)
        XCTAssertNotNil(CloudSyncStatus.excluded.badgeImage(pointSize: 11, isDark: false))
        XCTAssertEqual(FileItem.resolveCloudSyncStatus(
            isUbiquitous: true, isExcluded: false, downloadingStatus: .current,
            isDownloading: false, isUploading: false, isUploaded: true, hasError: false
        ), .synced)
        XCTAssertEqual(FileItem.resolveCloudSyncStatus(
            isUbiquitous: true, isExcluded: false, downloadingStatus: .notDownloaded,
            isDownloading: false, isUploading: false, isUploaded: true, hasError: false
        ), .cloudOnly)
        XCTAssertEqual(FileItem.resolveCloudSyncStatus(
            isUbiquitous: true, isExcluded: false, downloadingStatus: .current,
            isDownloading: true, isUploading: false, isUploaded: true, hasError: false
        ), .syncing)
        XCTAssertEqual(FileItem.resolveCloudSyncStatus(
            isUbiquitous: true, isExcluded: false, downloadingStatus: .current,
            isDownloading: false, isUploading: false, isUploaded: true, hasError: true
        ), .error)
        // Synced items intentionally carry no badge, keeping cloud folders uncluttered.
        XCTAssertNil(CloudSyncStatus.synced.badgeImage(pointSize: 11, isDark: false))
        XCTAssertFalse(CloudSyncStatus.synced.showsBadge)
        XCTAssertNotNil(CloudSyncStatus.cloudOnly.badgeImage(pointSize: 18, isDark: true))
    }

    @MainActor
    func testRemoteDetectionAndDirectoryContentsHotCache() throws {
        XCTAssertFalse(NetworkServerService.isRemoteVolume(URL(fileURLWithPath: "/")))
        let home = FileManager.default.homeDirectoryForCurrentUser
        XCTAssertTrue(NetworkServerService.isCloudManagedPath(home.appendingPathComponent("Library/CloudStorage/TestDrive")))
        XCTAssertTrue(NetworkServerService.isCloudManagedPath(home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")))
        XCTAssertFalse(NetworkServerService.isCloudManagedPath(home.appendingPathComponent("Downloads")))

        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        var readCount = 0
        let store = DirectoryContents(read: { _ in
            readCount += 1
            return []
        }, observeDisk: false)

        let firstExp = expectation(description: "first read")
        let token1 = store.observe(dir) { snapshot in
            if case .success = snapshot { firstExp.fulfill() }
        }
        wait(for: [firstExp], timeout: 2.0)
        store.removeObserver(token1, from: dir)
        XCTAssertEqual(readCount, 1)

        let secondExp = expectation(description: "cached read")
        let token2 = store.observe(dir) { snapshot in
            if case .success = snapshot { secondExp.fulfill() }
        }
        wait(for: [secondExp], timeout: 0.5)
        store.removeObserver(token2, from: dir)
        XCTAssertEqual(readCount, 1)
    }
}

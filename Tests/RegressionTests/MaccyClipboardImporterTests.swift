import AppKit
import SQLite3
import XCTest
@testable import FinderX

final class MaccyClipboardImporterTests: XCTestCase {
    private var root: URL!
    private var maccyDir: URL!
    private var dbURL: URL!
    private var database: ClipboardDatabase!
    private let baseDate = Date(timeIntervalSince1970: 1_710_000_000)

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("MaccyClipboardImporterTests-\(UUID().uuidString)", isDirectory: true)
        maccyDir = root.appendingPathComponent("Maccy", isDirectory: true)
        try FileManager.default.createDirectory(at: maccyDir, withIntermediateDirectories: true)
        dbURL = maccyDir.appendingPathComponent("Storage.sqlite")
        database = ClipboardDatabase(storageDirectory: root.appendingPathComponent("FinderX", isDirectory: true))

        try sql("""
            CREATE TABLE ZHISTORYITEM(
                Z_PK INTEGER PRIMARY KEY,
                ZAPPLICATION VARCHAR,
                ZFIRSTCOPIEDAT TIMESTAMP,
                ZLASTCOPIEDAT TIMESTAMP,
                ZNUMBEROFCOPIES INTEGER,
                ZPIN VARCHAR,
                ZTITLE VARCHAR
            );
            CREATE TABLE ZHISTORYITEMCONTENT(
                Z_PK INTEGER PRIMARY KEY,
                ZITEM INTEGER,
                ZTYPE VARCHAR,
                ZVALUE BLOB
            );
            """)
    }

    override func tearDownWithError() throws {
        database = nil
        if let root { try? FileManager.default.removeItem(at: root) }
        try super.tearDownWithError()
    }

    private enum Bind {
        case blob(Data), int(Int64), double(Double), text(String), null
    }

    private func sql(_ statement: String, _ values: [Bind] = []) throws {
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK else {
            if let db { sqlite3_close(db) }
            throw NSError(domain: "maccy-fixture", code: 1)
        }
        defer { sqlite3_close(db) }
        if values.isEmpty {
            guard sqlite3_exec(db, statement, nil, nil, nil) == SQLITE_OK else {
                throw NSError(domain: "maccy-fixture", code: 2, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
            }
            return
        }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, statement, -1, &stmt, nil) == SQLITE_OK else {
            throw NSError(domain: "maccy-fixture", code: 3, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (idx, val) in values.enumerated() {
            let i = Int32(idx + 1)
            switch val {
            case .blob(let d):
                _ = d.withUnsafeBytes { sqlite3_bind_blob(stmt, i, $0.baseAddress, Int32(d.count), transient) }
            case .int(let n): sqlite3_bind_int64(stmt, i, n)
            case .double(let d): sqlite3_bind_double(stmt, i, d)
            case .text(let s): sqlite3_bind_text(stmt, i, s, -1, transient)
            case .null: sqlite3_bind_null(stmt, i)
            }
        }
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw NSError(domain: "maccy-fixture", code: 4, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
    }

    private func makeTinyPNG() throws -> Data {
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.setColor(.systemBlue, atX: 0, y: 0)
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    func testImportsTextImageFilePinnedAndSkipsOrphanedRows() throws {
        let pngData = try makeTinyPNG()
        let sampleFile = root.appendingPathComponent("note.txt")
        try Data("hello file".utf8).write(to: sampleFile)

        // Item 1: pinned text with title & Core Data timestamp
        let ts1 = baseDate.timeIntervalSinceReferenceDate
        try sql("INSERT INTO ZHISTORYITEM VALUES (1, 'com.apple.Notes', ?, ?, 2, 'a', 'Pinned Snippet')", [.double(ts1), .double(ts1)])
        try sql("INSERT INTO ZHISTORYITEMCONTENT VALUES (10, 1, 'public.utf8-plain-text', ?)", [.blob(Data("Hello from Maccy".utf8))])

        // Item 2: PNG image
        let ts2 = baseDate.addingTimeInterval(60).timeIntervalSinceReferenceDate
        try sql("INSERT INTO ZHISTORYITEM VALUES (2, 'com.apple.Preview', ?, ?, 1, NULL, 'Screenshot')", [.double(ts2), .double(ts2)])
        try sql("INSERT INTO ZHISTORYITEMCONTENT VALUES (11, 2, 'public.png', ?)", [.blob(pngData)])

        // Item 3: file URL
        let ts3 = baseDate.addingTimeInterval(120).timeIntervalSinceReferenceDate
        try sql("INSERT INTO ZHISTORYITEM VALUES (3, '/System/Library/CoreServices/Finder.app', ?, ?, 1, NULL, 'note.txt')", [.double(ts3), .double(ts3)])
        try sql("INSERT INTO ZHISTORYITEMCONTENT VALUES (12, 3, 'public.file-url', ?)", [.blob(Data(sampleFile.absoluteString.utf8))])

        // Orphaned content rows (ZITEM IS NULL) — known Maccy eviction artifact; must be skipped cleanly
        try sql("INSERT INTO ZHISTORYITEMCONTENT VALUES (99, NULL, 'public.utf8-plain-text', ?)", [.blob(Data("Orphaned text must not appear".utf8))])
        try sql("INSERT INTO ZHISTORYITEMCONTENT VALUES (100, NULL, 'public.png', ?)", [.blob(pngData)])

        let importer = MaccyClipboardImporter(sourceURL: dbURL, database: database, options: PasteImportOptions())
        let report = try importer.run(dryRun: false)

        XCTAssertEqual(report.total, 3)
        XCTAssertEqual(report.imported, 3)
        XCTAssertEqual(report.pinned, 1)
        XCTAssertEqual(report.titled, 3)
        XCTAssertEqual(report.kinds[ClipboardContentKind.text.rawValue], 1)
        XCTAssertEqual(report.kinds[ClipboardContentKind.image.rawValue], 1)
        XCTAssertEqual(report.kinds[ClipboardContentKind.file.rawValue], 1)

        let items = database.fetchItems(limit: 10)
        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(database.countItems(search: "Orphaned text"), 0)

        let pinnedItem = try XCTUnwrap(items.first(where: { $0.inlineText == "Hello from Maccy" }))
        XCTAssertTrue(pinnedItem.isPinned)
        XCTAssertEqual(pinnedItem.customTitle, "Pinned Snippet")
        XCTAssertEqual(pinnedItem.sourceBundleID, "com.apple.Notes")
        XCTAssertEqual(pinnedItem.createdAt.timeIntervalSince1970, baseDate.timeIntervalSince1970, accuracy: 0.01)
    }

    func testSkipsSecretsAndIgnoredApps() throws {
        let ts = baseDate.timeIntervalSinceReferenceDate
        // 1. Concealed secret
        try sql("INSERT INTO ZHISTORYITEM VALUES (1, 'com.apple.Safari', ?, ?, 1, NULL, 'Secret')", [.double(ts), .double(ts)])
        try sql("INSERT INTO ZHISTORYITEMCONTENT VALUES (1, 1, 'org.nspasteboard.ConcealedType', NULL)")
        try sql("INSERT INTO ZHISTORYITEMCONTENT VALUES (2, 1, 'public.utf8-plain-text', ?)", [.blob(Data("s3cr3t!".utf8))])

        // 2. Built-in password manager
        try sql("INSERT INTO ZHISTORYITEM VALUES (2, 'com.1password.1password', ?, ?, 1, NULL, '1P')", [.double(ts + 10), .double(ts + 10)])
        try sql("INSERT INTO ZHISTORYITEMCONTENT VALUES (3, 2, 'public.utf8-plain-text', ?)", [.blob(Data("vault-pass".utf8))])

        // 3. User-ignored app
        try sql("INSERT INTO ZHISTORYITEM VALUES (3, 'com.test.ignored', ?, ?, 1, NULL, 'Ignored')", [.double(ts + 20), .double(ts + 20)])
        try sql("INSERT INTO ZHISTORYITEMCONTENT VALUES (4, 3, 'public.utf8-plain-text', ?)", [.blob(Data("ignored-copy".utf8))])

        // 4. Normal item
        try sql("INSERT INTO ZHISTORYITEM VALUES (4, 'com.apple.Notes', ?, ?, 1, NULL, 'OK')", [.double(ts + 30), .double(ts + 30)])
        try sql("INSERT INTO ZHISTORYITEMCONTENT VALUES (5, 4, 'public.utf8-plain-text', ?)", [.blob(Data("normal-copy".utf8))])

        let options = PasteImportOptions(
            ignoredApps: [ClipboardIgnoredApp(name: "Ignored", bundleIdentifier: "com.test.ignored", path: "/Applications/Ignored.app")],
            ignoreSensitive: true,
            ignoreEphemeral: true
        )
        let report = try MaccyClipboardImporter(sourceURL: dbURL, database: database, options: options).run(dryRun: false)

        XCTAssertEqual(report.total, 4)
        XCTAssertEqual(report.imported, 1)
        XCTAssertEqual(report.skippedSecret, 2)
        XCTAssertEqual(report.skippedIgnoredApp, 1)
        XCTAssertEqual(database.countItems(), 1)
    }

    func testDryRunWritesNothingAndReimportIsIdempotent() throws {
        let ts = baseDate.timeIntervalSinceReferenceDate
        try sql("INSERT INTO ZHISTORYITEM VALUES (1, 'com.apple.Notes', ?, ?, 1, 'b', 'Alpha')", [.double(ts), .double(ts)])
        try sql("INSERT INTO ZHISTORYITEMCONTENT VALUES (1, 1, 'public.utf8-plain-text', ?)", [.blob(Data("idempotent text".utf8))])

        let importer = MaccyClipboardImporter(sourceURL: dbURL, database: database, options: PasteImportOptions())
        let preview = try importer.run(dryRun: true)
        XCTAssertEqual(preview.imported, 1)
        XCTAssertEqual(preview.pinned, 1)
        XCTAssertEqual(database.countItems(), 0)

        let first = try importer.run(dryRun: false)
        XCTAssertEqual(first.imported, 1)
        XCTAssertEqual(database.countItems(), 1)

        let second = try importer.run(dryRun: false)
        XCTAssertEqual(second.imported, 0)
        XCTAssertEqual(second.alreadyPresent, 1)
        XCTAssertEqual(database.countItems(), 1)
    }

    func testLocateResolveWALAndInvalidDatabaseErrors() throws {
        let home = root.appendingPathComponent("home", isDirectory: true)
        XCTAssertNil(MaccyClipboardImporter.locate(home: home))

        let nonSandbox = home.appendingPathComponent("Library/Application Support/Maccy/Storage.sqlite")
        try FileManager.default.createDirectory(at: nonSandbox.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: dbURL, to: nonSandbox)
        XCTAssertEqual(MaccyClipboardImporter.locate(home: home)?.standardizedFileURL, nonSandbox.standardizedFileURL)
        XCTAssertEqual(try MaccyClipboardImporter.resolve(nonSandbox.deletingLastPathComponent()).standardizedFileURL, nonSandbox.standardizedFileURL)

        let sandbox = home.appendingPathComponent("Library/Containers/org.p0deje.Maccy/Data/Library/Application Support/Maccy/Storage.sqlite")
        try FileManager.default.createDirectory(at: sandbox.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: dbURL, to: sandbox)
        XCTAssertEqual(MaccyClipboardImporter.locate(home: home)?.standardizedFileURL, sandbox.standardizedFileURL)

        // Invalid database error
        let bad = root.appendingPathComponent("bad.sqlite")
        try Data("not sqlite".utf8).write(to: bad)
        XCTAssertThrowsError(try MaccyClipboardImporter(sourceURL: bad, database: database, options: PasteImportOptions()).run(dryRun: true)) { err in
            XCTAssertEqual(err as? PasteImportError, .invalidDatabase)
        }

        // Missing folder error
        XCTAssertThrowsError(try MaccyClipboardImporter.resolve(root.appendingPathComponent("missing"))) { err in
            XCTAssertEqual(err as? PasteImportError, .notFound)
        }
    }
}

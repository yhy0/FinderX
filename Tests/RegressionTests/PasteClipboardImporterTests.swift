import AppKit
import SQLite3
import XCTest
@testable import FinderX

final class PasteClipboardImporterTests: XCTestCase {
    private var root: URL!
    private var library: URL!
    private var database: ClipboardDatabase!
    private var nextKey: Int64 = 1
    private let date = Date(timeIntervalSince1970: 1_650_000_000)

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PasteClipboardImporterTests-\(UUID().uuidString)", isDirectory: true)
        library = root.appendingPathComponent("Paste", isDirectory: true)
        try FileManager.default.createDirectory(
            at: library.appendingPathComponent(".db_SUPPORT/_EXTERNAL_DATA", isDirectory: true),
            withIntermediateDirectories: true)
        database = ClipboardDatabase(storageDirectory: root.appendingPathComponent("FinderX", isDirectory: true))
        nextKey = 1
        try sql("""
            CREATE TABLE ZAPPLICATIONENTITY(Z_PK INTEGER PRIMARY KEY, ZBUNDLEIDENTIFIER VARCHAR, ZNAME VARCHAR, ZPATH VARCHAR);
            CREATE TABLE ZLISTENTITY(Z_PK INTEGER PRIMARY KEY, ZRAWTYPE INTEGER, ZNAME VARCHAR);
            CREATE TABLE ZITEMDATAENTITY(Z_PK INTEGER PRIMARY KEY, ZITEM INTEGER, ZRAWPASTEBOARDITEMS BLOB);
            CREATE TABLE ZITEMENTITY(Z_PK INTEGER PRIMARY KEY, ZRAWTYPE INTEGER, ZDATA INTEGER, ZLIST INTEGER,
                ZSOURCEAPPLICATION INTEGER, ZTIMESTAMP TIMESTAMP, ZTITLE VARCHAR);
            INSERT INTO ZAPPLICATIONENTITY VALUES (1, 'com.test.notes', 'Notes', NULL);
            INSERT INTO ZAPPLICATIONENTITY VALUES (2, 'com.test.ignored', 'Ignored', '/Applications/Ignored.app');
            INSERT INTO ZAPPLICATIONENTITY VALUES (3, 'com.1password.1password', '1Password', NULL);
            INSERT INTO ZLISTENTITY VALUES (1, 1, 'Clipboard');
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
        guard sqlite3_open(library.appendingPathComponent("db.sqlite").path, &db) == SQLITE_OK else {
            if let db { sqlite3_close(db) }
            throw NSError(domain: "fixture", code: 1)
        }
        defer { sqlite3_close(db) }
        if values.isEmpty {
            guard sqlite3_exec(db, statement, nil, nil, nil) == SQLITE_OK else {
                throw NSError(domain: "fixture", code: 2, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
            }
            return
        }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, statement, -1, &stmt, nil) == SQLITE_OK else {
            throw NSError(domain: "fixture", code: 3, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in values.enumerated() {
            let i = Int32(index + 1)
            switch value {
            case .blob(let data):
                _ = data.withUnsafeBytes { sqlite3_bind_blob(stmt, i, $0.baseAddress, Int32(data.count), transient) }
            case .int(let n): sqlite3_bind_int64(stmt, i, n)
            case .double(let n): sqlite3_bind_double(stmt, i, n)
            case .text(let s): sqlite3_bind_text(stmt, i, s, -1, transient)
            case .null: sqlite3_bind_null(stmt, i)
            }
        }
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw NSError(domain: "fixture", code: 4, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
    }

    private func plist(_ items: [[String: Data]]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: items.map { ["data": $0] }, format: .binary, options: 0)
    }

    private func inline(_ data: Data) -> Data { Data([1]) + data }

    private func external(_ data: Data) throws -> Data {
        let name = UUID().uuidString
        try data.write(to: library.appendingPathComponent(".db_SUPPORT/_EXTERNAL_DATA").appendingPathComponent(name))
        return Data([2]) + Data(name.utf8) + Data([0])
    }

    private func add(_ blob: Data, title: String? = nil, list: Int64? = 1, app: Int64 = 1, at: Date? = nil) throws {
        let key = nextKey
        nextKey += 1
        try sql("INSERT INTO ZITEMDATAENTITY VALUES (?, ?, ?)", [.int(key), .int(key), .blob(blob)])
        try sql("INSERT INTO ZITEMENTITY VALUES (?, 1, ?, ?, ?, ?, ?)", [
            .int(key), .int(key), list.map { .int($0) } ?? .null, .int(app),
            .double((at ?? date).timeIntervalSinceReferenceDate), title.map { .text($0) } ?? .null
        ])
    }

    private func addItems(_ items: [[String: Data]], title: String? = nil, list: Int64? = 1,
                          app: Int64 = 1, at: Date? = nil) throws {
        try add(inline(plist(items)), title: title, list: list, app: app, at: at)
    }

    private func addText(_ text: String, title: String? = nil, list: Int64? = 1,
                         app: Int64 = 1, at: Date? = nil) throws {
        try addItems([["public.utf8-plain-text": Data(text.utf8)]], title: title, list: list, app: app, at: at)
    }

    private func png(_ red: CGFloat = 1) throws -> Data {
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 3, pixelsHigh: 3,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        for y in 0..<3 {
            for x in 0..<3 {
                rep.setColor(NSColor(deviceRed: red, green: 0, blue: 0, alpha: 1), atX: x, y: y)
            }
        }
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    private func runImport(dryRun: Bool = false, source: URL? = nil,
                     options: PasteImportOptions = PasteImportOptions(),
                     cancellation: PasteImportCancellation = PasteImportCancellation(),
                     progress: @Sendable (Int, Int) -> Void = { _, _ in }) throws -> PasteImportReport {
        try PasteClipboardImporter(source: source ?? library, database: database, options: options)
            .run(dryRun: dryRun, cancellation: cancellation, progress: progress)
    }

    private func hash(_ prefix: String, _ data: Data) -> String {
        ClipboardDatabase.sha256Hex(Data(prefix.utf8) + data)
    }

    private func snapshot(_ directory: URL) throws -> [String: Data] {
        var result: [String: Data] = [:]
        let fm = FileManager.default
        guard let e = fm.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey]) else { return result }
        for case let url as URL in e {
            if (try url.resourceValues(forKeys: [.isRegularFileKey])).isRegularFile == true {
                result[String(url.path.dropFirst(directory.path.count))] = try Data(contentsOf: url)
            }
        }
        return result
    }

    func testImportsContentKindsMetadataAndNativeHashes() throws {
        let image = try png(1)
        let externalImage = try png(0.5)
        let rtf = Data(#"{\rtf1\ansi Rich content}"#.utf8)
        let existing = root.appendingPathComponent("existing document.txt")
        let second = root.appendingPathComponent("second.txt")
        try Data("one".utf8).write(to: existing)
        try Data("two".utf8).write(to: second)
        let missing = root.appendingPathComponent("missing.txt")
        let goneScreenshot = root.appendingPathComponent("gone.png")

        try addText("Hello 世界", title: "  Greeting  ", at: date)
        try addText("https://example.com/page", at: date.addingTimeInterval(1))
        try addItems([["public.rtf": rtf, "public.utf8-plain-text": Data("Rich content".utf8)]], at: date.addingTimeInterval(2))
        try addItems([["public.png": image]], at: date.addingTimeInterval(3))
        let compressed = try (plist([["public.png": externalImage]]) as NSData).compressed(using: .lzfse) as Data
        try add(external(compressed), at: date.addingTimeInterval(4))
        try addItems([
            ["public.file-url": Data(existing.absoluteString.utf8)],
            ["public.file-url": Data(second.absoluteString.utf8)]
        ], at: date.addingTimeInterval(5))
        try addItems([["public.file-url": Data(missing.absoluteString.utf8),
                       "com.apple.icns": Data([1])]], at: date.addingTimeInterval(6))
        let recovered = try png(0.2)
        try addItems([["public.file-url": Data(goneScreenshot.absoluteString.utf8),
                       "public.png": recovered]], at: date.addingTimeInterval(7))
        try addText("#FF8800", at: date.addingTimeInterval(8))

        let before = try snapshot(library)
        let report = try runImport(source: library.appendingPathComponent("db.sqlite"))
        XCTAssertEqual(report.total, 9)
        XCTAssertEqual(report.imported, 9)
        XCTAssertEqual(report.unreadable, 0)
        XCTAssertEqual(report.kinds, ["text": 1, "link": 1, "richText": 1, "image": 3, "file": 2, "color": 1])
        XCTAssertEqual(report.missingFiles, 2)
        XCTAssertEqual(report.recoveredImages, 1)
        XCTAssertEqual(try snapshot(library), before)

        let items = database.fetchItems(limit: 100)
        let byHash = Dictionary(uniqueKeysWithValues: items.map { ($0.uniqueHash, $0) })
        let text = try XCTUnwrap(byHash[hash("txt:", Data("Hello 世界".utf8))])
        XCTAssertEqual(text.kind, .text)
        XCTAssertEqual(text.inlineText, "Hello 世界")
        XCTAssertEqual(text.customTitle, "Greeting")
        XCTAssertEqual(text.sourceAppName, "Notes")
        XCTAssertEqual(text.sourceBundleID, "com.test.notes")
        XCTAssertEqual(text.createdAt.timeIntervalSince1970, date.timeIntervalSince1970, accuracy: 0.001)
        XCTAssertFalse(text.isPinned)

        XCTAssertEqual(byHash[hash("txt:", Data("https://example.com/page".utf8))]?.kind, .link)
        let rich = try XCTUnwrap(byHash[hash("rtf:", rtf)])
        XCTAssertEqual(rich.kind, .richText)
        XCTAssertEqual(rich.resolvedData(), rtf)

        for data in [image, externalImage, recovered] {
            let item = try XCTUnwrap(byHash[hash("img:", data)])
            XCTAssertEqual(item.kind, .image)
            XCTAssertEqual(item.storageKind, .file)
            XCTAssertEqual(item.resolvedData(), data)
        }
        let joined = [existing, second].map { $0.standardizedFileURL.path }.joined(separator: "\n")
        let files = try XCTUnwrap(byHash[hash("file:", Data(joined.utf8))])
        XCTAssertEqual(files.kind, .file)
        XCTAssertEqual(files.resolvedFileURLs().map(\.path), [existing, second].map { $0.standardizedFileURL.path })
        XCTAssertTrue(items.contains { $0.kind == .file && $0.inlineText == missing.standardizedFileURL.path })
    }

    func testPinboardsMergeWithExistingContentAndReimportIsIdempotent() throws {
        try sql("INSERT INTO ZLISTENTITY VALUES (2, 2, 'Work'); INSERT INTO ZLISTENTITY VALUES (3, 2, 'Home');")
        let native = ClipboardDatabase.CapturePayload(
            uniqueHash: hash("txt:", Data("shared".utf8)), kind: .text,
            pasteboardTypeRaw: NSPasteboard.PasteboardType.string.rawValue,
            rawData: Data("shared".utf8), inlineText: "shared", previewText: "shared", lineCount: 1,
            sourceAppName: "Finder X", sourceBundleID: "com.local.FinderX", sourceAppPath: "", fileExtension: "txt")
        let existing = try XCTUnwrap(database.insertCapture(native))
        let nativeDate = try XCTUnwrap(database.fetchItems().first).createdAt

        try addText("shared", title: "Shared title", list: 2)
        try addText("pinned only", list: 2, at: date.addingTimeInterval(1))
        try addText("pinned only", list: 3, at: date.addingTimeInterval(2))
        try addText("ordinary history", list: 1, at: date.addingTimeInterval(3))

        let progress = PasteTestProgress()
        let first = try runImport(progress: { done, total in progress.record(done, total) })
        XCTAssertEqual(first.imported, 2)
        XCTAssertEqual(first.alreadyPresent, 2)
        XCTAssertEqual(first.updatedExisting, 2)
        XCTAssertEqual(first.pinboardsCreated, 2)
        XCTAssertEqual(first.pinned, 3)
        XCTAssertEqual(progress.last?.0, 4)
        XCTAssertEqual(progress.last?.1, 4)

        let items = database.fetchItems()
        XCTAssertEqual(items.count, 3)
        let shared = try XCTUnwrap(items.first { $0.eventID == existing.eventID })
        XCTAssertTrue(shared.isPinned)
        XCTAssertEqual(shared.categoryTag, "Work")
        XCTAssertEqual(shared.customTitle, "Shared title")
        XCTAssertEqual(shared.createdAt, nativeDate)
        XCTAssertEqual(shared.sourceAppName, "Finder X")
        let pinned = try XCTUnwrap(items.first { $0.inlineText == "pinned only" })
        XCTAssertTrue(pinned.isPinned)
        XCTAssertEqual(pinned.categoryTag, "Work\nHome")
        let ordinary = try XCTUnwrap(items.first { $0.inlineText == "ordinary history" })
        XCTAssertFalse(ordinary.isPinned)
        XCTAssertEqual(ordinary.categoryTag, "")

        let second = try runImport()
        XCTAssertEqual(second.imported, 0)
        XCTAssertEqual(second.alreadyPresent, 4)
        XCTAssertEqual(second.updatedExisting, 0)
        XCTAssertEqual(second.pinned, 0)
        XCTAssertEqual(second.pinboardsCreated, 0)
        XCTAssertEqual(database.fetchItems(), items)

        let preview = try runImport(dryRun: true)
        XCTAssertEqual(preview.imported, 0)
        XCTAssertEqual(preview.alreadyPresent, 4)
    }

    func testSkipsSecretsAndIgnoredAppsAccordingToSettings() throws {
        try addItems([["public.utf8-plain-text": Data("concealed".utf8),
                       "org.nspasteboard.ConcealedType": Data()]])
        try addItems([["public.utf8-plain-text": Data("transient".utf8),
                       "org.nspasteboard.TransientType": Data()]])
        try addItems([["public.utf8-plain-text": Data("generated".utf8),
                       "org.nspasteboard.AutoGeneratedType": Data()]])
        try addText("password manager", app: 3)
        try addText("ignored bundle", app: 2)
        try addText("visible")

        let byBundle = PasteImportOptions(ignoredApps: [
            ClipboardIgnoredApp(name: "Ignored", bundleIdentifier: "com.test.ignored", path: "")
        ])
        let report = try runImport(dryRun: true, options: byBundle)
        XCTAssertEqual(report.skippedSecret, 4)
        XCTAssertEqual(report.skippedIgnoredApp, 1)
        XCTAssertEqual(report.imported, 1)

        let byPath = PasteImportOptions(ignoredApps: [
            ClipboardIgnoredApp(name: "Ignored", bundleIdentifier: nil, path: "/Applications/Ignored.app")
        ])
        let actual = try runImport(options: byPath)
        XCTAssertEqual(actual.skippedIgnoredApp, 1)
        XCTAssertEqual(database.fetchItems().map(\.inlineText), ["visible"])

        let relaxed = try runImport(dryRun: true, options: PasteImportOptions(ignoreSensitive: false, ignoreEphemeral: false))
        XCTAssertEqual(relaxed.skippedSecret, 0)
        XCTAssertEqual(relaxed.imported, 5)

        let sensitiveOnly = try runImport(dryRun: true, options: PasteImportOptions(ignoreSensitive: true, ignoreEphemeral: false))
        XCTAssertEqual(sensitiveOnly.skippedSecret, 2)
    }

    func testDefaultOptionsFollowCurrentAppSettings() throws {
        let defaults = UserDefaults.standard
        let domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        var overrides = original
        let ignored = [ClipboardIgnoredApp(name: "Notes", bundleIdentifier: "com.test.notes", path: "")]
        overrides[AppSettingsKey.clipboardIgnoredApps.storageKey] = try JSONEncoder().encode(ignored)
        overrides[AppSettingsKey.clipboardIgnoreSensitive.storageKey] = false
        overrides[AppSettingsKey.clipboardIgnoreEphemeral.storageKey] = true
        defaults.removeVolatileDomain(forName: domain)
        defaults.setVolatileDomain(overrides, forName: domain)
        defer {
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(original, forName: domain)
        }
        let options = PasteImportOptions.current()
        XCTAssertEqual(options.ignoredApps, ignored)
        XCTAssertFalse(options.ignoreSensitive)
        XCTAssertTrue(options.ignoreEphemeral)
        XCTAssertTrue(options.excludedTypes.contains("org.nspasteboard.TransientType"))
        XCTAssertFalse(options.excludedTypes.contains("org.nspasteboard.ConcealedType"))
    }

    func testDryRunWritesNothingAndCancellationKeepsCompletedItems() throws {
        try sql("INSERT INTO ZLISTENTITY VALUES (2, 2, 'Work');")
        try addItems([["public.png": try png()]], list: 2)
        try addText("old text", at: date.addingTimeInterval(1))
        let destination = database.storageDirectory
        let before = try snapshot(destination)
        let sourceBefore = try snapshot(library)

        let preview = try runImport(dryRun: true, options: PasteImportOptions(retentionDays: 1))
        XCTAssertEqual(preview.importable, 2)
        XCTAssertEqual(preview.pinned, 1)
        XCTAssertEqual(preview.pinboardsCreated, 1)
        XCTAssertEqual(preview.beyondRetention, 1)
        XCTAssertEqual(database.countItems(), 0)
        var afterDryRun = try snapshot(destination)
        var expectedDestination = before
        // SQLite may update read marks in its shared-memory index during a read.
        // Persistent database files, WAL, and stored attachments must remain identical.
        afterDryRun.removeValue(forKey: "/FinderX/clipboard.sqlite3-shm")
        expectedDestination.removeValue(forKey: "/FinderX/clipboard.sqlite3-shm")
        XCTAssertEqual(afterDryRun, expectedDestination)
        XCTAssertEqual(try snapshot(library), sourceBefore)

        let token = PasteImportCancellation()
        let partial = try runImport(cancellation: token, progress: { done, _ in
            if done == 1 { token.cancel() }
        })
        XCTAssertTrue(partial.cancelled)
        XCTAssertEqual(partial.imported, 1)
        XCTAssertEqual(database.countItems(), 1)
        let resumed = try runImport()
        XCTAssertEqual(resumed.imported, 1)
        XCTAssertEqual(resumed.alreadyPresent, 1)
    }

    func testAlternativeEncodingsAndUnreadableRecords() throws {
        let json: [[String: Any]] = [[
            "dataByType": ["public.utf8-plain-text": Data("json".utf8).base64EncodedString()],
            "types": ["public.utf8-plain-text"]
        ]]
        let jsonData = try JSONSerialization.data(withJSONObject: json)
        try add(inline(try (jsonData as NSData).compressed(using: .zlib) as Data))

        let archived = try NSKeyedArchiver.archivedData(
            withRootObject: [["data": ["public.utf8-plain-text": Data("archived".utf8)]]],
            requiringSecureCoding: true)
        try add(inline(archived), at: date.addingTimeInterval(1))

        let tiff = try XCTUnwrap(NSBitmapImageRep(data: try png())?.representation(using: .tiff, properties: [:]))
        try addItems([["public.tiff": tiff]], at: date.addingTimeInterval(2))

        let secretJSON: [[String: Any]] = [[
            "dataByType": ["public.utf8-plain-text": Data("hidden json".utf8).base64EncodedString()],
            "types": ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"]
        ]]
        try add(inline(try JSONSerialization.data(withJSONObject: secretJSON)))

        try add(Data([9, 0]))
        try add(Data([2]) + Data("missing".utf8) + Data([0]))
        try add(Data([2]) + Data("../outside".utf8) + Data([0]))
        try add(Data([1, 0, 0]))

        let report = try runImport()
        XCTAssertEqual(report.imported, 3)
        XCTAssertEqual(report.skippedSecret, 1)
        XCTAssertEqual(report.unreadable, 4)
        XCTAssertEqual(report.unreadableReasons, [
            "badMarker": 2, "missingExternalFile": 1, "undecodableCompression": 1
        ])
        let items = database.fetchItems()
        XCTAssertTrue(items.contains { $0.inlineText == "json" })
        XCTAssertTrue(items.contains { $0.inlineText == "archived" })
        let image = try XCTUnwrap(items.first { $0.kind == .image })
        XCTAssertEqual(image.resolvedData()?.prefix(8), Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))
    }

    func testReadsUncheckpointedWALWithoutChangingSource() throws {
        var writer: OpaquePointer?
        let path = library.appendingPathComponent("db.sqlite").path
        XCTAssertEqual(sqlite3_open(path, &writer), SQLITE_OK)
        defer { sqlite3_close(writer) }
        XCTAssertEqual(sqlite3_exec(writer, "PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0;", nil, nil, nil), SQLITE_OK)
        let hex = inline(try plist([["public.utf8-plain-text": Data("in wal".utf8)]]))
            .map { String(format: "%02x", $0) }.joined()
        let statements = """
            INSERT INTO ZITEMDATAENTITY VALUES (1, 1, X'\(hex)');
            INSERT INTO ZITEMENTITY VALUES (1, 1, 1, NULL, 1, \(date.timeIntervalSinceReferenceDate), NULL);
            """
        XCTAssertEqual(sqlite3_exec(writer, statements, nil, nil, nil), SQLITE_OK)

        let dbURL = library.appendingPathComponent("db.sqlite")
        let walURL = URL(fileURLWithPath: path + "-wal")
        let dbBefore = try Data(contentsOf: dbURL)
        let walBefore = try Data(contentsOf: walURL)
        XCTAssertFalse(walBefore.isEmpty)

        let report = try runImport()
        XCTAssertEqual(report.imported, 1)
        XCTAssertEqual(database.fetchItems().first?.inlineText, "in wal")
        XCTAssertEqual(try Data(contentsOf: dbURL), dbBefore)
        XCTAssertEqual(try Data(contentsOf: walURL), walBefore)
    }

    func testSymbolicLinkDatabasePreservesSourcePermissionsAndReadsWAL() throws {
        let fm = FileManager.default
        let source = library.appendingPathComponent("db.sqlite")
        var writer: OpaquePointer?
        XCTAssertEqual(sqlite3_open(source.path, &writer), SQLITE_OK)
        defer { sqlite3_close(writer) }
        XCTAssertEqual(sqlite3_exec(writer, "PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0;", nil, nil, nil), SQLITE_OK)

        let hex = try external(plist([["public.utf8-plain-text": Data("linked external".utf8)]]))
            .map { String(format: "%02x", $0) }.joined()
        let statements = "INSERT INTO ZITEMDATAENTITY VALUES (1, 1, X'" + hex + "');"
            + "INSERT INTO ZITEMENTITY VALUES (1, 1, 1, NULL, 1, "
            + String(date.timeIntervalSinceReferenceDate) + ", NULL);"
        XCTAssertEqual(sqlite3_exec(writer, statements, nil, nil, nil), SQLITE_OK)

        let wal = URL(fileURLWithPath: source.path + "-wal")
        for file in [source, wal] {
            try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        }
        let other = root.appendingPathComponent("Linked", isDirectory: true)
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        let link = other.appendingPathComponent("db.sqlite")
        try fm.createSymbolicLink(at: link, withDestinationURL: source)
        let beforeDB = try Data(contentsOf: source)
        let beforeWAL = try Data(contentsOf: wal)

        let preview = try runImport(dryRun: true, source: link)
        XCTAssertEqual(preview.imported, 1)
        let report = try runImport(source: link)
        XCTAssertEqual(report.imported, 1)
        XCTAssertEqual(database.fetchItems().first?.inlineText, "linked external")

        for file in [source, wal] {
            let mode = try fm.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
            XCTAssertEqual(mode?.intValue, 0o644)
        }
        XCTAssertEqual(try Data(contentsOf: source), beforeDB)
        XCTAssertEqual(try Data(contentsOf: wal), beforeWAL)
    }

    func testSchemaVariationWithReverseDataRelationship() throws {
        try addText("variant")
        try sql("""
            ALTER TABLE ZITEMENTITY DROP COLUMN ZDATA;
            ALTER TABLE ZITEMENTITY RENAME COLUMN ZTITLE TO ZNAME;
            UPDATE ZITEMENTITY SET ZNAME = 'Renamed';
            DROP TABLE ZAPPLICATIONENTITY;
            """)
        // SQLite on supported systems may not support DROP COLUMN; the assertions below
        // run only when the fixture migration above completed.
        let report = try runImport()
        XCTAssertEqual(report.imported, 1)
        let item = try XCTUnwrap(database.fetchItems().first)
        XCTAssertEqual(item.customTitle, "Renamed")
        XCTAssertEqual(item.sourceAppName, "")
    }

    func testLocationAndMissingOrInvalidDatabaseErrors() throws {
        let home = root.appendingPathComponent("home", isDirectory: true)
        XCTAssertNil(PasteClipboardImporter.locate(home: home))
        for relative in PasteClipboardImporter.knownDirectories.reversed() {
            let dir = home.appendingPathComponent(relative, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: library.appendingPathComponent("db.sqlite"),
                                             to: dir.appendingPathComponent("db.sqlite"))
            XCTAssertEqual(PasteClipboardImporter.locate(home: home)?.standardizedFileURL,
                           dir.appendingPathComponent("db.sqlite").standardizedFileURL)
            XCTAssertEqual(try PasteClipboardImporter.resolve(dir).lastPathComponent, "db.sqlite")
        }

        assertError(root.appendingPathComponent("missing"), .notFound)
        assertError(root.appendingPathComponent("FinderX"), .notFound)

        let invalid = root.appendingPathComponent("invalid.sqlite")
        try Data("not a database".utf8).write(to: invalid)
        assertError(invalid, .invalidDatabase)

        try sql("DROP TABLE ZITEMDATAENTITY;")
        assertError(library, .incompatibleSchema("ZITEMDATAENTITY"))

        try FileManager.default.removeItem(at: library.appendingPathComponent("db.sqlite"))
        assertError(library.appendingPathComponent("db.sqlite"), .notFound)
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.appendingPathComponent("db.sqlite").path))
        XCTAssertEqual(database.countItems(), 0)
    }

    private func assertError(_ source: URL, _ expected: PasteImportError,
                             file: StaticString = #filePath, line: UInt = #line) {
        for dryRun in [true, false] {
            XCTAssertThrowsError(try runImport(dryRun: dryRun, source: source), file: file, line: line) { error in
                XCTAssertEqual(error as? PasteImportError, expected, file: file, line: line)
            }
        }
    }

    func testAsyncImportRunsOffMainThread() async throws {
        try addText("background")
        let flag = PasteTestProgress()
        let importer = PasteClipboardImporter(source: library, database: database, options: PasteImportOptions())
        let report = try await importer.runAsync(dryRun: false, progress: { done, total in
            flag.record(done, total)
        })
        XCTAssertEqual(report.imported, 1)
        XCTAssertFalse(flag.ranOnMain)
    }

    @MainActor
    func testCardFooterShowsImportedPinboard() throws {
        try sql("INSERT INTO ZLISTENTITY VALUES (2, 2, 'Work');")
        try addText("tagged", list: 2)
        _ = try runImport()
        let item = try XCTUnwrap(database.fetchItems().first)
        XCTAssertEqual(PasteClipboardImporterDisplay.footer(for: item), "Work · \(item.footerSummary())")
    }

    func testSearchMatchesImportedPinboardCategoryTag() throws {
        try sql("INSERT INTO ZLISTENTITY VALUES (2, 2, 'Work Prompts');")
        try sql("INSERT INTO ZLISTENTITY VALUES (3, 2, '常用回复');")
        try addText("alpha body", list: 2)
        try addText("beta body", list: 3)
        try addText("untagged body", list: 1)

        let report = try runImport()
        XCTAssertEqual(report.imported, 3)

        let workHits = database.fetchItems(search: "work prompts")
        XCTAssertEqual(workHits.count, 1)
        XCTAssertEqual(workHits.first?.inlineText, "alpha body")
        XCTAssertEqual(database.countItems(search: "Work Prompts"), 1)

        let cjkHits = database.fetchItems(search: "常用回复")
        XCTAssertEqual(cjkHits.count, 1)
        XCTAssertEqual(cjkHits.first?.inlineText, "beta body")
        XCTAssertEqual(database.countItems(search: "常用回复"), 1)

        XCTAssertEqual(database.countItems(search: "NonExistentBoard"), 0)
    }
}

private final class PasteTestProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var value: (Int, Int)?
    private var main = false

    func record(_ done: Int, _ total: Int) {
        lock.lock()
        value = (done, total)
        if Thread.isMainThread { main = true }
        lock.unlock()
    }
    var last: (Int, Int)? { lock.lock(); defer { lock.unlock() }; return value }
    var ranOnMain: Bool { lock.lock(); defer { lock.unlock() }; return main }
}

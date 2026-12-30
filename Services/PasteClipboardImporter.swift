import AppKit
import Foundation
import ImageIO
import SQLite3

// Paste storage format and decoding adapted from skingko/PastAi (MIT).
// See the license notice at the end of this file.

struct PasteImportReport: Codable, Sendable, Equatable {
    var total = 0
    /// Newly imported items; in a dry run, the number of items that would be imported.
    var imported = 0
    var alreadyPresent = 0
    var updatedExisting = 0
    var skippedSecret = 0
    var skippedIgnoredApp = 0
    var pinboardsCreated = 0
    var pinned = 0
    var titled = 0
    var kinds: [String: Int] = [:]
    var missingFiles = 0
    var recoveredImages = 0
    var unreadable = 0
    var unreadableReasons: [String: Int] = [:]
    /// Newly imported unpinned items already older than Finder X's retention period.
    var beyondRetention = 0
    var cancelled = false

    var importable: Int { imported }
}

enum PasteImportError: Error, LocalizedError, Equatable {
    case notFound
    case inaccessible
    case invalidDatabase
    case incompatibleSchema(String)
    case sourceChanged
    case destination(String)

    var errorDescription: String? {
        switch self {
        case .notFound:
            return L("没有找到 Paste 的 db.sqlite。", "Paste's db.sqlite was not found.")
        case .inaccessible:
            return L("无法读取 Paste 数据。请在文件选择窗口中选择 Paste 的数据文件夹。", "Cannot read Paste data. Choose Paste's data folder in the file picker.")
        case .invalidDatabase:
            return L("所选文件不是有效的 Paste 数据库。", "The selected file is not a valid Paste database.")
        case .incompatibleSchema(let detail):
            return L("不支持此 Paste 数据库结构：\(detail)", "Unsupported Paste database structure: \(detail)")
        case .sourceChanged:
            return L("Paste 正在写入数据，无法取得一致的副本，请稍后重试。", "Paste is writing data and a consistent copy could not be made. Try again shortly.")
        case .destination(let detail):
            return L("无法写入 Finder X 剪贴板历史：\(detail)", "Could not write Finder X clipboard history: \(detail)")
        }
    }
}

final class PasteImportCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func cancel() { lock.lock(); value = true; lock.unlock() }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return value }
}

struct PasteImportOptions: Sendable {
    var ignoredApps: [ClipboardIgnoredApp]
    var ignoreSensitive: Bool
    var ignoreEphemeral: Bool
    var retentionDays: Int

    init(ignoredApps: [ClipboardIgnoredApp] = [], ignoreSensitive: Bool = true,
         ignoreEphemeral: Bool = true, retentionDays: Int = 0) {
        self.ignoredApps = ignoredApps
        self.ignoreSensitive = ignoreSensitive
        self.ignoreEphemeral = ignoreEphemeral
        self.retentionDays = retentionDays
    }

    static func current() -> PasteImportOptions {
        let s = AppSettings.shared
        return PasteImportOptions(ignoredApps: s.clipboardIgnoredApps,
                                  ignoreSensitive: s.clipboardIgnoreSensitive,
                                  ignoreEphemeral: s.clipboardIgnoreEphemeral,
                                  retentionDays: s.clipboardRetentionDays)
    }

    var excludedTypes: Set<String> {
        var result = Set<String>()
        if ignoreSensitive {
            result.formUnion(ClipboardMonitorService.sensitiveTypes)
            result.insert("net.antelle.keeweb")
        }
        if ignoreEphemeral {
            result.formUnion(ClipboardMonitorService.ephemeralTypes)
            result.insert("Pasteboard generator type")
        }
        return result
    }
}

enum PasteRecordError: String, Error {
    case missingData
    case empty
    case badMarker
    case missingExternalFile
    case undecodableCompression
    case unexpectedStructure
    case missingTimestamp
}

struct PasteboardImportedEntry: Equatable {
    let uti: String
    let data: Data
}

struct PasteDecodedRecord {
    var items: [[PasteboardImportedEntry]]
    var types: Set<String>
}

enum PasteRecordDecoder {
    static let imageTypes = ["public.png", "public.jpeg", "public.heic", "public.heif",
                             "org.webmproject.webp", "com.compuserve.gif", "public.tiff", "com.microsoft.bmp"]

    static func decode(_ blob: Data, externalRoot: URL) throws -> PasteDecodedRecord {
        let stored = try unwrap(blob, externalRoot: externalRoot)
        return try parse(decompress(stored))
    }

    /// Core Data prefix: 1 = inline bytes follow; 2 = NUL-terminated external filename follows.
    static func unwrap(_ blob: Data, externalRoot: URL) throws -> Data {
        guard let marker = blob.first else { throw PasteRecordError.missingData }
        if isRecord(blob) { return blob } // Unwrapped variant.
        let body = blob.dropFirst()
        switch marker {
        case 1:
            return Data(body)
        case 2:
            guard let name = String(data: Data(body.prefix { $0 != 0 }), encoding: .ascii),
                  !name.isEmpty, name != ".", name != "..",
                  !name.contains("/"), !name.contains("\\") else {
                throw PasteRecordError.badMarker
            }
            let file = externalRoot.appendingPathComponent(name)
            let resolvedRoot = externalRoot.standardizedFileURL.resolvingSymlinksInPath().path
            let resolved = file.standardizedFileURL.resolvingSymlinksInPath().path
            guard resolved.hasPrefix(resolvedRoot + "/") else { throw PasteRecordError.badMarker }
            guard let data = try? Data(contentsOf: file) else { throw PasteRecordError.missingExternalFile }
            return data
        default:
            throw PasteRecordError.badMarker
        }
    }

    static func isRecord(_ data: Data) -> Bool {
        data.starts(with: Data("bplist".utf8)) || data.starts(with: Data("<?xml".utf8))
            || data.first == UInt8(ascii: "[")
    }

    static func decompress(_ data: Data) throws -> Data {
        if isRecord(data) { return data }
        guard !data.isEmpty else { throw PasteRecordError.undecodableCompression }
        let algorithms: [NSData.CompressionAlgorithm]
        if data.starts(with: Data("bv41".utf8)) {
            algorithms = [.lz4, .lzfse]
        } else if data.starts(with: Data("bv".utf8)) {
            algorithms = [.lzfse, .lz4]
        } else {
            // Headerless raw deflate, as produced by Foundation's zlib algorithm.
            algorithms = [.zlib, .lzma]
        }
        for algorithm in algorithms {
            if let output = try? (data as NSData).decompressed(using: algorithm) as Data, isRecord(output) {
                return output
            }
        }
        throw PasteRecordError.undecodableCompression
    }

    /// Array of pasteboard items. Each item wraps a dictionary of { UTI: bytes },
    /// for example ["data": [...]] or JSON ["dataByType": [...], "types": [...]].
    static func parse(_ record: Data) throws -> PasteDecodedRecord {
        var root: Any?
        var isJSON = false
        if record.first == UInt8(ascii: "[") {
            root = try? JSONSerialization.jsonObject(with: record)
            isJSON = true
        } else {
            root = try? PropertyListSerialization.propertyList(from: record, format: nil)
        }
        if let dict = root as? [String: Any], dict["$archiver"] as? String == "NSKeyedArchiver" {
            root = try unarchive(record)
        }
        guard let array = root as? [Any] else { throw PasteRecordError.unexpectedStructure }

        var result = PasteDecodedRecord(items: [], types: [])
        for element in array {
            guard let item = element as? [String: Any] else { throw PasteRecordError.unexpectedStructure }
            var entries: [PasteboardImportedEntry] = []
            // Declared type lists can carry privacy markers without an associated payload.
            if let declared = item["types"] as? [String] {
                result.types.formUnion(declared)
            }
            for (key, value) in item {
                if let representations = value as? [String: Any] {
                    for (uti, payload) in representations {
                        result.types.insert(uti)
                        if let data = payloadData(payload, json: isJSON) {
                            entries.append(PasteboardImportedEntry(uti: uti, data: data))
                        }
                    }
                } else if isDirectRepresentation(key), let data = payloadData(value, json: isJSON) {
                    result.types.insert(key)
                    entries.append(PasteboardImportedEntry(uti: key, data: data))
                }
            }
            if !entries.isEmpty {
                result.items.append(entries.sorted { (rank($0.uti), $0.uti) < (rank($1.uti), $1.uti) })
            }
        }
        let secretMarkers = ClipboardMonitorService.sensitiveTypes.union(ClipboardMonitorService.ephemeralTypes)
            .union(["net.antelle.keeweb", "Pasteboard generator type"])
        guard !result.items.isEmpty || !result.types.isDisjoint(with: secretMarkers) else {
            throw PasteRecordError.unexpectedStructure
        }
        return result
    }

    private static func isDirectRepresentation(_ key: String) -> Bool {
        ["public.file-url", "public.utf8-plain-text", "public.rtf", "public.html",
         "public.url", "NSStringPboardType", "NSFilenamesPboardType"].contains(key)
            || imageTypes.contains(key)
            || ClipboardMonitorService.sensitiveTypes.contains(key)
            || ClipboardMonitorService.ephemeralTypes.contains(key)
    }

    private static func payloadData(_ value: Any, json: Bool) -> Data? {
        if let data = value as? Data { return data }
        if let string = value as? String {
            if json { return Data(base64Encoded: string) }
            return Data(string.utf8)
        }
        if let strings = value as? [String] {
            return try? PropertyListSerialization.data(fromPropertyList: strings, format: .binary, options: 0)
        }
        return nil
    }

    private static func rank(_ uti: String) -> Int {
        switch uti {
        case "public.file-url": return 0
        case "public.utf8-plain-text", "NSStringPboardType": return 1
        case "public.rtf": return 2
        case "public.html": return 3
        default: return imageTypes.contains(uti) ? 4 : 5
        }
    }

    /// Resolve archived Foundation collections as plain values; never instantiate archived classes.
    private static func unarchive(_ record: Data) throws -> Any {
        guard let original = try? PropertyListSerialization.propertyList(from: record, format: nil),
              let xml = try? PropertyListSerialization.data(fromPropertyList: original, format: .xml, options: 0),
              let archive = (try? PropertyListSerialization.propertyList(from: xml, format: nil)) as? [String: Any],
              let objects = archive["$objects"] as? [Any],
              let top = archive["$top"] as? [String: Any],
              let root = top["root"] else { throw PasteRecordError.unexpectedStructure }

        var budget = 200_000
        func resolve(_ value: Any, _ depth: Int) throws -> Any {
            budget -= 1
            guard depth < 64, budget > 0 else { throw PasteRecordError.unexpectedStructure }
            let object = value as AnyObject
            var keyedIndex: NSNumber?
            if !(value is String), !(value is Data), !(value is NSNumber), String(describing: object).hasPrefix("<CFKeyedArchiverUID ") {
                // Foundation preserves archived UID references even after XML conversion.
                let description = String(describing: object)
                if let range = description.range(of: "value = ") {
                    let digits = description[range.upperBound...].prefix { $0.isNumber }
                    if let index = Int(digits) { keyedIndex = NSNumber(value: index) }
                    else { throw PasteRecordError.unexpectedStructure }
                } else {
                    throw PasteRecordError.unexpectedStructure
                }
            } else if let dict = value as? [String: Any], dict.count == 1,
                      let uid = dict["CF$UID"] as? NSNumber {
                keyedIndex = uid
            }
            if let uid = keyedIndex {
                let index = uid.intValue
                guard objects.indices.contains(index) else { throw PasteRecordError.unexpectedStructure }
                let object = objects[index]
                if let s = object as? String, s == "$null" { return NSNull() }
                return try resolve(object, depth + 1)
            }
            if let dict = value as? [String: Any] {
                if let data = dict["NS.data"] { return try resolve(data, depth + 1) }
                if let s = dict["NS.string"] as? String { return s }
                if let relative = dict["NS.relative"] as? [String: Any] {
                    let rel = try resolve(relative, depth + 1) as? String ?? ""
                    if let base = dict["NS.base"], let b = try resolve(base, depth + 1) as? String,
                       let url = URL(string: rel, relativeTo: URL(string: b)) {
                        return url.absoluteString
                    }
                    return rel
                }
                if let keys = dict["NS.keys"] as? [Any], let values = dict["NS.objects"] as? [Any] {
                    guard keys.count == values.count else { throw PasteRecordError.unexpectedStructure }
                    var out: [String: Any] = [:]
                    for (k, v) in zip(keys, values) {
                        if let key = try resolve(k, depth + 1) as? String {
                            out[key] = try resolve(v, depth + 1)
                        }
                    }
                    return out
                }
                if let values = dict["NS.objects"] as? [Any] {
                    return try values.map { try resolve($0, depth + 1) }
                }
                var out: [String: Any] = [:]
                for (k, v) in dict where k != "$class" {
                    out[k] = try resolve(v, depth + 1)
                }
                return out
            }
            if let array = value as? [Any] {
                return try array.map { try resolve($0, depth + 1) }
            }
            return value
        }
        return try resolve(root, 0)
    }

}

// MARK: - Read-only snapshot

final class PasteSnapshotDB {
    private var handle: OpaquePointer?
    private let directory: URL
    let externalRoots: [URL]
    private let scopedURLs: [URL]

    enum Value {
        case null, integer(Int64), real(Double), text(String), blob(Data)

        var isNull: Bool { if case .null = self { return true }; return false }
        var int: Int64? {
            switch self {
            case .integer(let v): return v
            case .real(let v): return v.isFinite && abs(v) < 9e18 ? Int64(v) : nil
            case .text(let v): return Int64(v)
            default: return nil
            }
        }
        var double: Double? {
            switch self {
            case .integer(let v): return Double(v)
            case .real(let v): return v
            case .text(let v): return Double(v)
            default: return nil
            }
        }
        var string: String? {
            switch self {
            case .text(let v): return v
            case .blob(let d): return String(data: d, encoding: .utf8)
            default: return nil
            }
        }
        var data: Data? {
            switch self {
            case .blob(let d): return d
            case .text(let s): return Data(s.utf8)
            default: return nil
            }
        }
    }

    init(source: URL, selection: URL?, tempPrefix: String = "FinderX-PasteImport") throws {
        let fm = FileManager.default
        var scopes: [URL] = []
        for url in [selection, source, source.deletingLastPathComponent()].compactMap({ $0 }) {
            if url.startAccessingSecurityScopedResource() { scopes.append(url) }
        }
        let temp = fm.temporaryDirectory.appendingPathComponent("\(tempPrefix)-\(UUID().uuidString)", isDirectory: true)
        var opened: OpaquePointer?
        // SQLite keeps WAL and journal files beside the target of a symbolic link.
        // Snapshot regular files so modifying the private copy cannot affect Paste.
        let snapshotSource = Self.copySource(source)
        do {
            guard fm.fileExists(atPath: source.path) else { throw PasteImportError.notFound }
            try fm.createDirectory(at: temp, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            // Raw file copies avoid letting SQLite create or modify -wal/-shm files beside Paste's database.
            let suffixes = ["", "-wal", "-journal"]
            var stable = false
            for _ in 0..<4 {
                let before = Self.signature(snapshotSource)
                for suffix in suffixes {
                    let src = URL(fileURLWithPath: snapshotSource.path + suffix)
                    let dst = URL(fileURLWithPath: temp.appendingPathComponent("db.sqlite").path + suffix)
                    try? fm.removeItem(at: dst)
                    if fm.fileExists(atPath: src.path) {
                        do { try fm.copyItem(at: Self.copySource(src), to: dst) }
                        catch {
                            if suffix.isEmpty || FileManager.default.fileExists(atPath: src.path) {
                                throw PasteImportError.inaccessible
                            }
                        }
                    } else if suffix.isEmpty {
                        throw PasteImportError.notFound
                    }
                }
                if before == Self.signature(snapshotSource) { stable = true; break }
                Thread.sleep(forTimeInterval: 0.05)
            }
            guard stable else { throw PasteImportError.sourceChanged }

            let copy = temp.appendingPathComponent("db.sqlite")
            for suffix in suffixes {
                let path = copy.path + suffix
                if fm.fileExists(atPath: path) {
                    try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
                }
            }
            let header: Data
            do {
                let h = try FileHandle(forReadingFrom: copy)
                defer { try? h.close() }
                header = try h.read(upToCount: 16) ?? Data()
            } catch { throw PasteImportError.invalidDatabase }
            guard header == Data("SQLite format 3\u{0}".utf8) else { throw PasteImportError.invalidDatabase }

            // A hot rollback journal would require recovery writes. Recover only the private copy.
            let journal = URL(fileURLWithPath: copy.path + "-journal")
            if fm.fileExists(atPath: journal.path),
               let size = (try? fm.attributesOfItem(atPath: journal.path)[.size]) as? NSNumber,
               size.intValue > 0 {
                var recovery: OpaquePointer?
                if sqlite3_open_v2(copy.path, &recovery, SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK {
                    _ = sqlite3_exec(recovery, "SELECT count(*) FROM sqlite_master;", nil, nil, nil)
                }
                if let recovery { sqlite3_close_v2(recovery) }
            }

            let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX
            guard sqlite3_open_v2(copy.path, &opened, flags, nil) == SQLITE_OK, let db = opened else {
                throw PasteImportError.invalidDatabase
            }
            sqlite3_busy_timeout(db, 5000)
            guard sqlite3_exec(db, "PRAGMA query_only = ON;", nil, nil, nil) == SQLITE_OK else {
                throw PasteImportError.invalidDatabase
            }
        } catch {
            if let opened { sqlite3_close_v2(opened) }
            try? fm.removeItem(at: temp)
            scopes.forEach { $0.stopAccessingSecurityScopedResource() }
            if let e = error as? PasteImportError { throw e }
            throw PasteImportError.inaccessible
        }
        self.handle = opened
        self.directory = temp
        self.scopedURLs = scopes
        let folder = source.deletingLastPathComponent()
        var roots = [
            folder.appendingPathComponent(".db_SUPPORT/_EXTERNAL_DATA", isDirectory: true),
            folder.appendingPathComponent(".\(source.deletingPathExtension().lastPathComponent)_SUPPORT/_EXTERNAL_DATA", isDirectory: true)
        ]
        if snapshotSource != source {
            let resolvedFolder = snapshotSource.deletingLastPathComponent()
            roots.append(resolvedFolder.appendingPathComponent(".db_SUPPORT/_EXTERNAL_DATA", isDirectory: true))
            roots.append(resolvedFolder.appendingPathComponent(".\(snapshotSource.deletingPathExtension().lastPathComponent)_SUPPORT/_EXTERNAL_DATA", isDirectory: true))
        }
        roots = roots.reduce(into: [URL]()) { if !$0.contains($1) { $0.append($1) } }
        self.externalRoots = roots
    }

    deinit {
        if let handle { sqlite3_close_v2(handle) }
        try? FileManager.default.removeItem(at: directory)
        scopedURLs.forEach { $0.stopAccessingSecurityScopedResource() }
    }

    private static func copySource(_ url: URL) -> URL {
        let type = (try? FileManager.default.attributesOfItem(atPath: url.path)[.type]) as? FileAttributeType
        return type == .typeSymbolicLink ? url.resolvingSymlinksInPath() : url
    }

    private static func signature(_ source: URL) -> [String] {
        ["", "-wal", "-journal"].map { suffix in
            var st = stat()
            guard stat(source.path + suffix, &st) == 0 else { return "-" }
            return "\(st.st_ino):\(st.st_size):\(st.st_mtimespec.tv_sec).\(st.st_mtimespec.tv_nsec):\(st.st_ctimespec.tv_sec).\(st.st_ctimespec.tv_nsec)"
        }
    }

    var isReadOnly: Bool {
        guard let handle else { return false }
        return sqlite3_db_readonly(handle, "main") == 1
    }

    func query(_ sql: String, _ argument: Int64? = nil) throws -> [[Value]] {
        guard let handle else { throw PasteImportError.invalidDatabase }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            if let stmt { sqlite3_finalize(stmt) }
            throw PasteImportError.invalidDatabase
        }
        defer { sqlite3_finalize(stmt) }
        if let argument { sqlite3_bind_int64(stmt, 1, argument) }
        var rows: [[Value]] = []
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { return rows }
            guard code == SQLITE_ROW else { throw PasteImportError.invalidDatabase }
            var row: [Value] = []
            for i in 0..<sqlite3_column_count(stmt) {
                switch sqlite3_column_type(stmt, i) {
                case SQLITE_INTEGER: row.append(.integer(sqlite3_column_int64(stmt, i)))
                case SQLITE_FLOAT: row.append(.real(sqlite3_column_double(stmt, i)))
                case SQLITE_TEXT:
                    let count = Int(sqlite3_column_bytes(stmt, i))
                    if let p = sqlite3_column_text(stmt, i) {
                        row.append(.text(String(decoding: UnsafeBufferPointer(start: p, count: count), as: UTF8.self)))
                    } else { row.append(.text("")) }
                case SQLITE_BLOB:
                    let count = Int(sqlite3_column_bytes(stmt, i))
                    if count > 0, let p = sqlite3_column_blob(stmt, i) {
                        row.append(.blob(Data(bytes: p, count: count)))
                    } else { row.append(.blob(Data())) }
                default: row.append(.null)
                }
            }
            rows.append(row)
        }
    }

    struct Table {
        let name: String
        let columns: [String: String]

        func find(_ names: [String]) -> String? {
            for name in names { if let actual = columns[name.uppercased()] { return actual } }
            return nil
        }
        func ref(_ alias: String, _ names: String...) -> String? {
            find(names).map { "\(alias).\(PasteSnapshotDB.quote($0))" }
        }
        var key: String? { find(["Z_PK", "rowid"]) }
    }

    static func quote(_ identifier: String) -> String {
        "\"" + identifier.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    func table(_ name: String) throws -> Table? {
        let tables = try query("SELECT name FROM sqlite_master WHERE type IN ('table','view');").compactMap { $0[0].string }
        guard let actual = tables.first(where: { $0.uppercased() == name }) else { return nil }
        let rows = try query("PRAGMA table_info(\(Self.quote(actual)));")
        var columns: [String: String] = [:]
        for row in rows {
            if let c = row[1].string { columns[c.uppercased()] = c }
        }
        return Table(name: Self.quote(actual), columns: columns)
    }

    func decode(_ blob: Data) throws -> PasteDecodedRecord {
        var lastError: Error = PasteRecordError.missingData
        for root in externalRoots {
            do { return try PasteRecordDecoder.decode(blob, externalRoot: root) }
            catch PasteRecordError.missingExternalFile { lastError = PasteRecordError.missingExternalFile }
        }
        throw lastError
    }
}

// MARK: - Importer

struct PasteClipboardImporter: Sendable {
    let selection: URL
    let database: ClipboardDatabase
    let options: PasteImportOptions

    init(source: URL, database: ClipboardDatabase, options: PasteImportOptions = .current()) {
        self.selection = source
        self.database = database
        self.options = options
    }

    static let knownDirectories = [
        "Library/Application Support/com.wiheads.paste-setapp",
        "Library/Containers/com.wiheads.paste/Data/Library/Application Support/com.wiheads.paste",
        "Library/Application Support/com.wiheads.paste"
    ]

    static func locate(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL? {
        for directory in knownDirectories {
            let url = home.appendingPathComponent(directory, isDirectory: true).appendingPathComponent("db.sqlite")
            guard let handle = try? FileHandle(forReadingFrom: url) else { continue }
            let header = try? handle.read(upToCount: 16)
            try? handle.close()
            if header == Data("SQLite format 3\u{0}".utf8) { return url }
        }
        return nil
    }

    /// Accepts a database file, the folder containing db.sqlite, or a parent containing a known Paste folder.
    static func resolve(_ selection: URL) throws -> URL {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: selection.path, isDirectory: &isDirectory) else {
            if fm.fileExists(atPath: selection.deletingLastPathComponent().path),
               !fm.isReadableFile(atPath: selection.deletingLastPathComponent().path) {
                throw PasteImportError.inaccessible
            }
            throw PasteImportError.notFound
        }
        if !isDirectory.boolValue { return selection }
        let candidates = [
            selection.appendingPathComponent("db.sqlite"),
            selection.appendingPathComponent("com.wiheads.paste-setapp/db.sqlite"),
            selection.appendingPathComponent("com.wiheads.paste/db.sqlite"),
            selection.appendingPathComponent("com.wiheads.paste/Data/Library/Application Support/com.wiheads.paste/db.sqlite"),
            selection.appendingPathComponent("Data/Library/Application Support/com.wiheads.paste/db.sqlite"),
            selection.appendingPathComponent("Library/Application Support/com.wiheads.paste/db.sqlite")
        ]
        if let found = candidates.first(where: { fm.fileExists(atPath: $0.path) }) { return found }
        if !fm.isReadableFile(atPath: selection.path) { throw PasteImportError.inaccessible }
        throw PasteImportError.notFound
    }

    func runAsync(dryRun: Bool,
                  cancellation: PasteImportCancellation = PasteImportCancellation(),
                  progress: @escaping @Sendable (Int, Int) -> Void = { _, _ in }) async throws -> PasteImportReport {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    continuation.resume(returning: try run(dryRun: dryRun, cancellation: cancellation, progress: progress))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Synchronous worker. UI callers should use runAsync.
    func run(dryRun: Bool,
             cancellation: PasteImportCancellation = PasteImportCancellation(),
             progress: @Sendable (Int, Int) -> Void = { _, _ in }) throws -> PasteImportReport {
        let scoped = selection.startAccessingSecurityScopedResource()
        defer { if scoped { selection.stopAccessingSecurityScopedResource() } }
        let source = try Self.resolve(selection)
        let db = try PasteSnapshotDB(source: source, selection: selection)
        guard db.isReadOnly else { throw PasteImportError.invalidDatabase }

        guard let itemsTable = try db.table("ZITEMENTITY") else {
            throw PasteImportError.incompatibleSchema("ZITEMENTITY")
        }
        guard let dataTable = try db.table("ZITEMDATAENTITY") else {
            throw PasteImportError.incompatibleSchema("ZITEMDATAENTITY")
        }
        let apps = try db.table("ZAPPLICATIONENTITY")
        let lists = try db.table("ZLISTENTITY")

        let q = PasteSnapshotDB.quote
        guard let dataColumn = dataTable.find(["ZRAWPASTEBOARDITEMS", "ZPASTEBOARDITEMS", "ZRAWDATA", "ZDATA"]) else {
            throw PasteImportError.incompatibleSchema("ZITEMDATAENTITY.ZRAWPASTEBOARDITEMS")
        }
        guard let timestamp = itemsTable.ref("i", "ZTIMESTAMP", "ZCREATEDAT", "ZCREATIONDATE", "ZDATE", "ZMODIFIEDAT") else {
            throw PasteImportError.incompatibleSchema("ZITEMENTITY.ZTIMESTAMP")
        }
        let itemKey = itemsTable.ref("i", "Z_PK") ?? "i.rowid"
        let dataKey = dataTable.find(["Z_PK"]).map { "d.\(q($0))" } ?? "d.rowid"
        let joinCondition: String
        if let direct = itemsTable.ref("i", "ZDATA", "ZITEMDATA") {
            joinCondition = "\(dataKey) = \(direct)"
        } else if let reverse = dataTable.ref("d", "ZITEM") {
            joinCondition = "\(reverse) = \(itemKey)"
        } else {
            throw PasteImportError.incompatibleSchema("ZITEMENTITY.ZDATA")
        }

        var appJoin = ""
        var bundle = "NULL", appName = "NULL", appPath = "NULL"
        if let apps, let relation = itemsTable.ref("i", "ZSOURCEAPPLICATION", "ZAPPLICATION", "ZSOURCEAPP") {
            let key = apps.ref("a", "Z_PK") ?? "a.rowid"
            appJoin = "LEFT JOIN \(apps.name) a ON \(key) = \(relation)"
            bundle = apps.ref("a", "ZBUNDLEIDENTIFIER", "ZBUNDLEID", "ZBUNDLEIDENTIFER") ?? "NULL"
            appName = apps.ref("a", "ZNAME", "ZLOCALIZEDNAME", "ZDISPLAYNAME") ?? "NULL"
            appPath = apps.ref("a", "ZPATH", "ZBUNDLEPATH", "ZAPPPATH") ?? "NULL"
        }
        let list = itemsTable.ref("i", "ZLIST", "ZPINBOARD") ?? "NULL"
        let title = itemsTable.ref("i", "ZTITLE", "ZNAME", "ZCUSTOMTITLE") ?? "NULL"

        var boards: [Int64: String] = [:]
        if let lists {
            guard let type = lists.ref("l", "ZRAWTYPE", "ZTYPE"),
                  let name = lists.ref("l", "ZNAME", "ZTITLE") else {
                throw PasteImportError.incompatibleSchema("ZLISTENTITY")
            }
            let key = lists.ref("l", "Z_PK") ?? "l.rowid"
            for row in try db.query("SELECT \(key), \(name) FROM \(lists.name) l WHERE \(type) = 2") {
                guard let id = row[0].int else { continue }
                let cleaned = (row[1].string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                boards[id] = cleaned.isEmpty ? L("未命名固定板", "Untitled Pinboard") : cleaned
            }
        }

        let rows = try db.query("""
            SELECT \(itemKey), \(dataKey), \(list), \(timestamp), \(title), \(bundle), \(appName), \(appPath)
            FROM \(itemsTable.name) i
            LEFT JOIN \(dataTable.name) d ON \(joinCondition)
            \(appJoin)
            ORDER BY \(timestamp) ASC, \(itemKey) ASC
            """)

        var report = PasteImportReport()
        report.total = rows.count
        var state = try database.importState()
        let excluded = options.excludedTypes
        let now = Date()
        var appPathCache: [String: String] = [:]
        var knownBoards = Set(state.values.flatMap { $0.tags })

        progress(0, rows.count)
        for (index, row) in rows.enumerated() {
            if cancellation.isCancelled {
                report.cancelled = true
                break
            }
            defer { progress(index + 1, rows.count) }
            try autoreleasepool {
                let bundleID = row[5].string ?? ""
                var sourcePath = row[7].string ?? ""
                if sourcePath.isEmpty && !bundleID.isEmpty {
                    if let cached = appPathCache[bundleID] {
                        sourcePath = cached
                    } else {
                        sourcePath = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)?.path ?? ""
                        appPathCache[bundleID] = sourcePath
                    }
                }
                let ignored = options.ignoredApps.contains { app in
                    if !bundleID.isEmpty, app.bundleIdentifier == bundleID { return true }
                    guard !sourcePath.isEmpty, !app.path.isEmpty else { return false }
                    return URL(fileURLWithPath: sourcePath).standardizedFileURL.path
                        == URL(fileURLWithPath: app.path).standardizedFileURL.path
                }
                if ignored {
                    report.skippedIgnoredApp += 1
                    return
                }
                if options.ignoreSensitive, ClipboardIgnoredApp.builtInPasswordManagerBundleIDs.contains(bundleID) {
                    report.skippedSecret += 1
                    return
                }

                let decoded: PasteDecodedRecord
                let converted: Converted
                let date: Date
                do {
                    guard let dataID = row[1].int else { throw PasteRecordError.missingData }
                    let tableKey = dataTable.find(["Z_PK"]).map { q($0) } ?? "rowid"
                    let blobRows = try db.query("SELECT \(q(dataColumn)) FROM \(dataTable.name) WHERE \(tableKey) = ?", dataID)
                    guard let blob = blobRows.first?.first?.data else { throw PasteRecordError.missingData }
                    decoded = try db.decode(blob)
                    if !decoded.types.isDisjoint(with: excluded) {
                        report.skippedSecret += 1
                        return
                    }
                    guard let seconds = row[3].double, seconds.isFinite else {
                        throw PasteRecordError.missingTimestamp
                    }
                    date = Self.date(from: seconds)
                    let sourceApp = Source(name: row[6].string ?? "", bundleID: bundleID, path: sourcePath)
                    guard let value = Self.convert(decoded, source: sourceApp) else {
                        throw PasteRecordError.empty
                    }
                    converted = value
                } catch let error as PasteRecordError {
                    report.unreadable += 1
                    report.unreadableReasons[error.rawValue, default: 0] += 1
                    return
                }

                let board = row[2].int.flatMap { boards[$0] }
                let cleanedTitle = (row[4].string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let metadata = ClipboardDatabase.ImportMetadata(
                    createdAt: date, pinned: board != nil, categoryTag: board ?? "", customTitle: cleanedTitle)

                let previous = state[converted.payload.uniqueHash]
                let outcome: ClipboardDatabase.ImportOutcome
                let becamePinned: Bool
                if dryRun {
                    outcome = ClipboardDatabase.planImport(hash: converted.payload.uniqueHash, metadata: metadata, state: &state)
                    becamePinned = board.map { name in
                        previous == nil || previous?.pinned == false || previous?.tags.contains(name) == false
                    } ?? false
                } else {
                    // Apply against the live database so concurrent clipboard captures remain deduplicated.
                    let result = try database.insertImported(converted.payload, metadata: metadata)
                    outcome = result.outcome
                    state[converted.payload.uniqueHash] = result.state
                    becamePinned = result.becamePinned
                }
                if becamePinned { report.pinned += 1 }

                if converted.missingFile { report.missingFiles += 1 }
                if converted.recoveredImage { report.recoveredImages += 1 }

                switch outcome {
                case .inserted:
                    report.imported += 1
                    report.kinds[converted.payload.kind.rawValue, default: 0] += 1
                    if !cleanedTitle.isEmpty { report.titled += 1 }
                    if board == nil, options.retentionDays > 0,
                       date < now.addingTimeInterval(-Double(options.retentionDays) * 86400) {
                        report.beyondRetention += 1
                    }
                case .duplicate(let changed):
                    report.alreadyPresent += 1
                    if changed { report.updatedExisting += 1 }
                }
                if let board, knownBoards.insert(board).inserted {
                    report.pinboardsCreated += 1
                }
            }
        }
        return report
    }

    static func date(from value: Double) -> Date {
        // Core Data stores seconds since 2001-01-01. Tolerate Unix seconds/milliseconds
        // from other schema versions.
        if value > 100_000_000_000 { return Date(timeIntervalSince1970: value / 1000) }
        if value > 1_600_000_000 { return Date(timeIntervalSince1970: value) }
        return Date(timeIntervalSinceReferenceDate: value)
    }

    struct Source {
        let name: String
        let bundleID: String
        let path: String
    }

    struct Converted {
        let payload: ClipboardDatabase.CapturePayload
        var missingFile = false
        var recoveredImage = false
    }

    static func convert(_ record: PasteDecodedRecord, source: Source) -> Converted? {
        func make(_ kind: ClipboardContentKind, prefix: String, type: NSPasteboard.PasteboardType,
                  raw: Data, inline: String?, preview: String, lines: Int, ext: String) -> ClipboardDatabase.CapturePayload {
            ClipboardDatabase.CapturePayload(
                uniqueHash: ClipboardDatabase.sha256Hex(Data(prefix.utf8) + raw),
                kind: kind, pasteboardTypeRaw: type.rawValue, rawData: raw,
                inlineText: inline, previewText: preview, lineCount: lines,
                sourceAppName: source.name, sourceBundleID: source.bundleID,
                sourceAppPath: source.path, fileExtension: ext)
        }

        let all = record.items.flatMap { $0 }
        func first(_ types: [String], in entries: [PasteboardImportedEntry]? = nil) -> Data? {
            let pool = entries ?? all
            for type in types {
                if let e = pool.first(where: { $0.uti == type && !$0.data.isEmpty }) { return e.data }
            }
            return nil
        }

        var files: [(url: URL?, item: [PasteboardImportedEntry])] = []
        for item in record.items {
            if let ref = item.first(where: { $0.uti == "public.file-url" }) {
                files.append((fileURL(ref.data), item))
            } else if let legacy = item.first(where: { $0.uti == "NSFilenamesPboardType" }),
                      let paths = (try? PropertyListSerialization.propertyList(from: legacy.data, format: nil)) as? [String] {
                for path in paths { files.append((URL(fileURLWithPath: path).standardizedFileURL, item)) }
            }
        }

        func png(from entries: [PasteboardImportedEntry]) -> Data? {
            for type in PasteRecordDecoder.imageTypes {
                guard let data = entries.first(where: { $0.uti == type && !$0.data.isEmpty })?.data else { continue }
                if let result = normalizedPNG(data, isPNG: type == "public.png") { return result }
            }
            return nil
        }
        func image(_ data: Data, missing: Bool = false, recovered: Bool = false) -> Converted {
            Converted(payload: make(.image, prefix: "img:", type: .png, raw: data, inline: nil,
                                    preview: L("图片", "Image"), lines: 1, ext: "png"),
                      missingFile: missing, recoveredImage: recovered)
        }

        let fm = FileManager.default
        var missing = false
        var unresolvedFile = false
        if !files.isEmpty {
            let urls = files.compactMap(\.url)
            let missingCount = files.filter { f in f.url.map { !fm.fileExists(atPath: $0.path) } ?? true }.count
            missing = missingCount > 0

            if files.count == 1, let file = files.first {
                if let url = file.url, !fm.fileExists(atPath: url.path) || url.path.isEmpty {
                    if !file.item.contains(where: { $0.uti == "com.apple.icns" }), let data = png(from: file.item) {
                        return image(data, missing: true, recovered: true)
                    }
                }
                if file.url == nil,
                   !file.item.contains(where: { $0.uti == "com.apple.icns" }),
                   let data = png(from: file.item) {
                    return image(data, missing: true, recovered: true)
                }
                if let url = file.url, fm.fileExists(atPath: url.path) {
                    let bitmapType = file.item.contains { $0.uti == "public.png" || $0.uti == "public.tiff" }
                    if bitmapType, let data = png(from: [firstEntry(file.item, "public.png"), firstEntry(file.item, "public.tiff")].compactMap({ $0 })) {
                        return image(data)
                    }
                    if ClipboardMonitorService.isTemporaryClipboardImageURL(url),
                       let raw = try? Data(contentsOf: url),
                       let data = normalizedPNG(raw, isPNG: url.pathExtension.lowercased() == "png") {
                        return image(data)
                    }
                }
            }

            if !urls.isEmpty {
                let paths = urls.map(\.path)
                let joined = paths.joined(separator: "\n")
                let preview = paths.count == 1 ? urls[0].lastPathComponent : "\(urls[0].lastPathComponent) (+\(paths.count - 1))"
                return Converted(payload: make(.file, prefix: "file:", type: .fileURL, raw: Data(joined.utf8),
                                               inline: joined, preview: preview, lines: paths.count, ext: "txt"),
                                 missingFile: missing)
            }
            unresolvedFile = true
        }

        if let data = png(from: all) {
            return image(data, missing: missing || unresolvedFile, recovered: missing || unresolvedFile)
        }

        // Preserve the text precedence of Finder X capture: color, link, RTF, plain text.
        let plainParts: [String] = record.items.compactMap { item in
            if let d = first(["public.utf8-plain-text", "NSStringPboardType"], in: item) {
                return String(data: d, encoding: .utf8)
            }
            if let d = first(["public.utf16-plain-text", "public.utf16-external-plain-text"], in: item) {
                return decodeUTF16(d)
            }
            return nil
        }
        let rtf = first(["public.rtf"])
        var rawString = plainParts.isEmpty ? nil : plainParts.joined(separator: "\n")
        if rawString?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
            if let rtf, let attr = NSAttributedString(rtf: rtf, documentAttributes: nil) {
                rawString = attr.string
            } else if let url = first(["public.url"]), let s = String(data: url, encoding: .utf8) {
                rawString = s
            } else if let html = first(["public.html"]), let s = String(data: html, encoding: .utf8) {
                rawString = htmlText(s)
            }
        }
        guard let text = rawString, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let kind: ClipboardContentKind
        if ClipboardItem.parseColor(from: trimmed) != nil {
            kind = .color
        } else if ClipboardItem.isWebLink(trimmed) {
            kind = .link
        } else if let rtf, !rtf.isEmpty {
            kind = .richText
        } else {
            kind = .text
        }
        let lines = text.components(separatedBy: .newlines).count
        let preview = String(text.prefix(1200))
        if kind == .richText, let rtf, rtf.count <= 2 * 1024 * 1024 {
            let base64 = rtf.count <= ClipboardDatabase.inlineRichTextMaxBytes ? rtf.base64EncodedString() : nil
            return Converted(payload: make(.richText, prefix: "rtf:", type: .rtf, raw: rtf,
                                           inline: base64 ?? text, preview: preview, lines: lines, ext: "rtf"),
                             missingFile: missing)
        }
        let storedKind: ClipboardContentKind = kind == .richText ? .text : kind
        return Converted(payload: make(storedKind, prefix: "txt:", type: .string, raw: Data(text.utf8),
                                       inline: text, preview: preview, lines: lines, ext: "txt"),
                         missingFile: missing)
    }

    private static func firstEntry(_ entries: [PasteboardImportedEntry], _ type: String) -> PasteboardImportedEntry? {
        entries.first { $0.uti == type }
    }

    private static func fileURL(_ data: Data) -> URL? {
        guard var string = String(data: data, encoding: .utf8) else { return nil }
        string = string.trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
        if string.hasPrefix("/") {
            return URL(fileURLWithPath: string).standardizedFileURL
        }
        guard let url = NSURL(string: string), url.isFileURL else { return nil }
        return url.filePathURL?.standardizedFileURL
    }

    static func normalizedPNG(_ data: Data, isPNG: Bool) -> Data? {
        guard !data.isEmpty,
              let src = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(src) > 0 else { return nil }
        if isPNG { return data }
        if let rep = NSBitmapImageRep(data: data), let result = rep.representation(using: .png, properties: [:]) {
            return result
        }
        // ImageIO fallback for formats NSBitmapImageRep may not decode directly.
        guard let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    }

    private static func decodeUTF16(_ data: Data) -> String? {
        if data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff]) {
            return String(data: data, encoding: .utf16)
        }
        return String(data: data, encoding: .utf16LittleEndian)
    }

    static func htmlText(_ html: String) -> String {
        // Avoid AppKit's HTML importer, which is best used on the main thread.
        var s = html.replacingOccurrences(of: "(?is)<(script|style)[^>]*>.*?</\\1>", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        for (entity, value) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")] {
            s = s.replacingOccurrences(of: entity, with: value)
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum PasteClipboardImporterDisplay {
    static func footer(for item: ClipboardItem) -> String {
        let summary = item.footerSummary()
        guard !item.categoryTag.isEmpty else { return summary }
        let tags = item.categoryTag.components(separatedBy: "\n").joined(separator: ", ")
        return "\(tags) · \(summary)"
    }
}

/*
MIT License

Copyright (c) 2026 skingko

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
*/

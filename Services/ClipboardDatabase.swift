import CommonCrypto
import Foundation
import SQLite3

/// Pure native SQLite3 persistence for Finder X Clipboard History.
/// Uses the two-table ContentCore design (`contents` deduplicated by SHA-256 hash + `content_events` per copy).
final class ClipboardDatabase: @unchecked Sendable {
    static let shared = ClipboardDatabase()

    private let queue = DispatchQueue(label: "com.local.FinderX.clipboard.db", qos: .userInitiated)
    private var db: OpaquePointer?

    private static let inlineMaxBytes = 64 * 1024
    static let inlineRichTextMaxBytes = 48 * 1024
    private static let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    let storageDirectory: URL
    let contentsDirectory: URL
    let databaseURL: URL

    struct CapturePayload: Sendable {
        let uniqueHash: String
        let kind: ClipboardContentKind
        let pasteboardTypeRaw: String
        let rawData: Data
        let inlineText: String?
        let previewText: String
        let lineCount: Int
        let sourceAppName: String
        let sourceBundleID: String
        let sourceAppPath: String
        let fileExtension: String?
    }

    private convenience init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        self.init(storageDirectory: appSupport.appendingPathComponent("FinderX/Clipboard", isDirectory: true))
    }

    /// Explicit storage root for isolated fixtures; production uses shared only.
    init(storageDirectory: URL) {
        self.storageDirectory = storageDirectory
        self.contentsDirectory = storageDirectory.appendingPathComponent("contents", isDirectory: true)
        self.databaseURL = storageDirectory.appendingPathComponent("clipboard.sqlite3")

        queue.sync {
            openAndMigrate()
        }
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }

    // MARK: - Open & Schema Migration

    /// 收紧剪贴板目录 POSIX 权限为 0o700，仅允许当前用户访问。
    private static func enforceDirectoryPermissions(_ url: URL) {
        _ = Darwin.chmod(url.path, mode_t(0o700))
    }

    /// 收紧单个文件 POSIX 权限为 0o600，防止同机其他账户读取明文剪贴板或附件。
    private static func enforceFilePermissions(_ url: URL) {
        _ = Darwin.chmod(url.path, mode_t(0o600))
    }

    /// 统一收紧 SQLite 主库及 WAL/SHM 附属文件权限为 0o600。
    private func enforceDatabaseFilePermissions() {
        Self.enforceFilePermissions(databaseURL)
        Self.enforceFilePermissions(URL(fileURLWithPath: databaseURL.path + "-wal"))
        Self.enforceFilePermissions(URL(fileURLWithPath: databaseURL.path + "-shm"))
    }

    private func openAndMigrate() {
        let fm = FileManager.default
        try? fm.createDirectory(at: storageDirectory, withIntermediateDirectories: true)
        try? fm.createDirectory(at: contentsDirectory, withIntermediateDirectories: true)
        Self.enforceDirectoryPermissions(storageDirectory)
        Self.enforceDirectoryPermissions(contentsDirectory)

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(databaseURL.path, &handle, flags, nil) == SQLITE_OK, let handle else {
            let errMsg = handle.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) } ?? "unknown"
            DebugLog.error("Clipboard", "Failed to open SQLite DB at \(databaseURL.path): \(errMsg)")
            if let handle { sqlite3_close(handle) }
            return
        }
        self.db = handle

        execute("PRAGMA journal_mode = WAL;")
        execute("PRAGMA synchronous = NORMAL;")
        execute("PRAGMA foreign_keys = ON;")
        execute("PRAGMA cache_size = -512;")
        execute("PRAGMA temp_store = MEMORY;")
        enforceDatabaseFilePermissions()

        execute("""
        CREATE TABLE IF NOT EXISTS contents (
            id TEXT PRIMARY KEY,
            unique_hash TEXT NOT NULL UNIQUE,
            kind TEXT NOT NULL,
            pasteboard_type TEXT NOT NULL,
            storage_kind TEXT NOT NULL,
            inline_text TEXT,
            file_path TEXT,
            preview_text TEXT NOT NULL,
            ocr_text TEXT,
            byte_size INTEGER NOT NULL DEFAULT 0,
            line_count INTEGER NOT NULL DEFAULT 1,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL
        );
        """)

        execute("""
        CREATE TABLE IF NOT EXISTS content_events (
            id TEXT PRIMARY KEY,
            content_id TEXT NOT NULL,
            source_app_name TEXT NOT NULL DEFAULT '',
            source_bundle_id TEXT NOT NULL DEFAULT '',
            source_app_path TEXT NOT NULL DEFAULT '',
            created_at INTEGER NOT NULL,
            pinned INTEGER NOT NULL DEFAULT 0,
            category_tag TEXT NOT NULL DEFAULT '',
            custom_title TEXT NOT NULL DEFAULT '',
            FOREIGN KEY(content_id) REFERENCES contents(id) ON DELETE CASCADE
        );
        """)

        ensureColumnExists(table: "content_events", column: "custom_title", definition: "TEXT NOT NULL DEFAULT ''")

        execute("CREATE INDEX IF NOT EXISTS idx_events_created ON content_events(created_at DESC);")
        execute("CREATE INDEX IF NOT EXISTS idx_events_pinned_created ON content_events(pinned DESC, created_at DESC);")
        execute("CREATE INDEX IF NOT EXISTS idx_events_content_id ON content_events(content_id);")
        execute("CREATE INDEX IF NOT EXISTS idx_contents_hash ON contents(unique_hash);")
    }

    private func ensureColumnExists(table: String, column: String, definition: String) {
        guard let db else { return }
        var stmt: OpaquePointer?
        var exists = false
        if sqlite3_prepare_v2(db, "PRAGMA table_info(\(table));", -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if readString(stmt, col: 1) == column {
                    exists = true
                    break
                }
            }
        }
        sqlite3_finalize(stmt)
        if !exists {
            execute("ALTER TABLE \(table) ADD COLUMN \(column) \(definition);")
        }
    }

    @discardableResult
    private func execute(_ sql: String) -> Bool {
        guard let db else { return false }
        return sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK
    }

    /// 释放 SQLite 连接中可回收的页缓存内存。
    func releaseMemory() {
        queue.async { [weak self] in
            guard let db = self?.db else { return }
            _ = sqlite3_db_release_memory(db)
        }
    }

    // MARK: - Write Operations

    /// 写入新捕获的剪贴板记录；大附件落盘移出串行 SQLite 队列，避免占用数据库锁阻塞前台查询。
    func insertCapture(_ payload: CapturePayload) -> (eventID: String, contentID: String, savedFilePath: String?)? {
        let isFileBacked = payload.kind == .image || payload.rawData.count > Self.inlineMaxBytes
            || (payload.kind == .richText && payload.rawData.count > Self.inlineRichTextMaxBytes)
        let candidateContentID = UUID().uuidString
        var prewrittenFileURL: URL?

        // 在进入串行 SQLite 队列前完成大附件磁盘写入与 0o600 权限收紧；若后续命中去重或写入失败则立即清理孤儿文件。
        if isFileBacked {
            let ext = payload.fileExtension ?? (payload.kind == .image ? "png" : "dat")
            let dest = contentsDirectory.appendingPathComponent("\(candidateContentID).\(ext)")
            do {
                try payload.rawData.write(to: dest, options: .atomic)
                Self.enforceFilePermissions(dest)
                prewrittenFileURL = dest
            } catch {
                DebugLog.error("Clipboard", "Failed to write blob \(dest.lastPathComponent): \(error.localizedDescription)")
                return nil
            }
        }

        var cleanupUnusedBlob = false
        let result: (eventID: String, contentID: String, savedFilePath: String?)? = queue.sync {
            guard let db else {
                cleanupUnusedBlob = (prewrittenFileURL != nil)
                return nil
            }
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)

            var contentID: String?
            var savedFilePath: String?

            // 1. 按哈希查找是否已有去重内容记录
            let findSQL = "SELECT id, file_path FROM contents WHERE unique_hash = ? LIMIT 1;"
            var findStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, findSQL, -1, &findStmt, nil) == SQLITE_OK {
                sqlite3_bind_text(findStmt, 1, payload.uniqueHash, -1, Self.sqliteTransient)
                if sqlite3_step(findStmt) == SQLITE_ROW {
                    contentID = readString(findStmt, col: 0)
                    savedFilePath = readOptionalString(findStmt, col: 1)
                }
            }
            sqlite3_finalize(findStmt)

            if let existingID = contentID {
                cleanupUnusedBlob = (prewrittenFileURL != nil)
                let updSQL = "UPDATE contents SET updated_at = ? WHERE id = ?;"
                var updStmt: OpaquePointer?
                if sqlite3_prepare_v2(db, updSQL, -1, &updStmt, nil) == SQLITE_OK {
                    sqlite3_bind_int64(updStmt, 1, nowMs)
                    sqlite3_bind_text(updStmt, 2, existingID, -1, Self.sqliteTransient)
                    sqlite3_step(updStmt)
                }
                sqlite3_finalize(updStmt)
            } else {
                let storageKind: ClipboardStorageKind = isFileBacked ? .file : .inline
                let filePath: String? = prewrittenFileURL?.path
                let inlineText: String? = isFileBacked ? nil : payload.inlineText
                savedFilePath = filePath

                let insContentSQL = """
                INSERT INTO contents (
                    id, unique_hash, kind, pasteboard_type, storage_kind,
                    inline_text, file_path, preview_text, ocr_text,
                    byte_size, line_count, created_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL, ?, ?, ?, ?);
                """
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, insContentSQL, -1, &stmt, nil) == SQLITE_OK {
                    sqlite3_bind_text(stmt, 1, candidateContentID, -1, Self.sqliteTransient)
                    sqlite3_bind_text(stmt, 2, payload.uniqueHash, -1, Self.sqliteTransient)
                    sqlite3_bind_text(stmt, 3, payload.kind.rawValue, -1, Self.sqliteTransient)
                    sqlite3_bind_text(stmt, 4, payload.pasteboardTypeRaw, -1, Self.sqliteTransient)
                    sqlite3_bind_text(stmt, 5, storageKind.rawValue, -1, Self.sqliteTransient)
                    bindOptionalText(stmt, index: 6, value: inlineText)
                    bindOptionalText(stmt, index: 7, value: filePath)
                    sqlite3_bind_text(stmt, 8, payload.previewText, -1, Self.sqliteTransient)
                    sqlite3_bind_int64(stmt, 9, Int64(payload.rawData.count))
                    sqlite3_bind_int64(stmt, 10, Int64(max(1, payload.lineCount)))
                    sqlite3_bind_int64(stmt, 11, nowMs)
                    sqlite3_bind_int64(stmt, 12, nowMs)
                    if sqlite3_step(stmt) == SQLITE_DONE {
                        contentID = candidateContentID
                    }
                }
                sqlite3_finalize(stmt)
                if contentID == nil {
                    cleanupUnusedBlob = (prewrittenFileURL != nil)
                }
            }

            guard let finalContentID = contentID else { return nil }

            // 连续重复复制相同条目时不重复插入事件行
            let dupSQL = "SELECT id, content_id, created_at FROM content_events ORDER BY created_at DESC LIMIT 1;"
            var dupStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, dupSQL, -1, &dupStmt, nil) == SQLITE_OK {
                if sqlite3_step(dupStmt) == SQLITE_ROW {
                    let lastCID = readString(dupStmt, col: 1)
                    if lastCID == finalContentID {
                        sqlite3_finalize(dupStmt)
                        return nil
                    }
                }
            }
            sqlite3_finalize(dupStmt)

            // 2. 插入新的事件记录
            let eventID = UUID().uuidString
            let insEventSQL = """
            INSERT INTO content_events (
                id, content_id, source_app_name, source_bundle_id, source_app_path, created_at, pinned, category_tag
            ) VALUES (?, ?, ?, ?, ?, ?, 0, '');
            """
            var evStmt: OpaquePointer?
            var ok = false
            if sqlite3_prepare_v2(db, insEventSQL, -1, &evStmt, nil) == SQLITE_OK {
                sqlite3_bind_text(evStmt, 1, eventID, -1, Self.sqliteTransient)
                sqlite3_bind_text(evStmt, 2, finalContentID, -1, Self.sqliteTransient)
                sqlite3_bind_text(evStmt, 3, payload.sourceAppName, -1, Self.sqliteTransient)
                sqlite3_bind_text(evStmt, 4, payload.sourceBundleID, -1, Self.sqliteTransient)
                sqlite3_bind_text(evStmt, 5, payload.sourceAppPath, -1, Self.sqliteTransient)
                sqlite3_bind_int64(evStmt, 6, nowMs)
                ok = (sqlite3_step(evStmt) == SQLITE_DONE)
            }
            sqlite3_finalize(evStmt)
            enforceDatabaseFilePermissions()
            return ok ? (eventID, finalContentID, savedFilePath) : nil
        }

        if cleanupUnusedBlob, let unused = prewrittenFileURL {
            DispatchQueue.global(qos: .utility).async {
                try? FileManager.default.removeItem(at: unused)
            }
        }
        return result
    }

    func updateOCRText(contentID: String, ocrText: String) {
        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            let sql = "UPDATE contents SET ocr_text = ? WHERE id = ?;"
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_text(stmt, 1, ocrText, -1, Self.sqliteTransient)
                sqlite3_bind_text(stmt, 2, contentID, -1, Self.sqliteTransient)
                sqlite3_step(stmt)
            }
            sqlite3_finalize(stmt)
        }
    }

    private func togglePinLocked(eventID: String) -> Bool {
        guard let db else { return false }
        let sql = "UPDATE content_events SET pinned = CASE WHEN pinned = 1 THEN 0 ELSE 1 END WHERE id = ?;"
        var stmt: OpaquePointer?
        var changed = false
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, eventID, -1, Self.sqliteTransient)
            changed = (sqlite3_step(stmt) == SQLITE_DONE)
        }
        sqlite3_finalize(stmt)
        return changed
    }

    func togglePin(eventID: String) -> Bool {
        queue.sync { togglePinLocked(eventID: eventID) }
    }

    func togglePinAsync(eventID: String, completion: (@MainActor @Sendable (Bool) -> Void)? = nil) {
        queue.async { [weak self] in
            let changed = self?.togglePinLocked(eventID: eventID) ?? false
            if let completion {
                DispatchQueue.main.async { completion(changed) }
            }
        }
    }

    private func updateCustomTitleLocked(eventID: String, title: String) -> Bool {
        guard let db else { return false }
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let sql = "UPDATE content_events SET custom_title = ? WHERE id = ?;"
        var stmt: OpaquePointer?
        var changed = false
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, cleaned, -1, Self.sqliteTransient)
            sqlite3_bind_text(stmt, 2, eventID, -1, Self.sqliteTransient)
            changed = (sqlite3_step(stmt) == SQLITE_DONE)
        }
        sqlite3_finalize(stmt)
        return changed
    }

    @discardableResult
    func updateCustomTitle(eventID: String, title: String) -> Bool {
        queue.sync { updateCustomTitleLocked(eventID: eventID, title: title) }
    }

    func updateCustomTitleAsync(eventID: String, title: String, completion: (@MainActor @Sendable (Bool) -> Void)? = nil) {
        queue.async { [weak self] in
            let changed = self?.updateCustomTitleLocked(eventID: eventID, title: title) ?? false
            if let completion {
                DispatchQueue.main.async { completion(changed) }
            }
        }
    }

    private func bumpEventToTopLocked(eventID: String) {
        guard let db else { return }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let sql = "UPDATE content_events SET created_at = ? WHERE id = ?;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_int64(stmt, 1, nowMs)
            sqlite3_bind_text(stmt, 2, eventID, -1, Self.sqliteTransient)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }

    func bumpEventToTop(eventID: String) {
        queue.sync { bumpEventToTopLocked(eventID: eventID) }
    }

    func bumpEventToTopAsync(eventID: String, completion: (@MainActor @Sendable () -> Void)? = nil) {
        queue.async { [weak self] in
            self?.bumpEventToTopLocked(eventID: eventID)
            if let completion {
                DispatchQueue.main.async { completion() }
            }
        }
    }

    private func deleteEventsLocked(eventIDs: [String]) {
        guard let db, !eventIDs.isEmpty else { return }
        let sql = "DELETE FROM content_events WHERE id = ?;"
        for eventID in eventIDs {
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_text(stmt, 1, eventID, -1, Self.sqliteTransient)
                sqlite3_step(stmt)
            }
            sqlite3_finalize(stmt)
        }
        cleanupOrphanContentsLocked()
    }

    func deleteEvent(eventID: String) {
        queue.sync { deleteEventsLocked(eventIDs: [eventID]) }
    }

    func deleteEventsAsync(eventIDs: [String], completion: (@MainActor @Sendable () -> Void)? = nil) {
        queue.async { [weak self] in
            self?.deleteEventsLocked(eventIDs: eventIDs)
            if let completion {
                DispatchQueue.main.async { completion() }
            }
        }
    }

    func pruneExpired(retentionDays: Int) {
        guard retentionDays > 0 else { return }
        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            let cutoffMs = Int64(Date().addingTimeInterval(-Double(retentionDays) * 86400).timeIntervalSince1970 * 1000)
            // Preserve pinned items across automatic retention cleanup
            let sql = "DELETE FROM content_events WHERE pinned = 0 AND created_at < ?;"
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_int64(stmt, 1, cutoffMs)
                sqlite3_step(stmt)
            }
            sqlite3_finalize(stmt)
            self.cleanupOrphanContentsLocked()
        }
    }

    private func clearAllLocked(keepPinned: Bool, runVacuumAsync: Bool) {
        guard db != nil else { return }
        if keepPinned {
            execute("DELETE FROM content_events WHERE pinned = 0;")
            cleanupOrphanContentsLocked()
        } else {
            execute("DELETE FROM content_events;")
            execute("DELETE FROM contents;")
            let dir = contentsDirectory
            DispatchQueue.global(qos: .utility).async {
                if let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                    for f in files {
                        try? FileManager.default.removeItem(at: f)
                    }
                }
            }
        }
        if runVacuumAsync {
            queue.async { [weak self] in
                guard let self, self.db != nil else { return }
                self.execute("VACUUM;")
                self.enforceDatabaseFilePermissions()
            }
        } else {
            execute("VACUUM;")
            enforceDatabaseFilePermissions()
        }
    }

    func clearAll(keepPinned: Bool = false) {
        queue.sync { clearAllLocked(keepPinned: keepPinned, runVacuumAsync: false) }
    }

    /// 供 UI 调用的异步清空接口：表清理、附件删除与 VACUUM 均在后台执行，不阻塞主线程。
    func clearAllAsync(keepPinned: Bool = false, completion: (@MainActor @Sendable () -> Void)? = nil) {
        queue.async { [weak self] in
            self?.clearAllLocked(keepPinned: keepPinned, runVacuumAsync: true)
            if let completion {
                DispatchQueue.main.async { completion() }
            }
        }
    }

    private func cleanupOrphanContentsLocked() {
        guard let db else { return }
        // 使用基于 idx_events_content_id 的 NOT EXISTS 替代两遍全表 NOT IN 子查询。
        let selectSQL = """
        SELECT c.id, c.file_path FROM contents c
        WHERE NOT EXISTS (SELECT 1 FROM content_events e WHERE e.content_id = c.id);
        """
        var stmt: OpaquePointer?
        var pathsToRemove: [String] = []
        if sqlite3_prepare_v2(db, selectSQL, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let p = readOptionalString(stmt, col: 1), !p.isEmpty {
                    pathsToRemove.append(p)
                }
            }
        }
        sqlite3_finalize(stmt)

        execute("DELETE FROM contents WHERE NOT EXISTS (SELECT 1 FROM content_events e WHERE e.content_id = contents.id);")
        if !pathsToRemove.isEmpty {
            DispatchQueue.global(qos: .utility).async {
                let fm = FileManager.default
                for path in pathsToRemove {
                    try? fm.removeItem(atPath: path)
                }
            }
        }
    }

    // MARK: - Queries

    private func buildFilterClause(
        kind: ClipboardContentKind?,
        pinnedOnly: Bool,
        sourceAppName: String?,
        search: String?
    ) -> (whereClause: String, bindings: [String]) {
        var clauses: [String] = []
        var bindings: [String] = []

        if let kind {
            if kind == .text {
                clauses.append("(c.kind = 'text' OR c.kind = 'richText')")
            } else {
                clauses.append("c.kind = ?")
                bindings.append(kind.rawValue)
            }
        }
        if pinnedOnly {
            clauses.append("e.pinned = 1")
        }
        if let sourceAppName, !sourceAppName.isEmpty {
            clauses.append("e.source_app_name = ?")
            bindings.append(sourceAppName)
        }
        if let search = search?.trimmingCharacters(in: .whitespacesAndNewlines), !search.isEmpty {
            // Search is literal substring matching, including pasted code,
            // filenames with underscores and numbers such as "80%".
            let literal = search.replacingOccurrences(of: "!", with: "!!")
                .replacingOccurrences(of: "%", with: "!%")
                .replacingOccurrences(of: "_", with: "!_")
            let fields = ["c.preview_text", "c.inline_text", "c.ocr_text", "e.source_app_name", "e.custom_title", "e.category_tag"]
            let comparisons = fields.map { "\($0) LIKE ? ESCAPE '!' COLLATE NOCASE" }
            clauses.append("(" + comparisons.joined(separator: " OR ") + ")")
            bindings.append(contentsOf: repeatElement("%\(literal)%", count: fields.count))
        }

        let whereClause = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
        return (whereClause, bindings)
    }

    func countItems(
        kind: ClipboardContentKind? = nil,
        pinnedOnly: Bool = false,
        sourceAppName: String? = nil,
        search: String? = nil
    ) -> Int {
        queue.sync { countItemsLocked(kind: kind, pinnedOnly: pinnedOnly, sourceAppName: sourceAppName, search: search) }
    }

    func countItemsAsync(
        kind: ClipboardContentKind? = nil,
        pinnedOnly: Bool = false,
        sourceAppName: String? = nil,
        search: String? = nil,
        completion: @escaping @MainActor @Sendable (Int) -> Void
    ) {
        queue.async { [weak self] in
            let count = self?.countItemsLocked(kind: kind, pinnedOnly: pinnedOnly, sourceAppName: sourceAppName, search: search) ?? 0
            DispatchQueue.main.async { completion(count) }
        }
    }

    private func countItemsLocked(kind: ClipboardContentKind?, pinnedOnly: Bool, sourceAppName: String?, search: String?) -> Int {
        guard let db else { return 0 }
        let (whereClause, bindings) = buildFilterClause(kind: kind, pinnedOnly: pinnedOnly, sourceAppName: sourceAppName, search: search)
        let sql = """
        SELECT COUNT(*)
        FROM content_events e
        INNER JOIN contents c ON e.content_id = c.id
        \(whereClause);
        """
        var stmt: OpaquePointer?
        var total = 0
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            for (idx, val) in bindings.enumerated() {
                sqlite3_bind_text(stmt, Int32(idx + 1), val, -1, Self.sqliteTransient)
            }
            if sqlite3_step(stmt) == SQLITE_ROW {
                total = Int(sqlite3_column_int64(stmt, 0))
            }
        }
        sqlite3_finalize(stmt)
        return total
    }

    struct SourceFilterCounts: Sendable {
        let total: Int
        let bySource: [String: Int]
    }

    static func sharedSourceFilterCountsAsync(
        kind: ClipboardContentKind?, pinnedOnly: Bool, search: String?
    ) async -> SourceFilterCounts? {
        await shared.sourceFilterCountsAsync(kind: kind, pinnedOnly: pinnedOnly, search: search)
    }

    /// Counts matching each source filter while retaining the current type and search filters.
    func sourceFilterCountsAsync(
        kind: ClipboardContentKind?, pinnedOnly: Bool, search: String?
    ) async -> SourceFilterCounts? {
        await withCheckedContinuation { (continuation: CheckedContinuation<SourceFilterCounts?, Never>) in
            queue.async { [weak self] in
                guard let self, let db = self.db else {
                    continuation.resume(returning: nil)
                    return
                }
                let (whereClause, bindings) = self.buildFilterClause(
                    kind: kind, pinnedOnly: pinnedOnly, sourceAppName: nil, search: search)
                let sql = "SELECT e.source_app_name, COUNT(*) FROM content_events e INNER JOIN contents c ON e.content_id = c.id " + whereClause + " GROUP BY e.source_app_name;"
                var stmt: OpaquePointer?
                defer { sqlite3_finalize(stmt) }
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                    continuation.resume(returning: nil)
                    return
                }
                for (idx, val) in bindings.enumerated() {
                    sqlite3_bind_text(stmt, Int32(idx + 1), val, -1, Self.sqliteTransient)
                }
                var total = 0
                var bySource: [String: Int] = [:]
                while true {
                    let step = sqlite3_step(stmt)
                    if step == SQLITE_ROW {
                        let source = self.readString(stmt, col: 0)
                        let count = Int(sqlite3_column_int64(stmt, 1))
                        total += count
                        if !source.isEmpty { bySource[source, default: 0] += count }
                    } else if step == SQLITE_DONE {
                        continuation.resume(returning: SourceFilterCounts(total: total, bySource: bySource))
                        return
                    } else {
                        continuation.resume(returning: nil)
                        return
                    }
                }
            }
        }
    }

    /// A coherent drawer result produced in a single serialized background operation.
    /// Never run count/first page/source app scans in the AppKit event callback.
    struct DrawerPage: Sendable {
        let items: [ClipboardItem]
        let total: Int
        let sourceApps: [String]
    }

    private final class DrawerQueryCancellation: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        func cancel() {
            lock.lock(); cancelled = true; lock.unlock()
        }
        var isCancelled: Bool {
            lock.lock(); defer { lock.unlock() }
            return cancelled
        }
    }

    /// Static async entry point also moves lazy shared-database initialization away
    /// from the caller's AppKit event callback.
    static func sharedDrawerPageAsync(
        limit: Int, kind: ClipboardContentKind?, pinnedOnly: Bool, sourceAppName: String?, search: String?
    ) async -> DrawerPage {
        await shared.drawerPageAsync(limit: limit, kind: kind, pinnedOnly: pinnedOnly, sourceAppName: sourceAppName, search: search)
    }

    func drawerPageAsync(
        limit: Int,
        kind: ClipboardContentKind?,
        pinnedOnly: Bool,
        sourceAppName: String?,
        search: String?
    ) async -> DrawerPage {
        let cancellation = DrawerQueryCancellation()
        let empty = DrawerPage(items: [], total: 0, sourceApps: [])
        return await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { continuation in
                queue.async { [weak self] in
                    guard let self, !cancellation.isCancelled else {
                        continuation.resume(returning: empty)
                        return
                    }
                    let apps = self.distinctSourceAppsLocked()
                    guard !cancellation.isCancelled else { continuation.resume(returning: empty); return }
                    // A source can disappear after deleting history. Use the same effective
                    // filter for both the count and returned rows.
                    let source = sourceAppName.flatMap { apps.contains($0) ? $0 : nil }
                    let total = self.countItemsLocked(kind: kind, pinnedOnly: pinnedOnly, sourceAppName: source, search: search)
                    guard !cancellation.isCancelled else { continuation.resume(returning: empty); return }
                    let items = self.fetchItemsLocked(limit: limit, offset: 0, kind: kind, pinnedOnly: pinnedOnly, sourceAppName: source, search: search,
                                                       cancellation: cancellation)
                    continuation.resume(returning: cancellation.isCancelled ? empty : DrawerPage(items: items, total: total, sourceApps: apps))
                }
            }
        }, onCancel: { cancellation.cancel() })
    }

    func fetchItems(
        limit: Int = 80,
        offset: Int = 0,
        kind: ClipboardContentKind? = nil,
        pinnedOnly: Bool = false,
        sourceAppName: String? = nil,
        search: String? = nil
    ) -> [ClipboardItem] {
        queue.sync {
            fetchItemsLocked(
                limit: limit,
                offset: offset,
                kind: kind,
                pinnedOnly: pinnedOnly,
                sourceAppName: sourceAppName,
                search: search
            )
        }
    }

    /// Keep lazy shared database construction out of the main-actor page request.
    static func sharedFetchItemsAsync(
        limit: Int, offset: Int, kind: ClipboardContentKind?, pinnedOnly: Bool,
        sourceAppName: String?, search: String?
    ) async -> [ClipboardItem] {
        await shared.fetchItemsAsync(limit: limit, offset: offset, kind: kind,
                                     pinnedOnly: pinnedOnly, sourceAppName: sourceAppName, search: search)
    }

    func fetchItemsAsync(
        limit: Int = 80,
        offset: Int = 0,
        kind: ClipboardContentKind? = nil,
        pinnedOnly: Bool = false,
        sourceAppName: String? = nil,
        search: String? = nil
    ) async -> [ClipboardItem] {
        let cancellation = DrawerQueryCancellation()
        return await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { continuation in
                queue.async { [weak self] in
                    guard let self, !cancellation.isCancelled else {
                        continuation.resume(returning: [])
                        return
                    }
                    let result = self.fetchItemsLocked(limit: limit, offset: offset,
                        kind: kind, pinnedOnly: pinnedOnly, sourceAppName: sourceAppName,
                        search: search, cancellation: cancellation)
                    continuation.resume(returning: cancellation.isCancelled ? [] : result)
                }
            }
        }, onCancel: { cancellation.cancel() })
    }

    private func fetchItemsLocked(
        limit: Int,
        offset: Int,
        kind: ClipboardContentKind?,
        pinnedOnly: Bool,
        sourceAppName: String?,
        search: String?,
        cancellation: DrawerQueryCancellation? = nil
    ) -> [ClipboardItem] {
        guard let db else { return [] }
        let (whereClause, bindings) = buildFilterClause(kind: kind, pinnedOnly: pinnedOnly, sourceAppName: sourceAppName, search: search)
        let sql = """
        SELECT
            e.id, c.id, c.unique_hash, c.kind, c.pasteboard_type, c.storage_kind,
            c.inline_text, c.file_path, c.preview_text, c.ocr_text,
            c.byte_size, c.line_count,
            e.source_app_name, e.source_bundle_id, e.source_app_path,
            e.created_at, e.pinned, e.category_tag, e.custom_title
        FROM content_events e
        INNER JOIN contents c ON e.content_id = c.id
        \(whereClause)
        ORDER BY e.created_at DESC, e.rowid ASC
        LIMIT ? OFFSET ?;
        """

        var stmt: OpaquePointer?
        var items: [ClipboardItem] = []
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            for (idx, val) in bindings.enumerated() {
                sqlite3_bind_text(stmt, Int32(idx + 1), val, -1, Self.sqliteTransient)
            }
            sqlite3_bind_int(stmt, Int32(bindings.count + 1), Int32(limit))
            sqlite3_bind_int(stmt, Int32(bindings.count + 2), Int32(max(0, offset)))

            while cancellation?.isCancelled != true, sqlite3_step(stmt) == SQLITE_ROW {
                let eventID = readString(stmt, col: 0)
                let contentID = readString(stmt, col: 1)
                let uniqueHash = readString(stmt, col: 2)
                let kindRaw = readString(stmt, col: 3)
                let pbTypeRaw = readString(stmt, col: 4)
                let storageRaw = readString(stmt, col: 5)
                let inlineText = readOptionalString(stmt, col: 6)
                let filePath = readOptionalString(stmt, col: 7)
                let previewText = readString(stmt, col: 8)
                let ocrText = readOptionalString(stmt, col: 9)
                let byteSize = Int(sqlite3_column_int64(stmt, 10))
                let lineCount = Int(sqlite3_column_int64(stmt, 11))
                let sourceAppName = readString(stmt, col: 12)
                let sourceBundleID = readString(stmt, col: 13)
                let sourceAppPath = readString(stmt, col: 14)
                let createdMs = sqlite3_column_int64(stmt, 15)
                let pinned = sqlite3_column_int(stmt, 16) != 0
                let categoryTag = readString(stmt, col: 17)
                let customTitle = readString(stmt, col: 18)

                let item = ClipboardItem(
                    eventID: eventID,
                    contentID: contentID,
                    uniqueHash: uniqueHash,
                    kind: ClipboardContentKind(rawValue: kindRaw) ?? .text,
                    pasteboardTypeRaw: pbTypeRaw,
                    storageKind: ClipboardStorageKind(rawValue: storageRaw) ?? .inline,
                    inlineText: inlineText,
                    filePath: filePath,
                    previewText: previewText,
                    ocrText: ocrText,
                    byteSize: byteSize,
                    lineCount: lineCount,
                    sourceAppName: sourceAppName,
                    sourceBundleID: sourceBundleID,
                    sourceAppPath: sourceAppPath,
                    createdAt: Date(timeIntervalSince1970: Double(createdMs) / 1000.0),
                    isPinned: pinned,
                    categoryTag: categoryTag,
                    customTitle: customTitle
                )
                items.append(item)
            }
        }
        sqlite3_finalize(stmt)
        return items
    }

    func distinctSourceApps() -> [String] {
        queue.sync { distinctSourceAppsLocked() }
    }

    private func distinctSourceAppsLocked() -> [String] {
        guard let db else { return [] }
        let sql = """
        SELECT source_app_name, COUNT(*) as cnt
        FROM content_events
        WHERE source_app_name != ''
        GROUP BY source_app_name
        ORDER BY cnt DESC
        LIMIT 24;
        """
        var stmt: OpaquePointer?
        var apps: [String] = []
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                let name = readString(stmt, col: 0)
                if !name.isEmpty { apps.append(name) }
            }
        }
        sqlite3_finalize(stmt)
        return apps
    }

    func storageStats() -> (itemCount: Int, diskBytes: Int64) {
        queue.sync {
            var count = 0
            if let db {
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM content_events;", -1, &stmt, nil) == SQLITE_OK {
                    if sqlite3_step(stmt) == SQLITE_ROW {
                        count = Int(sqlite3_column_int64(stmt, 0))
                    }
                }
                sqlite3_finalize(stmt)
            }

            var totalBytes: Int64 = 0
            let fm = FileManager.default
            if let enumerator = fm.enumerator(at: storageDirectory, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]) {
                for case let url as URL in enumerator {
                    if let sz = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                        totalBytes += Int64(sz)
                    }
                }
            }
            return (count, totalBytes)
        }
    }

    // MARK: - Helpers

    static func sha256Hex(_ data: Data) -> String {
        var hash = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        data.withUnsafeBytes { buffer in
            _ = CC_SHA256(buffer.baseAddress, CC_LONG(buffer.count), &hash)
        }
        let hexChars = Array("0123456789abcdef".utf8)
        var out = [UInt8]()
        out.reserveCapacity(hash.count * 2)
        for byte in hash {
            out.append(hexChars[Int(byte >> 4)])
            out.append(hexChars[Int(byte & 0x0F)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    private func bindOptionalText(_ stmt: OpaquePointer?, index: Int32, value: String?) {
        if let value {
            sqlite3_bind_text(stmt, index, value, -1, Self.sqliteTransient)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func readString(_ stmt: OpaquePointer?, col: Int32) -> String {
        guard let cStr = sqlite3_column_text(stmt, col) else { return "" }
        return String(cString: cStr)
    }

    private func readOptionalString(_ stmt: OpaquePointer?, col: Int32) -> String? {
        guard sqlite3_column_type(stmt, col) != SQLITE_NULL,
              let cStr = sqlite3_column_text(stmt, col) else { return nil }
        return String(cString: cStr)
    }
}

// MARK: - Import from other clipboard managers

extension ClipboardDatabase {
    struct ImportMetadata: Equatable {
        let createdAt: Date
        let pinned: Bool
        let categoryTag: String
        let customTitle: String
    }

    struct ImportState: Equatable {
        var eventID: String?
        var pinned = false
        var categoryTag = ""
        var customTitle = ""

        var tags: [String] {
            categoryTag.isEmpty ? [] : categoryTag.components(separatedBy: "\n")
        }
    }

    enum ImportOutcome: Equatable {
        case inserted
        case duplicate(changed: Bool)
    }

    /// Existing content is represented by its preferred event: a tagged or pinned event first,
    /// otherwise the newest one. Additional native copy events are left untouched.
    func importState() throws -> [String: ImportState] {
        try queue.sync {
            guard let db else { throw PasteImportError.destination(L("数据库未打开", "database is not open")) }
            let rows = try importQuery(db, """
                SELECT c.unique_hash, e.id, e.pinned, e.category_tag, e.custom_title
                FROM contents c LEFT JOIN content_events e ON e.content_id = c.id
                ORDER BY (e.category_tag != '') DESC, e.pinned DESC, e.created_at DESC, e.rowid ASC;
                """)
            var result: [String: ImportState] = [:]
            for row in rows {
                guard let hash = row[0].string, result[hash] == nil else { continue }
                result[hash] = ImportState(eventID: row[1].string, pinned: (row[2].int ?? 0) != 0,
                                           categoryTag: row[3].string ?? "", customTitle: row[4].string ?? "")
            }
            return result
        }
    }

    static func planImport(hash: String, metadata: ImportMetadata,
                           state: inout [String: ImportState]) -> ImportOutcome {
        guard var existing = state[hash] else {
            state[hash] = ImportState(eventID: nil, pinned: metadata.pinned,
                                      categoryTag: metadata.categoryTag, customTitle: metadata.customTitle)
            return .inserted
        }
        let before = existing
        if metadata.pinned { existing.pinned = true }
        if !metadata.categoryTag.isEmpty && !existing.tags.contains(metadata.categoryTag) {
            existing.categoryTag = (existing.tags + [metadata.categoryTag]).joined(separator: "\n")
        }
        if existing.customTitle.isEmpty && !metadata.customTitle.isEmpty {
            existing.customTitle = metadata.customTitle
        }
        state[hash] = existing
        return .duplicate(changed: existing != before)
    }

    @discardableResult
    func insertImported(_ payload: CapturePayload, metadata: ImportMetadata) throws
        -> (outcome: ImportOutcome, state: ImportState, becamePinned: Bool) {
        try queue.sync {
            guard let db else { throw PasteImportError.destination(L("数据库未打开", "database is not open")) }
            guard execute("BEGIN IMMEDIATE TRANSACTION;") else {
                throw PasteImportError.destination(String(cString: sqlite3_errmsg(db)))
            }
            var writtenFile: URL?
            do {
                let content = try importQuery(db, "SELECT id FROM contents WHERE unique_hash = ? LIMIT 1;",
                                              [.text(payload.uniqueHash)])
                var state: [String: ImportState] = [:]
                if let contentID = content.first?.first?.string {
                    let events = try importQuery(db, """
                        SELECT id, pinned, category_tag, custom_title FROM content_events
                        WHERE content_id = ?
                        ORDER BY (category_tag != '') DESC, pinned DESC, created_at DESC, rowid ASC
                        LIMIT 1;
                        """, [.text(contentID)])
                    if let e = events.first {
                        state[payload.uniqueHash] = ImportState(
                            eventID: e[0].string, pinned: (e[1].int ?? 0) != 0,
                            categoryTag: e[2].string ?? "", customTitle: e[3].string ?? "")
                    }
                }
                let previous = state[payload.uniqueHash]
                var outcome = Self.planImport(hash: payload.uniqueHash, metadata: metadata, state: &state)
                var next = state[payload.uniqueHash]!
                let ms = Int64((metadata.createdAt.timeIntervalSince1970 * 1000).rounded())

                switch outcome {
                case .inserted:
                    let contentID: String
                    if let orphan = content.first?.first?.string {
                        contentID = orphan
                    } else {
                        contentID = UUID().uuidString
                        let fileBacked = payload.kind == .image || payload.rawData.count > Self.inlineMaxBytes
                            || (payload.kind == .richText && payload.rawData.count > Self.inlineRichTextMaxBytes)
                        if fileBacked {
                            let ext = payload.fileExtension ?? (payload.kind == .image ? "png" : "dat")
                            let dest = contentsDirectory.appendingPathComponent("\(contentID).\(ext)")
                            try payload.rawData.write(to: dest, options: .atomic)
                            writtenFile = dest
                            Self.enforceFilePermissions(dest)
                        }
                        _ = try importQuery(db, """
                            INSERT INTO contents (
                                id, unique_hash, kind, pasteboard_type, storage_kind,
                                inline_text, file_path, preview_text, ocr_text,
                                byte_size, line_count, created_at, updated_at
                            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL, ?, ?, ?, ?);
                            """, [
                                .text(contentID), .text(payload.uniqueHash), .text(payload.kind.rawValue),
                                .text(payload.pasteboardTypeRaw),
                                .text((fileBacked ? ClipboardStorageKind.file : .inline).rawValue),
                                .optional(fileBacked ? nil : payload.inlineText),
                                .optional(writtenFile?.path), .text(payload.previewText),
                                .int(Int64(payload.rawData.count)), .int(Int64(max(1, payload.lineCount))),
                                .int(ms), .int(ms)
                            ])
                    }
                    let eventID = UUID().uuidString
                    _ = try importQuery(db, """
                        INSERT INTO content_events (
                            id, content_id, source_app_name, source_bundle_id, source_app_path,
                            created_at, pinned, category_tag, custom_title
                        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
                        """, [
                            .text(eventID), .text(contentID), .text(payload.sourceAppName),
                            .text(payload.sourceBundleID), .text(payload.sourceAppPath), .int(ms),
                            .int(metadata.pinned ? 1 : 0), .text(metadata.categoryTag),
                            .text(metadata.customTitle)
                        ])
                    next.eventID = eventID
                    outcome = .inserted
                case .duplicate(let changed):
                    if changed, let eventID = next.eventID {
                        _ = try importQuery(db, """
                            UPDATE content_events SET pinned = ?, category_tag = ?, custom_title = ? WHERE id = ?;
                            """, [.int(next.pinned ? 1 : 0), .text(next.categoryTag),
                                  .text(next.customTitle), .text(eventID)])
                    }
                }
                guard execute("COMMIT TRANSACTION;") else {
                    throw PasteImportError.destination(String(cString: sqlite3_errmsg(db)))
                }
                if outcome == .inserted { enforceDatabaseFilePermissions() }
                let becamePinned = metadata.pinned && (
                    previous == nil || previous?.pinned == false
                    || (!metadata.categoryTag.isEmpty && previous?.tags.contains(metadata.categoryTag) == false))
                return (outcome, next, becamePinned)
            } catch {
                _ = execute("ROLLBACK TRANSACTION;")
                if let writtenFile { try? FileManager.default.removeItem(at: writtenFile) }
                throw error
            }
        }
    }

    private enum ImportSQLValue {
        case null, text(String), int(Int64)

        static func optional(_ value: String?) -> ImportSQLValue {
            value.map { .text($0) } ?? .null
        }
        var string: String? {
            if case .text(let s) = self { return s }
            return nil
        }
        var int: Int64? {
            if case .int(let n) = self { return n }
            return nil
        }
    }

    private func importQuery(_ db: OpaquePointer, _ sql: String,
                             _ bindings: [ImportSQLValue] = []) throws -> [[ImportSQLValue]] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            let message = String(cString: sqlite3_errmsg(db))
            if let stmt { sqlite3_finalize(stmt) }
            throw PasteImportError.destination(message)
        }
        defer { sqlite3_finalize(stmt) }
        for (offset, binding) in bindings.enumerated() {
            let i = Int32(offset + 1)
            let code: Int32
            switch binding {
            case .null:
                code = sqlite3_bind_null(stmt, i)
            case .int(let n):
                code = sqlite3_bind_int64(stmt, i, n)
            case .text(let s):
                // Use a length-aware binding so embedded NUL characters do not truncate content.
                let bytes = Array(s.utf8)
                if bytes.isEmpty {
                    code = sqlite3_bind_text(stmt, i, "", 0, Self.sqliteTransient)
                } else {
                    code = bytes.withUnsafeBufferPointer { buffer in
                        buffer.baseAddress!.withMemoryRebound(to: CChar.self, capacity: buffer.count) {
                            sqlite3_bind_text(stmt, i, $0, Int32(buffer.count), Self.sqliteTransient)
                        }
                    }
                }
            }
            guard code == SQLITE_OK else {
                throw PasteImportError.destination(String(cString: sqlite3_errmsg(db)))
            }
        }
        var rows: [[ImportSQLValue]] = []
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { return rows }
            guard code == SQLITE_ROW else {
                throw PasteImportError.destination(String(cString: sqlite3_errmsg(db)))
            }
            var row: [ImportSQLValue] = []
            for i in 0..<sqlite3_column_count(stmt) {
                switch sqlite3_column_type(stmt, i) {
                case SQLITE_INTEGER:
                    row.append(.int(sqlite3_column_int64(stmt, i)))
                case SQLITE_NULL:
                    row.append(.null)
                default:
                    let count = Int(sqlite3_column_bytes(stmt, i))
                    if let p = sqlite3_column_text(stmt, i) {
                        row.append(.text(String(decoding: UnsafeBufferPointer(start: p, count: count), as: UTF8.self)))
                    } else {
                        row.append(.text(""))
                    }
                }
            }
            rows.append(row)
        }
    }
}

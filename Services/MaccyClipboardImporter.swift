import AppKit
import Foundation

struct MaccyClipboardImporter: Sendable {
    let sourceURL: URL
    let selectionURL: URL?
    let database: ClipboardDatabase
    let options: PasteImportOptions

    init(sourceURL: URL, selectionURL: URL? = nil, database: ClipboardDatabase = .shared,
         options: PasteImportOptions = .current()) {
        self.sourceURL = sourceURL
        self.selectionURL = selectionURL
        self.database = database
        self.options = options
    }

    static func defaultDatabaseURLs(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        [
            home.appendingPathComponent("Library/Containers/org.p0deje.Maccy/Data/Library/Application Support/Maccy/Storage.sqlite"),
            home.appendingPathComponent("Library/Application Support/Maccy/Storage.sqlite")
        ]
    }

    static func locate(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL? {
        let fm = FileManager.default
        return defaultDatabaseURLs(home: home).first { fm.fileExists(atPath: $0.path) }
    }

    static func resolve(_ selection: URL) throws -> URL {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: selection.path, isDirectory: &isDir) else {
            throw PasteImportError.notFound
        }
        if !isDir.boolValue {
            return selection
        }
        let candidates = [
            selection.appendingPathComponent("Storage.sqlite"),
            selection.appendingPathComponent("Maccy/Storage.sqlite"),
            selection.appendingPathComponent("Data/Library/Application Support/Maccy/Storage.sqlite")
        ]
        for candidate in candidates where fm.fileExists(atPath: candidate.path) {
            return candidate
        }
        throw PasteImportError.notFound
    }

    func runAsync(dryRun: Bool,
                  cancellation: PasteImportCancellation? = nil,
                  progress: (@Sendable (Int, Int) -> Void)? = nil) async throws -> PasteImportReport {
        try await Task.detached(priority: .userInitiated) {
            try run(dryRun: dryRun, cancellation: cancellation, progress: progress)
        }.value
    }

    func run(dryRun: Bool,
             cancellation: PasteImportCancellation? = nil,
             progress: (@Sendable (Int, Int) -> Void)? = nil) throws -> PasteImportReport {
        let db = try PasteSnapshotDB(source: sourceURL, selection: selectionURL, tempPrefix: "FinderX-MaccyImport")
        guard let itemTable = try db.table("ZHISTORYITEM") else {
            throw PasteImportError.incompatibleSchema("ZHISTORYITEM")
        }
        guard let contentTable = try db.table("ZHISTORYITEMCONTENT") else {
            throw PasteImportError.incompatibleSchema("ZHISTORYITEMCONTENT")
        }

        let q = PasteSnapshotDB.quote
        let itemKey = itemTable.find(["Z_PK"]).map { q($0) } ?? "rowid"
        let lastCopiedCol = itemTable.find(["ZLASTCOPIEDAT"]).map { "i.\(q($0))" }
        let firstCopiedCol = itemTable.find(["ZFIRSTCOPIEDAT"]).map { "i.\(q($0))" }
        let timestampExpr: String
        switch (lastCopiedCol, firstCopiedCol) {
        case let (last?, first?):
            timestampExpr = "COALESCE(\(last), \(first))"
        case let (last?, nil):
            timestampExpr = last
        case let (nil, first?):
            timestampExpr = first
        case (nil, nil):
            throw PasteImportError.incompatibleSchema("ZHISTORYITEM.ZLASTCOPIEDAT")
        }

        let appExpr = itemTable.ref("i", "ZAPPLICATION") ?? "NULL"
        let pinExpr = itemTable.ref("i", "ZPIN") ?? "NULL"
        let titleExpr = itemTable.ref("i", "ZTITLE") ?? "NULL"

        guard let contentItemCol = contentTable.find(["ZITEM"]),
              let contentTypeCol = contentTable.find(["ZTYPE"]),
              let contentValueCol = contentTable.find(["ZVALUE"]) else {
            throw PasteImportError.incompatibleSchema("ZHISTORYITEMCONTENT")
        }
        let contentKey = contentTable.find(["Z_PK"]).map { q($0) } ?? "rowid"

        let itemRows = try db.query("""
            SELECT i.\(itemKey), \(timestampExpr), \(appExpr), \(pinExpr), \(titleExpr)
            FROM \(itemTable.name) i
            ORDER BY \(timestampExpr) ASC, i.\(itemKey) ASC
            """)

        var report = PasteImportReport()
        report.total = itemRows.count
        var state = try database.importState()
        let excluded = options.excludedTypes
        let cutoff = options.retentionDays > 0
            ? Date().addingTimeInterval(-Double(options.retentionDays) * 86_400)
            : nil

        progress?(0, itemRows.count)

        // Explicitly require ZITEM = ? AND ZITEM IS NOT NULL to skip Maccy's known orphaned content rows.
        let contentSQL = """
            SELECT \(q(contentTypeCol)), \(q(contentValueCol))
            FROM \(contentTable.name)
            WHERE \(q(contentItemCol)) = ? AND \(q(contentItemCol)) IS NOT NULL
            ORDER BY \(contentKey) ASC
            """

        for (index, row) in itemRows.enumerated() {
            if cancellation?.isCancelled == true {
                report.cancelled = true
                break
            }
            defer { progress?(index + 1, itemRows.count) }

            try autoreleasepool {
                guard let itemPK = row[0].int else {
                    report.unreadable += 1
                    report.unreadableReasons[PasteRecordError.missingData.rawValue, default: 0] += 1
                    return
                }

                let rawApp = (row[2].string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let sourceApp = Self.resolveSourceApp(rawApp)
                let ignored = options.ignoredApps.contains { app in
                    if !sourceApp.bundleID.isEmpty, app.bundleIdentifier == sourceApp.bundleID { return true }
                    guard !sourceApp.path.isEmpty, !app.path.isEmpty else { return false }
                    return URL(fileURLWithPath: sourceApp.path).standardizedFileURL.path
                        == URL(fileURLWithPath: app.path).standardizedFileURL.path
                }
                if ignored {
                    report.skippedIgnoredApp += 1
                    return
                }
                if options.ignoreSensitive, !sourceApp.bundleID.isEmpty,
                   ClipboardIgnoredApp.builtInPasswordManagerBundleIDs.contains(sourceApp.bundleID) {
                    report.skippedSecret += 1
                    return
                }

                let contentRows = try db.query(contentSQL, itemPK)
                var entries: [PasteboardImportedEntry] = []
                var types = Set<String>()
                for contentRow in contentRows {
                    guard let uti = contentRow[0].string, !uti.isEmpty else { continue }
                    types.insert(uti)
                    if let data = contentRow[1].data, !data.isEmpty {
                        entries.append(PasteboardImportedEntry(uti: uti, data: data))
                    }
                }

                if !types.isDisjoint(with: excluded) {
                    report.skippedSecret += 1
                    return
                }

                guard let seconds = row[1].double, seconds.isFinite else {
                    report.unreadable += 1
                    report.unreadableReasons[PasteRecordError.missingTimestamp.rawValue, default: 0] += 1
                    return
                }
                let date = PasteClipboardImporter.date(from: seconds)

                let decoded = PasteDecodedRecord(items: entries.isEmpty ? [] : [entries], types: types)
                guard let converted = PasteClipboardImporter.convert(decoded, source: sourceApp) else {
                    report.unreadable += 1
                    report.unreadableReasons[PasteRecordError.empty.rawValue, default: 0] += 1
                    return
                }

                let pinStr = (row[3].string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let isPinned = !pinStr.isEmpty
                let cleanedTitle = (row[4].string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let metadata = ClipboardDatabase.ImportMetadata(
                    createdAt: date,
                    pinned: isPinned,
                    categoryTag: "",
                    customTitle: cleanedTitle
                )

                let previous = state[converted.payload.uniqueHash]
                let outcome: ClipboardDatabase.ImportOutcome
                let becamePinned: Bool
                if dryRun {
                    outcome = ClipboardDatabase.planImport(hash: converted.payload.uniqueHash, metadata: metadata, state: &state)
                    becamePinned = isPinned && (previous == nil || previous?.pinned == false)
                } else {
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
                    if let cutoff, !isPinned, date < cutoff {
                        report.beyondRetention += 1
                    }
                case .duplicate(let changed):
                    report.alreadyPresent += 1
                    if changed { report.updatedExisting += 1 }
                }
            }
        }

        return report
    }

    static func resolveSourceApp(_ raw: String) -> PasteClipboardImporter.Source {
        guard !raw.isEmpty else {
            return PasteClipboardImporter.Source(name: "", bundleID: "", path: "")
        }
        if raw.hasPrefix("/") {
            let url = URL(fileURLWithPath: raw).standardizedFileURL
            let name = url.deletingPathExtension().lastPathComponent
            let bundleID = Bundle(url: url)?.bundleIdentifier ?? ""
            return PasteClipboardImporter.Source(name: name, bundleID: bundleID, path: url.path)
        }
        if raw.contains(".") {
            let bundleID = raw
            if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                let name = FileManager.default.displayName(atPath: appURL.path)
                    .replacingOccurrences(of: ".app", with: "")
                return PasteClipboardImporter.Source(name: name, bundleID: bundleID, path: appURL.path)
            }
            let fallbackName = bundleID.split(separator: ".").last.map(String.init) ?? bundleID
            return PasteClipboardImporter.Source(name: fallbackName, bundleID: bundleID, path: "")
        }
        return PasteClipboardImporter.Source(name: raw, bundleID: "", path: "")
    }
}
